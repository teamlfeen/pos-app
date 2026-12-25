import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/screens/staff_wallet_card.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _pass(List<String> channels, {bool available = true}) => {
      'data': {
        'available': available
            ? [
                {'key': 'menu', 'name': 'طلبات المنيو'},
                {'key': 'kitchen', 'name': 'تذاكر المطبخ'},
              ]
            : [],
        'channels': channels,
        'waiting': 3,
        'apple_url': 'https://pos.test/wallet/apple/abc',
        'google_url': 'https://pos.test/wallet/google/abc',
      },
    };

/// بطاقة الموظف في «حسابي» (TAS-3938): الخادم بديل يسجّل ما يُحفظ
Future<List<Object?>> _pump(WidgetTester t, {bool available = true}) async {
  SharedPreferences.setMockInitialValues({'token': 't'});
  final saved = <Object?>[];
  final app = AppState(
    await SharedPreferences.getInstance(),
    defaultServer: 'https://pos.test',
    client: MockClient((req) async {
      if (req.url.path != '/api/v1/wallet-pass') return _json({'data': []});
      if (req.method == 'PUT') {
        final ch = (jsonDecode(req.body)['channels'] as List).cast<String>();
        saved.add(ch);
        return _json(_pass(ch));
      }
      return _json(_pass(['menu', 'kitchen'], available: available));
    }),
  );
  await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: StaffWalletCard())))));
  await t.pumpAndSettle();
  return saved;
}

void main() {
  testWidgets('على الآيفون: زر Apple Wallet وحده، واختيار الطلبات يُحفظ', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final saved = await _pump(t);
    expect(find.text('أضف بطاقتي إلى المحفظة'), findsOneWidget);
    expect(find.text('تنتظرك 3'), findsOneWidget);
    expect(find.byKey(const Key('wallet-apple')), findsOneWidget);
    expect(find.byKey(const Key('wallet-google')), findsNothing);
    await t.tap(find.text('تذاكر المطبخ'));
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(saved, [
      ['menu'],
    ]);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('على أندرويد: زر Google Wallet وحده', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await _pump(t);
    expect(find.byKey(const Key('wallet-google')), findsOneWidget);
    expect(find.byKey(const Key('wallet-apple')), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('لا شيء متاح للموظف: البطاقة لا تظهر', (t) async {
    await _pump(t, available: false);
    expect(find.byKey(const Key('staff-wallet')), findsNothing);
  });
}
