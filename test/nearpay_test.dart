import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabeel_staff/api.dart';
import 'package:sabeel_staff/nearpay.dart';
import 'package:sabeel_staff/screens/softpos.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

/// الدفع بالبطاقة على جوال الموظف عبر نير باي Terminal SDK (TAS-4030)
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lfeen/nearpay-test');
  final calls = <String>[];
  late Map<String, Map Function(Map?)> native;

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    native = {
      'support': (_) => {'sdk': true, 'nfc': 'on', 'android_ok': true, 'missing_permissions': <String>[]},
      'init': (_) => {'ok': true},
      'jwtLogin': (_) => {'ok': true, 'terminal_uuid': 't-1'},
      'connect': (_) => {'ok': true, 'terminal_uuid': 't-1'},
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      final f = native[call.method];
      return f == null ? {'ok': false, 'error': 'NOT_MOCKED'} : f(call.arguments as Map?);
    });
  });

  NearPay nearPay() => NearPay(channel: channel);

  const cfg = {'environment': 'sandbox', 'tid': 'PS239210', 'login': 'jwt', 'jwt': 'eyJ.x.y'};

  group('توحيد رد Terminal SDK إلى حقول أجهزة الشبكة', () {
    test('رد الشراء المقبول: RRN ورمز الموافقة ونوع البطاقة والرقم المقنّع من إيصال مدى', () {
      final receipt = jsonEncode({
        'retrievalReferenceNumber': '601234567890',
        'approvalCode': {'value': 'A1B2C3', 'label': {}},
        'cardScheme': {
          'id': 'P1',
          'name': {'english': 'mada', 'arabic': 'مدى'},
        },
        'pan': '446404******1234',
        'isApproved': true,
        'actionCode': '000',
        'statusMessage': {'arabic': 'مقبولة', 'english': 'Approved'},
      });
      final r = NearPay.unify({
        'ok': true,
        'status': 'approved',
        'response': jsonEncode({
          'status': 'approved',
          'details': {'intentId': 'u-1'},
          'receipt': {'type': 'mada', 'id': 'r1', 'data': receipt},
          'transaction': {
            'id': 'tx-9',
            'card': {'pan': '446404******1234'},
            'events': [],
          },
        }),
      });
      expect(r['status'], 'approved');
      expect(r['rrn'], '601234567890');
      expect(r['auth_code'], 'A1B2C3');
      expect(r['card_scheme'], 'mada');
      expect(r['masked_pan'], '446404******1234');
      expect(r['response_code'], '000');
      expect(r['message'], 'مقبولة');
      expect((r['raw'] as Map)['transaction_id'], 'tx-9');
      expect((r['raw'] as Map)['intent_id'], 'u-1');
    });

    test('بلا JSON يُقرأ نص الإيصال احتياطًا، والمرفوضة declined', () {
      final r = NearPay.unify({
        'ok': true,
        'status': 'declined',
        'receipt': 'MadaReceipt(retrievalReferenceNumber=601234567891, cardScheme=VC, pan=411111******1111, isApproved=false, actionCode=116)',
      });
      expect(r['status'], 'declined');
      expect(r['rrn'], '601234567891');
      expect(r['card_scheme'], 'visa');
      expect(r['masked_pan'], '411111******1111');
      expect(r['response_code'], '116');
    });

    test('نوع البطاقة من الكائن المتداخل في نص الإيصال (BUG-5211)', () {
      final r = NearPay.unify({
        'ok': true,
        'status': 'approved',
        'receipt': 'MadaReceipt(retrievalReferenceNumber=744826000000, cardScheme=CardScheme(name=LanguageContent(arabic=مدى, english=mada), id=P1), pan=5069 68** **** 8386, isApproved=true, actionCode=000)',
      });
      expect(r['card_scheme'], 'mada');
      expect(r['masked_pan'], '5069 68** **** 8386');
      expect(NearPay.unify({'ok': true, 'status': 'approved', 'receipt': 'R(cardScheme=CardScheme(name=null, id=VC), pan=4115)'})['card_scheme'], 'visa');
    });

    test('فشل الـ SDK: إلغاء العميل cancelled، وغيره failed برسالة للكاشير', () {
      expect(NearPay.unify({'ok': false, 'error': 'TRANSACTION', 'message': 'TransactionFailure(message=Transaction Cancelled)'})['status'], 'cancelled');
      final f = NearPay.unify({'ok': false, 'error': 'NO_SDK'});
      expect(f['status'], 'failed');
      expect(f['message'], 'الدفع بالجوال غير متاح في هذه النسخة من التطبيق.');
      expect(f.containsKey('rrn'), isFalse);
    });

    test('رموز الشبكات وأسماؤها', () {
      expect(NearPay.scheme('P1'), 'mada');
      expect(NearPay.scheme('MC'), 'mastercard');
      expect(NearPay.scheme('AX'), 'amex');
      expect(
        NearPay.scheme({
          'name': {'english': 'MasterCard'},
        }),
        'mastercard',
      );
      expect(NearPay.scheme(null), isNull);
    });

    test('مراحل القراءة على شاشة العميل (TAS-4036)', () {
      expect(NearPay.screenStage('displayed'), 'waiting');
      expect(NearPay.screenStage('read_failed'), 'waiting');
      expect(NearPay.screenStage('reading'), 'reading');
      expect(NearPay.screenStage('pin'), 'pin');
      expect(NearPay.screenStage('read'), 'processing');
      expect(NearPay.screenStage('dismissed'), isNull);
    });
  });

  group('دعم الجهاز والبديل الاحتياطي', () {
    test('بلا NFC أو بلا SDK أو أندرويد قديم: السبب ظاهر ولا تهيئة', () async {
      native['support'] = (_) => {'sdk': true, 'nfc': 'none', 'android_ok': true};
      final s = await nearPay().support();
      expect(s.ok, isFalse);
      expect(s.reason, 'هذا الجوال لا يدعم NFC، فلا يقبل الدفع بالبطاقة عليه.');
      await expectLater(nearPay().ready(cfg), throwsA(isA<NearPayException>().having((e) => e.code, 'code', 'UNSUPPORTED')));
      expect(calls.where((c) => c == 'init'), isEmpty);

      native['support'] = (_) => {'sdk': false, 'nfc': 'on', 'android_ok': true};
      expect((await nearPay().support()).reason, 'الدفع بالجوال غير متاح في هذه النسخة من التطبيق.');
      native['support'] = (_) => {'sdk': true, 'nfc': 'off', 'android_ok': true};
      expect((await nearPay().support()).reason, 'شغّل NFC من إعدادات الجوال لقبول البطاقة.');
    });

    test('نسخة بلا القناة (iOS أو الويب أو نسخة قديمة) = غير متاح', () async {
      final np = NearPay(channel: const MethodChannel('lfeen/none'));
      expect((await np.support()).sdk, isFalse);
    });
  });

  group('عملية لا يرد عليها الـ SDK (BUG-5211)', () {
    // الشراء لا يرد إلا حين يُكمَل يدويًا، كما حدث بعد استرداد على جهاز حسن
    Completer<Map>? pending;
    setUp(() {
      pending = null;
      native['purchase'] = (_) => const {};
      native['cancel'] = (_) => {'ok': true};
      native['reverse'] = (_) => {'ok': true, 'status': 'approved'};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'purchase') return (pending = Completer<Map>()).future;
        final f = native[call.method];
        return f == null ? {'ok': false, 'error': 'NOT_MOCKED'} : f(call.arguments as Map?);
      });
    });

    test('القارئ لم يفتح في المهلة: تُلغى القراءة وترجع NO_READER برسالة للكاشير', () async {
      final np = nearPay()..readerTimeout = const Duration(milliseconds: 50);
      final r = await np.purchase(minor: 1950, uuid: 'u-1', reference: 'INV-1');
      expect(r['status'], 'failed');
      expect(r['response_code'], 'NO_READER');
      expect(calls, contains('cancel'));
    });

    test('إلغاء الكاشير لا يرد عليه الـ SDK: ترجع «أُلغيت» بعد المهلة، والموافقة المتأخرة تُعكس', () async {
      final np = nearPay()
        ..readerTimeout = const Duration(seconds: 5)
        ..cancelGrace = const Duration(milliseconds: 50);
      final result = np.purchase(minor: 1950, uuid: 'u-2', reference: 'INV-2');
      await Future<void>.delayed(Duration.zero);
      await np.cancel();
      expect((await result)['status'], 'cancelled');
      pending!.complete({'ok': true, 'status': 'approved'});
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(calls, contains('reverse'));
    });

    Future<void> event(String name) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(MethodCall('event', {'name': name})), (_) {});

    test('واجهة القراءة ظهرت ثم أُغلقت بلا رد (صورة حسن): ترجع CLOSED بعد المهلة', () async {
      final np = nearPay()
        ..readerTimeout = const Duration(milliseconds: 20)
        ..cancelGrace = const Duration(milliseconds: 50);
      final result = np.purchase(minor: 1950, uuid: 'u-4', reference: 'INV-4');
      await Future<void>.delayed(Duration.zero);
      await event('displayed');
      await Future<void>.delayed(const Duration(milliseconds: 40)); // القارئ ظهر: لا NO_READER
      await event('dismissed');
      final r = await result;
      expect(r['status'], 'failed');
      expect(r['response_code'], 'CLOSED');
    });

    test('بعد قراءة البطاقة لا يُنهي إغلاقُ الواجهة العملية، فتنتظر موافقة البنك', () async {
      final np = nearPay()
        ..readerTimeout = const Duration(milliseconds: 20)
        ..cancelGrace = const Duration(milliseconds: 20);
      final result = np.purchase(minor: 1950, uuid: 'u-5', reference: 'INV-5');
      await Future<void>.delayed(Duration.zero);
      await event('reading');
      await event('closed');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      pending!.complete({'ok': true, 'status': 'approved'});
      expect((await result)['status'], 'approved');
    });

    test('رد الـ SDK في وقته يُستخدم كما هو بلا عكس', () async {
      final np = nearPay()..readerTimeout = const Duration(seconds: 5);
      final result = np.purchase(minor: 1950, uuid: 'u-3', reference: 'INV-3');
      await Future<void>.delayed(Duration.zero);
      pending!.complete({'ok': true, 'status': 'approved'});
      expect((await result)['status'], 'approved');
      expect(calls, isNot(contains('reverse')));
    });
  });

  group('التجهيز والدخول', () {
    test('JWT من الخادم: تهيئة ثم دخول مرة واحدة للجهاز نفسه', () async {
      final np = nearPay();
      await np.ready(cfg);
      await np.ready(cfg);
      expect(calls, ['support', 'init', 'jwtLogin', 'support', 'init']);
    });

    test('OTP: أول مرة يدخل الموظف بجواله ويُحفظ معرّفه، ثم يُستخدم بلا رمز', () async {
      const otp = {'environment': 'sandbox', 'tid': 'PS239210', 'login': 'otp'};
      var asked = 0;
      await nearPay().ready(
        otp,
        otpLogin: () async {
          asked++;
          return 'user-7';
        },
      );
      expect(asked, 1);
      expect((await SharedPreferences.getInstance()).getString('nearpay.user.sandbox.PS239210'), 'user-7');
      calls.clear();
      await nearPay().ready(
        otp,
        otpLogin: () async {
          asked++;
          return null;
        },
      );
      expect(asked, 1);
      expect(calls, ['support', 'init', 'connect']);
    });

    test('الأذونات الناقصة تُطلب، والرفض يوقف الدفع برسالة', () async {
      native['support'] = (_) => {
        'sdk': true,
        'nfc': 'on',
        'android_ok': true,
        'missing_permissions': ['android.permission.READ_PHONE_STATE'],
      };
      native['permissions'] = (_) => {'ok': false};
      await expectLater(nearPay().ready(cfg), throwsA(isA<NearPayException>().having((e) => e.code, 'code', 'PERMISSION')));
    });
  });

  testWidgets('شاشة البيع: فتح العملية على الخادم، والقراءة بالمبلغ بالهللة، ثم النتيجة، والعكس إن لم تصدر الفاتورة', (tester) async {
    final seen = <String>[];
    final api = Api(
      baseUrl: 'https://pos.test',
      token: 't',
      client: MockClient((req) async {
        final body = req.body.isEmpty ? null : jsonDecode(req.body);
        seen.add('${req.url.path} ${body is Map ? jsonEncode(body) : ''}');
        if (req.url.path.endsWith('/softpos/terminals/5')) {
          return _json({
            'data': {'uuid': 'u-1', 'status': 'pending', 'minor': 8050, 'reference': 'abc123', 'nearpay': cfg},
          });
        }
        if (req.url.path.endsWith('/result')) {
          return _json({
            'data': {'uuid': 'u-1', 'approved': (body as Map)['status'] == 'approved'},
          });
        }
        return _json({
          'data': {'uuid': 'u-1', 'status': 'reversed'},
        });
      }),
    );
    Map? purchaseArgs;
    native['purchase'] = (a) {
      purchaseArgs = a;
      return {'ok': true, 'status': 'approved', 'receipt': 'R(retrievalReferenceNumber=601, cardScheme=P1, pan=4464******1234, isApproved=true)'};
    };
    native['reverse'] = (_) => {'ok': true, 'status': 'reversed'};
    final pay = SoftPos(api, nearPay: nearPay());
    String? uuid;
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final run = pay.charge(ctx, terminalId: 5, registerId: 2, amount: 80.5).then((v) => uuid = v);
    await tester.pumpAndSettle();
    await run;
    expect(uuid, 'u-1');
    expect(purchaseArgs, {'amount': 8050, 'uuid': 'u-1', 'reference': 'abc123'});
    expect(seen.first, '/api/v1/softpos/terminals/5 {"cash_register_id":2,"amount":80.5}');
    final result = jsonDecode(seen[1].substring(seen[1].indexOf(' ') + 1)) as Map;
    expect(seen[1], startsWith('/api/v1/softpos/u-1/result'));
    expect(result['status'], 'approved');
    expect(result['card_scheme'], 'mada');

    // الفاتورة رُفضت بعد القبول: تُعكس البطاقة في الجهاز ويُبلغ الخادم
    final msg = await pay.undo('u-1', 'نفد المخزون');
    expect(msg, 'أُلغيت عملية البطاقة ولم يُخصم المبلغ من العميل.');
    expect(calls, contains('reverse'));
    expect(seen.last, '/api/v1/softpos/u-1/reverse {"message":"نفد المخزون"}');
  });

  testWidgets('جوال لا يدعم NFC: لا خصم، والنتيجة failed للخادم، ويختار الكاشير طريقة أخرى', (tester) async {
    native['support'] = (_) => {'sdk': true, 'nfc': 'none', 'android_ok': true};
    final seen = <String>[];
    final api = Api(
      baseUrl: 'https://pos.test',
      token: 't',
      client: MockClient((req) async {
        seen.add('${req.url.path} ${req.body}');
        if (req.url.path.endsWith('/softpos/terminals/5')) {
          return _json({
            'data': {'uuid': 'u-2', 'minor': 1000, 'reference': 'r', 'nearpay': cfg},
          });
        }
        return _json({
          'data': {'uuid': 'u-2', 'approved': false, 'message': 'هذا الجوال لا يدعم NFC، فلا يقبل الدفع بالبطاقة عليه.'},
        });
      }),
    );
    final pay = SoftPos(api, nearPay: nearPay());
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    String? uuid = 'x';
    final run = pay.charge(ctx, terminalId: 5, registerId: 2, amount: 10).then((v) => uuid = v);
    await tester.pumpAndSettle();
    expect(find.text('هذا الجوال لا يدعم NFC، فلا يقبل الدفع بالبطاقة عليه.'), findsOneWidget);
    expect(find.text('اختر طريقة دفع أخرى أو جهاز شبكة آخر.'), findsOneWidget);
    await tester.tap(find.text('حسنًا'));
    await tester.pumpAndSettle();
    await run;
    expect(uuid, isNull);
    expect(calls, isNot(contains('purchase')));
    expect(seen.last, contains('"status":"failed"'));
    await tester.pump(const Duration(seconds: 5)); // التنبيه
  });
}
