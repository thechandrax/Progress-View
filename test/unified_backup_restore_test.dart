import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:stock_tracker/core/demo_trading/algo_trading_service.dart';
import 'package:stock_tracker/core/demo_trading/demo_trading_service.dart';
import 'package:stock_tracker/core/notifications/technical_alert_service.dart';
import 'package:stock_tracker/core/sync/cloud_backup_service.dart';
import 'package:stock_tracker/core/sync/local_storage_sync.dart';
import 'package:stock_tracker/data/app_db.dart';
import 'package:stock_tracker/data/portfolio_repository.dart';
import 'package:stock_tracker/models/account.dart';
import 'package:stock_tracker/models/demo_trade.dart';
import 'package:stock_tracker/models/technical_alert.dart';
import 'package:stock_tracker/models/transaction.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Unified Backup and Restore Tests', () {
    test('Exports and Restores Accounts, Stock Holdings, Demo Trading, and Saved Averages', () async {
      final db = AppDb.instance;
      final repo = PortfolioRepository(db);
      final syncService = CloudBackupService(repo);

      // 1. Setup sample account
      final acctId = await repo.addAccount(
        Account(
          name: 'NKM DHAN',
          broker: 'DHAN',
          cashBalance: 50000.0,
          colorHex: '#0D9488',
          createdAt: DateTime.now(),
        ),
      );

      // 2. Add sample stock transaction
      await repo.addTransaction(
        Transaction(
          accountId: acctId,
          yahooSymbol: 'HDFCBANK.NS',
          type: TransactionType.buy,
          qty: 50,
          price: 1550.0,
          brokerage: 0.0,
          sttTaxes: 15.0,
          executedAt: DateTime.now(),
          productType: 'CASH',
        ),
      );

      // 3. Setup sample Saved Average calculation
      await LocalStorageSync.saveSavedAverages([
        {
          'id': 'avg_hdfc_1',
          'stock_name': 'HDFC BANK',
          'updated_at': DateTime.now().toIso8601String(),
          'lots': [
            {'price': 1550.0, 'qty': 50},
            {'price': 1500.0, 'qty': 50},
          ],
        }
      ]);

      // 4. Setup Demo Trading position
      final demoService = DemoTradingService.instance;
      await demoService.resetDemoAccount();
      await demoService.executeOrder(
        symbol: 'NIFTY',
        displayName: 'NIFTY 24100 CE',
        assetClass: DemoAssetClass.indexOption,
        tradeType: DemoTradeType.buy,
        productType: DemoProductType.mis,
        optionType: DemoOptionType.ce,
        strikePrice: 24100.0,
        expiry: 'Weekly',
        qty: 50,
        lots: 2,
        lotSize: 25,
        entryPrice: 120.0,
      );

      expect(demoService.openPositions.isNotEmpty, true);

      // 5. Export Full Backup Map for Cloud Sync
      final backupMap = await syncService.exportFullBackupMap(forCloud: true);

      expect(backupMap['app'], 'Progress Plus');
      expect((backupMap['accounts'] as List).isNotEmpty, true);
      expect((backupMap['transactions'] as List).isNotEmpty, true);
      expect(backupMap.containsKey('demo_trading'), true);
      expect(backupMap.containsKey('saved_averages'), true);

      final demoMap = backupMap['demo_trading'] as Map<String, dynamic>;
      expect((demoMap['open_positions'] as List).isNotEmpty, true);

      final savedAvgList = backupMap['saved_averages'] as List;
      expect(savedAvgList.length, 1);
      expect(savedAvgList[0]['stock_name'], 'HDFC BANK');

      // 6. Test Cloud Payload Serialization
      final jsonStr = jsonEncode(backupMap);
      expect(jsonStr.contains('Progress Plus'), true);
      expect(jsonStr.contains('HDFC BANK'), true);
      expect(jsonStr.contains('NKM DHAN'), true);

      // 7. Clear data to test restore
      final sqliteDb = await repo.database;
      await sqliteDb.delete('transactions');
      await sqliteDb.delete('accounts');
      await LocalStorageSync.saveSavedAverages([]);

      final emptyAccounts = await repo.getAccounts();
      expect(emptyAccounts.isEmpty, true);

      // 8. Restore from Data
      final restoreResult = await syncService.restoreFromData(backupMap, source: 'Test Backup');
      expect(restoreResult.success, true);
      expect(restoreResult.accountsCount >= 1, true);
      expect(restoreResult.transactionsCount >= 1, true);
      expect(restoreResult.savedAveragesCount, 1);
      expect(restoreResult.demoPositionsCount >= 1, true);

      // 9. Verify restored state
      final restoredAccounts = await repo.getAccounts();
      expect(restoredAccounts.any((a) => a.name == 'NKM DHAN'), true);

      final restoredAverages = await LocalStorageSync.getSavedAverages();
      expect(restoredAverages.length, 1);
      expect(restoredAverages[0]['stock_name'], 'HDFC BANK');

      expect(demoService.openPositions.any((p) => p.symbol.contains('NIFTY')), true);
    });

    test('Fresh install remains empty until logged into Cloud Account (no local/external restore)', () async {
      final db = AppDb.instance;
      final repo = PortfolioRepository(db);
      final syncService = CloudBackupService(repo);

      await repo.addAccount(
        Account(
          name: 'Pre-Uninstall',
          broker: 'ANGEL',
          cashBalance: 25000.0,
          colorHex: '#0D9488',
          createdAt: DateTime.now(),
        ),
      );
      final backupMap = await syncService.exportFullBackupMap(forCloud: true);

      // Simulate fresh uninstall/reinstall state
      final sqliteDb = await repo.database;
      await sqliteDb.delete('transactions');
      await sqliteDb.delete('accounts');
      await LocalStorageSync.saveSavedAverages([]);
      await DemoTradingService.instance.resetDemoAccount();
      await syncService.purgeLegacyExternalBackups();

      // Logged-out fresh install must stay empty and never restore local/external backups
      final autoRestored = await syncService.checkAndRestoreIfEmpty();
      expect(autoRestored, isFalse);
      expect(await repo.getAccounts(), isEmpty);

      // Signing in restores full data from Supabase Cloud snapshot
      final res = await syncService.restoreFromData(backupMap, source: 'Supabase Cloud', pushToCloud: false);
      expect(res.success, isTrue);
      expect((await repo.getAccounts()).any((a) => a.name == 'Pre-Uninstall'), isTrue);

      // Signing out clears ALL user data (accounts, averages, alerts, demo/algo) to fresh empty state
      await AlgoTradingService.instance.upsertAlgoRule(
        DemoAlgoRule(
          id: 'r_signout',
          symbol: 'TCS',
          qty: 5,
          createdAt: DateTime(2026, 12, 8),
        ),
      );
      await TechnicalAlertService.instance.saveAlerts([
        TechnicalAlertRule(
          id: 'a_signout',
          symbol: 'TCS',
          type: TechnicalAlertType.price,
          condition: AlertCondition.greaterThan,
          targetValue: 4000,
          createdAt: DateTime(2026, 12, 8),
        ),
      ]);
      await syncService.clearAllLocalUserDataForSignOut();

      expect(await repo.getAccounts(), isEmpty);
      expect(await repo.getTransactions(), isEmpty);
      expect(await LocalStorageSync.getSavedAverages(), isEmpty);
      expect(DemoTradingService.instance.openPositions, isEmpty);
      expect(AlgoTradingService.instance.algoRules, isEmpty);
      expect(AlgoTradingService.instance.openPositions, isEmpty);
      expect(await TechnicalAlertService.instance.getAlerts(), isEmpty);
      expect(await TechnicalAlertService.instance.getGroups(), isEmpty);

      // Re-login restores from cloud cleanly again
      final reloginRes = await syncService.restoreFromData(backupMap, source: 'Supabase Cloud', pushToCloud: false);
      expect(reloginRes.success, isTrue);
      expect((await repo.getAccounts()).any((a) => a.name == 'Pre-Uninstall'), isTrue);
    });

    test('deleteHoldingFromAccount removes target stock transactions and tax lots cleanly', () async {
      final db = AppDb.instance;
      final repo = PortfolioRepository(db);

      final acctId = await repo.addAccount(
        Account(
          name: 'BNM',
          broker: 'OTHER',
          cashBalance: 10000.0,
          colorHex: '#0D9488',
          createdAt: DateTime.now(),
        ),
      );

      await repo.addTransaction(
        Transaction(
          accountId: acctId,
          yahooSymbol: 'NAM-INDIA.NS',
          type: TransactionType.buy,
          qty: 100,
          price: 1040.0,
          brokerage: 0.0,
          sttTaxes: 0.0,
          executedAt: DateTime.now(),
          productType: 'CASH',
        ),
      );

      await repo.addTransaction(
        Transaction(
          accountId: acctId,
          yahooSymbol: 'ADANIGREEN.NS',
          type: TransactionType.buy,
          qty: 10,
          price: 1000.0,
          brokerage: 0.0,
          sttTaxes: 0.0,
          executedAt: DateTime.now(),
          productType: 'CASH',
        ),
      );

      await repo.deleteHoldingFromAccount(
        accountId: acctId,
        yahooSymbol: 'NAM-INDIA.NS',
      );

      final sqliteDb = await repo.database;
      final namTxns = await sqliteDb.query(
        'transactions',
        where: 'account_id = ? AND yahoo_symbol = ?',
        whereArgs: [acctId, 'NAM-INDIA.NS'],
      );
      final namLots = await sqliteDb.query(
        'tax_lots',
        where: 'account_id = ? AND yahoo_symbol = ?',
        whereArgs: [acctId, 'NAM-INDIA.NS'],
      );
      final otherTxns = await sqliteDb.query(
        'transactions',
        where: 'account_id = ? AND yahoo_symbol = ?',
        whereArgs: [acctId, 'ADANIGREEN.NS'],
      );

      expect(namTxns, isEmpty);
      expect(namLots, isEmpty);
      expect(otherTxns.length, 1);
    });
  });
}
