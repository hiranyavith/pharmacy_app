import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/models/bill.dart';

void main() {
  group('Bill & EditedBill models', () {
    test('Bill.fromMap parses editCount and lastEditedAt', () {
      final bill = Bill.fromMap({
        'id': '12',
        'invoice_no': '20261129-0001',
        'subtotal': '500.00',
        'discount': '10',
        'discount_type': 'percent',
        'total': '450.00',
        'created_at': '2026-11-29 10:00:00',
        'edit_count': '2',
        'last_edited_at': '2026-11-29 14:30:00',
      });

      expect(bill.id, 12);
      expect(bill.invoiceNo, '20261129-0001');
      expect(bill.isEdited, isTrue);
      expect(bill.editCount, 2);
      expect(bill.lastEditedAt, DateTime(2026, 11, 29, 14, 30, 0));
      expect(bill.discountType, DiscountType.percent);
      expect(bill.discountAmount, 50.0);
    });

    test('EditedBill.fromMap & EditedBillItem.fromMap compute diff properly', () {
      final edit = EditedBill.fromMap({
        'id': '5',
        'bill_id': '12',
        'invoice_no': '20261129-0001',
        'edit_number': '1',
        'old_subtotal': '500.00',
        'old_discount': '0.00',
        'old_discount_type': 'rs',
        'old_total': '500.00',
        'new_subtotal': '400.00',
        'new_discount': '10',
        'new_discount_type': 'percent',
        'new_total': '360.00',
        'edit_reason': 'Returned 1 strip',
        'edited_by': 'admin',
        'edited_at': '2026-11-29 14:30:00',
      });

      final beforeItem = EditedBillItem.fromMap({
        'id': '1',
        'edited_bill_id': '5',
        'snapshot_type': 'before',
        'medicine_id': '3',
        'med_name': 'Paracetamol 500mg',
        'drug_name': 'Paracetamol',
        'quantity': '5',
        'unit_price': '100.00',
        'line_total': '500.00',
        'mrp': '100.00',
      });

      edit.beforeItems = [beforeItem];

      expect(edit.editNumber, 1);
      expect(edit.oldDiscountAmount, 0.0);
      expect(edit.newDiscountAmount, 40.0);
      expect(edit.totalDiff, -140.0);
      expect(edit.editReason, 'Returned 1 strip');
      expect(edit.editedBy, 'admin');
      expect(edit.beforeItems.length, 1);
      expect(edit.beforeItems.first.medName, 'Paracetamol 500mg');
    });
  });
}
