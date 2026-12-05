import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SQLite database manager.
///
/// Version 1 stored compatibility documents. Version 2 adds relational tables
/// and migrates the existing documents into them in one transaction. The
/// document table is retained temporarily for rollback and JSON backup
/// compatibility; operational data is progressively mirrored into relational
/// tables by [syncRelationalTables].
const _relationalProductTypes = {'روس', 'عوارض', 'شواجب'};

class SqliteStore {
  SqliteStore._();
  static final SqliteStore instance = SqliteStore._();

  static const relationalVersion = 13;
  Database? _db;

  Future<void> runTransaction(
      Future<void> Function(DatabaseExecutor executor) action) async {
    final db = await database;
    await db.transaction(action);
  }

  Future<Database> get database async {
    final existing = _db;
    if (existing != null && existing.isOpen) return existing;
    final directory = await getApplicationDocumentsDirectory();
    final settings = await SharedPreferences.getInstance();
    final fileName = settings.getString('active_fiscal_database') ??
        'market_accounting.sqlite';
    return openPersistentDatabase(p.join(directory.path, fileName));
  }

  /// Opens a real on-disk database. A separate filename should be used for
  /// stress tests so production data is never modified.
  Future<Database> openPersistentDatabase(String path,
      {bool reset = false, bool activate = false}) async {
    final existing = _db;
    if (existing != null && existing.isOpen) await existing.close();
    if (reset) await deleteDatabase(path);
    _db = await openDatabase(
      path,
      version: relationalVersion,
      onCreate: (db, version) async {
        await _createDocumentsTable(db);
        await _createRelationalSchema(db);
        await _createSyncSchema(db);
        await _createSyncRevisionSchema(db);
        await _createTenantSchema(db);
        await _createFiscalSchema(db);
        await _createFirebaseUsageSchema(db);
        await _setSchemaVersion(db, relationalVersion);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        await db.transaction((tx) async {
          await _createDocumentsTable(tx);
          if (oldVersion < 2) {
            await _createRelationalSchema(tx);
            await _migrateDocumentsToRelational(tx);
          }
          if (oldVersion < 3) {
            await _addSalesColumnIfMissing(tx, 'product_type',
                "product_type TEXT NOT NULL DEFAULT 'غير محدد'");
          }
          if (oldVersion < 4) {
            await _addSalesColumnIfMissing(tx, 'product_subtype',
                "product_subtype TEXT NOT NULL DEFAULT 'غير محدد'");
          }
          if (oldVersion < 5) {
            await tx.execute(
                'CREATE INDEX IF NOT EXISTS idx_sales_created_id ON sales(created_at DESC, id DESC)');
            await tx.execute(
                'CREATE INDEX IF NOT EXISTS idx_sales_customer_created ON sales(customer_id, created_at DESC)');
            await tx.execute(
                'CREATE INDEX IF NOT EXISTS idx_sales_seller_created ON sales(seller_id, created_at DESC)');
          }
          if (oldVersion < 6) {
            await _createSyncSchema(tx);
          }
          if (oldVersion < 7) {
            await _createTenantSchema(tx);
          }
          if (oldVersion < 8) {
            await _createFiscalSchema(tx);
          }
          if (oldVersion < 9) {
            await _createFirebaseUsageSchema(tx);
          }
          if (oldVersion < 10) {
            await _addSyncStateColumnIfMissing(tx, 'last_pull_attempt_at', 'TEXT');
          }
          if (oldVersion < 11) {
            await _addTableColumnIfMissing(tx, 'sync_outbox', 'processing_started_at', 'TEXT');
          }
          if (oldVersion < 12) {
            await _addSyncStateColumnIfMissing(tx, 'settings_manifest_revision', "TEXT NOT NULL DEFAULT ''");
          }
          if (oldVersion < 13) {
            await _addTableColumnIfMissing(tx, 'sync_outbox', 'expected_revision', 'INTEGER');
            await _createSyncRevisionSchema(tx);
          }
          await _setSchemaVersion(tx, newVersion);
        });
      },
    );
    if (activate) {
      final settings = await SharedPreferences.getInstance();
      await settings.setString('active_fiscal_database', p.basename(path));
    }
    return _db!;
  }

  /// Upgrade legacy schemas safely, including v1 databases for which the
  /// v2 migration already created the newest sales table.
  Future<void> _addSalesColumnIfMissing(
      DatabaseExecutor tx, String column, String definition) async {
    final columns = await tx.rawQuery('PRAGMA table_info(sales)');
    if (columns.any((row) => row['name'] == column)) return;
    await tx.execute('ALTER TABLE sales ADD COLUMN $definition');
  }

  /// These tables are the operational source of truth. A cloud bootstrap is
  /// allowed only on an entirely unused database, never over offline work.
  static const _protectedTables = <String>[
    'parties', 'party_roles', 'cash_boxes', 'sales', 'inventory', 'payments',
    'daily_taxes', 'account_movements', 'cash_movements',
    'seller_settlements', 'ledger_entries', 'expense_accounts', 'expenses',
    'settlements', 'users', 'audit_logs', 'sync_queue', 'daily_closings',
    'app_settings', 'opening_balances', 'fiscal_years', 'fiscal_archives', 'sync_outbox',
  ];

  Future<bool> hasProtectedLocalData() async {
    final db = await database;
    return _hasProtectedLocalData(db);
  }

  Future<bool> _hasProtectedLocalData(DatabaseExecutor db) async {
    final documents = await db.rawQuery(
        "SELECT 1 FROM documents WHERE key NOT LIKE '_meta.%' LIMIT 1");
    if (documents.isNotEmpty) return true;
    for (final table in _protectedTables) {
      if ((await db.rawQuery('SELECT 1 FROM $table LIMIT 1')).isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  /// An existing relational database must never be reconstructed from
  /// potentially stale compatibility JSON at every launch or tenant change.
  Future<bool> needsLegacyRelationalMigration() async {
    final db = await database;
    final documents = await db.rawQuery(
      "SELECT 1 FROM documents WHERE key IN ('parties', 'sales', "
      "'payments', 'cash_boxes', 'ledger_entries', 'advanced_expenses') LIMIT 1",
    );
    if (documents.isEmpty) return false;
    for (final table in _protectedTables) {
      if (table == 'app_settings' || table == 'sync_outbox') continue;
      if ((await db.rawQuery('SELECT 1 FROM $table LIMIT 1')).isNotEmpty) {
        return false;
      }
    }
    return true;
  }

  Future<void> _createDocumentsTable(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS documents(
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    )''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_documents_updated ON documents(updated_at)');
  }

  Future<void> _setSchemaVersion(DatabaseExecutor db, int version) async {
    await db.insert(
        'documents',
        {
          'key': '_meta.schema_version',
          'value': '$version',
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _createTenantSchema(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS tenant_profile(
      id INTEGER PRIMARY KEY CHECK(id = 1),
      tenant_id TEXT NOT NULL,
      tenant_name TEXT NOT NULL,
      active_uid TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )''');
  }

  Future<void> _addTableColumnIfMissing(DatabaseExecutor db, String table, String column, String declaration) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    if (columns.any((row) => row['name'] == column)) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $declaration');
  }

  Future<void> _addSyncStateColumnIfMissing(DatabaseExecutor db, String column, String declaration) async {
    final columns = await db.rawQuery('PRAGMA table_info(sync_state)');
    if (columns.any((row) => row['name'] == column)) return;
    await db.execute('ALTER TABLE sync_state ADD COLUMN $column $declaration');
  }

  Future<void> _createSyncSchema(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_outbox(
      id TEXT PRIMARY KEY,
      tenant_id TEXT NOT NULL,
      entity_type TEXT NOT NULL,
      entity_id TEXT NOT NULL,
      operation TEXT NOT NULL,
      payload_json TEXT NOT NULL,
      schema_version INTEGER NOT NULL DEFAULT 1,
      device_id TEXT NOT NULL,
      created_at TEXT NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0,
      next_attempt_at TEXT,
      status TEXT NOT NULL DEFAULT 'pending',
      last_error TEXT NOT NULL DEFAULT '',
      processing_started_at TEXT,
      expected_revision INTEGER,
      UNIQUE(tenant_id, entity_type, entity_id, operation)
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_state(
      tenant_id TEXT PRIMARY KEY,
      last_pulled_cursor TEXT NOT NULL DEFAULT '',
      last_success_at TEXT,
      last_pull_attempt_at TEXT,
      schema_version INTEGER NOT NULL DEFAULT 1,
      settings_manifest_revision TEXT NOT NULL DEFAULT ''
    )''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_sync_outbox_pending ON sync_outbox(status, next_attempt_at, created_at)');
  }

  /// Cloud revision baseline per synced entity. This metadata is local-only and
  /// must never be included in accounting exports or business payloads.
  Future<void> _createSyncRevisionSchema(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_entity_revisions(
      tenant_id TEXT NOT NULL,
      entity_type TEXT NOT NULL,
      entity_id TEXT NOT NULL,
      cloud_revision INTEGER,
      observed_at TEXT NOT NULL,
      PRIMARY KEY(tenant_id, entity_type, entity_id)
    )''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sync_entity_revisions_tenant ON sync_entity_revisions(tenant_id)');
  }

  Future<void> _createFiscalSchema(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS fiscal_years(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      year INTEGER NOT NULL UNIQUE,
      starts_at TEXT NOT NULL,
      ends_at TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'open',
      archive_drive_file_id TEXT NOT NULL DEFAULT '',
      archive_sha256 TEXT NOT NULL DEFAULT '',
      closed_at TEXT,
      closed_by TEXT,
      created_at TEXT NOT NULL
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS opening_balances(
      id TEXT PRIMARY KEY,
      fiscal_year INTEGER NOT NULL,
      account_id TEXT NOT NULL DEFAULT '',
      account_type TEXT NOT NULL DEFAULT '',
      party_id TEXT NOT NULL DEFAULT '',
      cash_box_id TEXT NOT NULL DEFAULT '',
      inventory_item_id TEXT NOT NULL DEFAULT '',
      debit REAL NOT NULL DEFAULT 0,
      credit REAL NOT NULL DEFAULT 0,
      balance REAL NOT NULL DEFAULT 0,
      source_year INTEGER NOT NULL,
      created_at TEXT NOT NULL,
      UNIQUE(fiscal_year, account_id, party_id, cash_box_id, inventory_item_id)
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS fiscal_archives(
      id TEXT PRIMARY KEY,
      fiscal_year INTEGER NOT NULL UNIQUE,
      drive_file_id TEXT NOT NULL DEFAULT '',
      local_path TEXT NOT NULL DEFAULT '',
      sha256 TEXT NOT NULL DEFAULT '',
      record_count INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL
    )''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_opening_balances_year ON opening_balances(fiscal_year)');
  }

  Future<void> _createFirebaseUsageSchema(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS firebase_usage_sessions(
      id TEXT PRIMARY KEY,
      started_at TEXT NOT NULL,
      last_event_at TEXT NOT NULL
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS firebase_usage_events(
      id TEXT PRIMARY KEY,
      occurred_at TEXT NOT NULL,
      session_id TEXT NOT NULL,
      scenario TEXT NOT NULL,
      collection_name TEXT NOT NULL,
      operation TEXT NOT NULL,
      sdk_calls INTEGER NOT NULL DEFAULT 0,
      query_count INTEGER NOT NULL DEFAULT 0,
      documents_read INTEGER NOT NULL DEFAULT 0,
      documents_written INTEGER NOT NULL DEFAULT 0,
      documents_deleted INTEGER NOT NULL DEFAULT 0,
      source TEXT NOT NULL DEFAULT 'Unknown',
      duration_ms INTEGER NOT NULL DEFAULT 0,
      attempts INTEGER NOT NULL DEFAULT 1,
      retry_count INTEGER NOT NULL DEFAULT 0,
      approximate_bytes INTEGER NOT NULL DEFAULT 0,
      success INTEGER NOT NULL DEFAULT 1,
      reason TEXT NOT NULL DEFAULT '',
      error_code TEXT NOT NULL DEFAULT '',
      FOREIGN KEY(session_id) REFERENCES firebase_usage_sessions(id)
        ON DELETE CASCADE
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS firebase_usage_meta(
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    )''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_firebase_usage_events_time ON firebase_usage_events(occurred_at DESC)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_firebase_usage_events_session ON firebase_usage_events(session_id, occurred_at DESC)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_firebase_usage_events_collection ON firebase_usage_events(collection_name, occurred_at DESC)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_firebase_usage_events_scenario ON firebase_usage_events(scenario, occurred_at DESC)');
  }

  Future<void> _createRelationalSchema(DatabaseExecutor db) async {
    final statements = <String>[
      '''CREATE TABLE IF NOT EXISTS parties(
        id TEXT PRIMARY KEY, name TEXT NOT NULL, phone TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '', type TEXT NOT NULL DEFAULT 'account',
        active INTEGER NOT NULL DEFAULT 1, linked_account_type TEXT NOT NULL DEFAULT '',
        linked_account_id TEXT NOT NULL DEFAULT '')''',
      '''CREATE TABLE IF NOT EXISTS party_roles(
        party_id TEXT NOT NULL, role TEXT NOT NULL,
        PRIMARY KEY(party_id, role), FOREIGN KEY(party_id) REFERENCES parties(id) ON DELETE CASCADE)''',
      '''CREATE TABLE IF NOT EXISTS cash_boxes(
        id TEXT PRIMARY KEY, name TEXT NOT NULL, opening_balance REAL NOT NULL DEFAULT 0,
        active INTEGER NOT NULL DEFAULT 1)''',
      '''CREATE TABLE IF NOT EXISTS sales(
        id TEXT PRIMARY KEY, seller_id TEXT NOT NULL, customer_id TEXT NOT NULL,
        product_type TEXT NOT NULL DEFAULT 'غير محدد', product_subtype TEXT NOT NULL DEFAULT 'غير محدد', quantity REAL NOT NULL, unit_price REAL NOT NULL, gross REAL NOT NULL,
        seller_fee REAL NOT NULL DEFAULT 0, customer_fee REAL NOT NULL DEFAULT 0,
        taxes REAL NOT NULL DEFAULT 0, net REAL NOT NULL DEFAULT 0,
        paid REAL NOT NULL DEFAULT 0, customer_total REAL NOT NULL DEFAULT 0,
        delivered_to_seller REAL NOT NULL DEFAULT 0, returned_quantity REAL NOT NULL DEFAULT 0,
        voided INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS inventory(
        id TEXT PRIMARY KEY, seller_id TEXT NOT NULL, quantity REAL NOT NULL,
        note TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS payments(
        id TEXT PRIMARY KEY, sale_id TEXT NOT NULL, amount REAL NOT NULL,
        method TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS daily_taxes(
        id TEXT PRIMARY KEY, amount REAL NOT NULL, description TEXT NOT NULL DEFAULT '',
        cash_box_id TEXT NOT NULL DEFAULT '', purchase_offset REAL NOT NULL DEFAULT 0,
        paid_amount REAL NOT NULL DEFAULT 0, created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS account_movements(
        id TEXT PRIMARY KEY, from_party_id TEXT NOT NULL, to_party_id TEXT NOT NULL,
        amount REAL NOT NULL, kind TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS cash_movements(
        id TEXT PRIMARY KEY, cash_box_id TEXT NOT NULL, type TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'نقدية', amount REAL NOT NULL, party_id TEXT NOT NULL DEFAULT '',
        reference TEXT NOT NULL DEFAULT '', description TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS seller_settlements(
        id TEXT PRIMARY KEY, seller_id TEXT NOT NULL, amount REAL NOT NULL,
        cash_box_id TEXT NOT NULL, reference TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL DEFAULT '', kind TEXT NOT NULL DEFAULT 'مسلمات', created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS ledger_entries(
        id TEXT PRIMARY KEY, account_id TEXT NOT NULL, account_type TEXT NOT NULL,
        reference TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', debit REAL NOT NULL DEFAULT 0,
        credit REAL NOT NULL DEFAULT 0, journal_id TEXT, created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS expense_accounts(
        id TEXT PRIMARY KEY, name TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1)''',
      '''CREATE TABLE IF NOT EXISTS expenses(
        id TEXT PRIMARY KEY, category TEXT NOT NULL, amount REAL NOT NULL,
        description TEXT NOT NULL DEFAULT '', source_type TEXT NOT NULL DEFAULT '',
        source_id TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS settlements(
        id TEXT PRIMARY KEY, kind TEXT NOT NULL, amount REAL NOT NULL,
        reason TEXT NOT NULL DEFAULT '', reference TEXT NOT NULL DEFAULT '',
        source_type TEXT NOT NULL DEFAULT '', source_id TEXT NOT NULL DEFAULT '',
        destination_type TEXT NOT NULL DEFAULT '', destination_id TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS users(
        id TEXT PRIMARY KEY, name TEXT NOT NULL, email TEXT NOT NULL DEFAULT '',
        role TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1)''',
      '''CREATE TABLE IF NOT EXISTS audit_logs(
        id TEXT PRIMARY KEY, action TEXT NOT NULL, entity TEXT NOT NULL,
        details TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS sync_queue(
        id TEXT PRIMARY KEY, entity TEXT NOT NULL, status TEXT NOT NULL,
        created_at TEXT NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS daily_closings(
        id TEXT PRIMARY KEY, closing_date TEXT NOT NULL UNIQUE,
        status TEXT NOT NULL, sales_count INTEGER NOT NULL DEFAULT 0,
        sales_total REAL NOT NULL DEFAULT 0, ledger_debit REAL NOT NULL DEFAULT 0,
        ledger_credit REAL NOT NULL DEFAULT 0, cash_total_opening REAL NOT NULL DEFAULT 0,
        cash_total_closing REAL NOT NULL DEFAULT 0, integrity_hash TEXT NOT NULL DEFAULT '',
        closed_by TEXT, closed_at TEXT, reopened_by TEXT, reopened_at TEXT,
        note TEXT NOT NULL DEFAULT '')''',
      '''CREATE TABLE IF NOT EXISTS app_settings(
        key TEXT PRIMARY KEY, value TEXT NOT NULL)''',
    ];
    for (final statement in statements) {
      await db.execute(statement);
    }
    final indexes = <String>[
      'CREATE INDEX IF NOT EXISTS idx_sales_date ON sales(created_at)',
      'CREATE INDEX IF NOT EXISTS idx_sales_seller ON sales(seller_id)',
      'CREATE INDEX IF NOT EXISTS idx_sales_customer ON sales(customer_id)',
      'CREATE INDEX IF NOT EXISTS idx_sales_created_id ON sales(created_at DESC, id DESC)',
      'CREATE INDEX IF NOT EXISTS idx_sales_customer_created ON sales(customer_id, created_at DESC)',
      'CREATE INDEX IF NOT EXISTS idx_sales_seller_created ON sales(seller_id, created_at DESC)',
      'CREATE INDEX IF NOT EXISTS idx_payments_sale ON payments(sale_id)',
      'CREATE INDEX IF NOT EXISTS idx_cash_date ON cash_movements(created_at)',
      'CREATE INDEX IF NOT EXISTS idx_cash_box ON cash_movements(cash_box_id)',
      'CREATE INDEX IF NOT EXISTS idx_ledger_date ON ledger_entries(created_at)',
      'CREATE INDEX IF NOT EXISTS idx_ledger_account ON ledger_entries(account_id)',
      'CREATE INDEX IF NOT EXISTS idx_ledger_reference ON ledger_entries(reference)',
      'CREATE INDEX IF NOT EXISTS idx_expenses_date ON expenses(created_at)',
      'CREATE INDEX IF NOT EXISTS idx_expenses_source ON expenses(source_type, source_id)',
      'CREATE INDEX IF NOT EXISTS idx_daily_closings_date ON daily_closings(closing_date)',
      'CREATE INDEX IF NOT EXISTS idx_taxes_date ON daily_taxes(created_at)',
    ];
    for (final index in indexes) {
      await db.execute(index);
    }
  }

  double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
  int _bool(Object? value) => value == false ? 0 : 1;
  String _text(Map<String, dynamic> row, String key, [String fallback = '']) =>
      '${row[key] ?? fallback}';
  List<Map<String, dynamic>> _list(String? raw, String key) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final value = jsonDecode(raw);
    if (value is! List) {
      throw FormatException('المستند $key يجب أن يكون قائمة JSON');
    }
    final rows = <Map<String, dynamic>>[];
    for (var index = 0; index < value.length; index++) {
      final item = value[index];
      if (item is! Map) {
        throw FormatException(
            'المستند $key يحتوي سجلًا غير صالح في الموضع ${index + 1}');
      }
      rows.add(Map<String, dynamic>.from(item));
    }
    return rows;
  }

  Future<void> _migrateDocumentsToRelational(DatabaseExecutor db,
      {void Function(double progress, String message)? onProgress,
      Map<String, String>? sourceDocuments}) async {
    // لا نقرأ كل القيم الكبيرة داخل CursorWindow دفعة واحدة.
    // أثناء الاستعادة نستخدم الخريطة المفكوكة مباشرة، وأثناء ترقية قاعدة قديمة
    // نقرأ كل قيمة على حدة لتجنب تجاوز حجم CursorWindow.
    final docs = sourceDocuments ?? <String, String>{};
    if (sourceDocuments == null) {
      final keys = await db.query('documents', columns: ['key']);
      for (final row in keys) {
        final key = '${row['key'] ?? ''}';
        if (key.isEmpty) continue;
        final valueRows = await db.query('documents',
            columns: ['value'], where: 'key = ?', whereArgs: [key], limit: 1);
        if (valueRows.isNotEmpty) {
          docs[key] = '${valueRows.first['value'] ?? ''}';
        }
      }
    }
    var completedLists = 0;
    const totalLists = 21;
    Future<void> insertList(
        String key, Future<void> Function(Map<String, dynamic>) insert) async {
      final rows = _list(docs[key], key);
      for (var index = 0; index < rows.length; index++) {
        try {
          await insert(rows[index]);
        } catch (error) {
          throw FormatException(
              'فشل ترحيل المستند $key في السجل ${index + 1} من ${rows.length}: $error');
        }
        if ((index + 1) % 250 == 0) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      completedLists++;
      onProgress?.call(
        completedLists / totalLists,
        'ترحيل $key (${rows.length} سجل)',
      );
      await Future<void>.delayed(Duration.zero);
    }

    await insertList('parties', (r) async {
      final id = _text(r, 'id');
      if (id.isEmpty) return;
      await db.insert(
          'parties',
          {
            'id': id,
            'name': _text(r, 'name', 'غير مسمى'),
            'phone': _text(r, 'phone'),
            'address': _text(r, 'address'),
            'type': _text(r, 'type', 'account'),
            'active': _bool(r['active']),
            'linked_account_type': _text(r, 'linkedAccountType'),
            'linked_account_id': _text(r, 'linkedAccountId')
          },
          conflictAlgorithm: ConflictAlgorithm.ignore);
      final roles = r['roles'] is List ? (r['roles'] as List) : <Object>[];
      for (final role in roles) {
        await db.insert('party_roles', {'party_id': id, 'role': '$role'},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
    await insertList(
        'cash_boxes',
        (r) async => db.insert(
            'cash_boxes',
            {
              'id': _text(r, 'id'),
              'name': _text(r, 'name', 'صندوق غير مسمى'),
              'opening_balance': _number(r['openingBalance']),
              'active': _bool(r['active'])
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'fiscal_years',
        (r) async => db.insert(
            'fiscal_years',
            {
              'year': _number(r['year']).toInt(),
              'starts_at': _text(r, 'startsAt'),
              'ends_at': _text(r, 'endsAt'),
              'status': _text(r, 'status', 'open'),
              'archive_drive_file_id': _text(r, 'archiveDriveFileId'),
              'archive_sha256': _text(r, 'archiveSha256'),
              'closed_at': r['closedAt'],
              'closed_by': r['closedBy'],
              'created_at': _text(r, 'createdAt'),
            },
            conflictAlgorithm: ConflictAlgorithm.replace));
    await insertList(
        'fiscal_archives',
        (r) async => db.insert(
            'fiscal_archives',
            {
              'id': _text(r, 'id'),
              'fiscal_year': _number(r['fiscalYear']).toInt(),
              'drive_file_id': _text(r, 'driveFileId'),
              'local_path': _text(r, 'localPath'),
              'sha256': _text(r, 'sha256'),
              'record_count': _number(r['recordCount']).toInt(),
              'created_at': _text(r, 'createdAt'),
            },
            conflictAlgorithm: ConflictAlgorithm.replace));
    await insertList(
        'opening_balances',
        (r) async => db.insert(
            'opening_balances',
            {
              'id': _text(r, 'id'),
              'fiscal_year': _number(r['fiscalYear']).toInt(),
              'account_id': _text(r, 'accountId'),
              'account_type': _text(r, 'accountType'),
              'party_id': _text(r, 'partyId'),
              'cash_box_id': _text(r, 'cashBoxId'),
              'inventory_item_id': _text(r, 'inventoryItemId'),
              'debit': _number(r['debit']),
              'credit': _number(r['credit']),
              'balance': _number(r['balance']),
              'source_year': _number(r['sourceYear']).toInt(),
              'created_at': _text(r, 'createdAt'),
            },
            conflictAlgorithm: ConflictAlgorithm.replace));
    await insertList(
        'sales',
        (r) async => db.insert(
            'sales',
            {
              'id': _text(r, 'id'),
              'seller_id': _text(r, 'sellerId'),
              'customer_id': _text(r, 'customerId'),
              'product_type':
                  _relationalProductTypes.contains(_text(r, 'productType'))
                      ? _text(r, 'productType')
                      : 'غير محدد',
              'product_subtype': _text(r, 'productSubtype', 'غير محدد'),
              'quantity': _number(r['quantity']),
              'unit_price': _number(r['unitPrice']),
              'gross': _number(r['gross']),
              'seller_fee': _number(r['fees']),
              'customer_fee': _number(r['customerFee']),
              'taxes': _number(r['taxes']),
              'net': _number(r['net']),
              'paid': _number(r['paid']),
              'customer_total': _number(r['customerTotal']),
              'delivered_to_seller': _number(r['deliveredToSeller']),
              'returned_quantity': _number(r['returnedQuantity']),
              'voided': _bool(r['voided']) == 1 && r['voided'] == true ? 1 : 0,
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'inventory',
        (r) async => db.insert(
            'inventory',
            {
              'id': _text(r, 'id'),
              'seller_id': _text(r, 'sellerId'),
              'quantity': _number(r['quantity']),
              'note': _text(r, 'note'),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'payments',
        (r) async => db.insert(
            'payments',
            {
              'id': _text(r, 'id'),
              'sale_id': _text(r, 'saleId'),
              'amount': _number(r['amount']),
              'method': _text(r, 'method'),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'daily_taxes',
        (r) async => db.insert(
            'daily_taxes',
            {
              'id': _text(r, 'id'),
              'amount': _number(r['amount']),
              'description': _text(r, 'description'),
              'cash_box_id': _text(r, 'cashBoxId'),
              'purchase_offset': _number(r['purchaseOffset']),
              'paid_amount': _number(r['paidAmount']),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'movements',
        (r) async => db.insert(
            'account_movements',
            {
              'id': _text(r, 'id'),
              'from_party_id': _text(r, 'fromPartyId'),
              'to_party_id': _text(r, 'toPartyId'),
              'amount': _number(r['amount']),
              'kind': _text(r, 'kind'),
              'description': _text(r, 'description'),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'cash_movements',
        (r) async => db.insert(
            'cash_movements',
            {
              'id': _text(r, 'id'),
              'cash_box_id': _text(r, 'cashBoxId'),
              'type': _text(r, 'type'),
              'kind': _text(r, 'kind', 'نقدية'),
              'amount': _number(r['amount']),
              'party_id': _text(r, 'partyId'),
              'reference': _text(r, 'reference'),
              'description': _text(r, 'description'),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'seller_settlements',
        (r) async => db.insert(
            'seller_settlements',
            {
              'id': _text(r, 'id'),
              'seller_id': _text(r, 'sellerId'),
              'amount': _number(r['amount']),
              'cash_box_id': _text(r, 'cashBoxId'),
              'reference': _text(r, 'reference'),
              'description': _text(r, 'description'),
              'kind': _text(r, 'kind', 'مسلمات'),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'ledger_entries',
        (r) async => db.insert(
            'ledger_entries',
            {
              'id': _text(r, 'id'),
              'account_id': _text(r, 'accountId'),
              'account_type': _text(r, 'accountType'),
              'reference': _text(r, 'reference'),
              'description': _text(r, 'description'),
              'debit': _number(r['debit']),
              'credit': _number(r['credit']),
              'journal_id': r['journalId'],
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'advanced_expense_accounts',
        (r) async => db.insert(
            'expense_accounts',
            {
              'id': _text(r, 'id'),
              'name': _text(r, 'name', 'مصروف غير مسمى'),
              'active': _bool(r['active'])
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'advanced_expenses',
        (r) async => db.insert(
            'expenses',
            {
              'id': _text(r, 'id'),
              'category': _text(r, 'category'),
              'amount': _number(r['amount']),
              'description': _text(r, 'description'),
              'source_type': _text(r, 'sourceType'),
              'source_id': _text(r, 'sourceId'),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'advanced_settlements',
        (r) async => db.insert(
            'settlements',
            {
              'id': _text(r, 'id'),
              'kind': _text(r, 'kind'),
              'amount': _number(r['amount']),
              'reason': _text(r, 'reason'),
              'reference': _text(r, 'reference'),
              'source_type': _text(r, 'sourceType'),
              'source_id': _text(r, 'sourceId'),
              'destination_type': _text(r, 'destinationType'),
              'destination_id': _text(r, 'destinationId'),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'advanced_users',
        (r) async => db.insert(
            'users',
            {
              'id': _text(r, 'id'),
              'name': _text(r, 'name'),
              'email': _text(r, 'email'),
              'role': _text(r, 'role'),
              'active': _bool(r['active'])
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'advanced_audit',
        (r) async => db.insert(
            'audit_logs',
            {
              'id': _text(r, 'id'),
              'action': _text(r, 'action'),
              'entity': _text(r, 'entity'),
              'details': _text(r, 'details'),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'advanced_sync',
        (r) async => db.insert(
            'sync_queue',
            {
              'id': _text(r, 'id'),
              'entity': _text(r, 'entity'),
              'status': _text(r, 'status'),
              'created_at': _text(r, 'createdAt')
            },
            conflictAlgorithm: ConflictAlgorithm.ignore));
    await insertList(
        'daily_closings',
        (r) async => db.insert(
            'daily_closings',
            {
              'id': _text(r, 'id'),
              'closing_date': _text(r, 'closingDate'),
              'status': _text(r, 'status', 'open'),
              'sales_count': _number(r['salesCount']).toInt(),
              'sales_total': _number(r['salesTotal']),
              'ledger_debit': _number(r['ledgerDebit']),
              'ledger_credit': _number(r['ledgerCredit']),
              'cash_total_opening': _number(r['cashTotalOpening']),
              'cash_total_closing': _number(r['cashTotalClosing']),
              'integrity_hash': _text(r, 'integrityHash'),
              'closed_by': _text(r, 'closedBy'),
              'closed_at': _text(r, 'closedAt'),
              'reopened_by': _text(r, 'reopenedBy'),
              'reopened_at': _text(r, 'reopenedAt'),
              'note': _text(r, 'note'),
            },
            conflictAlgorithm: ConflictAlgorithm.replace));
    await insertList(
        'app_settings',
        (r) async => db.insert('app_settings',
            {'key': _text(r, 'key'), 'value': _text(r, 'value')},
            conflictAlgorithm: ConflictAlgorithm.replace));
  }

  Future<void> initializeForTesting(Database database) async {
    _db = database;
    await _createDocumentsTable(database);
    await _createRelationalSchema(database);
    await _createFirebaseUsageSchema(database);
    await _setSchemaVersion(database, relationalVersion);
  }

  Future<String?> read(String key) async {
    final db = await database;
    final rows = await db.query('documents',
        columns: ['value'], where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<Map<String, dynamic>?> readJson(String key) async {
    final raw = await read(key);
    if (raw == null) return null;
    final value = jsonDecode(raw);
    return value is Map<String, dynamic> ? value : null;
  }

  Future<void> write(String key, String value,
      {DatabaseExecutor? executor}) async {
    final target = executor ?? await database;
    await target.insert(
        'documents',
        {
          'key': key,
          'value': value,
          'updated_at': DateTime.now().millisecondsSinceEpoch
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> writeJson(String key, Object value,
          {DatabaseExecutor? executor}) =>
      write(key, jsonEncode(value), executor: executor);

  Future<void> delete(String key, {DatabaseExecutor? executor}) async {
    final target = executor ?? await database;
    await target.delete('documents', where: 'key = ?', whereArgs: [key]);
  }

  Future<void> transaction(
      Future<void> Function(DatabaseExecutor tx) action) async {
    final db = await database;
    await db.transaction((tx) async => action(tx));
  }

  Future<Map<String, String>> exportDocuments({DatabaseExecutor? executor}) async {
    final target = executor ?? await database;
    // قراءة المفاتيح أولاً ثم كل قيمة منفردة تمنع CursorWindow من تجميع
    // عشرات الميجابايت من JSON في نتيجة SELECT واحدة.
    final keyRows = await target.query('documents', columns: ['key']);
    final result = <String, String>{};
    for (final row in keyRows) {
      final key = '${row['key'] ?? ''}';
      if (key.isEmpty) continue;
      final valueRows = await target.query('documents',
          columns: ['value'], where: 'key = ?', whereArgs: [key], limit: 1);
      if (valueRows.isNotEmpty) {
        result[key] = '${valueRows.first['value'] ?? ''}';
      }
    }
    return result;
  }

  /// Exports the relational source of truth, not only compatibility documents.
  /// This is required after the app has migrated operational data to SQLite.
  Future<Map<String, String>> exportBackupDocuments({DatabaseExecutor? executor}) async {
    final target = executor ?? await database;
    final documents = await exportDocuments(executor: target);

    Future<void> put(String key, String table,
        Map<String, dynamic> Function(Map<String, Object?>) mapRow) async {
      final rows = await target.query(table);
      documents[key] = jsonEncode(rows.map(mapRow).toList());
    }

    final roles = await target.query('party_roles');
    final roleMap = <String, List<String>>{};
    for (final row in roles) {
      final partyId = '${row['party_id'] ?? ''}';
      if (partyId.isEmpty) continue;
      roleMap
          .putIfAbsent(partyId, () => <String>[])
          .add('${row['role'] ?? ''}');
    }
    final partyRows = await target.query('parties');
    documents['parties'] = jsonEncode(partyRows
        .map((row) => {
              'id': row['id'],
              'name': row['name'],
              'phone': row['phone'],
              'address': row['address'],
              'type': row['type'],
              'active': row['active'] == 1,
              'linkedAccountType': row['linked_account_type'],
              'linkedAccountId': row['linked_account_id'],
              'roles': roleMap['${row['id']}'] ?? <String>[],
            })
        .toList());
    await put(
        'cash_boxes',
        'cash_boxes',
        (r) => {
              'id': r['id'],
              'name': r['name'],
              'openingBalance': r['opening_balance'],
              'active': r['active'] == 1,
            });
    await put(
        'opening_balances',
        'opening_balances',
        (r) => {
              'id': r['id'],
              'fiscalYear': r['fiscal_year'],
              'accountId': r['account_id'],
              'accountType': r['account_type'],
              'partyId': r['party_id'],
              'cashBoxId': r['cash_box_id'],
              'inventoryItemId': r['inventory_item_id'],
              'debit': r['debit'],
              'credit': r['credit'],
              'balance': r['balance'],
              'sourceYear': r['source_year'],
              'createdAt': r['created_at'],
            });
    await put(
        'fiscal_years',
        'fiscal_years',
        (r) => {
              'year': r['year'],
              'startsAt': r['starts_at'],
              'endsAt': r['ends_at'],
              'status': r['status'],
              'archiveDriveFileId': r['archive_drive_file_id'],
              'archiveSha256': r['archive_sha256'],
              'closedAt': r['closed_at'],
              'closedBy': r['closed_by'],
              'createdAt': r['created_at'],
            });
    await put(
        'fiscal_archives',
        'fiscal_archives',
        (r) => {
              'id': r['id'],
              'fiscalYear': r['fiscal_year'],
              'driveFileId': r['drive_file_id'],
              'localPath': '',
              'sha256': r['sha256'],
              'recordCount': r['record_count'],
              'createdAt': r['created_at'],
            });
    await put(
        'sales',
        'sales',
        (r) => {
              'id': r['id'],
              'sellerId': r['seller_id'],
              'customerId': r['customer_id'],
              'productType': r['product_type'],
              'productSubtype': r['product_subtype'],
              'quantity': r['quantity'],
              'unitPrice': r['unit_price'],
              'gross': r['gross'],
              'fees': r['seller_fee'],
              'sellerFee': r['seller_fee'],
              'customerFee': r['customer_fee'],
              'taxes': r['taxes'],
              'net': r['net'],
              'paid': r['paid'],
              'customerTotal': r['customer_total'],
              'deliveredToSeller': r['delivered_to_seller'],
              'returnedQuantity': r['returned_quantity'],
              'voided': r['voided'] == 1,
              'createdAt': r['created_at'],
            });
    await put(
        'inventory',
        'inventory',
        (r) => {
              'id': r['id'],
              'sellerId': r['seller_id'],
              'quantity': r['quantity'],
              'note': r['note'],
              'createdAt': r['created_at'],
            });
    await put(
        'payments',
        'payments',
        (r) => {
              'id': r['id'],
              'saleId': r['sale_id'],
              'amount': r['amount'],
              'method': r['method'],
              'createdAt': r['created_at'],
            });
    await put(
        'daily_taxes',
        'daily_taxes',
        (r) => {
              'id': r['id'],
              'amount': r['amount'],
              'description': r['description'],
              'cashBoxId': r['cash_box_id'],
              'purchaseOffset': r['purchase_offset'],
              'paidAmount': r['paid_amount'],
              'createdAt': r['created_at'],
            });
    await put(
        'movements',
        'account_movements',
        (r) => {
              'id': r['id'],
              'fromPartyId': r['from_party_id'],
              'toPartyId': r['to_party_id'],
              'amount': r['amount'],
              'kind': r['kind'],
              'description': r['description'],
              'createdAt': r['created_at'],
            });
    await put(
        'cash_movements',
        'cash_movements',
        (r) => {
              'id': r['id'],
              'cashBoxId': r['cash_box_id'],
              'type': r['type'],
              'kind': r['kind'],
              'amount': r['amount'],
              'partyId': r['party_id'],
              'reference': r['reference'],
              'description': r['description'],
              'createdAt': r['created_at'],
            });
    await put(
        'seller_settlements',
        'seller_settlements',
        (r) => {
              'id': r['id'],
              'sellerId': r['seller_id'],
              'amount': r['amount'],
              'cashBoxId': r['cash_box_id'],
              'reference': r['reference'],
              'description': r['description'],
              'kind': r['kind'],
              'createdAt': r['created_at'],
            });
    await put(
        'ledger_entries',
        'ledger_entries',
        (r) => {
              'id': r['id'],
              'accountId': r['account_id'],
              'accountType': r['account_type'],
              'reference': r['reference'],
              'description': r['description'],
              'debit': r['debit'],
              'credit': r['credit'],
              'journalId': r['journal_id'],
              'createdAt': r['created_at'],
            });
    await put(
        'advanced_expense_accounts',
        'expense_accounts',
        (r) => {
              'id': r['id'],
              'name': r['name'],
              'active': r['active'] == 1,
            });
    await put(
        'advanced_expenses',
        'expenses',
        (r) => {
              'id': r['id'],
              'category': r['category'],
              'amount': r['amount'],
              'description': r['description'],
              'sourceType': r['source_type'],
              'sourceId': r['source_id'],
              'createdAt': r['created_at'],
            });
    await put(
        'advanced_settlements',
        'settlements',
        (r) => {
              'id': r['id'],
              'kind': r['kind'],
              'amount': r['amount'],
              'reason': r['reason'],
              'reference': r['reference'],
              'sourceType': r['source_type'],
              'sourceId': r['source_id'],
              'destinationType': r['destination_type'],
              'destinationId': r['destination_id'],
              'createdAt': r['created_at'],
            });
    await put(
        'advanced_users',
        'users',
        (r) => {
              'id': r['id'],
              'name': r['name'],
              'email': r['email'],
              'role': r['role'],
              'active': r['active'] == 1,
            });
    await put(
        'advanced_audit',
        'audit_logs',
        (r) => {
              'id': r['id'],
              'action': r['action'],
              'entity': r['entity'],
              'details': r['details'],
              'createdAt': r['created_at'],
            });
    await put(
        'advanced_sync',
        'sync_queue',
        (r) => {
              'id': r['id'],
              'entity': r['entity'],
              'status': r['status'],
              'createdAt': r['created_at'],
            });
    await put(
        'daily_closings',
        'daily_closings',
        (r) => {
              'id': r['id'],
              'closingDate': r['closing_date'],
              'status': r['status'],
              'salesCount': r['sales_count'],
              'salesTotal': r['sales_total'],
              'ledgerDebit': r['ledger_debit'],
              'ledgerCredit': r['ledger_credit'],
              'cashTotalOpening': r['cash_total_opening'],
              'cashTotalClosing': r['cash_total_closing'],
              'integrityHash': r['integrity_hash'],
              'closedBy': r['closed_by'],
              'closedAt': r['closed_at'],
              'reopenedBy': r['reopened_by'],
              'reopenedAt': r['reopened_at'],
              'note': r['note'],
            });
    await put(
        'app_settings',
        'app_settings',
        (r) => {
              'key': r['key'],
              'value': r['value'],
            });
    return documents;
  }

  /// Creates a durable SQLite copy before any safety reconciliation import.
  /// A full WAL checkpoint is attempted first so the copied main file includes
  /// committed data. If backup fails, callers must abort reconciliation.
  Future<String> createPreSyncMergeBackup() async {
    final db = await database;
    await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final directory = await getApplicationDocumentsDirectory();
    final backupDirectory = Directory(p.join(directory.path, 'sync_merge_backups'));
    await backupDirectory.create(recursive: true);
    final timestamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
    final destination = p.join(backupDirectory.path, 'pre_merge_$timestamp.sqlite');
    await File(db.path).copy(destination);
    return destination;
  }

  Future<void> importDocuments(Map<String, String> documents, {
    void Function(double progress, String message)? onProgress,
    DatabaseExecutor? executor,
  }) async {
    if (executor != null) {
      await _importDocumentsInto(executor, documents, onProgress: onProgress);
      return;
    }
    await transaction((tx) async {
      await _importDocumentsInto(tx, documents, onProgress: onProgress);
    });
  }

  /// Only for the initial download to an UNUSED tenant database. The guard
  /// and import happen in the SAME SQLite transaction to prevent data loss.
  Future<void> importCloudBootstrapDocuments(
      Map<String, String> documents) async {
    await transaction((tx) async {
      if (await _hasProtectedLocalData(tx)) {
        throw StateError(
            'تم إيقاف الاستيراد السحابي: توجد بيانات محلية يجب حفظها '
            'ومطابقتها قبل الدمج. لم تُحذف أي سجلات.');
      }
      await _importDocumentsInto(tx, documents);
    });
  }

  Future<void> _importDocumentsInto(
    DatabaseExecutor tx,
    Map<String, String> documents, {
    void Function(double progress, String message)? onProgress,
  }) async {
    for (final entry in documents.entries) {
      await write(entry.key, entry.value, executor: tx);
    }
    await _createRelationalSchema(tx);
    await _clearRelationalTables(tx);
    onProgress?.call(0.10, 'ترحيل البيانات إلى الجداول العلائقية');
    await _migrateDocumentsToRelational(
      tx,
      sourceDocuments: documents,
      onProgress: (value, message) {
        onProgress?.call(0.10 + value * 0.85, message);
      },
    );
    onProgress?.call(0.98, 'إكمال المعاملة المحاسبية');
  }

  Future<void> _clearRelationalTables(DatabaseExecutor tx) async {
    for (final table in const [
      'party_roles',
      'parties',
      'cash_boxes',
      'sales',
      'inventory',
      'payments',
      'daily_taxes',
      'account_movements',
      'cash_movements',
      'seller_settlements',
      'ledger_entries',
      'expense_accounts',
      'expenses',
      'settlements',
      'users',
      'audit_logs',
      'sync_queue',
      'daily_closings',
      'opening_balances',
      'fiscal_archives',
      'fiscal_years',
      'app_settings',
    ]) {
      await tx.delete(table);
    }
  }

  Future<void> syncRelationalTables() async {
    final db = await database;
    await db.transaction((tx) async {
      await _createRelationalSchema(tx);
      await _clearRelationalTables(tx);
      await _migrateDocumentsToRelational(tx);
    });
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) await db.close();
  }
}
