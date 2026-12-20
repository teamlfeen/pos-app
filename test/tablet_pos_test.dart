import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/models.dart';
import 'package:sabeel_staff/screens/tablet_pos.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

/// الكاشير اللوحي (TAS-3624) على شاشة 1280×800 لمقهى بلا طاولات، والخادم بديل يسجّل الطلبات
/// [online] false = الشبكة مقطوعة (الطلب لا يصل الخادم)
bool online = true;

Future<(AppState, List<Map<String, dynamic>>)> _pump(WidgetTester t, {bool? tables = false, List<String>? services}) async {
  online = true;
  t.view.physicalSize = const Size(1280, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({'token': 't', 'tabletTables': ?tables});
  final sent = <Map<String, dynamic>>[];
  final app = AppState(
    await SharedPreferences.getInstance(),
    defaultServer: 'https://pos.test',
    client: MockClient((req) async {
      final p = req.url.path;
      if (!online) throw const SocketException('offline');
      if (req.method == 'POST') sent.add({'path': p, ...jsonDecode(req.body) as Map<String, dynamic>});
      return switch (p) {
        '/api/v1/categories' => _json({
            'data': [
              {'id': 1, 'name': 'قهوة'},
            ],
          }),
        '/api/v1/restaurant' => _json({
            'data': {'enabled': true, 'tables': [], 'orders': [], 'sold_out': [2]},
          }),
        '/api/v1/products' => _json({
            'data': [
              {'id': 1, 'name': 'لاتيه', 'price': 15},
              {'id': 2, 'name': 'كرواسون', 'price': 9},
            ],
            'meta': {'current_page': 1, 'last_page': 1, 'total': 2},
          }),
        '/api/v1/pos/total' => _json({
            'data': {'total': 30, 'vat': 3.91, 'terminals': []},
          }),
        '/api/v1/pos/sales' => _json({
            'id': 9,
            'key': 'k',
            'number': 'INV-00009',
            'total': 30,
            'change_due': 20,
            'restaurant': {'number': 17, 'service': 'takeaway'},
            'kitchen_keys': [],
            'kitchen_print': 'device',
          }, 201),
        '/api/v1/auth/switch' => jsonDecode(req.body)['pin'] == '4321'
            ? _json({
                'access_token': 'a2',
                'refresh_token': 'r2',
                'user': {'id': 2, 'name': 'نورة', 'email': 'n@x.test', 'permissions': ['sell'], 'establishment': {'name': 'مقهى'}, 'branches': []},
              })
            : _json({'message': 'الرمز غير صحيح.', 'errors': {'pin': ['الرمز غير صحيح.']}}, 422),
        '/api/v1/registers' => _json({
            'data': [
              {'id': 5, 'code': 'R1', 'name': 'صندوق 1', 'branch': {'id': 1, 'name': 'الفرع'}, 'is_open': true, 'restaurant': true},
            ],
          }),
        _ => _json({'data': []}),
      };
    }),
  );
  app.user = User.fromJson({
    'id': 1,
    'name': 'سالم',
    'email': 's@x.test',
    'permissions': ['sell'],
    'establishment': {'name': 'مقهى'},
    'branches': [],
  });
  app.register = Register(id: 5, code: 'R1', name: 'صندوق 1', branch: Branch(1, 'B1', 'الفرع'), location: null, isOpen: true, restaurant: true, services: services ?? const ['takeaway', 'dine_in']);
  await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: TabletPosScreen())));
  await t.pumpAndSettle();
  return (app, sent);
}

void main() {
  test('أنواع الطلب من الخادم، وخادم قديم بلا services يبقى سفري ومحلي', () {
    final base = {'id': 5, 'code': 'R1', 'name': 'صندوق 1', 'branch': {'id': 1, 'name': 'الفرع'}, 'is_open': true, 'restaurant': true};
    expect(Register.fromJson({...base, 'services': ['delivery', 'pickup']}).services, ['delivery', 'pickup']);
    expect(Register.fromJson(base).services, ['takeaway', 'dine_in']);
  });

  testWidgets('فرع سحابي (طلب حسن 20/12): أنواع الطلب كما في الويب، والتوصيل يطلب جوال الزبون أو عنوانه ويرسلهما مع الطلب', (t) async {
    final (_, sent) = await _pump(t, services: ['delivery', 'pickup']);
    expect(find.text('توصيل'), findsWidgets);
    expect(find.text('استلام'), findsWidgets);
    expect(find.text('سفري'), findsNothing);
    expect(find.text('محلي'), findsNothing);

    await t.tap(find.text('لاتيه'));
    await t.pump();
    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    expect(find.text('اكتب جوال الزبون أو عنوان التوصيل.'), findsOneWidget);
    expect(find.text('تأكيد الدفع'), findsNothing);

    await t.enterText(find.widgetWithText(TextField, 'الجوال'), '0500000001');
    await t.enterText(find.widgetWithText(TextField, 'عنوان التوصيل'), 'حي النرجس');
    await t.pump(const Duration(seconds: 3)); // يختفي التنبيه السابق
    await t.pumpAndSettle();
    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, '50');
    await t.tap(find.text('تأكيد الدفع'));
    await t.pumpAndSettle();
    final sale = sent.firstWhere((s) => s['path'] == '/api/v1/pos/sales');
    expect(sale['restaurant']['service'], 'delivery');
    expect(sale['restaurant']['delivery'], {'phone': '0500000001', 'address': 'حي النرجس'});
  });

  testWidgets('المقهى: الأصناف بصورها، والنافد معطّل، والدفع نقدًا يغلق طلب السفري ويعرض رقمه للنداء والباقي', (t) async {
    final (_, sent) = await _pump(t);
    expect(find.text('لاتيه'), findsOneWidget);
    expect(find.text('نفد'), findsOneWidget);
    expect(find.text('الطاولات'), findsNothing); // محل بلا طاولات

    await t.tap(find.text('لاتيه'));
    await t.tap(find.text('لاتيه'));
    await t.tap(find.text('كرواسون')); // نافد: لا يُضاف
    await t.pump();
    expect(find.text('2'), findsWidgets);

    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    expect(find.text('لا يوجد جهاز شبكة في هذا الفرع، فالدفع نقدًا.'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, '50');
    await t.tap(find.text('تأكيد الدفع'));
    await t.pumpAndSettle();

    final sale = sent.firstWhere((s) => s['path'] == '/api/v1/pos/sales');
    expect(sale['items'], [
      {'product_id': 1, 'quantity': 2.0, 'modifiers': []},
    ]);
    expect(sale['restaurant'], {
      'service': 'takeaway',
      'items': [
        {'product_id': 1, 'quantity': 2.0, 'modifiers': []},
      ],
    });
    expect(sale['payments'], [
      {'method': 'cash', 'amount': 50.0},
    ]);
    expect(find.text('17'), findsOneWidget);
    expect(find.text('رقم الطلب'), findsOneWidget);

    await t.tap(find.text('طلب جديد'));
    await t.pumpAndSettle();
    expect(find.text('الطلب فارغ'), findsOneWidget);
  });

  testWidgets('أول تشغيل يسأل عن نوع المحل ويحفظه على الجهاز', (t) async {
    final (app, _) = await _pump(t, tables: null);
    expect(find.text('إعداد الكاشير على هذا الجهاز'), findsOneWidget);
    await t.tap(find.text('مع طاولات'));
    await t.pump();
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(app.tabletTables, isTrue);
    expect(find.text('الطاولات'), findsOneWidget);
  });

  testWidgets('فرع بلا «محلي» (مطبخ سحابي) لا يسأل عن الطاولات ولا يعرض زرها حتى لو ضُبط الجهاز بطاولات', (t) async {
    await _pump(t, tables: null, services: ['delivery']);
    expect(find.text('إعداد الكاشير على هذا الجهاز'), findsNothing);
    expect(find.text('الطاولات'), findsNothing);
  });

  testWidgets('جهاز مضبوط «مع طاولات» على فرع سحابي: لا زر طاولات', (t) async {
    await _pump(t, tables: true, services: ['delivery', 'pickup']);
    expect(find.text('الطاولات'), findsNothing);
  });

  testWidgets('أربعة أنواع طلب في عمود السلة: كل اسم كامل غير مقصوص، وبلا أيقونات', (t) async {
    await _pump(t, tables: false, services: ['dine_in', 'takeaway', 'pickup', 'delivery']);
    for (final l in ['محلي', 'سفري', 'استلام', 'توصيل']) {
      final f = find.descendant(of: find.byType(SegmentedButton<String>), matching: find.text(l));
      final tp = TextPainter(text: TextSpan(text: l, style: DefaultTextStyle.of(t.element(f)).style.merge(t.widget<Text>(f).style)), textDirection: TextDirection.rtl)..layout();
      expect(t.getSize(f).width, greaterThanOrEqualTo(tp.width - 0.5), reason: l);
    }
    expect(find.byIcon(Icons.takeout_dining_outlined), findsNothing);
  });

  testWidgets('القفل: رمز خاطئ يُرفض، ورمز موظف آخر يبدّل المستخدم على الصندوق نفسه', (t) async {
    final (app, sent) = await _pump(t);
    await t.tap(find.text('سالم'));
    await t.pumpAndSettle();
    expect(app.tabletLocked, isTrue);
    expect(find.text('أدخل رمزك للمتابعة'), findsOneWidget);

    for (final k in ['1', '1', '1', '1']) {
      await t.tap(find.text(k).last);
    }
    await t.tap(find.byIcon(Icons.arrow_forward_rounded));
    await t.pumpAndSettle();
    expect(find.text('الرمز غير صحيح.'), findsOneWidget);
    expect(app.tabletLocked, isTrue);

    for (final k in ['4', '3', '2', '1']) {
      await t.tap(find.text(k).last);
    }
    await t.tap(find.byIcon(Icons.arrow_forward_rounded));
    await t.pumpAndSettle();
    expect(sent.where((s) => s['path'] == '/api/v1/auth/switch').last, {'path': '/api/v1/auth/switch', 'pin': '4321', 'cash_register_id': 5});
    expect(app.tabletLocked, isFalse);
    expect(app.user!.name, 'نورة');
    expect(app.register!.id, 5);
    expect(find.text('نورة'), findsOneWidget);
  });

  testWidgets('دون اتصال: القائمة من الجهاز، والبيع نقدًا يُحفظ بوقته ثم يُرسل عند عودة الاتصال', (t) async {
    final (app, sent) = await _pump(t);
    online = false;
    await t.tap(find.text('قهوة')); // تصنيف لم يُحمَّل من قبل: لا نسخة له
    await t.pumpAndSettle();
    await t.tap(find.text('الكل'));
    await t.pumpAndSettle();
    expect(find.text('لاتيه'), findsOneWidget);
    expect(find.text('دون اتصال'), findsOneWidget);

    await t.tap(find.text('لاتيه'));
    await t.pump();
    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    expect(find.textContaining('لا يوجد اتصال'), findsOneWidget);
    await t.tap(find.text('تأكيد الدفع'));
    await t.pumpAndSettle();
    expect(find.text('حُفظ البيع على الجهاز'), findsOneWidget);
    expect(app.offlineSales.count, 1);
    expect(app.offlineSales.pending.first['total'], 15);
    await t.tap(find.text('طلب جديد'));
    await t.pumpAndSettle();
    expect(find.text('1 بانتظار المزامنة'), findsOneWidget);

    online = true;
    expect(await app.offlineSales.sync(), 1);
    await t.pump();
    final sale = sent.lastWhere((s) => s['path'] == '/api/v1/pos/sales');
    expect(sale['offline_at'], isNotNull);
    expect(sale['payments'], [
      {'method': 'cash', 'amount': 15.0},
    ]);
    expect(app.offlineSales.count, 0);
    expect(find.text('1 بانتظار المزامنة'), findsNothing);
  });
}
