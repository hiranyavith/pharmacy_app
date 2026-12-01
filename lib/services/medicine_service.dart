// lib/services/medicine_service.dart
import 'dart:math';

import '../db/db_helper.dart';
import '../models/medicine.dart';
import '../models/stock_movement.dart';

class InventorySummary {
  final int totalProducts;
  final int totalUnits;
  final int lowStockCount;
  final double totalValue;

  const InventorySummary({
    required this.totalProducts,
    required this.totalUnits,
    required this.lowStockCount,
    required this.totalValue,
  });

  static const empty = InventorySummary(
    totalProducts: 0,
    totalUnits: 0,
    lowStockCount: 0,
    totalValue: 0,
  );
}

class MedicinePage {
  final List<Medicine> items;
  final int totalCount;
  final int page;
  final int pageSize;

  const MedicinePage({
    required this.items,
    required this.totalCount,
    required this.page,
    required this.pageSize,
  });

  int get totalPages =>
      totalCount == 0 ? 1 : ((totalCount - 1) ~/ pageSize) + 1;
}

class MedicineService {
  final _db = DBHelper.instance;

  ({String sql, List<Object?> params}) _buildInventoryWhere({
    required bool active,
    required String query,
  }) {
    final trimmed = query.trim();
    final params = <Object?>[active ? 1 : 0];
    if (trimmed.isEmpty) {
      return (sql: 'is_active = :p0', params: params);
    }
    final pattern = '%$trimmed%';
    params.addAll([pattern, pattern, pattern, pattern]);
    return (
      sql: '''is_active = :p0
         AND (name      LIKE :p1
           OR drug_name LIKE :p2
           OR category  LIKE :p3
           OR barcode   LIKE :p4)''',
      params: params,
    );
  }

  /// Fetch a single page of active or inactive medicines using SQL LIMIT/OFFSET.
  Future<MedicinePage> getInventoryPage({
    required bool active,
    String query = '',
    int page = 1,
    int pageSize = 50,
  }) async {
    final safePageSize = pageSize.clamp(1, 500);
    final safePage = page < 1 ? 1 : page;
    final offset = (safePage - 1) * safePageSize;
    final where = _buildInventoryWhere(active: active, query: query);

    final countRows = await _db.query(
      'SELECT COUNT(*) AS total FROM medicines WHERE ${where.sql}',
      where.params,
    );
    final totalCount = countRows.isEmpty
        ? 0
        : (int.tryParse(countRows.first['total']?.toString() ?? '0') ?? 0);

    final rows = await _db.query(
      '''SELECT * FROM medicines
         WHERE ${where.sql}
         ORDER BY name ASC, id ASC
         LIMIT $safePageSize OFFSET $offset''',
      where.params,
    );

    return MedicinePage(
      items: rows.map(Medicine.fromMap).toList(),
      totalCount: totalCount,
      page: safePage,
      pageSize: safePageSize,
    );
  }

  /// Compute inventory summary totals directly in SQL without loading rows.
  Future<InventorySummary> getInventorySummary({
    required bool active,
    String query = '',
  }) async {
    final where = _buildInventoryWhere(active: active, query: query);
    final rows = await _db.query(
      '''SELECT
           COUNT(*) AS total_products,
           COALESCE(SUM(stock), 0) AS total_units,
           COALESCE(SUM(CASE WHEN stock <= stock_warning_limit THEN 1 ELSE 0 END), 0) AS low_stock_count,
           COALESCE(SUM(price * stock), 0) AS total_value
         FROM medicines
         WHERE ${where.sql}''',
      where.params,
    );
    if (rows.isEmpty) return InventorySummary.empty;
    final row = rows.first;
    return InventorySummary(
      totalProducts: int.tryParse(row['total_products']?.toString() ?? '0') ?? 0,
      totalUnits: int.tryParse(row['total_units']?.toString() ?? '0') ?? 0,
      lowStockCount:
          int.tryParse(row['low_stock_count']?.toString() ?? '0') ?? 0,
      totalValue: double.tryParse(row['total_value']?.toString() ?? '0') ?? 0.0,
    );
  }

  // ── All medicines ─────────────────────────────────────────────────────────
  Future<List<Medicine>> getAll() async {
    final rows = await _db.query(
      'SELECT * FROM medicines WHERE is_active = 1 ORDER BY name ASC',
    );
    return rows.map(Medicine.fromMap).toList();
  }

  // ── Search active medicines by brand, drug, category, or barcode ──────────
  Future<List<Medicine>> search(String q, {int limit = 50}) async {
    final trimmed = q.trim();
    if (trimmed.isEmpty) return [];
    final safeLimit = limit.clamp(1, 500);
    final pattern = '%$trimmed%';
    final rows = await _db.query(
      '''SELECT * FROM medicines
         WHERE is_active = 1
           AND (name      LIKE :p0
             OR drug_name LIKE :p1
             OR category  LIKE :p2
             OR barcode   LIKE :p3)
         ORDER BY name ASC
         LIMIT $safeLimit''',
      [pattern, pattern, pattern, pattern],
    );
    return rows.map(Medicine.fromMap).toList();
  }

  // ── Exact barcode lookup (used after a scan) ──────────────────────────────
  // Returns null if no medicine is registered with that barcode.
  Future<Medicine?> getByBarcode(String barcode) async {
    final rows = await _db.query(
      'SELECT * FROM medicines WHERE barcode = :p0 LIMIT 1',
      [barcode],
    );
    if (rows.isEmpty) return null;
    return Medicine.fromMap(rows.first);
  }

  // ── Medicines expiring within 90 days ─────────────────────────────────────
  Future<List<Medicine>> getExpiringSoon() async {
    final rows = await _db.query(
      '''SELECT * FROM medicines
         WHERE expiry_date IS NOT NULL
           AND expiry_date <= DATE_ADD(CURDATE(), INTERVAL 90 DAY)
           AND expiry_date >= CURDATE()
         ORDER BY expiry_date ASC''',
    );
    return rows.map(Medicine.fromMap).toList();
  }

  // ── Low stock medicines ───────────────────────────────────────────────────
  Future<List<Medicine>> getLowStock() async {
    final rows = await _db.query(
      '''SELECT * FROM medicines
         WHERE stock <= stock_warning_limit
         ORDER BY stock ASC''',
    );
    return rows.map(Medicine.fromMap).toList();
  }

  // ── Add ───────────────────────────────────────────────────────────────────
  Future<void> add(Medicine m) async {
    await _db.execute(
      '''INSERT INTO medicines
           (name, drug_name, category, price, stock, stock_warning_limit, barcode, expiry_date)
         VALUES (:p0, :p1, :p2, :p3, :p4, :p5, :p6, :p7)''',
      [
        m.name,
        m.drugName.isEmpty ? null : m.drugName,
        m.category,
        m.price,
        m.stock,
        m.stockWarningLimit,
        m.barcode, // ← NEW
        m.expiryDate?.toIso8601String().split('T').first,
      ],
    );
  }

  // ── Update ────────────────────────────────────────────────────────────────
  Future<void> update(Medicine m) async {
    await _db.execute(
      '''UPDATE medicines
         SET name               = :p0,
             drug_name          = :p1,
             category           = :p2,
             price              = :p3,
             stock              = :p4,
             stock_warning_limit= :p5,
             barcode            = :p6,
             expiry_date        = :p7
         WHERE id               = :p8''',
      [
        m.name,
        m.drugName.isEmpty ? null : m.drugName,
        m.category,
        m.price,
        m.stock,
        m.stockWarningLimit,
        m.barcode, // ← NEW
        m.expiryDate?.toIso8601String().split('T').first,
        m.id,
      ],
    );
  }

  // ── Delete ────────────────────────────────────────────────────────────────
  Future<void> delete(int id) async {
    await _db.execute('DELETE FROM medicines WHERE id = :p0', [id]);
  }

  // ── Reduce stock after sale ───────────────────────────────────────────────
  Future<void> reduceStock(int id, int qty) async {
    await _db.execute(
      'UPDATE medicines SET stock = stock - :p0 WHERE id = :p1',
      [qty, id],
    );
  }

  // ── Restore stock on bill edit/cancel ────────────────────────────────────
  Future<void> restoreStock(int medicineId, int qty) async {
    await _db.execute(
      'UPDATE medicines SET stock = stock + :p0 WHERE id = :p1',
      [qty, medicineId],
    );
  }

  Future<void> deactivate(int medicineId) async {
    await _db.execute(
      'UPDATE medicines SET is_active = 0 WHERE id = :p0',
      [medicineId],
    );
  }

  Future<void> activate(int medicineId) async {
    await _db.execute(
      'UPDATE medicines SET is_active = 1 WHERE id = :p0',
      [medicineId],
    );
  }

  Future<String> generateUniqueBarcode() async {
    final rng = Random();
    String barcode;
    bool exists = true;

    do {
      final randomDigits = List.generate(10, (_) => rng.nextInt(10)).join();
      barcode = '20$randomDigits';

      final rows = await _db.query(
          'SELECT id FROM medicines WHERE barcode = :p0 LIMIT 1', [barcode]);
      exists = rows.isNotEmpty;
    } while (exists);
    return barcode;
  }

    Future<void> restock(
    int medicineId,
    int quantity, {
    double? costPrice,
    String? supplier,
    String? notes,
  }) async {
    if (quantity <= 0) {
      throw ArgumentError('Restock quantity must be greater than zero.');
    }

    await _db.execute(
      '''INSERT INTO stock_movements
           (medicine_id, quantity, cost_price, supplier, notes)
         VALUES (:p0, :p1, :p2, :p3, :p4)''',
      [medicineId, quantity, costPrice, supplier, notes],
    );

    await _db.execute(
      'UPDATE medicines SET stock = stock + :p0 WHERE id = :p1',
      [quantity, medicineId],
    );
  }

  // ── Stock arrival history for one product, most recent first ─────────────
  Future<List<StockMovement>> getStockHistory(int medicineId) async {
    final rows = await _db.query(
      '''SELECT * FROM stock_movements
         WHERE medicine_id = :p0
         ORDER BY created_at DESC''',
      [medicineId],
    );
    return rows.map(StockMovement.fromMap).toList();
  }

   Future<List<Medicine>> getInactive() async {
    final rows = await _db.query(
      'SELECT * FROM medicines WHERE is_active = 0 ORDER BY name ASC',
    );
    return rows.map(Medicine.fromMap).toList();
  }

  Future<List<Medicine>> searchInactive(String q) async {
    final rows = await _db.query(
      '''SELECT * FROM medicines
         WHERE is_active = 0
           AND (name      LIKE :p0
            OR drug_name  LIKE :p1
            OR category   LIKE :p2
            OR barcode    LIKE :p3)
         ORDER BY name''',
      ['%$q%', '%$q%', '%$q%', '%$q%'],
    );
    return rows.map(Medicine.fromMap).toList();
  }

  /// Fetch multiple medicines by their IDs in a single query.
  Future<Map<int, Medicine>> getByIds(List<int> ids) async {
    final uniqueIds = ids.toSet().toList();
    if (uniqueIds.isEmpty) return {};

    final placeholders =
        List.generate(uniqueIds.length, (i) => ':p$i').join(',');
    final rows = await _db.query(
      'SELECT * FROM medicines WHERE id IN ($placeholders)',
      uniqueIds,
    );
    final map = <int, Medicine>{};
    for (final row in rows) {
      final med = Medicine.fromMap(row);
      if (med.id != null) map[med.id!] = med;
    }
    return map;
  }
}
