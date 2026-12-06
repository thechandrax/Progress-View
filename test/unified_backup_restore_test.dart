import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:stock_tracker/core/demo_trading/demo_trading_service.dart';
import 'package:stock_tracker/core/sync/cloud_backup_service.dart';
import 'package:stock_tracker/core/sync/local_storage_sync.dart';
import 'package:stock_tracker/data/app_db.dart';
import 'package:stock_tracker/data/portfolio_repository.dart';
import 'package:stock_tracker/models/account.dart';
import 'package:stock_tracker/models/demo_trade.dart';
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

      // 5. Export Full Backup Map
      final backupMap = await syncService.exportFullBackupMap();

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

      // 6. Test JSON conversion
      final jsonStr = await syncService.exportBackupJson();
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

    test('Exports and Auto-Connects Google Profile, Sync Time, and Watchlist after Reinstall', () async {
      final db = AppDb.instance;
      final repo = PortfolioRepository(db);
      final syncService = CloudBackupService(repo);

      await syncService.linkGoogleAccount('trader@gmail.com', 'Progress Trader');
      await repo.addAccount(
        Account(
          name: 'Reinstall Test',
          broker: 'ANGEL',
          cashBalance: 25000.0,
          colorHex: '#0D9488',
          createdAt: DateTime.now(),
        ),
      );
      await syncService.syncToGoogleCloud();

      final backupMap = await syncService.exportFullBackupMap();
      expect(backupMap.containsKey('google_profile'), true);
      expect(backupMap.containsKey('last_sync_time'), true);
      expect(backupMap.containsKey('news_watchlist'), true);

      // Simulate fresh uninstall/reinstall state
      final sqliteDb = await repo.database;
      await sqliteDb.delete('transactions');
      await sqliteDb.delete('accounts');
      await syncService.unlinkGoogleAccount();
      expect(await syncService.getGoogleUser(), isNull);
      expect(await syncService.getLastSyncTime(), isNull);

      // Restore from backup map
      final res = await syncService.restoreFromData(backupMap, source: 'Device Backup Vault');
      expect(res.success, true);

      final restoredProfile = await syncService.getGoogleUser();
      expect(restoredProfile, isNotNull);
      expect(restoredProfile!.email, 'trader@gmail.com');
      expect(restoredProfile.displayName, 'Progress Trader');
      expect(await syncService.getLastSyncTime(), isNotNull);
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

    test('cleanupDuplicateBackupsInDir removes numbered copies and keeps single canonical file', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_backup_dedup_');
      try {
        final canonical = File('${tempDir.path}/progress_plus.json');
        final dup1 = File('${tempDir.path}/progress_plus (1).json');
        final dup6 = File('${tempDir.path}/progress_plus (6).json');
        final prefixedCanonical = File('${tempDir.path}/Progress Plus_progress_plus.json');
        final prefixedDup = File('${tempDir.path}/Progress Plus_progress_plus (2).json');

        await canonical.writeAsString('{}');
        await dup1.writeAsString('{}');
        await dup6.writeAsString('{}');
        await prefixedCanonical.writeAsString('{}');
        await prefixedDup.writeAsString('{}');

        await CloudBackupService.cleanupDuplicateBackupsInDir(tempDir);

        expect(await canonical.exists(), isTrue);
        expect(await prefixedCanonical.exists(), isTrue);
        expect(await dup1.exists(), isFalse);
        expect(await dup6.exists(), isFalse);
        expect(await prefixedDup.exists(), isFalse);
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
