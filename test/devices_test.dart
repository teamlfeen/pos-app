import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/models.dart';
import 'package:sabeel_staff/screens/customer_display.dart' show kKiosk;
import 'package:sabeel_staff/screens/devices.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _item(String state, String title, {String? problem, String? fix, Map<String, dynamic> extra = const {}}) =>
    {'state': state, 'title': title, 'problem': problem, 'fix': fix, ...extra};

/// كل ما يفحصه الخادم سليم: صندوق ووردية مفتوحة وجهاز مدى وشاشة متصلة، ولا مطبخ
Map<String, dynamic> _healthy() => {
      'register': _item('ok', 'صندوق 1 — الفرع'),
      'shift': _item('ok', 'الوردية مفتوحة منذ 2026-12-21 08:00', extra: {'open': true, 'opened_by': 'سالم', 'hours': 2}),
      'terminal': _item('ok', 'مدى 1', extra: {
        'terminals': [
          {'id': 3, 'name': 'مدى 1', 'tid': '6001', 'integrated': false, 'register': true},
        ],
        'url': null,
      }),
      'kitchen': _item('off', 'لا مطبخ في هذا الفرع', extra: {'flow': null, 'print_at': null, 'stations': [], 'url': null}),
      'screen': _item('ok', 'شاشة عميل مربوطة', extra: {
        'screens': [
          {'key': 'abcdefghijklmnopqrst', 'device': 'Android', 'online': true},
        ],
      }),
      'printers': 1,
      'server_time': '2026-12-21T10:00:00+03:00',
    };

/// «الأجهزة والربط» على تابلت 1280×800. [diag] رد الخادم، و[offline] الشبكة مقطوعة، و[printer] طابعة الجهاز المحفوظة
Future<(AppState, List<http.Request>)> _pump(WidgetTester t, {Map<String, dynamic>? diag, bool offline = false, Map<String, Object>? printer, List<Object> queue = const [], Map<String, Object?>? second}) async {
  t.view.physicalSize = const Size(1280, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  addTearDown(() => DevicesScreen.reach = null);
  SharedPreferences.setMockInitialValues({
    'token': 't',
    'printerTarget': jsonEncode(printer ?? {'kind': 'network', 'name': 'طابعة الكاشير', 'host': '192.168.1.50', 'port': 9100, 'paper': 'thermal80'}),
    if (queue.isNotEmpty) 'offlineSales': jsonEncode(queue),
  });
  final calls = <http.Request>[];
  final app = AppState(
    await SharedPreferences.getInstance(),
    defaultServer: 'https://pos.test',
    client: MockClient((req) async {
      calls.add(req);
      if (offline) throw const SocketException('offline');
      return switch ((req.method, req.url.path)) {
        ('GET', '/api/v1/pos/diagnostics') => _json({'data': diag ?? _healthy()}),
        ('POST', '/api/v1/pos/screens/claim') => _json({'message': 'رُبطت الشاشة بهذا الصندوق.', 'screens': []}),
        ('DELETE', _) => _json({'screens': []}),
        _ => _json({'data': []}),
      };
    }),
  );
  app.user = User.fromJson({'id': 1, 'name': 'سالم', 'email': 's@x.test', 'permissions': ['sell', 'open-registers'], 'establishment': {'name': 'مقهى'}, 'branches': []});
  // الجهاز في الاختبار: بلا خدمة Sunmi، والشاشة الثانية حسب [second]
  app.printer.sunmi = false;
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, (c) async => c.method == 'secondInfo' ? second : c.method == 'secondScreen' ? 'on' : null);
  addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, null));
  app.register = Register(id: 5, key: 'regkeyregkeyregkey01', code: 'R1', name: 'صندوق 1', branch: Branch(1, 'B1', 'الفرع'), location: null, isOpen: true);
  await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: DevicesScreen())));
  await t.pumpAndSettle();
  return (app, calls);
}

/// بطاقة العنصر بعنوانه
Finder _card(String title) => find.ancestor(of: find.text(title), matching: find.byType(Container)).first;

void main() {
  testWidgets('كل شيء سليم: السبعة تُفحص، وطابعة الشبكة يُفتح اتصال بمنفذها، والملخص «تعمل»', (t) async {
    final reached = <String>[];
    DevicesScreen.reach = (h, p) async {
      reached.add('$h:$p');
      return null;
    };
    final (_, calls) = await _pump(t);
    expect(find.text('الأجهزة والربط'), findsOneWidget);
    for (final title in ['الاتصال بالخادم', 'المزامنة', 'الطابعة', 'جهاز الشبكة', 'شاشة العميل', 'طباعة المطبخ', 'الصندوق والوردية']) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(calls.where((r) => r.url.path == '/api/v1/pos/diagnostics').single.url.queryParameters['register'], '5');
    expect(reached, ['192.168.1.50:9100']);
    expect(find.text('متصل'), findsOneWidget);
    expect(find.textContaining('مللي ثانية'), findsOneWidget);
    expect(find.text('لا مبيعات بانتظار المزامنة'), findsOneWidget);
    expect(find.text('جاهزة'), findsOneWidget);
    expect(find.textContaining('طابعة الكاشير'), findsOneWidget);
    expect(find.text('مدى 1'), findsOneWidget);
    expect(find.textContaining('لهذا الصندوق'), findsOneWidget);
    expect(find.text('Android — متصلة'), findsOneWidget);
    expect(find.text('فتحها سالم'), findsOneWidget);
    expect(find.text('يعمل'), findsNWidgets(6));
    expect(find.text('غير مضبوط'), findsOneWidget); // لا مطبخ
    expect(find.textContaining('6 تعمل'), findsOneWidget);
    expect(find.text('فيه مشكلة'), findsNothing);
  });

  testWidgets('المشكلات بسببها وحلها: وردية مغلقة، ولا جهاز شبكة، وطابعة لا تُصل والمطبخ يطبع عليها، وبيع بانتظار المزامنة، و«إعادة الفحص» يفحص من جديد', (t) async {
    DevicesScreen.reach = (h, p) async => 'لا يصل الجهاز إلى الطابعة $h:$p.';
    final diag = _healthy()
      ..['shift'] = _item('error', 'الوردية مغلقة', problem: 'لا تصدر فواتير على صندوق ورديته مغلقة.', fix: 'افتح الوردية بالعهدة النقدية.', extra: {'open': false})
      ..['terminal'] = _item('off', 'لا يوجد جهاز شبكة', problem: 'لا يظهر زر «شبكة» في الدفع.', fix: 'أضف حساب الشبكة وجهازه من الإعدادات ← طرق الدفع.', extra: {
        'terminals': [],
        'url': 'https://pos.test/settings/payment-methods',
      })
      ..['kitchen'] = _item('ok', 'تذاكر المطبخ تُطبع على طابعة هذا الجهاز', extra: {
        'flow': 'single',
        'print_at': 'always',
        'stations': [
          {'name': 'المشروبات', 'receive': 'screen', 'printer': null, 'problem': null},
        ],
        'url': null,
      });
    final (app, calls) = await _pump(t, diag: diag, queue: [
      {'sale': {'client_uuid': 'u1', 'offline_at': '2026-12-21T09:00:00'}, 'total': 30},
    ]);

    expect(find.text('الوردية مغلقة'), findsOneWidget); // العنوان هو الصندوق، وحالة الوردية تحته
    expect(find.text('لا تصدر فواتير على صندوق ورديته مغلقة.'), findsOneWidget);
    expect(find.text('الحل: افتح الوردية بالعهدة النقدية.'), findsOneWidget);
    expect(find.text('فتح الوردية'), findsOneWidget);

    expect(find.text('لا يوجد جهاز شبكة'), findsOneWidget);
    expect(find.text('فتح الإعدادات'), findsOneWidget);

    expect(find.text('الطابعة غير جاهزة'), findsOneWidget);
    expect(find.text('لا يصل الجهاز إلى الطابعة 192.168.1.50:9100.'), findsOneWidget);
    // المطبخ يطبع عند الكاشير والطابعة لا تُصل: الطلب لن يصل المطبخ مطبوعًا
    expect(find.textContaining('تذاكر المطبخ تُطبع على هذا الجهاز ولا طابعة جاهزة فيه'), findsOneWidget);
    expect(find.text('المشروبات: شاشة المطبخ'), findsOneWidget);

    expect(find.text('1 بانتظار المزامنة'), findsOneWidget);
    expect(find.text('مزامنة الآن'), findsOneWidget);

    expect(find.text('فيه مشكلة'), findsNWidgets(3));
    expect(find.textContaining('3 فيها مشكلة'), findsOneWidget);

    // إعادة الفحص بعد إصلاح الطابعة
    DevicesScreen.reach = (h, p) async => null;
    await t.tap(find.byKey(const ValueKey('recheck')));
    await t.pumpAndSettle();
    expect(calls.where((r) => r.url.path == '/api/v1/pos/diagnostics').length, 2);
    expect(find.text('الطابعة غير جاهزة'), findsNothing);
    expect(find.text('جاهزة'), findsOneWidget);
    app.offlineSales.dispose(); // مؤقت المزامنة الدورية
  });

  testWidgets('بلا اتصال: الخادم «لا اتصال» بسببه وحله، وما يحتاج الخادم «لم يُفحص»، والطابعة تُفحص من الجهاز', (t) async {
    DevicesScreen.reach = (h, p) async => null;
    await _pump(t, offline: true);
    expect(find.text('لا اتصال بالخادم'), findsOneWidget);
    expect(find.textContaining('تأكد أن الجهاز متصل بالإنترنت'), findsOneWidget);
    expect(find.text('لم يُفحص'), findsNWidgets(4)); // الشبكة وشاشة العميل والمطبخ والوردية
    expect(find.text('جاهزة'), findsOneWidget);
  });

  testWidgets('شاشة العميل تُربط بالكود الظاهر عليها وتُفك من الشاشة نفسها', (t) async {
    DevicesScreen.reach = (h, p) async => null;
    final (_, calls) = await _pump(t);
    await t.tap(find.text('ربط شاشة بالكود'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('screen-code')), '482 913');
    await t.tap(find.widgetWithText(FilledButton, 'ربط'));
    await t.pumpAndSettle();
    final claim = calls.singleWhere((r) => r.url.path == '/api/v1/pos/screens/claim');
    expect(jsonDecode(claim.body), {'register': 5, 'code': '482 913'});
    expect(find.text('رُبطت الشاشة بهذا الصندوق.'), findsOneWidget);

    await t.tap(find.text('فك ربط Android'));
    await t.pumpAndSettle();
    expect(calls.where((r) => r.method == 'DELETE').single.url.path, '/api/v1/pos/screens/abcdefghijklmnopqrst');
    expect(_card('شاشة العميل'), findsOneWidget);
  });

  testWidgets('جهاز بشاشتين والعرض الأمامي موقوف: تنبيه بسببه وزر «تشغيل الشاشة الأمامية»', (t) async {
    DevicesScreen.reach = (h, p) async => null;
    await _pump(t, second: {'display': true, 'on': false, 'mode': null});
    expect(find.text('في هذا الجهاز شاشة أمامية للعميل والعرض عليها موقوف.'), findsOneWidget);
    expect(find.text('تنبيه'), findsOneWidget);
    await t.tap(find.text('تشغيل الشاشة الأمامية'));
    await t.pumpAndSettle();
    expect(find.textContaining('شاشة العميل تعمل الآن على الشاشة الأمامية'), findsOneWidget);
  });
}
