import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../demo_trading/demo_trading_service.dart';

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

  static const List<String> candidateBackupPaths = [
    '/storage/emulated/0/Download/Progress Plus/progress_plus.json',
    '/storage/emulated/0/Download/progress_plus.json',
    '/storage/emulated/0/Download/Progress Plus_progress_plus.json',
    '/storage/emulated/0/Documents/Progress Plus/progress_plus.json',
    '/storage/emulated/0/Documents/progress_plus.json',
    '/sdcard/Download/Progress Plus/progress_plus.json',
    '/sdcard/Download/progress_plus.json',
    'progress_plus.json',
  ];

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

      // If DB is completely empty and SharedPreferences is empty (e.g. after uninstall/reinstall),
      // look for an existing backup file on the device
      if (currentTxs.isEmpty && currentAccounts.isEmpty && (txsJson == null || txsJson.isEmpty)) {
        for (final path in candidateBackupPaths) {
          try {
            final file = File(path);
            if (await file.exists()) {
              final content = await file.readAsString();
              if (content.trim().isNotEmpty) {
                final Map<String, dynamic> data = jsonDecode(content);
                debugPrint('LocalStorageSync: Found offline backup file at $path. Restoring...');

                if (data.containsKey('accounts')) {
                  final accts = (data['accounts'] as List);
                  accountsJson = jsonEncode(accts);
                  await prefs.setString(_kAccountsKey, accountsJson);
                }
                if (data.containsKey('transactions')) {
                  final txs = (data['transactions'] as List);
                  txsJson = jsonEncode(txs);
                  await prefs.setString(_kTransactionsKey, txsJson);
                }
                if (data.containsKey('saved_averages')) {
                  final avgs = (data['saved_averages'] as List);
                  await prefs.setString(_kSavedAveragesKey, jsonEncode(avgs));
                }
                if (data.containsKey('demo_trading') && data['demo_trading'] is Map) {
                  await DemoTradingService.instance.restoreState(
                    Map<String, dynamic>.from(data['demo_trading'] as Map),
                  );
                }
                break;
              }
            }
          } catch (_) {}
        }
      }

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
}
