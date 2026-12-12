import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabeel_staff/api.dart';
import 'package:sabeel_staff/models.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _cable() => {
      'id': 12,
      'sku': 'CBL-01',
      'name': 'كيبل USB-C',
      'type': 'product',
      'unit': 'قطعة',
      'price': 30,
      'vat_rate': 15,
      'stock': 40,
      'barcodes': ['111'],
      'units': [
        {'id': 5, 'name': 'علبة', 'factor': 10, 'price': 270, 'barcode': '222'},
      ],
    };

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

void main() {
  group('السلة', () {
    test('الإجمالي يطابق حساب السيرفر (شامل / غير شامل الضريبة)', () {
      final p = Product.fromJson(_cable());
      final line = CartLine(p, 5, 2)..discount = 40;
      expect(line.price, 270);
      expect(line.total(true), 500); // 2×270−40
      expect(line.total(false), closeTo(575, .001)); // +15%
    });

    test('نفس الصنف ونفس الوحدة يزيد الكمية، والوحدة المختلفة سطر جديد', () async {
      SharedPreferences.setMockInitialValues({});
      final app = AppState(await SharedPreferences.getInstance(), defaultServer: 'http://x');
      final p = Product.fromJson(_cable());
      app.add(p);
      app.add(p);
      app.add(p, unitId: 5);
      expect(app.cartCount, 2);
      expect(app.cart.first.quantity, 2);
      expect(app.qtyOf(p), 12); // 2 قطع + علبة (10)
      app.setQty(app.cart.first, 0);
      expect(app.cartCount, 1);
    });
  });

  group('API', () {
    test('الدخول بالجوال يطلب رمز التحقق ثم يكمل الجلسة بالرمز (TAS-3101)', () async {
      final sent = <Map<String, dynamic>>[];
      final api = Api(
        baseUrl: 'http://pos.test',
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          sent.add(body);
          if (req.url.path.endsWith('/auth/login')) {
            return _json({
              'message': 'أرسلنا رمز التحقق إلى جوالك 050•••••00.',
              'code': 'TWO_FACTOR_REQUIRED',
              'two_factor': {'challenge': 'ch-1', 'method': 'sms', 'methods': ['sms', 'email'], 'resend_in': 60, 'can_resend': true},
            }, 422);
          }
          expect(req.url.path, '/api/v1/auth/two-factor');
          return _json({
            'access_token': 'a1',
            'refresh_token': 'r1',
            'user': {'id': 1, 'name': 'مالك', 'email': 'o@x.sa', 'role': 'owner', 'permissions': [], 'establishment': {'id': 1, 'name': 'متجر'}, 'branches': []},
          });
        }),
      );
      final tf = await api.login('0500000000', 'secret', 'phone', deviceId: 'd').then<TwoFactorRequired?>((_) => null, onError: (e) => e as TwoFactorRequired);
      expect(sent.first['phone'], '0500000000');
      expect(sent.first.containsKey('email'), isFalse);
      expect(tf!.challenge, 'ch-1');
      expect(tf.methods, ['sms', 'email']);
      expect(tf.resendIn, 60);
      final (token, refresh, user) = await api.twoFactor(tf.challenge, '123456');
      expect((token, refresh, user.id), ('a1', 'r1', 1));
      expect(sent.last, {'challenge': 'ch-1', 'code': '123456'});
    });

    test('خطأ التحقق 422 يرجّع أول رسالة', () async {
      final api = Api(
        baseUrl: 'http://pos.test/',
        token: 't',
        client: MockClient((req) async {
          expect(req.url.toString(), 'http://pos.test/api/v1/invoice-requests');
          expect(req.headers['Authorization'], 'Bearer t');
          return _json({
            'message': 'invalid',
            'errors': {
              'cash_register_id': ['الصندوق غير متاح لك.']
            }
          }, 422);
        }),
      );
      expect(() => api.submitRequest({}), throwsA(isA<ApiException>().having((e) => e.message, 'message', 'الصندوق غير متاح لك.')));
    });

    test('401 يستدعي onUnauthorized', () async {
      var called = false;
      final api = Api(baseUrl: 'http://pos.test', token: 'old', client: MockClient((_) async => _json({'message': 'Unauthenticated.'}, 401)))
        ..onUnauthorized = () => called = true;
      await expectLater(api.me(), throwsA(isA<ApiException>().having((e) => e.unauthorized, 'unauthorized', true)));
      expect(called, isTrue);
    });

    test('401 بأكسس منتهٍ: تجديد واحد للطلبات المتوازية ثم تُعاد بالتوكن الجديد', () async {
      var refreshes = 0;
      String? saved;
      final api = Api(
        baseUrl: 'http://pos.test',
        token: 'old',
        refreshToken: 'rt1',
        client: MockClient((req) async {
          if (req.url.path.endsWith('/auth/refresh')) {
            refreshes++;
            expect(jsonDecode(req.body)['refresh_token'], 'rt1');
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return _json({'access_token': 'new', 'refresh_token': 'rt2'});
          }
          if (req.headers['Authorization'] != 'Bearer new') return _json({'message': 'Unauthenticated.'}, 401);
          return _json({'user': {'id': 1, 'name': 'موظف', 'email': 'e@x.test', 'establishment': {'name': 'سبيل'}}});
        }),
      )..onTokens = (a, r) async => saved = '$a/$r';
      final users = await Future.wait([api.me(), api.me(), api.me()]);
      expect(users.length, 3);
      expect(refreshes, 1);
      expect(api.token, 'new');
      expect(api.refreshToken, 'rt2');
      expect(saved, 'new/rt2');
    });

    test('رفض الرفرش يعيد إلى الدخول، وانقطاع الشبكة أثناء التجديد لا يخرج المستخدم', () async {
      var called = false;
      var offline = true;
      final api = Api(
        baseUrl: 'http://pos.test',
        token: 'old',
        refreshToken: 'rt1',
        client: MockClient((req) async {
          if (req.url.path.endsWith('/auth/refresh')) {
            if (offline) throw Exception('no network');
            return _json({'message': 'x', 'code': 'REFRESH_REUSED'}, 401);
          }
          return _json({'message': 'Unauthenticated.'}, 401);
        }),
      )..onUnauthorized = () => called = true;
      await expectLater(api.me(), throwsA(isA<ApiException>().having((e) => e.unauthorized, 'unauthorized', false)));
      expect(called, isFalse);
      expect(api.refreshToken, 'rt1');
      offline = false;
      await expectLater(api.me(), throwsA(isA<ApiException>().having((e) => e.unauthorized, 'unauthorized', true)));
      expect(called, isTrue);
      expect(api.refreshToken, isNull);
    });

    test('باركود الكرتون يرجّع الوحدة، والفاتورة الصادرة تُقرأ', () async {
      final api = Api(
        baseUrl: 'http://pos.test',
        token: 't',
        client: MockClient((req) async {
          if (req.url.path.contains('/barcode/')) return _json({'data': _cable(), 'unit_id': 5});
          return _json({
            'data': {
              'id': 7,
              'key': 'req7key0000000000000',
              'number': 'REQ-MAIN-000007',
              'status': 'accepted',
              'status_label': 'تم إصدار الفاتورة',
              'cash_register': {
                'id': 3,
                'name': 'صندوق 1',
                'branch': {'id': 1, 'code': 'MAIN', 'name': 'الرئيسي'}
              },
              'items': [
                {'name': 'كيبل', 'unit': 'علبة', 'quantity': 1, 'price': 270, 'discount': 0, 'line_total': 270}
              ],
              'estimated_total': 270,
              'invoice': {'id': 91, 'number': 'INV-1', 'total': 270, 'vat': 35.22, 'public_url': 'http://localhost/i/abc', 'pdf_url': 'http://localhost/i/abc/pdf'},
            }
          });
        }),
      );
      final (p, unit) = await api.barcode('222', 3);
      expect(unit, 5);
      expect(p.unitById(unit).name, 'علبة');
      final r = await api.request('req7key0000000000000');
      expect(r.key, 'req7key0000000000000');
      expect(r.isPending, isFalse);
      expect(r.invoice!.total, 270);
      expect(r.branchName, 'الرئيسي');
    });
  });

  test('حالة الحضور من التطبيق', () {
    final s = AttendanceStatus.fromJson({
      'employee': {'name': 'محمد', 'code': 'EMP-0003', 'branch': {'name': 'الرئيسي'}, 'shift_start': '14:00', 'shift_end': '22:00'},
      'today': {'is_off_day': false, 'check_in': '14:20', 'check_out': null, 'late_minutes': 20, 'worked_minutes': 0, 'can_check_in': false, 'can_check_out': true},
      'month': {'work_days': 26, 'present_days': 20, 'absent_days': 1, 'late_minutes': 75},
      'leave_balance': 39.6,
    });
    expect(s.canCheckOut, isTrue);
    expect(s.lateMinutes, 20);
    expect(minutesLabel(s.monthLate), '1 س 15 د');
    expect(s.leaveBalance, 39.6);
  });

  test('variant set matches the picked options and greys out unavailable values', () {
    Map<String, dynamic> v(int id, String color, String size, double stock, double price) =>
        {'id': id, 'sku': 'SHOE-$id', 'name': 'حذاء $color $size', 'unit': 'زوج', 'price': price, 'stock': stock, 'parent_id': 7, 'variant': {'اللون': color, 'المقاس': size}};
    final set = VariantSet.fromJson({
      'parent': {
        'id': 7,
        'key': 'shoe7key000000000000',
        'name': 'حذاء رياضي',
        'options': [
          {'name': 'اللون', 'values': ['أسود', 'أبيض']},
          {'name': 'المقاس', 'values': ['42', '44']},
        ],
      },
      'data': [v(1, 'أسود', '42', 3, 239), v(2, 'أسود', '44', 0, 259), v(3, 'أبيض', '42', 0, 239), v(4, 'أبيض', '44', 5, 259)],
    });
    expect(set.parentKey, 'shoe7key000000000000');
    expect(set.match({'اللون': 'أسود'}), isNull);
    expect(set.match({'اللون': 'أبيض', 'المقاس': '44'})!.id, 4);
    expect(set.match({'اللون': 'أبيض', 'المقاس': '44'})!.variantLabel, 'أبيض / 44');
    // بعد اختيار الأسود: 44 نافد، و42 متوفر
    expect(set.available('المقاس', '44', {'اللون': 'أسود'}), isFalse);
    expect(set.available('المقاس', '42', {'اللون': 'أسود'}), isTrue);
    // بدون اختيار: كل قيمة لها متغير متوفر
    expect(set.available('اللون', 'أبيض', {}), isTrue);

    final grouped = Product.fromJson({...v(1, 'أسود', '42', 3, 239), 'group': {'parent_id': 7, 'parent_key': 'shoe7key000000000000', 'name': 'حذاء رياضي', 'count': 4, 'price_min': 239, 'price_max': 259, 'stock': 8}});
    expect(grouped.group!.count, 4);
    expect(grouped.group!.priceMax, 259);
    expect(grouped.group!.parentKey, 'shoe7key000000000000');
    expect(Customer.fromJson({'id': 1, 'name': 'محمد', 'loyalty_points': 679}).loyaltyPoints, 679);
    expect(Customer.fromJson({'id': 1, 'key': 'cust1key000000000000', 'name': 'محمد'}).key, 'cust1key000000000000');
  });

  test('staff notification parses and links to its request', () {
    final n = StaffNote.fromJson({
      'id': '9b1c', 'kind': 'invoice_request.accepted', 'title': 'تم تحصيل طلب الفاتورة REQ-1', 'body': 'الفاتورة INV-1',
      'tone': 'good', 'ref_type': 'invoice_request', 'ref_id': 7, 'ref_key': 'req7key0000000000000', 'read': false, 'created_at': '2026-11-27T10:00:00+03:00',
    });
    expect(n.refId, 7);
    expect(n.refKey, 'req7key0000000000000');
    expect(n.refType, 'invoice_request');
    expect(n.read, isFalse);
    expect(n.createdAt, isNotNull);
  });

  group('وضع النادل', () {
    test('الصندوق بوضع المطعم وإضافات الصنف تُقرأ من الكتالوج', () {
      final r = Register.fromJson({'id': 1, 'code': 'R1', 'name': 'الكاشير', 'branch': {'id': 2, 'code': 'B1', 'name': 'الفرع'}, 'is_open': true, 'restaurant': true});
      expect(r.restaurant, isTrue);
      final p = Product.fromJson({
        ..._cable(),
        'modifiers': [
          {'id': 3, 'name': 'الحجم', 'min': 1, 'max': 1, 'options': [{'id': 7, 'name': 'عادي', 'price': 0, 'default': true}, {'id': 8, 'name': 'كبير', 'price': 5}]},
          {'id': 4, 'name': 'الإضافات', 'min': 0, 'max': null, 'options': [{'id': 9, 'name': 'جبن', 'price': '4.00'}]},
        ],
      });
      expect(p.modifiers.length, 2);
      expect(p.modifiers.first.single, isTrue);
      expect(p.modifiers.first.options.first.isDefault, isTrue);
      expect(p.modifiers.last.max, isNull);
      expect(p.modifiers.last.options.first.price, 4);
      expect(Product.fromJson(_cable()).modifiers, isEmpty);
    });

    test('حفظ طلب الطاولة يرسل إلى مسار التعديل عند وجود الطلب', () async {
      final paths = <String>[];
      final api = Api(baseUrl: 'http://x', token: 't', client: MockClient((req) async {
        paths.add('${req.method} ${req.url.path}');
        return _json({'order': {'id': 5, 'key': 'ord5key0000000000000', 'number': 2}});
      }));
      await api.saveRestaurantOrder({'items': []});
      await api.saveRestaurantOrder({'items': []}, key: 'ord5key0000000000000');
      await api.restaurantOrder('ord5key0000000000000');
      await api.cancelRestaurantOrder('ord5key0000000000000', 1);
      expect(paths, ['POST /api/v1/restaurant/orders', 'POST /api/v1/restaurant/orders/ord5key0000000000000', 'GET /api/v1/restaurant/orders/ord5key0000000000000', 'POST /api/v1/restaurant/orders/ord5key0000000000000/cancel']);
    });
  });
}
