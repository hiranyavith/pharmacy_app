// lib/services/billing_service.dart
import '../db/db_helper.dart';
import '../models/bill.dart';
import 'medicine_service.dart';

class BillingService {
  final _db = DBHelper.instance;
  final _med = MedicineService();

  // ── Daily-resetting invoice number  INV-YYYYMMDD-0001 ────────────────────
  Future<String> _generateInvoiceNo() async {
    final now = DateTime.now();
    final datePart =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final rows = await _db.query(
      '''SELECT CAST(SUBSTRING_INDEX(invoice_no,'-',-1) AS UNSIGNED) AS seq
         FROM   bills
         WHERE  invoice_no LIKE :p0
         ORDER  BY seq DESC LIMIT 1''',
      ['$datePart-%'],
    );
    final lastSeq = rows.isNotEmpty
        ? (int.tryParse(rows.first['seq']?.toString() ?? '0') ?? 0)
        : 0;
    return '$datePart-${(lastSeq + 1).toString().padLeft(4, '0')}';
  }

  ({double subtotal, double total}) _computeTotals(
    List<CartItem> cart,
    double discount,
    DiscountType discountType,
  ) {
    final subtotal = cart.fold(0.0, (s, i) => s + i.lineTotal);
    final discountAmount = discountType == DiscountType.percent
        ? (subtotal * discount / 100).clamp(0, subtotal)
        : discount.clamp(0, subtotal);
    final total = (subtotal - discountAmount).clamp(0, double.infinity).toDouble();
    return (subtotal: subtotal, total: total);
  }

  // ── Create bill from cart ─────────────────────────────────────────────────
  Future<Bill> createBill(
    List<CartItem> cart, {
    double discount = 0,
    DiscountType discountType = DiscountType.rs,
    double given = 0,
    double change = 0,
    PaymentType paymentType = PaymentType.cash,
    String customerName = '',
  }) async {
    final invoiceNo = await _generateInvoiceNo();
    final totals = _computeTotals(cart, discount, discountType);
    final subtotal = totals.subtotal;
    final total = totals.total;
    change = given > 0 ? (given - total).clamp(0, double.infinity) : 0.0;
    final paymentStr = paymentType == PaymentType.card ? 'card' : 'cash';
    final discountStr = discountType == DiscountType.percent ? 'percent' : 'rs';
    final res = await _db.execute(
      '''INSERT INTO bills
           (invoice_no,subtotal,discount,discount_type,total,given_price,change_price,
            payment_type,customer_name)
         VALUES (:p0,:p1,:p2,:p3,:p4,:p5,:p6,:p7,:p8)''',
      [
        invoiceNo,
        subtotal,
        discount,
        discountStr,
        total,
        given,
        change,
        paymentStr,
        customerName.trim()
      ],
    );
    final billId = res.lastInsertID.toInt();

    // ── Insert line items ─────────────────────────────────────────────────
    // mrp = original medicine list price; unit_price = what the cashier charged
    for (final item in cart) {
      final unitPrice = item.effectivePrice; // may differ from medicine.price
      final mrp = item.medicine.price;
      final lineTotal = unitPrice * item.quantity;
      final isCustom = item.medicine.id == null || item.medicine.id! < 0;
      await _db.execute(
        '''INSERT INTO bill_items
             (bill_id,medicine_id,med_name,drug_name,quantity,unit_price,line_total,mrp)
           VALUES (:p0,:p1,:p2,:p3,:p4,:p5,:p6,:p7)''',
        [
          billId,
          isCustom ? null : item.medicine.id,
          item.medicine.name,
          item.medicine.drugName.isEmpty ? null : item.medicine.drugName,
          item.quantity,
          unitPrice,
          lineTotal,
          mrp
        ],
      );
      if (!isCustom) {
        await _med.reduceStock(item.medicine.id!, item.quantity);
      }
    }

    return Bill(
      id: billId,
      invoiceNo: invoiceNo,
      subtotal: subtotal,
      discount: discount,
      discountType: discountType,
      total: total,
      given: given,
      change: change,
      paymentType: paymentType,
      customerName: customerName.trim(),
      createdAt: DateTime.now(),
      items: cart.map((c) {
        final isCustom = c.medicine.id == null || c.medicine.id! < 0;
        return BillItem(
          id: 0,
          billId: billId,
          medicineId: isCustom ? null : c.medicine.id,
          medName: c.medicine.name,
          drugName: c.medicine.drugName,
          quantity: c.quantity,
          unitPrice: c.effectivePrice,
          mrp: c.medicine.price,
        );
      }).toList(),
    );
  }

  // ── Get all bills ─────────────────────────────────────────────────────────
  Future<List<Bill>> getAllBills() async {
    final rows =
        await _db.query('SELECT * FROM bills ORDER BY created_at DESC');
    return rows.map(Bill.fromMap).toList();
  }

  Future<String> getFullBillValue() async {
    final rows =
        await _db.query('SELECT SUM(subtotal) AS total_value FROM bills');
    return rows.isNotEmpty ? rows.first['total_value'].toString() : '0.00';
  }

  // ── Search bills ──────────────────────────────────────────────────────────
  Future<List<Bill>> searchBills(String q) async {
    final rows = await _db.query(
      '''SELECT * FROM bills
         WHERE invoice_no LIKE :p0 OR CAST(created_at AS CHAR)=:p1
         ORDER BY created_at DESC''',
      ['%$q%', q],
    );
    return rows.map(Bill.fromMap).toList();
  }

  // ── Get items for one bill ────────────────────────────────────────────────
  Future<List<BillItem>> getBillItems(int billId) async {
    final rows =
        await _db.query('SELECT * FROM bill_items WHERE bill_id=:p0', [billId]);
    return rows.map(BillItem.fromMap).toList();
  }

  Future<double> getTodaySales() async {
    final now = DateTime.now();
    final todayStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final rows = await _db.query(
      '''SELECT SUM(total) AS today_total 
         FROM bills 
         WHERE DATE(created_at) = :p0''',
      [todayStr],
    );

    if (rows.isNotEmpty && rows.first['today_total'] != null) {
      return double.tryParse(rows.first['today_total'].toString()) ?? 0.0;
    }
    return 0.0;
  }

  Future<double> getMonthlySales() async {
    final now = DateTime.now();
    final monthStr = '${now.year}-${now.month.toString().padLeft(2, '0')}';

    final rows = await _db.query(
      '''SELECT SUM(total) AS monthly_total 
         FROM bills 
         WHERE DATE_FORMAT(created_at, '%Y-%m') = :p0''',
      [monthStr],
    );

    if (rows.isNotEmpty && rows.first['monthly_total'] != null) {
      return double.tryParse(rows.first['monthly_total'].toString()) ?? 0.0;
    }
    return 0.0;
  }

  // ── Update existing bill ──────────────────────────────────────────────────
  Future<void> updateBill(Bill bill) async {
    final oldItems = await getBillItems(bill.id);
    final newItemById = {
      for (final n in bill.items) n.id: n
    }; // ← keyed by row id, not medicineId

    for (final old in oldItems) {
      if (old.medicineId == null) continue; // custom items never touch stock

      final newItem = newItemById[old.id];
      if (newItem == null) {
        await _med.restoreStock(old.medicineId!, old.quantity);
      } else {
        final diff = newItem.quantity - old.quantity;
        if (diff > 0) await _med.reduceStock(old.medicineId!, diff);
        if (diff < 0) await _med.restoreStock(old.medicineId!, diff.abs());
      }
    }

    final subtotal =
        bill.items.fold(0.0, (s, i) => s + i.unitPrice * i.quantity);
    final total = subtotal - bill.discount;

    await _db.execute('DELETE FROM bill_items WHERE bill_id=:p0', [bill.id]);

    for (final item in bill.items) {
      await _db.execute(
        '''INSERT INTO bill_items
             (bill_id,medicine_id,med_name,drug_name,quantity,unit_price,line_total,mrp)
           VALUES (:p0,:p1,:p2,:p3,:p4,:p5,:p6,:p7)''',
        [
          bill.id,
          item.medicineId, // NULL for custom items — column must allow NULL
          item.medName,
          item.drugName.isEmpty ? null : item.drugName,
          item.quantity,
          item.unitPrice,
          item.lineTotal,
          item.mrp
        ],
      );
    }

    await _db.execute(
      'UPDATE bills SET subtotal=:p0,discount=:p1,total=:p2 WHERE id=:p3',
      [subtotal, bill.discount, total, bill.id],
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // HELD BILLS (park / resume bills)
  // ═══════════════════════════════════════════════════════════════════════════

  /// Places the current cart on hold in `held_bills` + `held_bill_items`
  /// without deducting stock or generating a final invoice number.
  Future<HeldBill> holdBill(
    List<CartItem> cart, {
    String holdLabel = '',
    double discount = 0,
    DiscountType discountType = DiscountType.rs,
    double cashGiven = 0,
    PaymentType paymentType = PaymentType.cash,
    String customerName = '',
  }) async {
    final totals = _computeTotals(cart, discount, discountType);
    final paymentStr = paymentType == PaymentType.card ? 'card' : 'cash';
    final discountStr = discountType == DiscountType.percent ? 'percent' : 'rs';
    final trimmedCustomer = customerName.trim();
    final trimmedLabel = holdLabel.trim().isNotEmpty
        ? holdLabel.trim()
        : (trimmedCustomer.isNotEmpty ? trimmedCustomer : 'Held Bill');

    final res = await _db.execute(
      '''INSERT INTO held_bills
           (hold_label,customer_name,subtotal,discount,discount_type,
            total,payment_type,cash_given,item_count)
         VALUES (:p0,:p1,:p2,:p3,:p4,:p5,:p6,:p7,:p8)''',
      [
        trimmedLabel,
        trimmedCustomer,
        totals.subtotal,
        discount,
        discountStr,
        totals.total,
        paymentStr,
        cashGiven,
        cart.length,
      ],
    );
    final heldBillId = res.lastInsertID.toInt();

    final items = <HeldBillItem>[];
    for (final item in cart) {
      final unitPrice = item.effectivePrice;
      final mrp = item.medicine.price;
      final isCustom = item.medicine.id == null || item.medicine.id! < 0;
      await _db.execute(
        '''INSERT INTO held_bill_items
             (held_bill_id,medicine_id,med_name,drug_name,quantity,unit_price,mrp)
           VALUES (:p0,:p1,:p2,:p3,:p4,:p5,:p6)''',
        [
          heldBillId,
          isCustom ? null : item.medicine.id,
          item.medicine.name,
          item.medicine.drugName.isEmpty ? null : item.medicine.drugName,
          item.quantity,
          unitPrice,
          mrp,
        ],
      );
      items.add(HeldBillItem(
        id: 0,
        heldBillId: heldBillId,
        medicineId: isCustom ? null : item.medicine.id,
        medName: item.medicine.name,
        drugName: item.medicine.drugName,
        quantity: item.quantity,
        unitPrice: unitPrice,
        mrp: mrp,
      ));
    }

    return HeldBill(
      id: heldBillId,
      holdLabel: trimmedLabel,
      customerName: trimmedCustomer,
      subtotal: totals.subtotal,
      discount: discount,
      discountType: discountType,
      total: totals.total,
      paymentType: paymentType,
      cashGiven: cashGiven,
      itemCount: cart.length,
      createdAt: DateTime.now(),
      items: items,
    );
  }

  /// Returns all held bills (newest first) along with their line items.
  Future<List<HeldBill>> getHeldBills() async {
    final billRows =
        await _db.query('SELECT * FROM held_bills ORDER BY created_at DESC');
    if (billRows.isEmpty) return [];

    final bills = billRows.map(HeldBill.fromMap).toList();
    final ids = bills.map((b) => b.id).toList();
    final placeholders = List.generate(ids.length, (i) => ':p$i').join(',');
    final itemRows = await _db.query(
      'SELECT * FROM held_bill_items WHERE held_bill_id IN ($placeholders) ORDER BY id ASC',
      ids,
    );

    final itemsByBill = <int, List<HeldBillItem>>{};
    for (final row in itemRows) {
      final item = HeldBillItem.fromMap(row);
      itemsByBill.putIfAbsent(item.heldBillId, () => []).add(item);
    }

    for (final bill in bills) {
      bill.items = itemsByBill[bill.id] ?? [];
    }
    return bills;
  }

  /// Lightweight count of held bills for badge display.
  Future<int> getHeldBillCount() async {
    final rows = await _db.query('SELECT COUNT(*) AS cnt FROM held_bills');
    if (rows.isEmpty) return 0;
    return int.tryParse(rows.first['cnt']?.toString() ?? '0') ?? 0;
  }

  /// Deletes a held bill (cascade deletes its items).
  Future<void> deleteHeldBill(int heldBillId) async {
    await _db.execute('DELETE FROM held_bills WHERE id = :p0', [heldBillId]);
  }
}
