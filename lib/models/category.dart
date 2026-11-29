// lib/models/category.dart

class ProductCategory {
  final int? id;
  final String name;
  final bool isActive;

  ProductCategory({
    this.id,
    required this.name,
    this.isActive = true,
  });

  factory ProductCategory.fromMap(Map<String, dynamic> m) {
    final activeRaw = m['is_active'];
    return ProductCategory(
      id: int.tryParse(m['id']?.toString() ?? ''),
      name: m['name']?.toString() ?? '',
      isActive: activeRaw == 1 ||
          activeRaw == true ||
          activeRaw?.toString() == '1' ||
          activeRaw?.toString().toLowerCase() == 'true',
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'is_active': isActive ? 1 : 0,
      };
}
