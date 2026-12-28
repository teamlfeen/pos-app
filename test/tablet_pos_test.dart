import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/main.dart' show UiScale;
import 'package:sabeel_staff/models.dart';
import 'package:sabeel_staff/screens/shift.dart';
import 'package:sabeel_staff/screens/tablet_pos.dart';
import 'package:sabeel_staff/state.dart';
import 'package:sabeel_staff/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

/// الكاشير اللوحي (TAS-3624) على شاشة 1280×800 لمقهى بلا طاولات، والخادم بديل يسجّل الطلبات
/// [online] false = الشبكة مقطوعة (الطلب لا يصل الخادم)
bool online = true;

Future<(AppState, List<Map<String, dynamic>>)> _pump(WidgetTester t, {bool? tables = false, List<String>? services, Map<String, Object> extra = const {}, Size size = const Size(1280, 800), String? noteHint, List<String> noteChips = const [], List<int> favorites = const [], List<int> pinned = const [], List<String> permissions = const ['sell'], bool discLine = true, bool discCodes = true, bool hasPin = true}) async {
  online = true;
  t.view.physicalSize = size;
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
      // ردود خاصة بالاختبار: «POST /path» أو «/path»
      final x = extra['${req.method} $p'] ?? extra[p];
      if (x != null) return x is int ? _json({'message': 'x'}, x) : _json(x, req.method == 'POST' && p.startsWith('/api/v1/customers') ? 201 : 200);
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
              {'id': 1, 'name': 'لاتيه', 'price': 15, 'vat_rate': 15},
              {'id': 2, 'name': 'كرواسون', 'price': 9},
              {'id': 3, 'name': 'رسوم التوصيل', 'sku': 'DELIVERY', 'type': 'service', 'price': 0},
            ],
            'meta': {'current_page': 1, 'last_page': 1, 'total': 3},
          }),
        // كود الخصم (TAS-3702): BILL10 يخصم 3 من الإجمالي، وغيره يُرفض بسبب من الخادم
        '/api/v1/pos/total' => switch (jsonDecode(req.body)['promo_code']) {
            null => _json({'data': {'total': 30, 'vat': 3.91, 'terminals': []}}),
            'BILL10' => _json({'data': {'total': 27, 'vat': 3.52, 'terminals': [], 'promo': {'code': 'BILL10', 'name': 'خصم الفاتورة', 'invoice': true, 'discount': 3, 'lines': [3]}}}),
            _ => _json({'message': 'كود الخصم غير صحيح.', 'errors': {'promo_code': ['كود الخصم غير صحيح.']}}, 422),
          },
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
    'permissions': permissions,
    'establishment': {'name': 'مقهى'},
    'branches': [],
    'has_pin': hasPin,
  });
  app.register = Register(id: 5, code: 'R1', name: 'صندوق 1', branch: Branch(1, 'B1', 'الفرع'), location: null, isOpen: true, restaurant: true, services: services ?? const ['takeaway', 'dine_in'], noteHint: noteHint, noteChips: noteChips, favorites: favorites, pinned: pinned, discLine: discLine, discCodes: discCodes);
  await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: TabletPosScreen())));
  await t.pumpAndSettle();
  return (app, sent);
}

void main() {
  // حفظ إعداد الجهاز على الحساب (BUG-4671) فورًا، فلا يبقى مؤقته معلقًا بعد الاختبار
  setUp(() => AppState.deviceSaveDelay = Duration.zero);

  test('أنواع الطلب من الخادم، وخادم قديم بلا services يبقى سفري ومحلي', () {
    final base = {'id': 5, 'code': 'R1', 'name': 'صندوق 1', 'branch': {'id': 1, 'name': 'الفرع'}, 'is_open': true, 'restaurant': true};
    expect(Register.fromJson({...base, 'services': ['delivery', 'pickup']}).services, ['delivery', 'pickup']);
    expect(Register.fromJson(base).services, ['takeaway', 'dine_in']);
  });

  test('تلميح ملاحظة المطبخ من الخادم (TAS-3700)، وخادم قديم بلا تلميح', () {
    final base = {'id': 5, 'code': 'R1', 'name': 'صندوق 1', 'branch': {'id': 1, 'name': 'الفرع'}, 'is_open': true, 'restaurant': true};
    final r = Register.fromJson({...base, 'note_hint': {'kitchen': 'ملاحظة للباريستا: سكر خفيف، ثلج قليل…', 'chips': ['سكر خفيف', 'ثلج قليل']}});
    expect(r.noteHint, 'ملاحظة للباريستا: سكر خفيف، ثلج قليل…');
    expect(r.noteChips, ['سكر خفيف', 'ثلج قليل']);
    expect(Register.fromJson({...base, 'note_hint': null}).noteHint, isNull);
    expect(Register.fromJson(base).noteChips, isEmpty);
  });

  testWidgets('المقهى (TAS-3700): ملاحظة المطبخ بتلميح الباريستا واقتراحاته لا «بدون بصل»، والاقتراح يُضاف ويُزال بالضغط', (t) async {
    await _pump(t, noteHint: 'ملاحظة للباريستا: سكر خفيف، ثلج قليل…', noteChips: ['سكر خفيف', 'بدون سكر', 'ثلج قليل']);
    await t.tap(find.text('لاتيه'));
    await t.pumpAndSettle();
    await t.tap(find.byType(PopupMenuButton<String>).last);
    await t.pumpAndSettle();
    await t.tap(find.text('ملاحظة للمطبخ'));
    await t.pumpAndSettle();
    expect(find.text('ملاحظة للباريستا: سكر خفيف، ثلج قليل…'), findsOneWidget);
    expect(find.textContaining('بصل'), findsNothing);
    await t.tap(find.widgetWithText(FilterChip, 'سكر خفيف'));
    await t.tap(find.widgetWithText(FilterChip, 'ثلج قليل'));
    await t.pump();
    expect(find.widgetWithText(TextField, 'سكر خفيف، ثلج قليل'), findsOneWidget);
    await t.tap(find.widgetWithText(FilterChip, 'سكر خفيف'));
    await t.pump();
    expect(find.widgetWithText(TextField, 'ثلج قليل'), findsOneWidget);
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(find.textContaining('ثلج قليل'), findsWidgets);
  });

  test('«الأكثر استخدامًا» من الخادم (TAS-3700)، وخادم قديم بلا الحقل', () {
    final base = {
      'id': 5,
      'code': 'R1',
      'name': 'صندوق 1',
      'branch': {'id': 1, 'name': 'الفرع'},
      'is_open': true,
      'restaurant': true,
    };
    final r = Register.fromJson({
      ...base,
      'favorites': {
        'pinned': [7],
        'top': [3],
        'ids': [7, 3],
      },
    });
    expect(r.favorites, [7, 3]);
    expect(r.pinned, [7]);
    expect(Register.fromJson(base).favorites, isEmpty);
  });

  testWidgets('«الأكثر استخدامًا» كما في الويب (TAS-3700): بترتيب الخادم والمثبت بنجمة، واللمسة تضيف الصنف، ويختفي أثناء البحث', (t) async {
    await _pump(t, favorites: [2, 1], pinned: [1]);
    expect(find.text('الأكثر استخدامًا'), findsOneWidget);
    final chips = find.byWidgetPredicate((w) => w is ActionChip && '${w.key}'.contains('fav-'));
    expect(chips, findsNWidgets(2));
    expect(t.widget<ActionChip>(chips.first).key, const ValueKey('fav-2'));
    expect(t.widget<ActionChip>(chips.first).onPressed, isNull); // كرواسون نافد اليوم
    expect(find.descendant(of: find.byKey(const ValueKey('fav-1')), matching: find.byIcon(Icons.star_rounded)), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('fav-1')));
    await t.pump();
    expect(find.text('الطلب فارغ'), findsNothing);

    await t.enterText(find.byType(TextField).first, 'لا');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(find.text('الأكثر استخدامًا'), findsNothing);
  });

  testWidgets('قائمة ⋮ للسطر كما في الويب (TAS-3700): زيادة وإنقاص وخصم بنسبة، والخصم يُرسل مع البيع لا مع طلب المطبخ', (t) async {
    final (_, sent) = await _pump(t, permissions: ['sell', 'discount']);
    await t.tap(find.text('لاتيه'));
    await t.pumpAndSettle();
    Future<void> menu(String item) async {
      await t.tap(find.byTooltip('خيارات الصنف'));
      await t.pumpAndSettle();
      await t.tap(find.text(item));
      await t.pumpAndSettle();
    }

    await menu('زيادة');
    await menu('زيادة');
    await menu('إنقاص');
    expect(find.text('2'), findsWidgets);
    await menu('خصم');
    await t.enterText(find.widgetWithText(TextField, 'النسبة'), '10');
    await t.pump();
    expect(find.textContaining('قبل الخصم'), findsOneWidget);
    await t.tap(find.text('تطبيق'));
    await t.pumpAndSettle();
    expect(find.textContaining('خصم 10٪'), findsOneWidget);

    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'المبلغ المستلم'), '50');
    await t.tap(find.textContaining('تأكيد الدفع'));
    await t.pumpAndSettle();
    final sale = sent.firstWhere((s) => s['path'] == '/api/v1/pos/sales');
    expect(sale['items'], [
      {'product_id': 1, 'quantity': 2.0, 'modifiers': [], 'discount': 3.0},
    ]);
    expect(sale['restaurant']['items'], [
      {'product_id': 1, 'quantity': 2.0, 'modifiers': []},
    ]);
  });

  testWidgets('نافذة الصنف في السلة (TAS-3700): الكمية، والملاحظة باقتراحات النشاط، و«+ خصم» بمبلغ، والإجمالي، وبلا صلاحية خصم لا يظهر', (t) async {
    await _pump(t, permissions: ['sell', 'discount'], noteChips: ['سكر خفيف', 'ثلج قليل']);
    await t.tap(find.text('لاتيه'));
    await t.pumpAndSettle();
    await t.tap(find.text('لاتيه').last); // سطر السلة
    await t.pumpAndSettle();
    expect(find.text('الكمية'), findsOneWidget);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byIcon(Icons.add_rounded)));
    await t.tap(find.widgetWithText(FilterChip, 'سكر خفيف'));
    await t.tap(find.text('+ خصم'));
    await t.pump();
    await t.tap(find.text('مبلغ'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'المبلغ'), '٥');
    await t.pump();
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('25')), findsOneWidget); // 2 × 15 − 5
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(find.text('ملاحظة: سكر خفيف'), findsOneWidget);
    expect(find.textContaining('خصم: '), findsOneWidget);
    expect(find.text('2'), findsWidgets);

    await t.tap(find.text('لاتيه').last);
    await t.pumpAndSettle();
    await t.tap(find.text('حذف'));
    await t.pumpAndSettle();
    expect(find.text('الطلب فارغ'), findsOneWidget);
  });

  test('أزرار الخصم من سياسات البيع (TAS-3702)، وخادم قديم بلا discounts: ظاهرة', () {
    final base = {'id': 5, 'code': 'R1', 'name': 'صندوق 1', 'branch': {'id': 1, 'name': 'الفرع'}, 'is_open': true};
    final r = Register.fromJson({...base, 'discounts': {'line': false, 'invoice': true, 'codes': false}});
    expect([r.discLine, r.discCodes], [false, false]);
    expect([Register.fromJson(base).discLine, Register.fromJson(base).discCodes], [true, true]);
  });

  testWidgets('خصم السطر مخفي في سياسات البيع (TAS-3702): لا «خصم» ولو كانت للموظف صلاحيته', (t) async {
    await _pump(t, permissions: ['sell', 'discount'], discLine: false);
    await t.tap(find.text('لاتيه'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('خيارات الصنف'));
    await t.pumpAndSettle();
    expect(find.text('خصم'), findsNothing);
  });

  testWidgets('كود الخصم في نافذة الدفع (TAS-3702): الكود الخطأ يُرفض بسبب الخادم، والصحيح يغيّر الإجمالي ويُرسل مع البيع', (t) async {
    final (_, sent) = await _pump(t);
    await t.tap(find.text('لاتيه'));
    await t.pumpAndSettle();
    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    await t.tap(find.text('+ كود خصم'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'nope');
    await t.tap(find.widgetWithText(FilledButton, 'تطبيق'));
    await t.pumpAndSettle();
    expect(find.text('كود الخصم غير صحيح.'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, ' bill 10 ');
    await t.tap(find.widgetWithText(FilledButton, 'تطبيق'));
    await t.pumpAndSettle();
    expect(find.text('خصم الفاتورة'), findsOneWidget);
    expect(find.text('BILL10'), findsOneWidget);
    expect(find.textContaining('27'), findsWidgets);
    await t.enterText(find.widgetWithText(TextField, 'المبلغ المستلم'), '50');
    await t.tap(find.textContaining('تأكيد الدفع'));
    await t.pumpAndSettle();
    expect(sent.firstWhere((s) => s['path'] == '/api/v1/pos/sales')['promo_code'], 'BILL10');
  });

  testWidgets('كود الخصم مخفي في سياسات البيع: لا «+ كود خصم» في نافذة الدفع', (t) async {
    await _pump(t, discCodes: false);
    await t.tap(find.text('لاتيه'));
    await t.pumpAndSettle();
    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    expect(find.text('+ كود خصم'), findsNothing);
  });

  testWidgets('بلا صلاحية الخصم: لا «خصم» في قائمة السطر ولا «+ خصم» في نافذته', (t) async {
    await _pump(t);
    await t.tap(find.text('لاتيه'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('خيارات الصنف'));
    await t.pumpAndSettle();
    expect(find.text('خصم'), findsNothing);
    expect(find.text('حذف'), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.tap(find.text('لاتيه').last);
    await t.pumpAndSettle();
    expect(find.text('+ خصم'), findsNothing);
  });

  testWidgets('فرع سحابي (طلب حسن 20/12): أنواع الطلب كما في الويب، والتوصيل يطلب العميل أو عنوانه ويرسله مع الطلب', (t) async {
    final (_, sent) = await _pump(t, services: ['delivery', 'pickup']);
    expect(find.text('توصيل'), findsWidgets);
    expect(find.text('استلام'), findsWidgets);
    expect(find.text('سفري'), findsNothing);
    expect(find.text('محلي'), findsNothing);

    await t.tap(find.text('لاتيه'));
    await t.pump();
    // حقل عميل واحد كما في الويب (طلب حسن 21/12: حقلا الجوال والاسم «ماله داعي»): الدفع بلا عميل ولا عنوان يفتح اختيار العميل
    expect(find.widgetWithText(TextField, 'جوال العميل'), findsNothing);
    expect(find.widgetWithText(TextField, 'اسم المستلم'), findsNothing);
    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    expect(find.text('اختيار العميل'), findsOneWidget);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byIcon(Icons.close_rounded)));
    await t.pumpAndSettle();
    expect(find.text('اختر العميل أو اكتب عنوان التوصيل.'), findsOneWidget);
    expect(find.textContaining('تأكيد الدفع'), findsNothing);

    await t.enterText(find.widgetWithText(TextField, 'عنوان التوصيل (الحي، الشارع)'), 'حي النرجس');
    await t.pump(const Duration(seconds: 3)); // يختفي التنبيه السابق
    await t.pumpAndSettle();
    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'المبلغ المستلم'), '50');
    await t.tap(find.textContaining('تأكيد الدفع'));
    await t.pumpAndSettle();
    final sale = sent.firstWhere((s) => s['path'] == '/api/v1/pos/sales');
    expect(sale['restaurant']['service'], 'delivery');
    expect(sale['restaurant']['delivery'], {'address': 'حي النرجس'});
  });

  testWidgets('المقهى: الأصناف بصورها، والنافد معطّل، والدفع نقدًا يغلق طلب السفري ويعرض رقمه للنداء والباقي', (t) async {
    final (_, sent) = await _pump(t);
    expect(find.text('لاتيه'), findsOneWidget);
    expect(find.text('نفد'), findsOneWidget);
    expect(find.text('اختر الطاولة'), findsNothing); // محل بلا طاولات

    await t.tap(find.text('لاتيه'));
    await t.tap(find.text('لاتيه'));
    await t.tap(find.text('كرواسون')); // نافد: لا يُضاف
    await t.pump();
    expect(find.text('2'), findsWidgets);

    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    // الطرق المتاحة فقط كما في الويب: بلا جهاز شبكة ولا حساب تحويل ولا عميل يبقى النقد وحده
    expect(find.text('نقد'), findsOneWidget);
    expect(find.text('شبكة'), findsNothing);
    expect(find.text('آجل'), findsNothing);
    await t.enterText(find.widgetWithText(TextField, 'المبلغ المستلم'), '50');
    await t.tap(find.textContaining('تأكيد الدفع'));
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

  testWidgets('طريقة الجلوس (TAS-3703): «اختر المكان» لأكثر من طريقة، وتصفية الغرف باسمها المخصص، والجلسة الحرة تُكتب وتُرسل للمطبخ', (t) async {
    final restaurant = {
      'data': {
        'enabled': true,
        'seating': [
          {'key': 'table', 'mode': 'list', 'unit': 'طاولة', 'label': 'طاولات'},
          {'key': 'session', 'mode': 'free', 'unit': 'جلسة', 'label': 'جلسات'},
          {'key': 'room', 'mode': 'list', 'unit': 'كابينة', 'label': 'غرف'},
        ],
        'tables': [
          {'id': 11, 'name': 'T1', 'unit_type': 'table', 'unit': 'طاولة', 'seats': 4, 'floor': 'الأرضي', 'area': 'الصالة'},
          {'id': 12, 'name': 'VIP', 'unit_type': 'room', 'unit': 'كابينة', 'seats': 8, 'floor': 'الأرضي', 'area': 'الصالة'},
        ],
        'orders': [],
        'sold_out': [],
      },
    };
    final (_, sent) = await _pump(t, tables: true, services: ['dine_in', 'takeaway'], extra: {
      '/api/v1/restaurant': restaurant,
      'POST /api/v1/restaurant/orders': {'order': {'id': 7, 'number': 3, 'held': false}, 'ticket_keys': [], 'kitchen_print': 'device'},
    });
    expect(find.text('اختر المكان'), findsOneWidget);
    await t.tap(find.text('اختر المكان'));
    await t.pumpAndSettle();
    expect(find.text('أماكن الجلوس'), findsOneWidget);
    expect(find.text('T1'), findsOneWidget);
    expect(find.text('كابينة'), findsOneWidget); // نوع الوحدة باسمها المخصص
    await t.tap(find.text('غرف 1'));
    await t.pumpAndSettle();
    expect(find.text('T1'), findsNothing);
    expect(find.text('VIP'), findsOneWidget);

    // الجلسات بالإدخال الحر: يكتب الكاشير رقمها
    await t.enterText(find.widgetWithText(TextField, 'جلسة: الرقم أو الاسم'), '4');
    await t.tap(find.text('اختيار'));
    await t.pumpAndSettle();
    await t.tap(find.text('فتح الطلب'));
    await t.pumpAndSettle();
    expect(find.text('جلسة 4'), findsOneWidget);

    await t.tap(find.text('لاتيه'));
    await t.pump();
    await t.tap(find.text('إرسال للمطبخ'));
    await t.pumpAndSettle();
    final order = sent.firstWhere((s) => s['path'] == '/api/v1/restaurant/orders');
    expect(order['service'], 'dine_in');
    expect(order['table_id'], isNull);
    expect([order['seat_type'], order['seat_label']], ['session', '4']);
  });

  testWidgets('طريقة واحدة بإدخال حر: الزر «اختر الجلسة»', (t) async {
    await _pump(t, tables: true, services: ['dine_in'], extra: {
      '/api/v1/restaurant': {
        'data': {
          'enabled': true,
          'seating': [
            {'key': 'session', 'mode': 'free', 'unit': 'جلسة', 'label': 'جلسات'},
          ],
          'tables': [],
          'orders': [],
          'sold_out': [],
        },
      },
    });
    expect(find.text('اختر الجلسة'), findsOneWidget);
  });

  testWidgets('أول تشغيل يسأل عن نوع المحل ويحفظه على الجهاز', (t) async {
    final (app, _) = await _pump(t, tables: null);
    expect(find.text('إعداد الكاشير على هذا الجهاز'), findsOneWidget);
    await t.tap(find.text('مع طاولات'));
    await t.pump();
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(app.tabletTables, isTrue);
    expect(find.text('اختر الطاولة'), findsOneWidget);
  });

  testWidgets('فرع بلا «محلي» (مطبخ سحابي) لا يسأل عن الطاولات ولا يعرض زرها حتى لو ضُبط الجهاز بطاولات', (t) async {
    await _pump(t, tables: null, services: ['delivery']);
    expect(find.text('إعداد الكاشير على هذا الجهاز'), findsNothing);
    expect(find.text('اختر الطاولة'), findsNothing);
  });

  testWidgets('جهاز مضبوط «مع طاولات» على فرع سحابي: لا زر طاولات', (t) async {
    await _pump(t, tables: true, services: ['delivery', 'pickup']);
    expect(find.text('اختر الطاولة'), findsNothing);
  });

  testWidgets('أربعة أنواع طلب في عمود السلة: كل اسم كامل غير مقصوص، وبلا أيقونات', (t) async {
    await _pump(t, tables: false, services: ['dine_in', 'takeaway', 'pickup', 'delivery']);
    for (final l in ['محلي', 'سفري', 'استلام', 'توصيل']) {
      final f = find.descendant(of: find.byKey(const ValueKey('service-switch')), matching: find.text(l));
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

  testWidgets('القفل لمن لا رمز له (BUG-4670): يعيّن رمزه ويؤكده ثم يكمل، ولا يُطلب منه رمز غير موجود', (t) async {
    final (app, sent) = await _pump(t, hasPin: false, extra: {
      '/api/v1/auth/pin': {
        'message': 'عُيّن رمزك السري.',
        'user': {'id': 1, 'name': 'سالم', 'email': 's@x.test', 'permissions': ['sell'], 'establishment': {'name': 'مقهى'}, 'branches': [], 'has_pin': true},
      },
    });
    Future<void> enter(String pin) async {
      for (final k in pin.split('')) {
        await t.tap(find.text(k).last);
      }
      await t.tap(find.byIcon(Icons.arrow_forward_rounded));
      await t.pumpAndSettle();
    }

    await t.tap(find.text('سالم'));
    await t.pumpAndSettle();
    expect(find.text('أدخل رمزك للمتابعة'), findsNothing);
    expect(find.text('عيّن رمزك السري'), findsOneWidget);

    await enter('2580');
    expect(find.text('أكّد رمزك السري'), findsOneWidget);
    await enter('2581');
    expect(find.text('الرمزان غير متطابقين، أعد إدخاله.'), findsOneWidget);
    expect(find.text('عيّن رمزك السري'), findsOneWidget);
    expect(sent.where((s) => s['path'] == '/api/v1/auth/pin'), isEmpty);

    await enter('2580');
    await enter('2580');
    expect(sent.where((s) => s['path'] == '/api/v1/auth/pin').single, {'path': '/api/v1/auth/pin', 'pin': '2580', 'pin_confirmation': '2580'});
    expect(sent.where((s) => s['path'] == '/api/v1/auth/switch'), isEmpty);
    expect(app.tabletLocked, isFalse);
    expect(app.tabletPinUsed, isTrue);
    expect(app.user!.hasPin, isTrue);
    expect(find.text('سالم'), findsOneWidget);
  });

  testWidgets('القفل لمن لا رمز له: «موظف آخر له رمز» يرجع إلى إدخال الرمز والتبديل', (t) async {
    final (app, _) = await _pump(t, hasPin: false);
    await t.tap(find.text('سالم'));
    await t.pumpAndSettle();
    await t.tap(find.text('موظف آخر له رمز'));
    await t.pumpAndSettle();
    expect(find.text('أدخل رمزك للمتابعة'), findsOneWidget);
    for (final k in ['4', '3', '2', '1']) {
      await t.tap(find.text(k).last);
    }
    await t.tap(find.byIcon(Icons.arrow_forward_rounded));
    await t.pumpAndSettle();
    expect(app.tabletLocked, isFalse);
    expect(app.user!.name, 'نورة');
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
    await t.tap(find.textContaining('تأكيد الدفع'));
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

  group('بمستوى نقطة البيع في الويب (TAS-3695)', () {
    final customers = {
      'data': [
        {'id': 41, 'key': 'p41', 'name': 'نورة سالم', 'phone': '0551234567'},
      ],
    };
    final addresses = {
      'addresses': [
        {'id': 'a1', 'label': 'العمل', 'line': 'الرياض، العليا', 'default': false, 'pin': false, 'lat': null, 'lng': null},
        {'id': 'a2', 'label': 'البيت', 'line': 'النرجس، طريق الملك سلمان', 'default': true, 'pin': true, 'lat': 24.85, 'lng': 46.66, 'phone': null, 'contact': null},
      ],
    };

    testWidgets('العميل كما في التجزئة: يُختار بالبحث فيُعبّأ جواله واسمه، وعنوانه الافتراضي بموقعه في طلب التوصيل', (t) async {
      final (_, sent) = await _pump(t, services: ['delivery', 'pickup'], extra: {'/api/v1/customers': customers, '/api/v1/customers/41/addresses': addresses});
      await t.tap(find.text('ابحث عن العميل أو أضفه'));
      await t.pumpAndSettle();
      await t.tap(find.text('نورة سالم'));
      await t.pumpAndSettle();
      // الجوال والاسم من ملف العميل، وحقلاهما خلف زر التعديل
      expect(find.widgetWithText(TextField, '0551234567'), findsNothing);
      await t.tap(find.byTooltip('تعديل جوال المستلم واسمه'));
      await t.pump();
      expect(find.widgetWithText(TextField, '0551234567'), findsOneWidget);
      // العنوان الافتراضي مختار سطرًا واحدًا، وباقي العناوين خلف «تغيير»
      expect(find.text('البيت · الافتراضي'), findsOneWidget);
      expect(find.text('العمل'), findsNothing);
      expect(find.text('تغيير (2)'), findsOneWidget);

      await t.tap(find.text('لاتيه'));
      await t.pump();
      await t.tap(find.text('الدفع'));
      await t.pumpAndSettle();
      expect(find.text('العميل: نورة سالم'), findsOneWidget);
      expect(find.text('آجل'), findsOneWidget); // الآجل يظهر مع عميل فقط
      await t.tap(find.textContaining('تأكيد الدفع'));
      await t.pumpAndSettle();
      final total = sent.firstWhere((s) => s['path'] == '/api/v1/pos/total');
      expect(total['party_id'], 41);
      final sale = sent.firstWhere((s) => s['path'] == '/api/v1/pos/sales');
      expect(sale['party_id'], 41);
      expect(sale['restaurant']['delivery'], {'name': 'نورة سالم', 'phone': '0551234567', 'address': 'البيت — النرجس، طريق الملك سلمان', 'lat': 24.85, 'lng': 46.66});
    });

    testWidgets('عنوان آخر من عناوين العميل يستبدل الأول، أو يُكتب العنوان يدويًا، ثم إزالة العميل', (t) async {
      await _pump(t, services: ['delivery'], extra: {'/api/v1/customers': customers, '/api/v1/customers/41/addresses': addresses});
      await t.tap(find.text('ابحث عن العميل أو أضفه'));
      await t.pumpAndSettle();
      await t.tap(find.text('نورة سالم'));
      await t.pumpAndSettle();
      await t.tap(find.text('تغيير (2)'));
      await t.pump();
      await t.tap(find.text('العمل'));
      await t.pump();
      expect(find.text('البيت · الافتراضي'), findsNothing);
      // عنوان يُكتب يدويًا بدل المحفوظ
      await t.tap(find.byTooltip('عنوان آخر أو من الخريطة'));
      await t.pump();
      expect(find.byTooltip('عنوان آخر أو من الخريطة'), findsNothing);
      await t.tap(find.byTooltip('إزالة العميل'));
      await t.pump();
      expect(find.text('ابحث عن العميل أو أضفه'), findsOneWidget);
    });

    // BUG-4673: إزالة العميل كانت تُبقي عنوانه وجواله، فيذهب الطلب إلى عنوانه، وتبدأ نافذة البحث بجواله، ولا يُختار عنوانه الافتراضي إن عاد
    testWidgets('إزالة العميل تمسح عنوانه وموقعه وجواله، وإعادة اختياره تختار عنوانه الافتراضي', (t) async {
      final (_, sent) = await _pump(t, services: ['delivery'], extra: {'/api/v1/customers': customers, '/api/v1/customers/41/addresses': addresses});
      await t.tap(find.text('ابحث عن العميل أو أضفه'));
      await t.pumpAndSettle();
      await t.tap(find.text('نورة سالم'));
      await t.pumpAndSettle();
      expect(find.text('البيت · الافتراضي'), findsOneWidget);

      await t.tap(find.byTooltip('إزالة العميل'));
      await t.pump();
      expect(find.text('ابحث عن العميل أو أضفه'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'النرجس، طريق الملك سلمان'), findsNothing);
      expect(find.textContaining('النرجس'), findsNothing);
      expect(find.widgetWithText(TextField, '0551234567'), findsNothing);

      // نافذة البحث تبدأ فارغة، ثم يعود العميل بعنوانه الافتراضي
      await t.tap(find.text('ابحث عن العميل أو أضفه'));
      await t.pumpAndSettle();
      final q = t.widget<TextField>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).first);
      expect(q.controller!.text, '');
      await t.tap(find.text('نورة سالم'));
      await t.pumpAndSettle();
      expect(find.text('البيت · الافتراضي'), findsOneWidget);

      await t.tap(find.text('لاتيه'));
      await t.pump();
      await t.tap(find.text('الدفع'));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('تأكيد الدفع'));
      await t.pumpAndSettle();
      final sale = sent.firstWhere((s) => s['path'] == '/api/v1/pos/sales');
      expect(sale['restaurant']['delivery'], {'name': 'نورة سالم', 'phone': '0551234567', 'address': 'البيت — النرجس، طريق الملك سلمان', 'lat': 24.85, 'lng': 46.66});
    });

    testWidgets('عميل جديد بالاسم والجوال من نافذة الاختيار', (t) async {
      final (_, sent) = await _pump(t, services: ['pickup'], extra: {
        'GET /api/v1/customers': {'data': []},
        'POST /api/v1/customers': {
          'party': {'id': 77, 'name': 'خالد', 'phone': '0567778888'},
        },
        '/api/v1/customers/77/addresses': {'addresses': []},
      });
      await t.tap(find.text('ابحث عن العميل أو أضفه'));
      await t.pumpAndSettle();
      await t.tap(find.text('+ إضافة'));
      await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'اسم العميل'), 'خالد');
      await t.enterText(find.widgetWithText(TextField, 'الجوال'), '0567778888');
      await t.tap(find.text('حفظ واختيار'));
      await t.pumpAndSettle();
      expect(sent.firstWhere((s) => s['path'] == '/api/v1/customers'), {'path': '/api/v1/customers', 'name': 'خالد', 'phone': '0567778888'});
      expect(find.text('خالد'), findsWidgets);
      expect(find.text('0567778888'), findsOneWidget); // في بطاقة العميل
    });

    // طلب حسن 21/12: «مش نفس التجزئة عند إضافة عميل مش موجود» — زر «+ إضافة» داخل البحث كما في الويب (كبسولة بهامش متساوٍ، طلب حسن 21/12: «شكله مش أفضل شي»)، وبلا نتائج زر رئيسي يضيف ما كُتب
    testWidgets('عميل غير موجود كما في التجزئة: «إضافة «…» كعميل جديد» يبدأ النموذج بما كُتب (الاسم، أو الجوال للأرقام)', (t) async {
      await _pump(t, services: ['pickup'], extra: {'GET /api/v1/customers': {'data': []}});
      await t.tap(find.text('ابحث عن العميل أو أضفه'));
      await t.pumpAndSettle();
      expect(find.text('+ إضافة'), findsOneWidget);
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'بدر');
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
      expect(find.text('لا توجد نتائج لـ «بدر».'), findsOneWidget);
      await t.tap(find.text('إضافة «بدر» كعميل جديد'));
      await t.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'بدر'), findsOneWidget);
      await t.tap(find.text('رجوع'));
      await t.pumpAndSettle();
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '0551234567');
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.text('حفظ واختيار'), findsOneWidget);
      expect(find.widgetWithText(TextField, '0551234567'), findsOneWidget);
    });

    testWidgets('إرسال للمطبخ بلا طاولات كما في الويب: يحفظ الطلب بعميله، والفاتورة تبدأ من جديد ولا تنتظر الطابعة', (t) async {
      final (_, sent) = await _pump(t, services: ['takeaway', 'pickup'], extra: {
        '/api/v1/customers': customers,
        '/api/v1/customers/41/addresses': {'addresses': []},
        'POST /api/v1/restaurant/orders': {
          'order': {'number': 9, 'held': false},
          'ticket_keys': ['k1'],
          'kitchen_print': 'device',
        },
      });
      await t.tap(find.text('استلام'));
      await t.pump();
      await t.tap(find.text('ابحث عن العميل أو أضفه'));
      await t.pumpAndSettle();
      await t.tap(find.text('نورة سالم'));
      await t.pumpAndSettle();
      await t.tap(find.text('لاتيه'));
      await t.pump();
      await t.tap(find.text('إرسال للمطبخ'));
      await t.pumpAndSettle();
      final o = sent.firstWhere((s) => s['path'] == '/api/v1/restaurant/orders');
      expect(o['service'], 'pickup');
      expect(o['party_id'], 41);
      expect(o['delivery'], {'name': 'نورة سالم', 'phone': '0551234567'});
      expect(find.text('أُرسل الطلب #9 إلى المطبخ.'), findsOneWidget);
      expect(find.text('الطلب فارغ'), findsOneWidget);
      expect(find.text('ابحث عن العميل أو أضفه'), findsOneWidget);
    });

    testWidgets('التعليق والمعلقة: الفاتورة تُعلّق فتفرغ السلة، وتُسترجع بأصنافها', (t) async {
      await _pump(t);
      await t.tap(find.text('لاتيه'));
      await t.pump();
      await t.tap(find.text('تعليق'));
      await t.pumpAndSettle();
      expect(find.text('الطلب فارغ'), findsOneWidget);
      await t.tap(find.text('المعلقة'));
      await t.pumpAndSettle();
      expect(find.text('الفواتير المعلقة'), findsOneWidget);
      await t.tap(find.widgetWithText(ListTile, money(15)));
      await t.pumpAndSettle();
      expect(find.text('الطلب فارغ'), findsNothing);
      expect(find.text('لاتيه'), findsNWidgets(2)); // في القائمة وفي السلة
    });

    testWidgets('تبويبات الفواتير: «+ فاتورة» تفتح فاتورة مستقلة، والتبديل يرجع أصناف كل فاتورة، وتُحفظ على الجهاز', (t) async {
      final (app, _) = await _pump(t);
      await t.tap(find.text('لاتيه'));
      await t.pump();
      await t.ensureVisible(find.text('فاتورة'));
      await t.tap(find.text('فاتورة'));
      await t.pumpAndSettle();
      expect(find.text('الطلب فارغ'), findsOneWidget);
      expect(find.text('فاتورة 2'), findsOneWidget);
      await t.ensureVisible(find.textContaining('فاتورة 1'));
      await t.tap(find.textContaining('فاتورة 1'));
      await t.pumpAndSettle();
      expect(find.text('الطلب فارغ'), findsNothing);
      await t.pump(const Duration(seconds: 1));
      final saved = app.cached('pos-tabs:5')!;
      expect((saved['tabs'] as List).length, 2);
      expect((saved['tabs'] as List).first['lines'].first['product_id'], 1);
    });

    testWidgets('التحويل كما في الويب: الطريقة بنوعها، وحسابها الوحيد مختار، ورقم التحويل مطلوب', (t) async {
      final (_, sent) = await _pump(t, extra: {
        '/api/v1/pos/total': {
          'data': {
            'total': 15,
            'terminals': [],
            'accounts': [
              {
                'id': 3, 'name': 'الراجحي', 'type': 'bank', 'bank_name': 'الراجحي',
                'req': {
                  'fields': [
                    {'key': 'reference', 'label': 'رقم التحويل', 'input': 'text', 'required': true},
                  ],
                  'attachments': [],
                },
              },
            ],
          },
        },
      });
      await t.tap(find.text('لاتيه'));
      await t.pump();
      await t.tap(find.text('الدفع'));
      await t.pumpAndSettle();
      await t.tap(find.text('تحويل بنكي'));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('تأكيد الدفع'));
      await t.pump();
      expect(find.text('اكتب رقم التحويل.'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'رقم التحويل'), 'TR-1');
      await t.tap(find.textContaining('تأكيد الدفع'));
      await t.pumpAndSettle();
      expect(sent.firstWhere((s) => s['path'] == '/api/v1/pos/sales')['payments'], [
        {'method': 'transfer', 'amount': 15, 'financial_account_id': 3, 'reference': 'TR-1'},
      ]);
    });

    testWidgets('إصدار مباشر نقدًا بالمبلغ نفسه بلا خطوات', (t) async {
      final (_, sent) = await _pump(t);
      await t.tap(find.text('لاتيه'));
      await t.pump();
      await t.tap(find.text('إصدار مباشر نقدًا'));
      await t.pumpAndSettle();
      expect(sent.firstWhere((s) => s['path'] == '/api/v1/pos/sales')['payments'], [
        {'method': 'cash', 'amount': 30},
      ]);
      expect(find.text('رقم الطلب'), findsOneWidget);
    });

    testWidgets('الجوال: الأصناف بالشاشة كلها، وشريط الإجمالي يفتح السلة ويرجع منها', (t) async {
      await _pump(t, size: const Size(400, 860));
      expect(find.text('الطلب فارغ'), findsNothing);
      await t.tap(find.text('لاتيه'));
      await t.pump();
      await t.tap(find.text('السلة'));
      await t.pumpAndSettle();
      expect(find.text('إرسال للمطبخ'), findsOneWidget);
      expect(find.text('لاتيه'), findsOneWidget);
      await t.tap(find.byTooltip('رجوع إلى الأصناف'));
      await t.pumpAndSettle();
      expect(find.text('كرواسون'), findsOneWidget);
    });
  });

  testWidgets('«الوردية / الإغلاق» في العمليات يفتح شاشة الوردية لا الأجهزة المتصلة (TAS-3705)', (t) async {
    await _pump(t, permissions: ['sell', 'open-registers'], extra: {
      '/api/v1/registers/5/session': {
        'data': {
          'register': {'id': 5, 'key': 'r', 'name': 'صندوق 1'},
          'session': null,
          'can_open': true,
          'denominations': [500, 100],
          'count_denominations': false,
        },
      },
    });
    await t.tap(find.byTooltip('العمليات'));
    await t.pumpAndSettle();
    await t.tap(find.text('الوردية / الإغلاق'));
    await t.pumpAndSettle();
    expect(find.byType(ShiftScreen), findsOneWidget);
    expect(find.text('الأجهزة المتصلة'), findsNothing);
    expect(find.byKey(const Key('shift-open')), findsOneWidget);
  });

  testWidgets('صنف رسوم التوصيل لا يظهر في شبكة الأصناف كما في الويب', (t) async {
    await _pump(t);
    expect(find.text('لاتيه'), findsOneWidget);
    expect(find.text('رسوم التوصيل'), findsNothing);
  });

  // TAS-3714 (طلب حسن 21/12): «وضع الشاشة الممتلية» و«تقريب لشاشة نقطة البيع» للكاشير
  testWidgets('حجم العرض من «العمليات»: يُحفظ على الجهاز، والمختار ظاهر عند فتحها مرة أخرى', (t) async {
    final (app, _) = await _pump(t);
    await t.tap(find.text('العمليات'));
    await t.pumpAndSettle();
    expect(t.widget<ChoiceChip>(find.byKey(const ValueKey('ui-scale-1.0'))).selected, isTrue);
    await t.tap(find.text('130٪'));
    await t.pumpAndSettle();
    expect(app.uiScale, 1.3);
    expect((await SharedPreferences.getInstance()).getDouble('uiScale'), 1.3);
    expect(find.byType(ChoiceChip), findsNothing); // أُغلقت القائمة
    await t.tap(find.text('العمليات'));
    await t.pumpAndSettle();
    expect(t.widget<ChoiceChip>(find.byKey(const ValueKey('ui-scale-1.3'))).selected, isTrue);
  });

  testWidgets('ملء الشاشة: الزر يفعّله ويحفظه، ثم يصير زر الخروج', (t) async {
    final (app, _) = await _pump(t);
    expect(find.byTooltip('ملء الشاشة'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('fullscreen')));
    await t.pumpAndSettle();
    expect(app.posFullscreen, isTrue);
    expect((await SharedPreferences.getInstance()).getBool('posFullscreen'), isTrue);
    expect(find.byTooltip('الخروج من ملء الشاشة'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('fullscreen')));
    await t.pumpAndSettle();
    expect(app.posFullscreen, isFalse);
  });

  testWidgets('التكبير يبني الواجهة على عرض أصغر فتتكيف الأعمدة (1280 بحجم 125٪ = 1024)، واللمس يصل لمكانه', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Size? seen;
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => UiScale(scale: 1.25, child: child!),
      home: Builder(builder: (c) {
        seen = MediaQuery.sizeOf(c);
        return Scaffold(body: Align(alignment: Alignment.bottomRight, child: SizedBox(width: 100, height: 100, child: GestureDetector(key: const ValueKey('box'), onTap: () => taps++, child: const ColoredBox(color: Colors.black)))));
      }),
    ));
    expect(seen, const Size(1024, 640));
    // المربع 100 منطقيًا يُرسم 125 على الشاشة في الزاوية
    expect(t.getSize(find.byKey(const ValueKey('box'))), const Size(100, 100));
    expect(t.getTopLeft(find.byKey(const ValueKey('box'))), const Offset(1280 - 125, 800 - 125));
    expect(t.getBottomRight(find.byKey(const ValueKey('box'))), const Offset(1280, 800));
    await t.tapAt(const Offset(1280 - 60, 800 - 60));
    expect(taps, 1);
  });

  testWidgets('شاشة العميل المربوطة (TAS-3715): السلة وإجماليها تُرسل إليها مع كل تغيير، و«شكرًا» برقم الفاتورة والباقي بعد الدفع', (t) async {
    final (_, sent) = await _pump(t, extra: {
      '/api/v1/pos/screens': {
        'screens': [
          {'key': 'abcdefghijklmnopqrst', 'device': 'Android'},
        ],
      },
      'POST /api/v1/pos/screens-push': {'screens': 1},
    });
    await t.tap(find.text('لاتيه'));
    await t.tap(find.text('لاتيه').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    // تغييران متتاليان = إرسال واحد
    final pushes = sent.where((s) => s['path'] == '/api/v1/pos/screens-push').toList();
    expect(pushes, hasLength(1));
    final st = pushes.single['state'] as Map<String, dynamic>;
    expect(pushes.single['register'], 5);
    // منشأة أسعارها بلا ضريبة: الشاشة تعرض الصافي والضريبة والإجمالي الذي يدفعه العميل
    expect([st['type'], st['net'], st['vat'], st['total'], st['lines'][0]['name'], st['lines'][0]['qty'], st['lines'][0]['total']], ['cart', 30.0, 4.5, 34.5, 'لاتيه', 2.0, 30.0]);

    await t.tap(find.text('الدفع'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'المبلغ المستلم'), '50');
    await t.tap(find.textContaining('تأكيد الدفع'));
    await t.pumpAndSettle();
    final done = sent.where((s) => s['path'] == '/api/v1/pos/screens-push').map((s) => s['state'] as Map).firstWhere((s) => s['type'] == 'done');
    expect([done['number'], done['total'], done['change']], ['INV-00009', 30.0, 20.0]);
    await t.pump(const Duration(milliseconds: 400));
  });
}

