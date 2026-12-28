import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabeel_staff/api.dart';
import 'package:sabeel_staff/models.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

void main() {
  group('شركة الشحن (TAS-3370)', () {
    test('المسح والكشوف والجولة إلى مسارات /courier بالمفتاح، والتسليم multipart بالتوقيع والصورة', () async {
      final seen = <String>[];
      final api = Api(
        baseUrl: 'https://pos.test',
        token: 't',
        client: MockClient((req) async {
          seen.add('${req.method} ${req.url.path}');
          if (req.url.path.endsWith('/deliver')) {
            expect(req.headers['content-type'], startsWith('multipart/form-data'));
            final body = utf8.decode(req.bodyBytes, allowMalformed: true);
            expect(body, contains('name="recipient_name"'));
            expect(body, contains('name="signature"'));
            expect(body, contains('name="photo"; filename="pod.jpg"'));
          }
          if (req.url.path.endsWith('/scan')) expect(jsonDecode(req.body), {'code': '123456789012-01', 'point': 'hub1'});
          if (req.url.path.endsWith('/fail')) expect(jsonDecode(req.body)['note'], 'المستلم لا يرد');
          return _json({
            'data': {'number': '123456789012', 'status': 'في مركز الفرز'},
          });
        }),
      );
      await api.courier();
      await api.courierScan('123456789012-01', 'hub1');
      await api.courierManifestScan('m1', 'load', '123456789012');
      await api.courierManifestScan('m1', 'receive', '123456789012-02');
      await api.courierLookup('123456789012');
      await api.courierStartRun('r1');
      await api.courierDeliver('s1', {'recipient_name': 'سارة', 'cod_method': 'cash', 'signature': 'data:image/png;base64,AA=='}, photo: [1, 2, 3]);
      await api.courierFail('s2', 'المستلم لا يرد');
      expect(seen, [
        'GET /api/v1/courier',
        'POST /api/v1/courier/scan',
        'POST /api/v1/courier/manifests/m1/load',
        'POST /api/v1/courier/manifests/m1/receive',
        'POST /api/v1/courier/lookup',
        'POST /api/v1/courier/runs/r1/start',
        'POST /api/v1/courier/shipments/s1/deliver',
        'POST /api/v1/courier/shipments/s2/fail',
      ]);
    });

    test('«الشحنات» تظهر حسب إضافة المنشأة', () {
      Map<String, dynamic> me(bool on) => {
            'id': 1,
            'name': 'سالم',
            'email': 's@x.test',
            'permissions': ['deliver'],
            'establishment': {'name': 'السريع', 'courier': on},
            'branches': [],
          };
      expect(User.fromJson(me(true)).courier, isTrue);
      expect(User.fromJson(me(false)).courier, isFalse);
    });
  });
}
