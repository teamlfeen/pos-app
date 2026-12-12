import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/l10n.dart';
import 'package:sabeel_staff/main.dart';
import 'package:sabeel_staff/screens/merchant.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _user(List<String> permissions, {String role = 'owner'}) => {
  'id': 1,
  'name': 'مدير النظام',
  'email': 'admin@sabeel.test',
  'role': role,
  'permissions': permissions,
  'establishment': {'name': 'متجر التجربة', 'prices_include_vat': true},
  'branches': [
    {'id': 1, 'name': 'الرياض'},
    {'id': 2, 'name': 'جدة'},
  ],
};

Map<String, dynamic> _home({bool dashboard = true}) => {
  'establishment': {'name': 'متجر التجربة', 'logo_url': null, 'currency': 'ر.س'},
  'user': {'name': 'مدير النظام', 'owner': dashboard},
  'branches': [
    {'id': 1, 'name': 'الرياض'},
    {'id': 2, 'name': 'جدة'},
  ],
  'periods': [
    {'key': 'today', 'label': 'اليوم'},
    {'key': '7d', 'label': 'آخر 7 أيام'},
  ],
  'tabs': {'dashboard': dashboard, 'sell': true, 'sales': dashboard, 'stock': dashboard},
  'unread_notifications': 3,
  'web_url': 'https://pos.test/',
};

Map<String, dynamic> _dashboard(String range, Object? branch) => {
  'filters': {'range': range, 'branch_id': branch},
  'previous_range': {'from': '2026-12-11', 'to': '2026-12-11'},
  'current': {'net': range == 'today' ? 1150.0 : 8000.0, 'count': 12, 'avg': 95.83, 'gross': 400.0, 'margin': 40.0, 'returns': 0.0, 'expenses': 50.0, 'net_profit': 350.0, 'vat': 150.0, 'sales': 1150.0},
  'previous': {'net': 1000.0, 'count': 10, 'avg': 100.0, 'gross': 300.0, 'margin': 30.0, 'returns': 20.0, 'expenses': 40.0, 'net_profit': 260.0, 'vat': 130.0, 'sales': 1020.0},
  'target': null,
  'stock': {'cost': 5000.0, 'retail': 9000.0, 'items': 40, 'qty': 300.0},
  'methods': [
    {'method': 'cash', 'label': 'نقد', 'in': 700.0, 'count': 8, 'prev_in': 600.0},
  ],
  'top_products': [
    {'name': 'كيبل USB-C', 'quantity': 4.0, 'total': 120.0},
  ],
  'by_branch': [],
  'open_sessions': 1,
  'pending_requests': 0,
  'receivables': 0.0,
  'payables': 0.0,
};

Future<(AppState, List<String>)> _app(WidgetTester t, {bool dashboard = true}) async {
  SharedPreferences.setMockInitialValues({'token': 't', 'refresh': 'r'});
  final seen = <String>[];
  final app = AppState(
    await SharedPreferences.getInstance(),
    defaultServer: 'https://pos.test',
    client: MockClient((req) async {
      seen.add('${req.method} ${req.url.path}${req.url.query.isEmpty ? '' : '?${req.url.query}'}');
      return switch (req.url.path) {
        '/api/v1/me' => _json({'user': _user(dashboard ? ['reports', 'sell'] : ['request-invoice'], role: dashboard ? 'owner' : 'employee')}),
        '/api/v1/registers' => _json({'data': []}),
        '/api/v1/merchant/home' => _json(_home(dashboard: dashboard)),
        '/api/v1/merchant/dashboard' => _json(_dashboard(req.url.queryParameters['range'] ?? 'today', req.url.queryParameters['branch_id'])),
        '/api/v1/notifications/count' => _json({'unread_count': 3, 'latest': null}),
        _ => _json({'data': [], 'meta': {'current_page': 1, 'last_page': 1}}),
      };
    }),
  );
  await app.boot();
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const SabeelStaffApp()));
  await t.pump(const Duration(milliseconds: 100));
  await t.pump(const Duration(milliseconds: 100));
  return (app, seen);
}

void main() {
  tearDown(() => L10n.code = 'ar');

  testWidgets('المالك يبدأ بلوحة التاجر: الأرقام والمقارنة وشريط التبويبات الخمسة', (t) async {
    final (app, seen) = await _app(t);
    expect(app.merchantMode, isTrue);
    expect(find.byType(MerchantShell), findsOneWidget);
    for (final l in ['الرئيسية', 'المبيعات', 'المخزون', 'الإشعارات', 'المزيد']) {
      expect(find.text(l), findsWidgets);
    }
    expect(find.text('صافي المبيعات'), findsOneWidget);
    expect(find.textContaining('1,150.00'), findsOneWidget);
    // +15% مقارنة بالفترة السابقة (1000)
    expect(find.textContaining('+15.0%'), findsOneWidget);
    expect(seen, contains('GET /api/v1/merchant/dashboard?range=today'));
    app.stopNotes();
  });

  testWidgets('تغيير الفترة يعيد التحميل بالفلتر الجديد', (t) async {
    final (app, seen) = await _app(t);
    t.element(find.byType(DashboardScreen)).read<MerchantFilter>().set(range: '7d', branch: 2);
    await t.pump(const Duration(milliseconds: 100));
    expect(seen, contains('GET /api/v1/merchant/dashboard?range=7d&branch_id=2'));
    expect(find.textContaining('8,000.00'), findsOneWidget);
    app.stopNotes();
  });

  testWidgets('الموظف بلا تقارير يبدأ بالبيع والإرسال للصندوق لا باللوحة', (t) async {
    final (app, _) = await _app(t, dashboard: false);
    expect(app.merchantMode, isFalse);
    expect(find.byType(MerchantShell), findsNothing);
    app.stopNotes();
  });

  testWidgets('الإنجليزية: التبويبات والعملة بالإنجليزية والخادم يرد بها', (t) async {
    final (app, _) = await _app(t);
    await app.setLocale('en');
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Home'), findsWidgets);
    expect(find.text('Net sales'), findsOneWidget);
    expect(app.api.locale, 'en');
    app.stopNotes();
  });
}
