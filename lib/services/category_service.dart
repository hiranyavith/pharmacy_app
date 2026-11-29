// lib/services/category_service.dart
import '../db/db_helper.dart';
import '../models/category.dart';

class CategoryService {
  final _db = DBHelper.instance;

  // ── Manual MySQL DDL (do not execute automatically) ───────────────────────
  // CREATE TABLE IF NOT EXISTS categories (
  //   id         INT AUTO_INCREMENT PRIMARY KEY,
  //   name       VARCHAR(80) NOT NULL UNIQUE,
  //   is_active  TINYINT(1)  NOT NULL DEFAULT 1,
  //   created_at TIMESTAMP   DEFAULT CURRENT_TIMESTAMP,
  //   updated_at TIMESTAMP   DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
  // );

  Future<List<ProductCategory>> getAll() async {
    final rows = await _db.query(
      'SELECT * FROM categories ORDER BY is_active DESC, name ASC',
    );
    return rows.map(ProductCategory.fromMap).toList();
  }

  Future<List<ProductCategory>> getActive() async {
    final rows = await _db.query(
      'SELECT * FROM categories WHERE is_active = 1 ORDER BY name ASC',
    );
    return rows.map(ProductCategory.fromMap).toList();
  }

  Future<List<ProductCategory>> getInactive() async {
    final rows = await _db.query(
      'SELECT * FROM categories WHERE is_active = 0 ORDER BY name ASC',
    );
    return rows.map(ProductCategory.fromMap).toList();
  }

  Future<bool> existsByName(String name, {int? excludeId}) async {
    final trimmed = name.trim();
    final rows = excludeId == null
        ? await _db.query(
            'SELECT id FROM categories WHERE LOWER(name) = LOWER(:p0) LIMIT 1',
            [trimmed],
          )
        : await _db.query(
            'SELECT id FROM categories WHERE LOWER(name) = LOWER(:p0) AND id <> :p1 LIMIT 1',
            [trimmed, excludeId],
          );
    return rows.isNotEmpty;
  }

  Future<ProductCategory> add(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Category name cannot be empty.');
    }
    if (await existsByName(trimmed)) {
      throw StateError('Category "$trimmed" already exists.');
    }
    final res = await _db.execute(
      'INSERT INTO categories (name, is_active) VALUES (:p0, 1)',
      [trimmed],
    );
    return ProductCategory(
      id: res.lastInsertID.toInt(),
      name: trimmed,
      isActive: true,
    );
  }

  Future<void> update(int id, String oldName, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Category name cannot be empty.');
    }
    if (await existsByName(trimmed, excludeId: id)) {
      throw StateError('Category "$trimmed" already exists.');
    }
    await _db.execute(
      'UPDATE categories SET name = :p0 WHERE id = :p1',
      [trimmed, id],
    );
    if (oldName.trim() != trimmed) {
      await _db.execute(
        'UPDATE medicines SET category = :p0 WHERE category = :p1',
        [trimmed, oldName],
      );
    }
  }

  Future<Map<String, int>> getMedicineCountsByCategory() async {
    final rows = await _db.query(
      '''SELECT category, COUNT(*) AS cnt
         FROM medicines
         WHERE category IS NOT NULL AND category <> ''
         GROUP BY category''',
    );
    final counts = <String, int>{};
    for (final row in rows) {
      final cat = row['category']?.toString() ?? '';
      if (cat.isEmpty) continue;
      counts[cat] = int.tryParse(row['cnt']?.toString() ?? '0') ?? 0;
    }
    return counts;
  }

  Future<int> countMedicinesUsing(String name) async {
    final rows = await _db.query(
      'SELECT COUNT(*) AS cnt FROM medicines WHERE category = :p0',
      [name],
    );
    if (rows.isEmpty) return 0;
    return int.tryParse(rows.first['cnt']?.toString() ?? '0') ?? 0;
  }

  Future<void> delete(int id) async {
    await _db.execute('DELETE FROM categories WHERE id = :p0', [id]);
  }

  Future<void> deactivate(int id) async {
    await _db.execute(
      'UPDATE categories SET is_active = 0 WHERE id = :p0',
      [id],
    );
  }

  Future<void> activate(int id) async {
    await _db.execute(
      'UPDATE categories SET is_active = 1 WHERE id = :p0',
      [id],
    );
  }
}
