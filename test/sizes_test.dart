import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/l10n.dart';
import 'package:sabeel_staff/models.dart';

// أحجام الصنف (TAS-3404): متغيرات بخيار واحد تأتي من الخادم بعلَم sizes، ولكل حجم اسمه بالإنجليزية وإضافاته
void main() {
  Map<String, dynamic> size(int id, String ar, String en, num price) => {
        'id': id, 'sku': 'B-$id', 'name': 'برجر — $ar', 'type': 'made', 'unit': 'حبة', 'price': price, 'vat_rate': 15, 'parent_id': 1,
        'variant': {'الحجم': ar}, 'variant_en': en, 'barcodes': [], 'units': [],
        'modifiers': [
          {'id': 9, 'name': 'الإضافات', 'min': 1, 'max': 2, 'options': [{'id': 91, 'name': 'جبن', 'price': 4, 'default': false}]},
        ],
      };

  test('الأحجام بأسمائها وأسعارها وإضافاتها، والاسم الإنجليزي في الواجهة الإنجليزية', () {
    final set = VariantSet.fromJson({
      'parent': {'id': 1, 'key': 'k', 'name': 'برجر', 'options': [{'name': 'الحجم', 'values': ['عادي', 'كبير']}], 'sizes': true},
      'data': [size(2, 'عادي', 'Regular', 20), size(3, 'كبير', 'Large', 30)],
    });
    expect(set.sizes, isTrue);
    expect(set.variants.map((v) => v.variantShown), ['عادي', 'كبير']);
    expect(set.variants.last.price, 30);
    expect(set.variants.last.modifiers.single.min, 1);
    L10n.code = 'en';
    expect(set.variants.map((v) => v.variantShown), ['Regular', 'Large']);
    L10n.code = 'ar';
  });
}
