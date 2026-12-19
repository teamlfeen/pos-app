import 'dart:convert';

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
Future<(AppState, List<Map<String, dynamic>>)> _pump(WidgetTester t, {bool? tables = false}) async {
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
  app.register = Register(id: 5, code: 'R1', name: 'صندوق 1', branch: Branch(1, 'B1', 'الفرع'), location: null, isOpen: true, restaurant: true);
  await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: TabletPosScreen())));
  await t.pumpAndSettle();
  return (app, sent);
}

void main() {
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
}
