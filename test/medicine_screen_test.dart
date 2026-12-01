import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/models/medicine.dart';
import 'package:pharmacy_app/models/stock_movement.dart';
import 'package:pharmacy_app/screens/label_design_screen.dart';
import 'package:pharmacy_app/screens/medicine_screen.dart';
import 'package:pharmacy_app/services/medicine_service.dart';
import 'package:pharmacy_app/utils/app_theme.dart';

class _FakeMedicineService extends MedicineService {
  final List<Medicine> items;
  final List<int> deactivatedIds = [];
  final List<int> activatedIds = [];
  final List<String> pageQueries = [];

  _FakeMedicineService(this.items);

  List<Medicine> _filter({required bool active, String query = ''}) {
    final q = query.trim().toLowerCase();
    return items.where((m) {
      if (m.isActive != active) return false;
      if (q.isEmpty) return true;
      return m.name.toLowerCase().contains(q) ||
          m.drugName.toLowerCase().contains(q) ||
          m.category.toLowerCase().contains(q) ||
          (m.barcode?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  @override
  Future<MedicinePage> getInventoryPage({
    required bool active,
    String query = '',
    int page = 1,
    int pageSize = 50,
  }) async {
    pageQueries.add(query);
    final filtered = _filter(active: active, query: query);
    final start = ((page - 1) * pageSize).clamp(0, filtered.length);
    final end = (start + pageSize).clamp(0, filtered.length);
    return MedicinePage(
      items: filtered.sublist(start, end),
      totalCount: filtered.length,
      page: page,
      pageSize: pageSize,
    );
  }

  @override
  Future<InventorySummary> getInventorySummary({
    required bool active,
    String query = '',
  }) async {
    final filtered = _filter(active: active, query: query);
    return InventorySummary(
      totalProducts: filtered.length,
      totalUnits: filtered.fold(0, (s, m) => s + m.stock),
      lowStockCount: filtered.where((m) => m.isLowStock).length,
      totalValue: filtered.fold(0.0, (s, m) => s + m.totalValue),
    );
  }

  @override
  Future<List<Medicine>> getAll() async => _filter(active: true);

  @override
  Future<List<Medicine>> getInactive() async => _filter(active: false);

  @override
  Future<List<Medicine>> search(String q, {int limit = 50}) async =>
      _filter(active: true, query: q).take(limit).toList();

  @override
  Future<List<Medicine>> searchInactive(String q) async =>
      _filter(active: false, query: q);

  @override
  Future<void> deactivate(int medicineId) async {
    deactivatedIds.add(medicineId);
    final idx = items.indexWhere((m) => m.id == medicineId);
    if (idx != -1) {
      final m = items[idx];
      items[idx] = Medicine(
        id: m.id,
        name: m.name,
        drugName: m.drugName,
        category: m.category,
        price: m.price,
        stock: m.stock,
        stockWarningLimit: m.stockWarningLimit,
        expiryDate: m.expiryDate,
        barcode: m.barcode,
        isActive: false,
      );
    }
  }

  @override
  Future<void> activate(int medicineId) async {
    activatedIds.add(medicineId);
    final idx = items.indexWhere((m) => m.id == medicineId);
    if (idx != -1) {
      final m = items[idx];
      items[idx] = Medicine(
        id: m.id,
        name: m.name,
        drugName: m.drugName,
        category: m.category,
        price: m.price,
        stock: m.stock,
        stockWarningLimit: m.stockWarningLimit,
        expiryDate: m.expiryDate,
        barcode: m.barcode,
        isActive: true,
      );
    }
  }

  @override
  Future<List<StockMovement>> getStockHistory(int medicineId) async => [];
}

List<Medicine> _buildTestMedicines([int count = 25]) {
  return List.generate(
    count,
    (i) => Medicine(
      id: i + 1,
      name: 'Product ${i + 1}',
      drugName: 'Drug ${i + 1}',
      category: 'Tablets',
      price: 5.0 + i,
      stock: 50 + i,
      stockWarningLimit: 10,
      barcode: '2000000000${i.toString().padLeft(2, '0')}',
      isActive: true,
    ),
  );
}

void main() {
  Future<void> pumpInventory(
    WidgetTester tester,
    _FakeMedicineService service, {
    Size size = const Size(1400, 700),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: Scaffold(
          body: MedicineScreen(medicineService: service),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> doubleTapProduct(WidgetTester tester, String name) async {
    final target = find.text(name);
    expect(target, findsOneWidget);
    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('freezes table header when scrolling down', (tester) async {
    final service = _FakeMedicineService(_buildTestMedicines());
    await pumpInventory(tester, service);

    final headerFinder = find.text('Brand Name');
    expect(headerFinder, findsOneWidget);
    final headerTopBefore = tester.getTopLeft(headerFinder);

    final firstRowTopBefore = tester.getTopLeft(find.text('Product 1'));

    // Scroll down in the vertical ListView inside the table body
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();

    // Header stays frozen at the exact same Y coordinate
    final headerTopAfter = tester.getTopLeft(headerFinder);
    expect(headerTopAfter.dy, equals(headerTopBefore.dy));

    // Meanwhile the body actually scrolled
    expect(
      find.text('Product 1').evaluate().isEmpty ||
          tester.getTopLeft(find.text('Product 1')).dy < firstRowTopBefore.dy,
      isTrue,
    );
  });

  testWidgets('keeps header aligned on narrow viewport horizontal scroll',
      (tester) async {
    final service = _FakeMedicineService(_buildTestMedicines());
    await pumpInventory(tester, service, size: const Size(1150, 700));

    final brandBefore = tester.getTopLeft(find.text('Brand Name')).dx;
    final rowBefore = tester.getTopLeft(find.text('Product 1')).dx;
    expect(brandBefore, equals(rowBefore));

    // Scroll horizontally in the table body
    await tester.drag(find.byType(ListView), const Offset(-200, 0));
    await tester.pumpAndSettle();

    final brandAfter = tester.getTopLeft(find.text('Brand Name')).dx;
    final rowAfter = tester.getTopLeft(find.text('Product 1')).dx;
    expect(brandAfter, lessThan(brandBefore));
    expect(brandAfter, equals(rowAfter));
  });

  testWidgets(
      'double clicking a product shows Edit, Label Print, Restock, and Deactivate actions',
      (tester) async {
    final service = _FakeMedicineService(_buildTestMedicines());
    await pumpInventory(tester, service);

    await doubleTapProduct(tester, 'Product 1');

    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Label Print'), findsOneWidget);
    expect(find.text('Restock'), findsOneWidget);
    expect(find.text('Deactivate'), findsOneWidget);

    // Clicking Restock opens the Restock dialog
    await tester.tap(find.text('Restock'));
    await tester.pumpAndSettle();
    expect(find.text('Restock — Product 1'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Double click again and choose Label Print
    await doubleTapProduct(tester, 'Product 1');
    await tester.tap(find.text('Label Print'));
    await tester.pumpAndSettle();
    expect(find.byType(LabelDesignScreen), findsOneWidget);
    expect(find.text('Label Settings'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pumpAndSettle();

    // Double click again and choose Edit
    await doubleTapProduct(tester, 'Product 1');
    await tester.tap(find.text('Edit'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Edit Product'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Double click again and choose Deactivate
    await doubleTapProduct(tester, 'Product 1');
    await tester.tap(find.text('Deactivate'));
    await tester.pumpAndSettle();
    expect(find.text('Deactivate Medicine'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Deactivate'));
    await tester.pumpAndSettle();

    expect(service.deactivatedIds, contains(1));
    expect(find.text('Product 1'), findsNothing);

    // Switch to Deactivated view and double click to Activate
    await tester.tap(find.text('Deactivated'));
    await tester.pumpAndSettle();
    expect(find.text('Product 1'), findsOneWidget);

    await doubleTapProduct(tester, 'Product 1');
    expect(find.text('Activate'), findsOneWidget);
    await tester.tap(find.text('Activate'));
    await tester.pumpAndSettle();
    expect(find.text('Activate Product'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Activate'));
    await tester.pumpAndSettle();

    expect(service.activatedIds, contains(1));
    expect(find.text('Product 1'), findsNothing);
  });

  testWidgets('paginates 120 products and shows full SQL summary totals',
      (tester) async {
    final service = _FakeMedicineService(_buildTestMedicines(120));
    await pumpInventory(tester, service);

    // Page 1 shows 50 items out of 120, while footer shows full total (120)
    expect(find.text('Showing 1–50 of 120 products'), findsOneWidget);
    expect(find.text('Page 1 of 3'), findsOneWidget);
    expect(find.text('120'), findsOneWidget);
    expect(find.text('Product 1'), findsOneWidget);
    expect(find.text('Product 51'), findsNothing);

    // Navigate to next page
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();

    expect(find.text('Showing 51–100 of 120 products'), findsOneWidget);
    expect(find.text('Page 2 of 3'), findsOneWidget);
    expect(find.text('Product 51'), findsOneWidget);
    expect(find.text('Product 1'), findsNothing);

    // Navigate to last page
    await tester.tap(find.byTooltip('Last page'));
    await tester.pumpAndSettle();

    expect(find.text('Showing 101–120 of 120 products'), findsOneWidget);
    expect(find.text('Page 3 of 3'), findsOneWidget);
    expect(find.text('Product 101'), findsOneWidget);
  });

  testWidgets('debounces search input and resets to page 1', (tester) async {
    final service = _FakeMedicineService(_buildTestMedicines(120));
    await pumpInventory(tester, service);
    service.pageQueries.clear();

    // Move to page 2 first
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 3'), findsOneWidget);
    service.pageQueries.clear();

    // Rapid typing should not query immediately before 300ms debounce
    final searchField = find.byType(TextField).first;
    await tester.enterText(searchField, 'Product 10');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(searchField, 'Product 100');
    await tester.pump(const Duration(milliseconds: 100));
    expect(service.pageQueries, isEmpty);

    // After debounce elapses, only the latest query runs on page 1
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(service.pageQueries, equals(['Product 100']));
    expect(find.text('Showing 1–1 of 1 products'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ListView),
        matching: find.text('Product 100'),
      ),
      findsOneWidget,
    );
  });
}
