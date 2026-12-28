import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/models.dart';
import 'package:sabeel_staff/screens/tables.dart';

/// تكرار الخيار بعدد (TAS-3640): بكج 6 حبات يوزّع على النكهات بأزرار + و−
Product _box() => Product.fromJson({
      'id': 7,
      'sku': 'CK6',
      'name': 'بكج كوكيز 6 حبات',
      'price': 60,
      'vat_rate': 15,
      'modifiers': [
        {
          'id': 3,
          'name': 'اختر النكهات',
          'min': 6,
          'max': 6,
          'allow_qty': true,
          'options': [
            {'id': 11, 'name': 'كلاسيك', 'price': 0},
            {'id': 12, 'name': 'ماربل', 'price': 1, 'max_qty': 3},
          ],
        },
      ],
    });

void main() {
  test('reads allow_qty and max_qty, and a repeat group is not single choice', () {
    final g = _box().modifiers.single;
    expect(g.allowQty, isTrue);
    expect(g.single, isFalse);
    expect(g.options[1].maxQty, 3);
    expect(g.options[0].maxQty, isNull);
  });

  test('a saved line spreads a repeated option by its qty and shows «ماربل ×3»', () {
    final mods = orderMods([
      {'id': 11, 'name': 'كلاسيك', 'price': 0, 'qty': 3},
      {'id': 12, 'name': 'ماربل', 'price': 3, 'qty': 3},
    ]);
    expect(mods.map((m) => m.id), [11, 11, 11, 12, 12, 12]);
    expect(mods.last.price, 1);
    final l = OrderLine(productId: 7, name: 'بكج', unitPrice: 60, mods: mods);
    expect(l.total, 63);
    expect(l.modsLabel, 'كلاسيك ×3، ماربل ×3');
    expect(orderMods([
      {'id': 5, 'name': 'جبن', 'price': 2},
    ]).single.price, 2);
  });

  testWidgets('the counter blocks adding until 6 are chosen and each option keeps its own limit', (t) async {
    t.view.physicalSize = const Size(900, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    OrderLine? got;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () async => got = await showModalBottomSheet<OrderLine>(context: context, isScrollControlled: true, builder: (_) => ModifiersSheet(product: _box())),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('اخترت 0 من 6'), findsOneWidget);

    final plus = find.byIcon(Icons.add_rounded);
    // ماربل حتى 3 فقط
    for (var i = 0; i < 4; i++) {
      await t.tap(plus.at(1), warnIfMissed: false);
      await t.pump();
    }
    expect(find.text('اخترت 3 من 6'), findsOneWidget);
    // كلاسيك 2: المجموع 5، والإضافة ممنوعة
    await t.tap(plus.at(0));
    await t.tap(plus.at(0));
    await t.pump();
    expect(find.text('اخترت 5 من 6'), findsOneWidget);
    await t.tap(find.textContaining('إضافة ·'));
    await t.pumpAndSettle();
    expect(got, isNull);

    await t.tap(plus.at(0));
    await t.pump();
    expect(find.text('اخترت 6 من 6'), findsOneWidget);
    // عند 6 تتعطل كل أزرار + (عدا زر كمية الصنف في الأسفل)
    expect(t.widget<IconButton>(find.ancestor(of: plus.at(0), matching: find.byType(IconButton))).onPressed, isNull);
    await t.tap(find.textContaining('إضافة ·'));
    await t.pumpAndSettle();
    expect(got!.mods.map((m) => m.id), [11, 11, 11, 12, 12, 12]);
    expect(got!.total, 63);
  });
}
