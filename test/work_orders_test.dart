import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabeel_staff/api.dart';
import 'package:sabeel_staff/models.dart';
import 'package:sabeel_staff/screens/work_orders.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

final _meta = {
  'checks': [
    {'key': 'glass', 'label': 'الزجاج والمرايا'},
    {'key': 'tires', 'label': 'الإطارات والجنوط'},
  ],
  'check_states': [
    {'key': 'ok', 'label': 'سليم'},
    {'key': 'attention', 'label': 'يحتاج متابعة'},
    {'key': 'damaged', 'label': 'تالف'},
  ],
  'views': [
    {'key': 'side', 'label': 'الجانب', 'view_box': '0 0 240 110', 'svg': '<path d="M8 78V62h224v16z"/>'},
    {'key': 'front', 'label': 'الأمام', 'view_box': '-45 0 240 110', 'svg': '<path d="M14 52h122v36H8z"/>'},
  ],
};

void main() {
  group('موظف المعاينة', () {
    test('الطلبات تُرسل إلى مسارات أوامر الشغل بالمفتاح، والصورة multipart بمرحلة الاستلام', () async {
      final seen = <String>[];
      final api = Api(
        baseUrl: 'https://pos.test',
        token: 't',
        client: MockClient((req) async {
          seen.add('${req.method} ${req.url.path}');
          if (req.url.path.endsWith('/photos')) {
            expect(req.headers['content-type'], startsWith('multipart/form-data'));
            expect(utf8.decode(req.bodyBytes, allowMalformed: true), contains('intake'));
            return _json({
              'data': {'key': 'p1', 'stage': 'intake'},
            }, 201);
          }
          if (req.method == 'PATCH') expect(jsonDecode(req.body)['intake']['checks']['glass']['s'], 'damaged');
          return _json({
            'data': {'key': 'wo1', 'number': 'WO-1'},
          });
        }),
      );
      await api.updateWorkOrder('wo1', {
        'intake': {
          'checks': {
            'glass': {'s': 'damaged'},
          },
        },
      });
      await api.uploadWorkOrderPhoto('wo1', [1, 2, 3], 'a.jpg', caption: 'الأمام');
      await api.signWorkOrder('wo1', 'سالم', 'data:image/png;base64,AA==');
      await api.shareWorkOrder('wo1');
      expect(seen, ['PATCH /api/v1/work-orders/wo1', 'POST /api/v1/work-orders/wo1/photos', 'POST /api/v1/work-orders/wo1/sign', 'POST /api/v1/work-orders/wo1/share']);
      expect(api.authHeaders, {'Authorization': 'Bearer t'});
    });

    testWidgets('الرسمة تضيف نقطة ضرر بالنقر وترقّم النقاط', (tester) async {
      final taps = <(String, double, double)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              child: CarDiagram(
                meta: _meta,
                damage: const [
                  {'v': 'side', 'x': 50, 'y': 50, 'note': ''},
                ],
                onTap: (v, x, y) => taps.add((v, x, y)),
              ),
            ),
          ),
        ),
      );
      expect(find.text('1'), findsOneWidget);
      expect(find.text('الجانب'), findsOneWidget);
      await tester.tap(find.text('الأمام'), warnIfMissed: false);
      await tester.tapAt(tester.getCenter(find.byType(CarDiagram)) + const Offset(-100, 0));
      expect(taps, isNotEmpty);
      expect(taps.last.$2, inInclusiveRange(0, 100));
    });

    test('نموذج النوع من by_kind: قائمة الجهاز ورسمته وتسمية IMEI، والخادم الأقدم يعود لقائمة السيارة', () {
      final m = {
        ..._meta,
        'default_kind': 'device',
        'by_kind': {
          'device': {
            'checks': [
              {'key': 'screen', 'label': 'الشاشة واللمس'},
            ],
            'views': [
              {'key': 'screen', 'label': 'الأمام والشاشة', 'view_box': '0 0 240 110', 'svg': '<rect x="94" y="3" width="52" height="104" rx="9"/>'},
            ],
            'accessories': ['الشاحن'],
            'identifier_label': 'الرقم التسلسلي / IMEI',
            'passcode': true,
          },
        },
      };
      final d = kindMeta(m, 'device');
      expect(d['kind'], 'device');
      expect((d['checks'] as List).first['key'], 'screen');
      expect(d['identifier_label'], 'الرقم التسلسلي / IMEI');
      expect(d['check_states'], _meta['check_states']);
      final old = kindMeta(_meta, 'vehicle');
      expect((old['checks'] as List).first['key'], 'glass');
      expect(old['identifier_label'], 'رقم اللوحة');
      expect(kindMeta(_meta, 'device')['checks'], isEmpty);
      expect(kindIcon('device'), Icons.smartphone_outlined);
    });

    test('موظف الاستقبال وحده يبدأ بالاستلام بلا صندوق، والبائع يرى الاستلام مع البيع', () {
      User user(Set<String> p, {bool workshop = true}) =>
          User(id: 1, name: 'ريم', email: 'r@test.sa', role: '', permissions: p, establishment: 'م', pricesIncludeVat: true, vatNumber: null, workshop: workshop, branches: const []);
      expect(user({'intake'}).intakeOnly, isTrue);
      expect(user({'intake'}).workOrders, isTrue);
      expect(user({'intake', 'sell'}).intakeOnly, isFalse);
      expect(user({'request-invoice'}).workOrders, isTrue);
      expect(user({'intake'}, workshop: false).workOrders, isFalse);
      expect(user({'kitchen'}).workOrders, isFalse);
    });

    testWidgets('رسمة الجهاز تُرسم من مناظره وتضيف النقطة على منظره', (tester) async {
      final taps = <String>[];
      final m = kindMeta({
        ..._meta,
        'by_kind': {
          'device': {
            'checks': [],
            'views': [
              {'key': 'screen', 'label': 'الأمام والشاشة', 'view_box': '0 0 240 110', 'svg': '<rect x="94" y="3" width="52" height="104" rx="9"/>'},
              {'key': 'rear', 'label': 'الخلف', 'view_box': '0 0 240 110', 'svg': '<rect x="94" y="3" width="52" height="104" rx="9"/>'},
            ],
          },
        },
      }, 'device');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              child: CarDiagram(meta: m, damage: const [], onTap: (v, x, y) => taps.add(v)),
            ),
          ),
        ),
      );
      expect(find.text('الأمام والشاشة'), findsOneWidget);
      expect(find.text('الجانب'), findsNothing);
      final rect = tester.getRect(find.text('الأمام والشاشة'));
      await tester.tapAt(rect.bottomCenter + const Offset(0, 30));
      expect(taps, ['screen']);
    });

    testWidgets('التوقيع يطلب الاسم والرسم قبل الاعتماد', (tester) async {
      (String, String)? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () async => result = await Navigator.push<(String, String)>(c, MaterialPageRoute(builder: (_) => const SignatureScreen(name: 'سالم'))),
                child: const Text('افتح'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('افتح'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('اعتماد التوقيع'));
      await tester.pump();
      expect(find.text('اطلب من العميل التوقيع.'), findsOneWidget);
      final pad = tester.getCenter(find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString() == '_SignaturePainter'));
      await tester.dragFrom(pad, const Offset(80, 30));
      await tester.pump();
      await tester.tap(find.text('اعتماد التوقيع'));
      for (var i = 0; i < 5 && result == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(result?.$1, 'سالم');
      expect(result?.$2, startsWith('data:image/png;base64,'));
    });
  });
}
