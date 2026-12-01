import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/models/medicine.dart';

void main() {
  group('Medicine.fromMap', () {
    Map<String, dynamic> baseRow(Object? isActive) => {
          'id': '7',
          'name': 'Panadol',
          'drug_name': 'Paracetamol',
          'category': 'Tablets',
          'price': '15.00',
          'stock': '50',
          'stock_warning_limit': '10',
          'is_active': isActive,
        };

    test('parses string and native is_active values from MySQL', () {
      expect(Medicine.fromMap(baseRow('1')).isActive, isTrue);
      expect(Medicine.fromMap(baseRow('true')).isActive, isTrue);
      expect(Medicine.fromMap(baseRow('TRUE')).isActive, isTrue);
      expect(Medicine.fromMap(baseRow(1)).isActive, isTrue);
      expect(Medicine.fromMap(baseRow(true)).isActive, isTrue);

      expect(Medicine.fromMap(baseRow('0')).isActive, isFalse);
      expect(Medicine.fromMap(baseRow('false')).isActive, isFalse);
      expect(Medicine.fromMap(baseRow(0)).isActive, isFalse);
      expect(Medicine.fromMap(baseRow(false)).isActive, isFalse);
      expect(Medicine.fromMap(baseRow(null)).isActive, isFalse);
    });
  });
}
