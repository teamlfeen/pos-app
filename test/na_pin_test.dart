import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/widgets.dart';

// رمز العنوان الوطني بجوار عنوان العميل (TAS-3807)
void main() {
  test('the gradient middle gets lighter in dark mode', () {
    expect(NaPin.svg(false), contains('#5a4fa8'));
    expect(NaPin.svg(true), contains('#a197f2'));
    expect(NaPin.svg(true), contains('#16a6c9'));
  });

  for (final dark in [false, true]) {
    testWidgets('address line shows the pin before the text (${dark ? 'dark' : 'light'})', (t) async {
      await t.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        home: const Scaffold(body: NaAddress('الرياض، حي النرجس، شارع الأمير محمد بن سعد')),
      ));
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(find.text('الرياض، حي النرجس، شارع الأمير محمد بن سعد'), findsOneWidget);
      expect(t.getTopLeft(find.byType(SvgPicture)).dx, lessThan(t.getTopLeft(find.byType(Text)).dx)); // LTR: الرمز قبل النص
    });
  }
}
