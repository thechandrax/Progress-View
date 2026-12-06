import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import '../core/sync/local_storage_sync.dart';
import 'default_symbols.dart';

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();

  Database? _db;

  Future<Database> get database async => _db ??= await _open();

  Future<Database> _open() async {
    final String path;
    if (kIsWeb) {
      databaseFactory = databaseFactoryFfiWeb;
      path = 'alphatrack_portfolio.db';
    } else {
      path = join(await getDatabasesPath(), 'alphatrack_portfolio.db');
    }
    return openDatabase(
      path,
      version: 2,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onOpen: (db) async {
        // Safe migrations for new columns
        final migrations = [
          'ALTER TABLE instruments ADD COLUMN angel_token TEXT;',
          "ALTER TABLE transactions ADD COLUMN product_type TEXT NOT NULL DEFAULT 'CASH';",
          'ALTER TABLE transactions ADD COLUMN leverage REAL NOT NULL DEFAULT 1.0;',
          'ALTER TABLE transactions ADD COLUMN margin_paid REAL NOT NULL DEFAULT 0.0;',
          'ALTER TABLE transactions ADD COLUMN borrowed_amount REAL NOT NULL DEFAULT 0.0;',
          'ALTER TABLE transactions ADD COLUMN mtf_interest_rate REAL NOT NULL DEFAULT 12.5;',
          "ALTER TABLE tax_lots ADD COLUMN product_type TEXT NOT NULL DEFAULT 'CASH';",
          'ALTER TABLE tax_lots ADD COLUMN leverage REAL NOT NULL DEFAULT 1.0;',
          'ALTER TABLE tax_lots ADD COLUMN borrowed_amount REAL NOT NULL DEFAULT 0.0;',
          'ALTER TABLE quotes_cache ADD COLUMN open REAL;',
          'ALTER TABLE quotes_cache ADD COLUMN volume INTEGER;',
          'ALTER TABLE quotes_cache ADD COLUMN lower_circuit REAL;',
          'ALTER TABLE quotes_cache ADD COLUMN upper_circuit REAL;',
          'ALTER TABLE quotes_cache ADD COLUMN avg_price REAL;',
        ];

        for (final m in migrations) {
          try {
            await db.execute(m);
          } catch (_) {
            // Already added
          }
        }

        // Restore any persistent local storage snapshot across reloads/refreshes
        await LocalStorageSync.restoreIfAvailable(db);
      },
      onCreate: (db, _) async {
        // 1. Accounts
        await db.execute('''
          CREATE TABLE accounts(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            broker TEXT NOT NULL DEFAULT 'DHAN',
            cash_balance REAL NOT NULL DEFAULT 0.0,
            color_hex TEXT NOT NULL DEFAULT '#6366F1',
            created_at TEXT NOT NULL
          )''');

        // 2. Master Instruments
        await db.execute('''
          CREATE TABLE instruments(
            symbol TEXT NOT NULL,
            exchange TEXT NOT NULL DEFAULT 'NSE',
            yahoo_symbol TEXT PRIMARY KEY,
            isin TEXT,
            angel_token TEXT,
            company_name TEXT NOT NULL,
            sector TEXT NOT NULL DEFAULT 'Diversified',
            market_cap TEXT NOT NULL DEFAULT 'MID'
          )''');

        // 3. Transactions Ledger with MTF
        await db.execute('''
          CREATE TABLE transactions(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            account_id INTEGER NOT NULL,
            yahoo_symbol TEXT NOT NULL,
            type TEXT NOT NULL,
            qty INTEGER NOT NULL,
            price REAL NOT NULL,
            brokerage REAL NOT NULL DEFAULT 0.0,
            stt_taxes REAL NOT NULL DEFAULT 0.0,
            executed_at TEXT NOT NULL,
            notes TEXT,
            product_type TEXT NOT NULL DEFAULT 'CASH',
            leverage REAL NOT NULL DEFAULT 1.0,
            margin_paid REAL NOT NULL DEFAULT 0.0,
            borrowed_amount REAL NOT NULL DEFAULT 0.0,
            mtf_interest_rate REAL NOT NULL DEFAULT 12.5,
            FOREIGN KEY(account_id) REFERENCES accounts(id) ON DELETE CASCADE,
            FOREIGN KEY(yahoo_symbol) REFERENCES instruments(yahoo_symbol) ON DELETE CASCADE
          )''');

        // 4. FIFO Tax Lots with MTF
        await db.execute('''
          CREATE TABLE tax_lots(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            buy_transaction_id INTEGER NOT NULL,
            account_id INTEGER NOT NULL,
            yahoo_symbol TEXT NOT NULL,
            remaining_qty INTEGER NOT NULL,
            cost_basis_per_unit REAL NOT NULL,
            acquisition_date TEXT NOT NULL,
            product_type TEXT NOT NULL DEFAULT 'CASH',
            leverage REAL NOT NULL DEFAULT 1.0,
            borrowed_amount REAL NOT NULL DEFAULT 0.0,
            FOREIGN KEY(buy_transaction_id) REFERENCES transactions(id) ON DELETE CASCADE,
            FOREIGN KEY(account_id) REFERENCES accounts(id) ON DELETE CASCADE,
            FOREIGN KEY(yahoo_symbol) REFERENCES instruments(yahoo_symbol) ON DELETE CASCADE
          )''');

        // 5. Quotes Cache
        await db.execute('''
          CREATE TABLE quotes_cache(
            yahoo_symbol TEXT PRIMARY KEY,
            ltp REAL NOT NULL,
            prev_close REAL NOT NULL,
            open REAL,
            day_high REAL,
            day_low REAL,
            year_high REAL,
            year_low REAL,
            volume INTEGER,
            lower_circuit REAL,
            upper_circuit REAL,
            avg_price REAL,
            change REAL NOT NULL,
            change_pct REAL NOT NULL,
            updated_at TEXT NOT NULL
          )''');

        // 6. Price Alerts
        await db.execute('''
          CREATE TABLE price_alerts(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            yahoo_symbol TEXT NOT NULL,
            target_price REAL NOT NULL,
            condition TEXT NOT NULL,
            is_active INTEGER NOT NULL DEFAULT 1,
            triggered_at TEXT
          )''');

        // No default dummy accounts: user creates their own custom profiles/accounts
        // Pre-seed master NSE/BSE stock instruments for instant search & MTF detection
        final batch = db.batch();
        for (final inst in kDefaultInstruments) {
          batch.insert('instruments', inst.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);

        // Restore from persistent local snapshot or offline backup file if available
        await LocalStorageSync.restoreIfAvailable(db);
      },
    );
  }
}
