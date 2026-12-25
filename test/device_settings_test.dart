import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/models.dart';
import 'package:sabeel_staff/screens/web_page.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

/// إعدادات الجهاز على حساب الموظف (BUG-4671): تثبيت جديد يأخذ الطابعة ووضع البيع المحفوظين لطرازه، وجهاز له إعداده يحفظه
Future<(AppState, List<Map<String, dynamic>>)> _app(Map<String, Object> prefs, {Map<String, dynamic>? saved}) async {
  SharedPreferences.setMockInitialValues({'token': 't', ...prefs});
  final sent = <Map<String, dynamic>>[];
  final app = AppState(
    await SharedPreferences.getInstance(),
    defaultServer: 'https://pos.test',
    client: MockClient((req) async {
      sent.add({'method': req.method, 'path': req.url.path, ...req.url.queryParameters, if (req.body.isNotEmpty) ...jsonDecode(req.body) as Map<String, dynamic>});
      return req.url.path == '/api/v1/device-settings' && req.method == 'GET' ? _json({'data': saved}) : _json({'data': saved});
    }),
  );
  app.user = User.fromJson({'id': 1, 'name': 'سالم', 'email': 's@x.test', 'permissions': ['sell'], 'establishment': {'name': 'مقهى'}, 'branches': []});
  app.printer
    ..sunmi = false
    ..model = 'HONOR NDL2-W09';
  return (app, sent);
}

void main() {
  setUp(() => AppState.deviceSaveDelay = Duration.zero);

  test('تثبيت جديد: الطابعة ووضع البيع يعودان من الحساب لطراز الجهاز', () async {
    final (app, sent) = await _app({}, saved: {
      'model': 'HONOR NDL2-W09',
      'printer': {'kind': 'bluetooth', 'name': 'XP-80', 'address': '86:67:7A:00:11:22', 'paper': 'thermal80', 'mode': 'insecure'},
      'auto_print': true,
      'sell_mode': true,
      'tables': false,
    });
    expect(app.printer.chosen, isFalse);
    await app.restoreDeviceSettings();
    expect(sent.single, {'method': 'GET', 'path': '/api/v1/device-settings', 'model': 'HONOR NDL2-W09'});
    expect(app.printer.target.kind, 'bluetooth');
    expect(app.printer.target.address, '86:67:7A:00:11:22');
    expect(app.printer.target.size, '80');
    expect(app.printer.autoPrint, isTrue);
    expect(app.printer.chosen, isTrue);
    expect(app.sellMode, isTrue);
    expect(app.tabletTables, isFalse);
  });

  test('تثبيت جديد بلا إعداد محفوظ: يبقى كما هو، ولا تُعدّ الطابعة الافتراضية مختارة', () async {
    final (app, _) = await _app({});
    await app.restoreDeviceSettings();
    expect(app.sellMode, isTrue); // البيع هو الافتراضي (TAS-3840)
    expect(app.printer.target.kind, 'device');
    expect(app.printer.chosen, isFalse);
  });

  test('جهاز له إعداده لا يُستبدل، بل يُحفظ على الحساب، وكل تغيير بعده يُحفظ', () async {
    final (app, sent) = await _app({
      'printerTarget': jsonEncode({'kind': 'network', 'host': '192.168.1.50', 'port': 9100, 'paper': 'thermal80'}),
      'sellMode': true,
    });
    await app.restoreDeviceSettings();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sent.where((s) => s['method'] == 'GET'), isEmpty);
    final put = sent.lastWhere((s) => s['method'] == 'PUT');
    expect(put['model'], 'HONOR NDL2-W09');
    expect((put['printer'] as Map)['host'], '192.168.1.50');
    expect(put['sell_mode'], isTrue);
    expect(app.printer.chosen, isTrue);

    app.setSellMode(false);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sent.lastWhere((s) => s['method'] == 'PUT')['sell_mode'], isFalse);
  });

  testWidgets('«نقطة البيع» من قائمة الموقع تفتح شاشة البيع في التطبيق لا صفحة الويب، وأمر البيع يبقى في الموقع', (t) async {
    final (app, _) = await _app({'sellMode': false});
    app.register = Register(id: 1, code: 'R1', name: 'صندوق 1', branch: Branch(1, 'B1', 'الفرع'), location: null, isOpen: true, restaurant: true);
    app.merchant = {'tabs': {'dashboard': true, 'sell': true}};
    final results = <String, bool>{};
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              for (final u in ['https://pos.test/pos?order=5', 'https://other.test/pos', 'https://pos.test/pos/devices', 'https://pos.test/pos?register=1']) {
                results[u] = openNativeSell(context, u);
              }
            },
            child: const Text('go'),
          ),
        ),
      ),
    ));
    expect(app.merchantMode, isTrue);
    await t.tap(find.text('go'));
    await t.pump();
    expect(results, {'https://pos.test/pos?order=5': false, 'https://other.test/pos': false, 'https://pos.test/pos/devices': false, 'https://pos.test/pos?register=1': true});
    expect(app.sellMode, isTrue);
    expect(app.merchantMode, isFalse);
    await t.pump(const Duration(milliseconds: 10)); // حفظ وضع البيع على الحساب
  });
}
