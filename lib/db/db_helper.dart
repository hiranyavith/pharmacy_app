// lib/db/db_helper.dart
import 'package:mysql_client/mysql_client.dart';

class DBHelper {
  static DBHelper? _instance;
  static MySQLConnection? _conn;
  static Future<MySQLConnection>? _connecting;
  static bool _indexesEnsured = false;
  static Future<void>? _ensuringIndexes;

  DBHelper._();
  static DBHelper get instance => _instance ??= DBHelper._();

  static const String _host     = 'localhost';
  static const int    _port     = 3306;
  static const String _user     = 'root';
  static const String _password = 'Inter@357#%&';
  static const String _db       = 'gorakapitiya_pharmacy_test_bill';


  Future<MySQLConnection> get connection async {
    if (_conn != null && _conn!.connected) {
      if (!_indexesEnsured) {
        await ensurePerformanceIndexes(_conn!);
      }
      return _conn!;
    }
    _connecting ??= _openConnection();
    try {
      final conn = await _connecting!;
      if (!_indexesEnsured) {
        await ensurePerformanceIndexes(conn);
      }
      return conn;
    } finally {
      _connecting = null;
    }
  }

  Future<MySQLConnection> _openConnection() async {
    final conn = await MySQLConnection.createConnection(
      host: _host, port: _port,
      userName: _user, password: _password, databaseName: _db,
    );
    await conn.connect();
    _conn = conn;
    return conn;
  }

  /// Idempotently creates performance indexes on `medicines` once per app run
  /// so pagination, sorting, barcode lookup, and alert queries stay fast.
  Future<void> ensurePerformanceIndexes([MySQLConnection? existingConn]) async {
    if (_indexesEnsured) return;
    _ensuringIndexes ??= _createMissingIndexes(existingConn);
    try {
      await _ensuringIndexes;
    } finally {
      _ensuringIndexes = null;
      _indexesEnsured = true;
    }
  }

  Future<void> _createMissingIndexes(MySQLConnection? existingConn) async {
    try {
      final conn = existingConn ?? _conn;
      if (conn == null || !conn.connected) return;

      final colResult = await conn.execute('SHOW COLUMNS FROM medicines');
      final columns = colResult.rows
          .map((r) => r.assoc()['Field']?.toString().toLowerCase())
          .whereType<String>()
          .toSet();

      final idxResult = await conn.execute('SHOW INDEX FROM medicines');
      final existingIndexes = idxResult.rows
          .map((r) => r.assoc()['Key_name']?.toString().toLowerCase())
          .whereType<String>()
          .toSet();

      final desired = <String, List<String>>{
        'idx_medicines_active_name': ['is_active', 'name'],
        'idx_medicines_name': ['name'],
        'idx_medicines_barcode': ['barcode'],
        'idx_medicines_category': ['category'],
        'idx_medicines_expiry': ['expiry_date'],
        'idx_medicines_stock': ['is_active', 'stock', 'stock_warning_limit'],
      };

      for (final entry in desired.entries) {
        if (existingIndexes.contains(entry.key)) continue;
        if (!entry.value.every(columns.contains)) continue;
        final colsSql = entry.value.join(', ');
        await conn.execute('CREATE INDEX ${entry.key} ON medicines ($colsSql)');
      }
    } catch (_) {
      // Best-effort optimization; never block app startup if permissions/schema differ.
    }
  }

  Future<List<Map<String, dynamic>>> query(String sql, [List<Object?> params = const []]) async {
    final conn = await connection;
    final result = await conn.execute(sql, params.isEmpty ? null : {
      for (int i = 0; i < params.length; i++) 'p$i': params[i],
    });
    return result.rows.map((r) => r.assoc()).toList();
  }

  Future<IResultSet> execute(String sql, [List<Object?> params = const []]) async {
    final conn = await connection;
    return await conn.execute(sql, params.isEmpty ? null : {
      for (int i = 0; i < params.length; i++) 'p$i': params[i],
    });
  }

  Future<void> close() async => await _conn?.close();
}