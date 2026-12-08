import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart' hide Transaction;
import '../core/analytics/xirr_calculator.dart';
import '../core/sync/local_storage_sync.dart';
import '../models/account.dart';
import '../models/holding_summary.dart';
import '../models/instrument.dart';
import '../models/quote.dart';
import '../models/transaction.dart';
import 'app_db.dart';

class PortfolioRepository {
  final AppDb _appDb;
  PortfolioRepository([AppDb? db]) : _appDb = db ?? AppDb.instance;

  Future<Database> get database => _appDb.database;

  // ==========================================
  // ACCOUNTS
  // ==========================================
  Future<List<Account>> getAccounts() async {
    final db = await _appDb.database;
    final rows = await db.query('accounts', orderBy: 'id ASC');
    return rows.map(Account.fromMap).toList();
  }

  Future<int> addAccount(Account a) async {
    final db = await _appDb.database;
    final id = await db.insert('accounts', a.toMap());
    await LocalStorageSync.persistAll(db);
    return id;
  }

  Future<void> updateAccount(Account a) async {
    final db = await _appDb.database;
    await db.update('accounts', a.toMap(), where: 'id = ?', whereArgs: [a.id]);
    await LocalStorageSync.persistAll(db);
  }



  Future<void> renameAccount(int accountId, String newName, String broker, String? colorHex) async {
    final db = await _appDb.database;
    final Map<String, Object?> updates = {
      'name': newName,
      'broker': broker,
    };
    if (colorHex != null) updates['color_hex'] = colorHex;
    await db.update('accounts', updates, where: 'id = ?', whereArgs: [accountId]);
    await LocalStorageSync.persistAll(db);
  }



  Future<void> updateCashBalance(int accountId, double newBalance) async {
    final db = await _appDb.database;
    await db.update(
      'accounts',
      {'cash_balance': newBalance},
      where: 'id = ?',
      whereArgs: [accountId],
    );
    await LocalStorageSync.persistAll(db);
  }



  Future<void> deleteAccount(int id) async {
    final db = await _appDb.database;
    await db.delete('accounts', where: 'id = ?', whereArgs: [id]);
    await LocalStorageSync.persistAll(db);
  }

  /// Wipes all user accounts, transactions, and tax lots locally on Cloud Sign Out.
  Future<void> clearAllUserPortfolioData() async {
    final db = await _appDb.database;
    await db.transaction((txn) async {
      await txn.delete('tax_lots');
      await txn.delete('transactions');
      await txn.delete('accounts');
    });
  }



  // ==========================================
  // INSTRUMENTS
  // ==========================================
  Future<List<Instrument>> searchInstruments(String query) async {
    final db = await _appDb.database;
    final clean = query.trim().toUpperCase();
    if (clean.isEmpty) {
      final rows = await db.query('instruments', limit: 25);
      return rows.map(Instrument.fromMap).toList();
    }
    final rows = await db.query(
      'instruments',
      where: 'symbol LIKE ? OR company_name LIKE ? OR yahoo_symbol LIKE ?',
      whereArgs: ['%$clean%', '%$clean%', '%$clean%'],
      limit: 25,
    );
    return rows.map(Instrument.fromMap).toList();
  }

  Future<Instrument?> getInstrument(String yahooSymbol) async {
    final db = await _appDb.database;
    final rows = await db.query('instruments', where: 'yahoo_symbol = ?', whereArgs: [yahooSymbol], limit: 1);
    if (rows.isEmpty) return null;
    return Instrument.fromMap(rows.first);
  }

  Future<void> upsertInstrument(Instrument inst) async {
    final db = await _appDb.database;
    await db.insert('instruments', inst.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> bulkUpsertInstruments(List<Instrument> instruments) async {
    final db = await _appDb.database;
    final batch = db.batch();
    for (final inst in instruments) {
      batch.insert('instruments', inst.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    }
    final results = await batch.commit(noResult: false);
    return results.length;
  }

  // ==========================================
  // TRANSACTIONS & FIFO LOT RESOLUTION (WITH MTF)
  // ==========================================
  Future<int> addTransaction(Transaction tx, {Instrument? instrument}) async {
    final db = await _appDb.database;

    final createdId = await db.transaction((txn) async {
      // 1. Ensure instrument exists in instruments table
      if (instrument != null) {
        await txn.insert('instruments', instrument.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
      } else {
        final instRows = await txn.query('instruments', where: 'yahoo_symbol = ?', whereArgs: [tx.yahooSymbol]);
        if (instRows.isEmpty) {
          final sym = tx.yahooSymbol.split('.').first;
          final exch = tx.yahooSymbol.endsWith('.BO') ? 'BSE' : 'NSE';
          await txn.insert('instruments', {
            'symbol': sym,
            'exchange': exch,
            'yahoo_symbol': tx.yahooSymbol,
            'company_name': sym,
            'sector': 'Diversified',
            'market_cap': 'MID',
          });
        }
      }

      // 2. Insert transaction with MTF data
      final txId = await txn.insert('transactions', tx.toMap());

      // 3. Update cash balance (deduct actual cash outflow for MTF/Cash)
      final acctRows = await txn.query('accounts', where: 'id = ?', whereArgs: [tx.accountId]);
      if (acctRows.isNotEmpty) {
        final currentCash = (acctRows.first['cash_balance'] as num).toDouble();
        double updatedCash = currentCash;

        if (tx.type == TransactionType.buy) {
          // If MTF, user only pays their margin portion + brokerage & taxes
          if (tx.isMtf && tx.leverage > 1.0) {
            final marginCash = tx.marginPaid > 0 ? tx.marginPaid : (tx.netAmount / tx.leverage);
            updatedCash -= (marginCash + tx.brokerage + tx.sttTaxes);
          } else {
            updatedCash -= tx.netAmount;
          }
        } else if (tx.type == TransactionType.sell) {
          updatedCash += tx.netAmount;
        } else if (tx.type == TransactionType.dividend) {
          updatedCash += tx.netAmount;
        }

        await txn.update(
          'accounts',
          {'cash_balance': updatedCash},
          where: 'id = ?',
          whereArgs: [tx.accountId],
        );
      }

      // 4. FIFO Tax Lot Management
      if (tx.type == TransactionType.buy) {
        // Pure execution price entered by user (brokerage & taxes are tracked separately)
        final effectiveCostPerUnit = tx.price;

        await txn.insert('tax_lots', {
          'buy_transaction_id': txId,
          'account_id': tx.accountId,
          'yahoo_symbol': tx.yahooSymbol,
          'remaining_qty': tx.qty,
          'cost_basis_per_unit': effectiveCostPerUnit,
          'acquisition_date': tx.executedAt.toIso8601String(),
          'product_type': tx.productType,
          'leverage': tx.leverage,
          'borrowed_amount': tx.borrowedAmount,
        });
      } else if (tx.type == TransactionType.sell) {
        var qtyToDeduct = tx.qty;
        final openLots = await txn.query(
          'tax_lots',
          where: 'account_id = ? AND yahoo_symbol = ? AND remaining_qty > 0',
          whereArgs: [tx.accountId, tx.yahooSymbol],
          orderBy: 'acquisition_date ASC, id ASC',
        );

        for (final row in openLots) {
          if (qtyToDeduct <= 0) break;
          final lotId = row['id'] as int;
          final currentLotQty = (row['remaining_qty'] as num).toInt();

          if (currentLotQty <= qtyToDeduct) {
            qtyToDeduct -= currentLotQty;
            await txn.delete('tax_lots', where: 'id = ?', whereArgs: [lotId]);
          } else {
            final remainingInLot = currentLotQty - qtyToDeduct;
            qtyToDeduct = 0;
            await txn.update(
              'tax_lots',
              {'remaining_qty': remainingInLot},
              where: 'id = ?',
              whereArgs: [lotId],
            );
          }
        }
      }

      return txId;
    });
    await LocalStorageSync.persistAll(db);
    return createdId;
  }

  Future<List<Transaction>> getTransactions({int? accountId, String? yahooSymbol}) async {
    final db = await _appDb.database;
    String? whereClause;
    List<Object?>? whereArgs;

    if (accountId != null && yahooSymbol != null) {
      whereClause = 'account_id = ? AND yahoo_symbol = ?';
      whereArgs = [accountId, yahooSymbol];
    } else if (accountId != null) {
      whereClause = 'account_id = ?';
      whereArgs = [accountId];
    } else if (yahooSymbol != null) {
      whereClause = 'yahoo_symbol = ?';
      whereArgs = [yahooSymbol];
    }

    final rows = await db.query(
      'transactions',
      where: whereClause,
      whereArgs: whereArgs,
      orderBy: 'executed_at DESC, id DESC',
    );
    return rows.map(Transaction.fromMap).toList();
  }

  Future<void> deleteTransaction(int id) async {
    final db = await _appDb.database;
    await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
    await LocalStorageSync.persistAll(db);
  }



  // ==========================================
  // HOLDINGS (DYNAMICALLY COMPUTED WITH MTF AGGREGATION)
  // ==========================================
  Future<List<HoldingSummary>> getHoldings({int? accountId}) async {
    final db = await _appDb.database;

    final whereClause = (accountId != null) ? 'WHERE tl.account_id = $accountId' : '';
    final groupByClause = (accountId != null)
        ? 'GROUP BY tl.account_id, tl.yahoo_symbol'
        : 'GROUP BY tl.yahoo_symbol';
    final query = '''
      SELECT 
        tl.account_id,
        tl.yahoo_symbol,
        i.symbol,
        i.company_name,
        i.sector,
        i.market_cap,
        a.name as account_name,
        a.broker,
        SUM(tl.remaining_qty) as total_qty,
        SUM(tl.remaining_qty * tl.cost_basis_per_unit) as total_invested,
        SUM(CASE WHEN tl.product_type = 'MTF' THEN tl.remaining_qty ELSE 0 END) as mtf_qty,
        SUM(CASE WHEN tl.product_type = 'MTF' THEN tl.borrowed_amount ELSE 0.0 END) as mtf_borrowed
      FROM tax_lots tl
      LEFT JOIN instruments i ON tl.yahoo_symbol = i.yahoo_symbol
      LEFT JOIN accounts a ON tl.account_id = a.id
      $whereClause
      $groupByClause
      HAVING total_qty > 0
      ORDER BY total_invested DESC
    ''';

    final rows = await db.rawQuery(query);
    final accounts = await getAccounts();
    final accountMap = {for (final a in accounts) a.id!: a.name};
    final brokerMap = {for (final a in accounts) a.id!: a.broker};

    final result = <HoldingSummary>[];

    for (final row in rows) {
      final ySymbol = row['yahoo_symbol'] as String;
      final totalQty = (row['total_qty'] as num).toInt();
      final totalInvested = (row['total_invested'] as num).toDouble();
      final avgPrice = totalQty > 0 ? (totalInvested / totalQty) : 0.0;
      final mtfQty = (row['mtf_qty'] as num?)?.toDouble() ?? 0.0;
      final mtfBorrowed = (row['mtf_borrowed'] as num?)?.toDouble() ?? 0.0;

      // Per-account breakdown: if accountId is passed, only that account. If accountId == null, include ALL accounts that hold this stock!
      final allocAccountFilter = (accountId != null) ? 'AND tl.account_id = $accountId' : '';
      final allocQuery = '''
        SELECT 
          tl.account_id,
          a.name as account_name,
          a.broker as broker,
          tl.product_type,
          tl.leverage,
          tl.borrowed_amount,
          SUM(tl.remaining_qty) as qty,
          SUM(tl.remaining_qty * tl.cost_basis_per_unit) as invested
        FROM tax_lots tl
        LEFT JOIN accounts a ON tl.account_id = a.id
        WHERE tl.yahoo_symbol = ? $allocAccountFilter
        GROUP BY tl.account_id, a.name, a.broker, tl.product_type, tl.leverage
        HAVING qty > 0
        ORDER BY invested DESC
      ''';
      final allocRows = await db.rawQuery(allocQuery, [ySymbol]);
      final allocations = allocRows.map((ar) {
        final acctId = ar['account_id'] as int;
        final aQty = (ar['qty'] as num).toInt();
        final aInvested = (ar['invested'] as num).toDouble();
        final aName = (ar['account_name'] as String?) ?? accountMap[acctId] ?? 'Account #$acctId';
        final aBroker = (ar['broker'] as String?) ?? brokerMap[acctId];
        return AccountHoldingAllocation(
          accountId: acctId,
          accountName: aName,
          broker: aBroker,
          qty: aQty,
          avgPrice: aQty > 0 ? (aInvested / aQty) : 0.0,
          invested: aInvested,
          productType: (ar['product_type'] as String?) ?? 'CASH',
          leverage: (ar['leverage'] as num?)?.toDouble() ?? 1.0,
          borrowedAmount: (ar['borrowed_amount'] as num?)?.toDouble() ?? 0.0,
        );
      }).toList();

      final int? finalAccountId = allocations.length == 1 ? allocations.first.accountId : (accountId);
      final String? finalAccountName = allocations.length == 1 ? allocations.first.accountName : null;
      final String? finalBroker = allocations.length == 1 ? allocations.first.broker : null;

      result.add(HoldingSummary(
        symbol: (row['symbol'] as String?) ?? ySymbol.split('.').first,
        yahooSymbol: ySymbol,
        companyName: (row['company_name'] as String?) ?? ySymbol,
        sector: (row['sector'] as String?) ?? 'Diversified',
        marketCapCategory: (row['market_cap'] as String?) ?? 'MID',
        totalQty: totalQty,
        avgPrice: avgPrice,
        totalInvested: totalInvested,
        mtfQty: mtfQty,
        mtfBorrowedAmount: mtfBorrowed,
        accountId: finalAccountId,
        accountName: finalAccountName,
        broker: finalBroker,
        accountAllocations: allocations,
      ));
    }

    return result;
  }

  Future<void> modifyHoldingPosition({
    required int accountId,
    required String yahooSymbol,
    required int newQty,
    required double newAvgPrice,
  }) async {
    final db = await _appDb.database;
    await db.transaction((txn) async {
      if (newQty <= 0) {
        // 1. Delete tax lots
        await txn.delete(
          'tax_lots',
          where: 'account_id = ? AND yahoo_symbol = ?',
          whereArgs: [accountId, yahooSymbol],
        );
        // 2. Delete open buy transactions for this stock & account so transaction ledger is in sync
        await txn.delete(
          'transactions',
          where: "account_id = ? AND yahoo_symbol = ? AND type = 'BUY'",
          whereArgs: [accountId, yahooSymbol],
        );
      } else {
        final openLots = await txn.query(
          'tax_lots',
          where: 'account_id = ? AND yahoo_symbol = ?',
          whereArgs: [accountId, yahooSymbol],
          orderBy: 'id ASC',
        );

        if (openLots.isNotEmpty) {
          final firstLot = openLots.first;
          final firstLotId = firstLot['id'] as int;
          final buyTxId = firstLot['buy_transaction_id'] as int?;

          // 1. Update the primary tax lot with new quantity and new average cost basis
          await txn.update(
            'tax_lots',
            {
              'remaining_qty': newQty,
              'cost_basis_per_unit': newAvgPrice,
            },
            where: 'id = ?',
            whereArgs: [firstLotId],
          );

          // 2. Synchronize the corresponding buy transaction so both tax_lot and transaction match!
          if (buyTxId != null) {
            await txn.update(
              'transactions',
              {
                'qty': newQty,
                'price': newAvgPrice,
                'margin_paid': newQty * newAvgPrice,
              },
              where: 'id = ?',
              whereArgs: [buyTxId],
            );
          } else {
            final newTxId = await txn.insert('transactions', {
              'account_id': accountId,
              'yahoo_symbol': yahooSymbol,
              'type': 'BUY',
              'qty': newQty,
              'price': newAvgPrice,
              'brokerage': 0.0,
              'stt_taxes': 0.0,
              'executed_at': DateTime.now().toIso8601String(),
              'notes': 'Position modified',
              'product_type': firstLot['product_type'] ?? 'CASH',
              'leverage': firstLot['leverage'] ?? 1.0,
              'margin_paid': newQty * newAvgPrice,
              'borrowed_amount': 0.0,
              'mtf_interest_rate': 12.5,
            });
            await txn.update(
              'tax_lots',
              {'buy_transaction_id': newTxId},
              where: 'id = ?',
              whereArgs: [firstLotId],
            );
          }

          // 3. Clean up other redundant lots and extra buy transactions for this consolidated holding
          for (var i = 1; i < openLots.length; i++) {
            final otherId = openLots[i]['id'] as int;
            final otherBuyTxId = openLots[i]['buy_transaction_id'] as int?;
            await txn.delete('tax_lots', where: 'id = ?', whereArgs: [otherId]);
            if (otherBuyTxId != null && otherBuyTxId != buyTxId) {
              await txn.delete('transactions', where: 'id = ?', whereArgs: [otherBuyTxId]);
            }
          }
        } else {
          // If no lot exists, insert both transaction and tax lot
          final newTxId = await txn.insert('transactions', {
            'account_id': accountId,
            'yahoo_symbol': yahooSymbol,
            'type': 'BUY',
            'qty': newQty,
            'price': newAvgPrice,
            'brokerage': 0.0,
            'stt_taxes': 0.0,
            'executed_at': DateTime.now().toIso8601String(),
            'notes': 'Position initialized/modified',
            'product_type': 'CASH',
            'leverage': 1.0,
            'margin_paid': newQty * newAvgPrice,
            'borrowed_amount': 0.0,
            'mtf_interest_rate': 12.5,
          });

          await txn.insert('tax_lots', {
            'buy_transaction_id': newTxId,
            'account_id': accountId,
            'yahoo_symbol': yahooSymbol,
            'remaining_qty': newQty,
            'cost_basis_per_unit': newAvgPrice,
            'acquisition_date': DateTime.now().toIso8601String(),
            'product_type': 'CASH',
            'leverage': 1.0,
            'borrowed_amount': 0.0,
          });
        }
      }
    });
    await LocalStorageSync.persistAll(db);
  }



  Future<void> deleteHoldingFromAccount({
    required int accountId,
    required String yahooSymbol,
  }) async {
    final db = await _appDb.database;
    final baseSymbol = yahooSymbol.replaceAll('.NS', '').replaceAll('.BO', '');
    final symbols = <String>{
      yahooSymbol,
      baseSymbol,
      '$baseSymbol.NS',
      '$baseSymbol.BO',
    }.toList();
    final placeholders = List.filled(symbols.length, '?').join(', ');
    await db.transaction((txn) async {
      await txn.delete(
        'tax_lots',
        where: 'account_id = ? AND yahoo_symbol IN ($placeholders)',
        whereArgs: [accountId, ...symbols],
      );
      await txn.delete(
        'transactions',
        where: 'account_id = ? AND yahoo_symbol IN ($placeholders)',
        whereArgs: [accountId, ...symbols],
      );
    });
    await LocalStorageSync.persistAll(db);
  }



  // ==========================================
  // QUOTES LOCAL CACHE
  // ==========================================
  Future<Map<String, Quote>> getCachedQuotes() async {
    final db = await _appDb.database;
    final rows = await db.query('quotes_cache');
    return {
      for (final r in rows) (r['yahoo_symbol'] as String): Quote.fromMap(r),
    };
  }

  Future<void> saveQuotes(Iterable<Quote> quotes) async {
    try {
      final db = await _appDb.database;
      final batch = db.batch();
      for (final q in quotes) {
        batch.insert('quotes_cache', q.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    } catch (e) {
      debugPrint('saveQuotes cache warning: $e');
    }
  }

  // ==========================================
  // CASH FLOWS (FOR XIRR ENGINE)
  // ==========================================
  Future<List<CashFlow>> getCashFlows({int? accountId}) async {
    final db = await _appDb.database;
    final where = (accountId != null) ? 'WHERE account_id = $accountId' : '';
    final rows = await db.rawQuery('''
      SELECT type, qty, price, brokerage, stt_taxes, executed_at, product_type, leverage, margin_paid
      FROM transactions
      $where
      ORDER BY executed_at ASC
    ''');

    final flows = <CashFlow>[];
    for (final r in rows) {
      final type = TransactionType.fromString(r['type'] as String);
      final qty = (r['qty'] as num).toInt();
      final price = (r['price'] as num).toDouble();
      final brokerage = (r['brokerage'] as num?)?.toDouble() ?? 0.0;
      final taxes = (r['stt_taxes'] as num?)?.toDouble() ?? 0.0;
      final date = DateTime.parse(r['executed_at'] as String);
      final isMtf = (r['product_type'] as String?) == 'MTF';
      final leverage = (r['leverage'] as num?)?.toDouble() ?? 1.0;
      final marginPaid = (r['margin_paid'] as num?)?.toDouble() ?? 0.0;

      if (type == TransactionType.buy) {
        double cost = (qty * price) + brokerage + taxes;
        if (isMtf && leverage > 1.0) {
          cost = (marginPaid > 0 ? marginPaid : ((qty * price) / leverage)) + brokerage + taxes;
        }
        flows.add(CashFlow(-cost, date));
      } else if (type == TransactionType.sell) {
        final netProceeds = (qty * price) - brokerage - taxes;
        flows.add(CashFlow(netProceeds, date));
      } else if (type == TransactionType.dividend) {
        final divAmount = (qty * price);
        flows.add(CashFlow(divAmount, date));
      }
    }
    return flows;
  }

  // ==========================================
  // COMPLETE BACKUP & RESTORE ENGINE (FOR GOOGLE SYNC)
  // ==========================================
  Future<Map<String, dynamic>> exportPortfolioData() async {
    final db = await _appDb.database;
    final accounts = await db.query('accounts');
    final transactions = await db.query('transactions');
    final instruments = await db.query('instruments');
    final taxLots = await db.query('tax_lots');
    final quotesCache = await db.query('quotes_cache');

    return {
      'version': 3,
      'exported_at': DateTime.now().toIso8601String(),
      'app': 'Progress Plus',
      'accounts': accounts,
      'transactions': transactions,
      'instruments': instruments,
      'tax_lots': taxLots,
      'quotes_cache': quotesCache,
    };
  }

  Future<void> restorePortfolioData(Map<String, dynamic> data) async {
    final db = await _appDb.database;
    await db.transaction((txn) async {
      if (data.containsKey('accounts')) {
        await txn.delete('accounts');
        final accounts = (data['accounts'] as List).cast<Map<String, dynamic>>();
        for (final a in accounts) {
          await txn.insert('accounts', a, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }

      if (data.containsKey('instruments')) {
        final instruments = (data['instruments'] as List).cast<Map<String, dynamic>>();
        for (final inst in instruments) {
          await txn.insert('instruments', inst, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }

      if (data.containsKey('transactions')) {
        await txn.delete('transactions');
        final transactions = (data['transactions'] as List).cast<Map<String, dynamic>>();
        for (final t in transactions) {
          await txn.insert('transactions', t, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }

      if (data.containsKey('tax_lots')) {
        await txn.delete('tax_lots');
        final lots = (data['tax_lots'] as List).cast<Map<String, dynamic>>();
        for (final l in lots) {
          await txn.insert('tax_lots', l, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }

      if (data.containsKey('quotes_cache')) {
        final quotes = (data['quotes_cache'] as List).cast<Map<String, dynamic>>();
        for (final q in quotes) {
          await txn.insert('quotes_cache', q, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
    });
  }
}
