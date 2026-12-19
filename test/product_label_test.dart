import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/models.dart';

// BUG-4255: «خدمة» للخدمات فقط، فلا يُوسم بها الطبق المحضّر ولا الطقم
void main() {
  Product of(String type) => Product.fromJson({'id': 1, 'sku': '5001', 'name': 'برجر لحم', 'type': type, 'unit': 'حبة', 'price': 32, 'vat_rate': 15});

  test('a no-stock item is labelled by its type', () {
    expect(of('service').noStockLabel, 'خدمة');
    expect(of('digital').noStockLabel, 'منتج رقمي');
    expect(of('made').noStockLabel, isNull);
    expect(of('bundle').noStockLabel, isNull);
  });
}
