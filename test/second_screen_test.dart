import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sabeel_staff/l10n.dart';
import 'package:sabeel_staff/screens/customer_display.dart' show kKiosk;
import 'package:sabeel_staff/screens/second_screen.dart';
import 'package:sabeel_staff/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// حالة الشاشة الأمامية تحت مفتاحها (BUG-4064): يعرف الموظف هل تعمل أو لماذا لم تعمل على جهازه
void main() {
  test('status line for each display mode', () {
    L10n.code = 'ar';
    expect(SecondScreen.status('activity'), 'الحالة: تعمل على الشاشة الأمامية.');
    expect(SecondScreen.status('overlay'), 'الحالة: تعمل على الشاشة الأمامية.');
    expect(SecondScreen.status('error:overlay permission'), contains('بالظهور فوق التطبيقات'));
    expect(SecondScreen.status('error:BadTokenException'), 'الحالة: تعذّر العرض على الشاشة الأمامية (BadTokenException)');
    expect(SecondScreen.status(null), 'الحالة: جارٍ التشغيل…');
    L10n.code = 'en';
    expect(SecondScreen.status('activity'), 'Status: running on the front screen.');
    L10n.code = 'ar';
  });

  testWidgets('the tile reads the status again until the service settles it', (t) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(await SharedPreferences.getInstance(), defaultServer: 'https://pos.lfeen.com');
    L10n.code = 'ar';
    var reads = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, (c) async {
      if (c.method != 'secondInfo') return null;
      reads++;
      return {'display': true, 'on': true, 'canDraw': true, 'mode': reads < 2 ? null : 'activity'};
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kKiosk, null));
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: const MaterialApp(home: Scaffold(body: SecondScreenTile())),
      ),
    );
    await t.pump();
    expect(find.textContaining('جارٍ التشغيل'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
    await t.pump();
    expect(find.textContaining('تعمل على الشاشة الأمامية'), findsOneWidget);
  });
}
