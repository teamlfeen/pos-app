import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/l10n.dart';
import 'package:sabeel_staff/screens/customer_display.dart' show kKiosk;
import 'package:sabeel_staff/screens/web_engine.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// محرك الويب في الجهاز (TAS-3482): تنبيه المحرك القديم مرة لكل نسخة بزر للمتجر و«متابعة»، ولا تنبيه للحديث
void main() {
  Future<(AppState, List<String>)> boot(WidgetTester t, Map<String, Object?> webview, {bool store = true}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    L10n.code = 'ar';
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, (c) async {
      calls.add(c.method);
      return switch (c.method) {
        'webview' => webview,
        'webviewStore' => store,
        'secondInfo' => {'display': false, 'on': false, 'canDraw': true},
        _ => null,
      };
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, null));
    final app = AppState(await SharedPreferences.getInstance(), defaultServer: 'https://pos.lfeen.com');
    await app.checkWebView();
    app.booting = false;
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
          builder: (c, child) => WebEngineGate(child: child!),
          home: const Scaffold(body: WebEngineTile()),
        ),
      ),
    );
    await t.pump();
    return (app, calls);
  }

  testWidgets('an old engine shows the alert once per version, with the store and continue', (t) async {
    final (app, calls) = await boot(t, {'version': '97.0.4692.98', 'package': 'com.google.android.webview', 'major': 97});
    expect(find.byKey(const Key('webviewGate')), findsOneWidget);
    expect(find.text('محرك الويب في هذا الجهاز قديم'), findsOneWidget);
    expect(find.textContaining('Chrome 97'), findsWidgets);

    await t.tap(find.descendant(of: find.byKey(const Key('webviewGate')), matching: find.text('تحديث المحرك')));
    await t.pump();
    expect(calls, contains('webviewStore'));

    await t.tap(find.text('متابعة'));
    await t.pump();
    expect(find.byKey(const Key('webviewGate')), findsNothing);
    // يبقى في الحساب بحالته وزر التحديث
    expect(find.textContaining('قديم، والمدعوم Chrome 111 فأحدث'), findsOneWidget);

    // النسخة نفسها لا تُنبّه مرة أخرى، ونسخة أخرى قديمة تُنبّه
    expect(app.webviewWarn, isFalse);
    app.webview = (version: '98.0.4758.101', package: 'com.google.android.webview', major: 98);
    expect(app.webviewWarn, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('no app store on the device: the alert says how to update', (t) async {
    await boot(t, {'version': '97.0.4692.98', 'major': 97}, store: false);
    await t.tap(find.descendant(of: find.byKey(const Key('webviewGate')), matching: find.text('تحديث المحرك')));
    await t.pump();
    expect(find.byKey(const Key('webviewNoStore')), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a current engine: no alert, the account shows it up to date', (t) async {
    await boot(t, {'version': '131.0.6778.135', 'package': 'com.google.android.webview', 'major': 131});
    expect(find.byKey(const Key('webviewGate')), findsNothing);
    expect(find.text('Chrome 131 · محدّث'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
