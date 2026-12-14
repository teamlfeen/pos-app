import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/l10n.dart';
import 'package:sabeel_staff/screens/customer_display.dart';
import 'package:sabeel_staff/screens/login.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// وضع شاشة العميل (TAS-3445): الجهاز يفتح على الشاشة المربوطة في كل تشغيل
void main() {
  const secret = 'Ab3dEfGh1jKlMn0pQrStUvWxYz0123456789AbCdEfGhIjKl';

  test('starts on the paired screen of the same server, otherwise on the pairing code page', () {
    expect(isCustomerScreenPath('/screen/$secret'), isTrue);
    expect(isCustomerScreenPath('/screen/short'), isFalse);
    expect(isCustomerScreenPath('/screen/$secret/state'), isFalse);
    expect(customerDisplayStart('https://pos.lfeen.com', null), 'https://pos.lfeen.com/cs');
    expect(customerDisplayStart('https://pos.lfeen.com/', null), 'https://pos.lfeen.com/cs');
    expect(customerDisplayStart('https://pos.lfeen.com', 'https://pos.lfeen.com/screen/$secret'), 'https://pos.lfeen.com/screen/$secret');
    // شاشة من خادم آخر لا تُفتح على هذا الخادم
    expect(customerDisplayStart('https://pos.lfeen.com', 'https://other.test/screen/$secret'), 'https://pos.lfeen.com/cs');
  });

  test('the mode and the paired screen survive a restart, and unpairing or leaving forgets the screen', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final app = AppState(prefs, defaultServer: 'https://pos.lfeen.com');
    expect(app.customerDisplay, isFalse);

    await app.setCustomerDisplay(true);
    expect(prefs.getBool('csMode'), isTrue);
    app.rememberCustomerDisplay('https://pos.lfeen.com/screen/$secret');
    app.rememberCustomerDisplay('https://evil.test/screen/$secret');
    // بعد إعادة التشغيل: حالة جديدة من التفضيلات نفسها
    final again = AppState(prefs, defaultServer: 'https://pos.lfeen.com');
    expect(again.customerDisplay, isTrue);
    expect(again.customerDisplayUrl, 'https://pos.lfeen.com/screen/$secret');

    // فك الربط يعيد صفحة الكود، فتُنسى الشاشة
    again.rememberCustomerDisplay('https://pos.lfeen.com/cs');
    expect(again.customerDisplayUrl, 'https://pos.lfeen.com/cs');

    again.rememberCustomerDisplay('https://pos.lfeen.com/screen/$secret');
    await again.setCustomerDisplay(false);
    expect(again.customerDisplay, isFalse);
    expect(prefs.getString('csUrl'), isNull);
  });

  testWidgets('the sign-in screen turns the device into a customer display after confirmation', (t) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(await SharedPreferences.getInstance(), defaultServer: 'https://pos.lfeen.com');
    L10n.code = 'ar';
    // قناة الجهاز: أندرويد يجعل التطبيق خيار «الشاشة الرئيسية» عند التأكيد
    final calls = <MethodCall>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, (c) async {
      calls.add(c);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, null));
    await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: LoginScreen())));

    await t.ensureVisible(find.byKey(const Key('csMode')));
    expect(find.text('استخدام هذا الجهاز شاشةً للعميل'), findsOneWidget);
    await t.tap(find.byKey(const Key('csMode')));
    await t.pumpAndSettle();
    expect(find.text('شاشة العميل على هذا الجهاز'), findsOneWidget);

    // الإلغاء لا يغيّر شيئًا
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();
    expect(app.customerDisplay, isFalse);

    await t.tap(find.byKey(const Key('csMode')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('csModeOk')));
    await t.pumpAndSettle();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(app.customerDisplay, isTrue);
    // جهاز بشاشة واحدة: يُسأل عن الشاشة الثانية ثم يصير التطبيق «الشاشة الرئيسية»
    expect(calls.map((c) => '${c.method}:${c.arguments}').where((c) => !c.startsWith('secondInfo')), ['home:true']);
  });

  testWidgets('on a dual-screen device the sign-in screen runs the customer display on the front screen and stays for the cashier', (t) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(await SharedPreferences.getInstance(), defaultServer: 'https://pos.lfeen.com');
    L10n.code = 'ar';
    final calls = <MethodCall>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, (c) async {
      calls.add(c);
      if (c.method == 'secondInfo') return {'display': true, 'on': false, 'canDraw': true};
      if (c.method == 'secondScreen') return 'on';
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, null));
    await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: LoginScreen())));

    await t.ensureVisible(find.byKey(const Key('csMode')));
    await t.tap(find.byKey(const Key('csMode')));
    await t.pumpAndSettle();
    expect(find.text('شاشة العميل على الشاشة الأمامية'), findsOneWidget);
    await t.tap(find.byKey(const Key('secondScreenOk')));
    await t.pumpAndSettle();

    final set = calls.singleWhere((c) => c.method == 'secondScreen');
    expect(set.arguments, {'on': true, 'server': 'https://pos.lfeen.com'});
    // الشاشة الرئيسية لا تصير شاشة عميل ولا «الشاشة الرئيسية» للجهاز
    expect(app.customerDisplay, isFalse);
    expect(calls.where((c) => c.method == 'home'), isEmpty);
    expect(find.textContaining('تعمل الآن على الشاشة الأمامية'), findsOneWidget);
  });

  testWidgets('the customer display build on a dual-screen device shows the display on the front screen and leaves the main screen to the cashier', (t) async {
    SharedPreferences.setMockInitialValues({'csMode': true});
    final app = AppState(await SharedPreferences.getInstance(), defaultServer: 'https://pos.lfeen.com');
    L10n.code = 'ar';
    final calls = <MethodCall>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, (c) async {
      calls.add(c);
      if (c.method == 'secondInfo') return {'display': true, 'on': true, 'canDraw': true, 'mode': 'activity'};
      if (c.method == 'secondScreen') return 'on';
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, null));
    await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: CustomerDisplayScreen())));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('csSecond')), findsOneWidget);
    expect(find.byKey(const Key('secondScreen')), findsOneWidget);
    expect(calls.where((c) => c.method == 'keepOn' || c.method == 'home' || c.method == 'alias'), isEmpty);

    // الخروج إلى دخول الموظف يترك الشاشة الأمامية تعمل
    await t.tap(find.text('الخروج إلى دخول الموظف'));
    await t.pumpAndSettle();
    expect(app.customerDisplay, isFalse);
    expect(calls.where((c) => c.method == 'secondScreen' && (c.arguments as Map)['on'] == false), isEmpty);
  });

  test('the customer display strings have English', () {
    L10n.code = 'en';
    expect(tr('استخدام هذا الجهاز شاشةً للعميل'), 'Use this device as a customer display');
    expect(tr('الخروج من وضع شاشة العميل؟'), 'Leave customer display mode?');
    expect(tr('جارٍ إعادة الاتصال…'), 'Reconnecting…');
    expect(tr('شاشة العميل على الشاشة الأمامية'), 'Customer display on the front screen');
    expect(tr('الخروج إلى دخول الموظف'), 'Go to staff sign-in');
    L10n.code = 'ar';
  });
}
