import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/models.dart';
import 'package:sabeel_staff/screens/shift.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _session() => {
      'key': 'x4xoa04hkw4ejalgzyia',
      'opened_at': '2026-12-21 03:10',
      'opened_by': 'حسن',
      'opening_cash': 100,
      'summary': {
        'opening_cash': 100,
        'expected_cash': 245,
        'sales': {'count': 3, 'total': 310, 'vat': 40.43},
        'returns': {'count': 0, 'total': 0},
        'methods': {
          'cash': {'in': 180, 'out': 35, 'net': 145},
        },
        'payments': [
          {'key': 'cash:', 'method': 'cash', 'label': 'نقد', 'sales': 180, 'refunds': 0, 'net': 180, 'count': 2},
          {'key': 'transfer:9', 'method': 'transfer', 'label': 'تابي', 'sales': 130, 'refunds': 0, 'net': 130, 'count': 1},
        ],
        'movements': [
          {'category': 'expense', 'label': 'مصروف', 'in': 0, 'out': 35, 'count': 1},
        ],
      },
      'terminals': [
        {'id': 3, 'name': 'مدى 1', 'tid': '6001', 'expected': 0},
      ],
    };

/// شاشة الوردية على تابلت 1280×800، والخادم بديل يسجّل طلبات الإغلاق والفتح
Future<List<Map<String, dynamic>>> _pump(WidgetTester t, {bool open = true, bool mustCount = false, Size size = const Size(1280, 800)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({'token': 't'});
  final sent = <Map<String, dynamic>>[];
  var isOpen = open;
  final app = AppState(
    await SharedPreferences.getInstance(),
    defaultServer: 'https://pos.test',
    client: MockClient((req) async {
      final p = req.url.path;
      if (req.method == 'POST') sent.add({'path': p, ...jsonDecode(req.body) as Map<String, dynamic>});
      return switch ((req.method, p)) {
        ('GET', '/api/v1/registers/5/session') => _json({
            'data': {
              'register': {'id': 5, 'key': 'r', 'name': 'صندوق 1'},
              'session': isOpen ? _session() : null,
              'can_open': true,
              'denominations': [500, 200, 100, 50, 20, 10, 5, 1, 2.0, 0.5, 0.25, 0.1, 0.05],
              'count_denominations': mustCount,
            },
          }),
        ('POST', '/api/v1/sessions/x4xoa04hkw4ejalgzyia/close') => () {
            isOpen = false;
            return _json({
              'data': {'key': 'x4xoa04hkw4ejalgzyia', 'number': 'Z-R1-00007', 'counted_cash': 600, 'expected_cash': 245, 'difference': 355, 'closed_at': '2026-12-21 05:00'},
            });
          }(),
        ('POST', '/api/v1/registers/5/session') => () {
            isOpen = true;
            return _json({'data': _session()}, 201);
          }(),
        ('GET', '/api/v1/registers') => _json({
            'data': [
              {'id': 5, 'code': 'R1', 'name': 'صندوق 1', 'branch': {'id': 1, 'name': 'الفرع'}, 'is_open': isOpen},
            ],
          }),
        _ => _json({'data': []}),
      };
    }),
  );
  app.user = User.fromJson({'id': 1, 'name': 'سالم', 'email': 's@x.test', 'permissions': ['sell', 'open-registers'], 'establishment': {'name': 'مقهى'}, 'branches': []});
  app.register = Register(id: 5, code: 'R1', name: 'صندوق 1', branch: Branch(1, 'B1', 'الفرع'), location: null, isOpen: open);
  await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: ShiftScreen())));
  await t.pumpAndSettle();
  return sent;
}

void main() {
  test('قيمة الفئة كما يقرؤها الخادم', () {
    expect(denomKey(500), '500');
    expect(denomKey(2.0), '2');
    expect(denomKey(0.5), '0.5');
    expect(denomKey(0.05), '0.05');
  });

  testWidgets('الملخص بطرق الدفع المستخدمة فعلًا وحركات الصندوق، والإغلاق بعدّ الفئات ومطابقة جهاز الشبكة', (t) async {
    final sent = await _pump(t);
    expect(find.text('نقد (2)'), findsOneWidget);
    expect(find.text('تابي (1)'), findsOneWidget);
    expect(find.text('شبكة (0)'), findsNothing);
    expect(find.text('مصروف (1)'), findsOneWidget);

    await t.tap(find.byKey(const Key('shift-close')));
    await t.pumpAndSettle();
    expect(find.text('إغلاق الوردية وطباعة التقرير'), findsOneWidget);
    await t.tap(find.byKey(const Key('by-denoms')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('denom-500')), '1');
    await t.enterText(find.byKey(const Key('denom-50')), '٢'); // أرقام عربية
    await t.enterText(find.widgetWithText(TextField, 'مدى 1 · TID 6001'), '0');
    await t.pump();
    expect(find.text('مجموع الفئات'), findsOneWidget);
    await t.tap(find.byKey(const Key('shift-close-confirm')));
    await t.pumpAndSettle();

    final close = sent.singleWhere((s) => s['path'] == '/api/v1/sessions/x4xoa04hkw4ejalgzyia/close');
    expect(close['denominations'], {'500': 1, '50': 2});
    expect(close.containsKey('counted_cash'), isFalse);
    expect(close['terminals'], {'3': 0});
    expect(find.text('أُغلقت الوردية'), findsOneWidget);
    expect(find.text('Z-R1-00007'), findsOneWidget);
    await t.tap(find.text('تم'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('shift-open')), findsOneWidget); // بعد الإغلاق يظهر فتح وردية جديدة
  });

  testWidgets('حين يفرض التاجر عدّ الفئات: لا خيار للمجموع المكتوب، والإغلاق بلا فئات لا يُرسل', (t) async {
    final sent = await _pump(t, mustCount: true);
    await t.tap(find.byKey(const Key('shift-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('by-denoms')), findsNothing);
    expect(find.byKey(const Key('counted')), findsNothing);
    expect(find.text('المنشأة تطلب عدّ النقد بالفئات.'), findsOneWidget);
    await t.tap(find.byKey(const Key('shift-close-confirm')));
    await t.pumpAndSettle();
    expect(find.text('عُدّ النقد بالفئات قبل الإغلاق.'), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('الإغلاق بالمجموع المكتوب على الجوال، والزر ظاهر دائمًا', (t) async {
    final sent = await _pump(t, size: const Size(390, 760));
    await t.tap(find.byKey(const Key('shift-close')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('counted')), '240');
    await t.pump();
    expect(find.text('عجز'), findsOneWidget);
    expect(find.byKey(const Key('shift-close-confirm')).hitTestable(), findsOneWidget);
    await t.tap(find.byKey(const Key('shift-close-confirm')));
    await t.pumpAndSettle();
    expect(sent.single['counted_cash'], 240);
    expect(sent.single.containsKey('denominations'), isFalse);
  });

  testWidgets('الوردية المغلقة تُفتح من الشاشة نفسها', (t) async {
    final sent = await _pump(t, open: false);
    expect(find.text('الوردية مغلقة'), findsOneWidget);
    await t.tap(find.byKey(const Key('shift-open')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '150');
    await t.tap(find.text('تأكيد'));
    await t.pumpAndSettle();
    expect(sent.single, {'path': '/api/v1/registers/5/session', 'opening_cash': 150});
    expect(find.byKey(const Key('shift-close')), findsOneWidget);
  });
}
