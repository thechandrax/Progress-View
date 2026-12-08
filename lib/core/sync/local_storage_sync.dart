import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class LocalStorageSync {
  static const String _kAccountsKey = 'alphatrack_persisted_accounts_v1';
  static const String _kTransactionsKey = 'alphatrack_persisted_transactions_v1';
  static const String _kSavedAveragesKey = 'alphatrack_persisted_saved_averages_v1';

  static final ValueNotifier<int> savedAveragesVersion = ValueNotifier<int>(0);
  static VoidCallback? onExternalSyncNeeded;
  static bool suppressSyncCallback = false;

  static void notifyDataChanged() {
    if (!suppressSyncCallback) {
      onExternalSyncNeeded?.call();
    }
  }

  // 1. Persist entire DB state to local SharedPreferences
  static Future<void> persistAll(Database db) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final accounts = await db.query('accounts');
      await prefs.setString(_kAccountsKey, jsonEncode(accounts));

      final txs = await db.query('transactions');
      await prefs.setString(_kTransactionsKey, jsonEncode(txs));

      debugPrint('LocalStorageSync: Successfully persisted ${accounts.length} accounts & ${txs.length} transactions.');
      notifyDataChanged();
    } catch (e) {
      debugPrint('LocalStorageSync error persisting: $e');
    }
  }

  // 2. Restore DB state from local SharedPreferences or device backup file on startup
  static Future<void> restoreIfAvailable(Database db) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var txsJson = prefs.getString(_kTransactionsKey);
      var accountsJson = prefs.getString(_kAccountsKey);

      // Check how many transactions and accounts are currently in DB
      final currentTxs = await db.query('transactions');
      final currentAccounts = await db.query('accounts');

      // Only restore transactions if the local SQLite DB is completely empty (never overwrite existing trades!)
      if (currentTxs.isEmpty && txsJson != null && txsJson.isNotEmpty) {
        final List<dynamic> txsList = jsonDecode(txsJson);
        if (txsList.isNotEmpty) {
          await db.transaction((txn) async {
            for (final t in txsList) {
              final map = Map<String, Object?>.from(t as Map);
              await txn.insert('transactions', map, conflictAlgorithm: ConflictAlgorithm.replace);

              // Recreate tax lot for buy transactions
              final type = (map['type'] as String?)?.toUpperCase();
              if (type == 'BUY') {
                final qty = (map['qty'] as num).toInt();
                final price = (map['price'] as num).toDouble();
                final brokerage = (map['brokerage'] as num?)?.toDouble() ?? 0.0;
                final taxes = (map['stt_taxes'] as num?)?.toDouble() ?? 0.0;
                final costBasis = qty > 0 ? (price + ((brokerage + taxes) / qty)) : price;

                await txn.insert('tax_lots', {
                  'buy_transaction_id': map['id'],
                  'account_id': map['account_id'],
                  'yahoo_symbol': map['yahoo_symbol'],
                  'remaining_qty': qty,
                  'cost_basis_per_unit': costBasis,
                  'acquisition_date': map['executed_at'] ?? DateTime.now().toIso8601String(),
                  'product_type': map['product_type'] ?? 'CASH',
                  'leverage': map['leverage'] ?? 1.0,
                  'borrowed_amount': map['borrowed_amount'] ?? 0.0,
                });
              }
            }
          });
          debugPrint('LocalStorageSync: Restored ${txsList.length} transactions and tax lots to empty database!');
        }
      }

      // Only restore accounts if local SQLite accounts table is completely empty
      if (currentAccounts.isEmpty && accountsJson != null && accountsJson.isNotEmpty) {
        final List<dynamic> acctList = jsonDecode(accountsJson);
        if (acctList.isNotEmpty) {
          await db.transaction((txn) async {
            for (final a in acctList) {
              final map = Map<String, Object?>.from(a as Map);
              await txn.insert('accounts', map, conflictAlgorithm: ConflictAlgorithm.replace);
            }
          });
          debugPrint('LocalStorageSync: Restored ${acctList.length} accounts to empty database!');
        }
      }
    } catch (e) {
      debugPrint('LocalStorageSync error restoring: $e');
    }
  }

  // 3. Saved Average Calculator Persistence
  static Future<List<Map<String, dynamic>>> getSavedAverages() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSavedAveragesKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final List<dynamic> list = jsonDecode(raw);
      return list.cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveSavedAverages(List<Map<String, dynamic>> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSavedAveragesKey, jsonEncode(items));
    savedAveragesVersion.value++;
    notifyDataChanged();
  }

  static Future<void> clearAllForSignOut() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAccountsKey);
    await prefs.remove(_kTransactionsKey);
    await prefs.remove(_kSavedAveragesKey);
    savedAveragesVersion.value++;
  }
}
