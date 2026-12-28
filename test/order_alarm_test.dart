import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabeel_staff/api.dart';
import 'package:sabeel_staff/order_alarm.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});

/// منبّه الطلب الجديد (TAS-3945): الخادم بديل يرجّع ما ينتظر الموظف ويسجّل ما يُحفظ
class _Server {
  Map<String, int> last = {};
  bool on = true;
  String tone = 'pager';
  final saved = <Map>[];

  Map<String, dynamic> get state => {
        'data': {
          'available': true,
          'on': on,
          'tone': tone,
          'tones': [
            {'key': 'pager', 'name': 'البيجر'},
            {'key': 'message', 'name': 'الرسالة'},
            {'key': 'bell', 'name': 'الجرس'},
          ],
          'poll': 10,
          'count': last.length,
          'last': last,
          'lines': [if (last.isNotEmpty) 'طلبات المنيو: ${last.length}'],
          'url': 'https://pos.test/menu-orders?tab=pending',
        },
      };

  late final client = MockClient((req) async {
    if (req.url.path != '/api/v1/order-alarm') return _json({'data': []});
    if (req.method == 'PUT') {
      final b = jsonDecode(req.body) as Map;
      saved.add(b);
      on = b['on'] ?? on;
      tone = b['tone'] ?? tone;
    }
    return _json(state);
  });
}

Future<(OrderAlarm, _Server)> _alarm() async {
  SharedPreferences.setMockInitialValues({});
  final server = _Server();
  final alarm = OrderAlarm(Api(baseUrl: 'https://pos.test', token: 't', client: server.client), await SharedPreferences.getInstance());
  OrderAlarm.played = [];
  return (alarm, server);
}

void main() {
  tearDown(() => OrderAlarm.played = null);

  testWidgets('طلب جديد يرن ويظهر الشريط حتى الإسكات، وطلب أحدث يعيد الرنين', (t) async {
    final (alarm, server) = await _alarm();
    var opened = 0;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: OrderAlarmBar(alarm: alarm, onOpen: () => opened++))));

    await alarm.refresh();
    await t.pump();
    expect(find.byKey(const Key('order-alarm-bar')), findsNothing);
    expect(OrderAlarm.played, isEmpty);

    server.last = {'menu': 5};
    await alarm.refresh();
    await t.pump();
    expect(find.text('طلب جديد بانتظارك'), findsOneWidget);
    expect(find.text('طلبات المنيو: 1'), findsOneWidget);
    expect(OrderAlarm.played, ['pager']);
    // تتكرر كل 3.5 ثانية
    await t.pump(OrderAlarm.ring);
    expect(OrderAlarm.played, ['pager', 'pager']);

    await t.tap(find.byKey(const Key('order-alarm-mute')));
    await t.pump();
    expect(find.byKey(const Key('order-alarm-bar')), findsNothing);
    await t.pump(OrderAlarm.ring);
    expect(OrderAlarm.played, hasLength(2));

    // الطلب نفسه ما زال ينتظر: لا رنين، وطلب أحدث يعيده
    await alarm.refresh();
    expect(alarm.ringing, isFalse);
    server.last = {'menu': 6};
    await alarm.refresh();
    await t.pump();
    expect(alarm.ringing, isTrue);
    expect(alarm.channel, 'menu');
    await t.tap(find.byKey(const Key('order-alarm-open')));
    expect(opened, 1);

    // قُبل الطلب: يتوقف الرنين
    server.last = {};
    await alarm.refresh();
    await t.pump();
    expect(find.byKey(const Key('order-alarm-bar')), findsNothing);
    alarm.stop();
  });

  testWidgets('من أوقف النغمة لا يرن له شيء، واختيار النغمة يُحفظ ويُجرَّب', (t) async {
    final (alarm, server) = await _alarm();
    server.last = {'kitchen': 3};
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: [OrderAlarmBar(alarm: alarm, onOpen: () {}), OrderAlarmCard(alarm: alarm)]))));
    await alarm.refresh();
    await t.pump();
    expect(alarm.ringing, isTrue);

    await t.tap(find.byKey(const Key('order-alarm-on')));
    await t.pump();
    await t.pump();
    expect(server.saved, [
      {'on': false},
    ]);
    expect(alarm.ringing, isFalse);
    expect(find.byKey(const Key('order-alarm-bar')), findsNothing);
    expect(find.byKey(const Key('order-tone-bell')), findsNothing);

    await t.tap(find.byKey(const Key('order-alarm-on')));
    await t.pump();
    await t.pump();
    OrderAlarm.played!.clear();
    await t.tap(find.byKey(const Key('order-tone-bell')));
    await t.pump();
    await t.pump();
    expect(server.saved.last, {'tone': 'bell'});
    expect(alarm.tone, 'bell');
    expect(OrderAlarm.played, contains('bell'));
    alarm.stop();
  });
}
