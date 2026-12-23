import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/main.dart';
import 'package:sabeel_staff/printing.dart';
import 'package:sabeel_staff/screens/home.dart';
import 'package:sabeel_staff/screens/merchant.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

const _order = {
  'key': 'abcdefghij0123456789', 'number': 'WEB-MAIN-000031', 'status': 'accepted', 'status_label': 'قيد التجهيز', 'fulfilment': 'توصيل',
  'customer': 'سارة', 'phone': '0551112233', 'items': 2, 'total': 70, 'date': '2026-12-22', 'time': '19:10',
  'invoice': null, 'awb': 'SPL-3840', 'carrier': 'سبل', 'url': 'https://pos.test/online-orders/abcdefghij0123456789',
};

/// TAS-3840: من يبيع يبدأ بالبيع، وشريط سفلي بخمسة خيارات، و«طلباتي» فيها طلبات المتجر، والبوليصة على طابعة البوليصات
Future<(AppState, List<String>)> _app(WidgetTester t, {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues({'token': 't', 'refresh': 'r', ...prefs});
  final seen = <String>[];
  final app = AppState(
    await SharedPreferences.getInstance(),
    defaultServer: 'https://pos.test',
    client: MockClient((req) async {
      seen.add('${req.method} ${req.url.path}${req.url.query.isEmpty ? '' : '?${req.url.query}'}');
      return switch (req.url.path) {
        '/api/v1/me' => _json({
            'user': {
              'id': 1, 'name': 'المالك', 'email': 'owner@lfeen.test', 'role': 'owner', 'permissions': ['reports', 'sell'],
              'establishment': {'name': 'متجر الإكسسوارات', 'prices_include_vat': true, 'online_store': true},
              'branches': [{'id': 1, 'name': 'جازان'}],
            }
          }),
        '/api/v1/registers' => _json({
            'data': [
              {'id': 5, 'key': 'reg0000000000000005', 'code': 'R1', 'name': 'صندوق 1', 'branch': {'id': 1, 'name': 'جازان'}, 'is_open': true},
            ]
          }),
        '/api/v1/merchant/home' => _json({
            'establishment': {'name': 'متجر الإكسسوارات'}, 'user': {'name': 'المالك', 'owner': true}, 'branches': [], 'periods': [{'key': 'today', 'label': 'اليوم'}],
            'tabs': {'dashboard': true, 'sell': true, 'sales': true, 'stock': true}, 'unread_notifications': 0, 'web_url': 'https://pos.test/',
          }),
        '/api/v1/pos/store-orders' => _json({
            'tabs': [
              {'key': 'active', 'label': 'المفتوحة', 'count': 1},
              {'key': 'completed', 'label': 'مكتملة', 'count': 0},
              {'key': 'cancelled', 'label': 'ملغاة', 'count': 0},
            ],
            'items': [_order], 'more': false, 'page': 1,
          }),
        final p when p.startsWith('/api/v1/print/') => _json({'data': {'url': 'https://pos.test/p', 'dots': 800, 'mm': 100, 'size': req.url.queryParameters['size'] ?? '58', 'pdf': false}}),
        '/api/v1/registers/5/session' => _json({'data': {'session': null, 'can_open': true}}),
        '/api/v1/notifications/count' => _json({'unread_count': 0, 'latest': null}),
        '/api/v1/merchant/dashboard' => _json({
            'filters': {'range': 'today', 'branch_id': null}, 'previous_range': {'from': '2026-12-21', 'to': '2026-12-21'},
            'current': {'net': 0.0, 'count': 0, 'avg': 0.0, 'gross': 0.0, 'margin': null, 'returns': 0.0, 'expenses': 0.0, 'net_profit': 0.0, 'vat': 0.0, 'sales': 0.0},
            'previous': {'net': 0.0, 'count': 0, 'avg': 0.0, 'gross': 0.0, 'margin': null, 'returns': 0.0, 'expenses': 0.0, 'net_profit': 0.0, 'vat': 0.0, 'sales': 0.0},
            'target': null, 'stock': {'cost': 0.0, 'retail': 0.0, 'items': 0, 'qty': 0.0}, 'methods': [], 'top_products': [], 'by_branch': [],
            'open_sessions': 1, 'pending_requests': 0, 'receivables': 0.0, 'payables': 0.0,
          }),
        _ => _json({'data': [], 'items': [], 'meta': {'current_page': 1, 'last_page': 1, 'total': 0}}),
      };
    }),
  );
  await app.boot();
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const LfeenStaffApp()));
  await t.pump(const Duration(milliseconds: 100));
  await t.pump(const Duration(milliseconds: 100));
  return (app, seen);
}

void main() {
  testWidgets('المالك الذي يبيع يبدأ بالبيع بخمسة خيارات في الأسفل، و«حسابي» يفتح لوحة التاجر', (t) async {
    final (app, _) = await _app(t);
    expect(app.merchantMode, isFalse);
    expect(find.byType(HomeShell), findsOneWidget);
    final bar = find.byType(NavigationBar);
    expect(bar, findsOneWidget);
    expect(t.widget<NavigationBar>(bar).destinations, hasLength(5));
    for (final l in ['البيع', 'السلة', 'طلباتي', 'الطابعات', 'حسابي']) {
      expect(find.descendant(of: bar, matching: find.text(l)), findsOneWidget);
    }
    await t.tap(find.descendant(of: bar, matching: find.text('حسابي')));
    await t.pump(const Duration(milliseconds: 100));
    expect(app.merchantMode, isTrue);
    expect(find.byType(MerchantShell), findsOneWidget);
    await t.pump(const Duration(seconds: 3)); // حفظ الوضع على الحساب
    app.stopNotes();
  });

  testWidgets('من اختار لوحة التاجر على جهازه تبقى له', (t) async {
    final (app, _) = await _app(t, prefs: {'sellMode': false});
    expect(app.merchantMode, isTrue);
    await t.pump(const Duration(seconds: 3)); // حفظ إعداد الجهاز على الحساب
    app.stopNotes();
  });

  testWidgets('«طلباتي»: الفواتير وطلبات المتجر، والبوليصة تُطبع على طابعة البوليصات بمقاس 100', (t) async {
    final (app, seen) = await _app(t, prefs: {
      'printerTarget': jsonEncode(const PrinterTarget('network', id: 1, name: 'XP-80', host: '10.0.0.5').toJson()),
      'labelTarget': jsonEncode(const PrinterTarget('bluetooth', name: 'POS-9200-L', address: 'DC:0D:30:00:00:01', paper: 'label100').toJson()),
    });
    final jobs = <(String, String)>[];
    app.printer.runner = (job) async => jobs.add((job.size, job.url));
    final bar = find.byType(NavigationBar);
    await t.tap(find.descendant(of: bar, matching: find.text('طلباتي')));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('الفواتير'), findsOneWidget);
    await t.tap(find.text('طلبات المتجر'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(seen, contains('GET /api/v1/pos/store-orders?tab=active&page=1'));
    expect(find.textContaining('WEB-MAIN-000031'), findsOneWidget);
    expect(find.text('المفتوحة (1)'), findsOneWidget);
    expect(find.text('قائمة التجهيز'), findsOneWidget);

    await t.tap(find.text('البوليصة'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('قائمة التجهيز'));
    await t.pump(const Duration(milliseconds: 100));
    // البوليصة على طابعة الملصقات بمقاسها، وقائمة التجهيز على طابعة الفواتير
    expect(seen, contains('GET /api/v1/print/waybill/abcdefghij0123456789?size=100'));
    expect(seen, contains('GET /api/v1/print/pick-list/abcdefghij0123456789?size=80'));
    expect(jobs.map((j) => j.$1), ['100', '80']);
    await t.pump(const Duration(seconds: 10)); // التنبيهات وحفظ إعداد الجهاز
    app.stopNotes();
  });

  testWidgets('جوال بطابعة بوليصات فقط: البوليصة تُطبع من البطاقة، والضغط على الطلب لا يفتح صفحة الويب', (t) async {
    // جهاز حسن (HONOR VKJ-NX9، 23/12): طابعة الملصقات وحدها، ولا طابعة فواتير، فكان زر البوليصة مخفيًا
    final (app, seen) = await _app(t, prefs: {
      'labelTarget': jsonEncode(const PrinterTarget('bluetooth', name: 'BlueTooth Printer', address: '66:32:F9:27:65:47', paper: 'label100').toJson()),
    });
    final jobs = <String>[];
    app.printer.runner = (job) async => jobs.add(job.size);
    expect(app.printer.choseFor('waybill'), isTrue);
    expect(app.printer.choseFor('invoice'), isFalse);
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('طلباتي')));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('طلبات المتجر'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));

    await t.tap(find.textContaining('WEB-MAIN-000031'));
    await t.pump(const Duration(milliseconds: 100));
    expect(seen.where((s) => s.contains('web-session')), isEmpty);

    await t.tap(find.text('البوليصة'));
    await t.pump(const Duration(milliseconds: 100));
    expect(seen, contains('GET /api/v1/print/waybill/abcdefghij0123456789?size=100'));
    expect(jobs, ['100']);

    // قائمة التجهيز بلا طابعة فواتير: إعداد الطابعة بدل طباعة لا تصل
    await t.tap(find.text('قائمة التجهيز'));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('اختر طابعة الفواتير'), findsOneWidget);
    expect(seen.where((s) => s.contains('/print/pick-list/')), isEmpty);
    await t.tap(find.text('إلغاء'));
    await t.pump(const Duration(seconds: 10)); // التنبيهات وحفظ إعداد الجهاز
    app.stopNotes();
  });
}
