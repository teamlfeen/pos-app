import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabeel_staff/api.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

void main() {
  test('رابط الدفع (TAS-3306): البيع بالرابط ثم حالته وإرساله وصلاحيته وإلغاؤه على مسارات الصندوق', () async {
    final seen = <String>[];
    final api = Api(
      baseUrl: 'https://pos.test',
      token: 't',
      client: MockClient((req) async {
        final body = req.body.isEmpty ? null : jsonDecode(req.body);
        seen.add('${req.method} ${req.url.path}${body is Map && body.isNotEmpty ? ' ${jsonEncode(body)}' : ''}');
        return _json({
          'pending': true,
          'pay_request_id': 7,
          'pay_link': {'state': 'open', 'url': 'https://pos.test/lp/abcdefgh'},
        }, req.url.path.endsWith('/sales') ? 201 : 200);
      }),
    );
    final r = await api.sell({
      'payments': [
        {'method': 'link', 'amount': 120},
      ],
      'pay_link': {
        'methods': ['cards'],
        'phone': '0551234567',
        'via': 'qr',
      },
    });
    expect(r['pay_request_id'], 7);
    await api.payLink(7);
    await api.sendPayLink(7, 'whatsapp');
    await api.payLinkExpiry(7, 60);
    await api.cancelPayLink(7);
    expect(seen, [
      'POST /api/v1/pos/sales {"payments":[{"method":"link","amount":120}],"pay_link":{"methods":["cards"],"phone":"0551234567","via":"qr"}}',
      'GET /api/v1/pos/pay-links/7',
      'POST /api/v1/pos/pay-links/7/send {"via":"whatsapp"}',
      'POST /api/v1/pos/pay-links/7/expiry {"minutes":60}',
      'POST /api/v1/pos/pay-links/7/cancel',
    ]);
  });
}
