import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/numbers.dart';

void main() {
  // «بقفل الوردية ما يرضى» (حسن 21/12): لوحة المفاتيح العربية تكتب ٠-٩، والحقل كان يحذفها فيبقى فارغًا ولا يحدث شيء
  test('amounts typed with Arabic or Persian digits and separators are read', () {
    expect(parseAmount('١٢٣٫٥'), 123.5);
    expect(parseAmount('۱۲۰'), 120);
    expect(parseAmount(' 1,5 '), 1.5);
    expect(parseAmount('١٬٢٠٠'), 1200);
    expect(parseAmount(''), isNull);
    expect(parseAmount('abc'), isNull);
  });

  test('the amount field turns Arabic digits into Latin ones as they are typed', () {
    const f = AmountInputFormatter();
    final v = f.formatEditUpdate(TextEditingValue.empty, const TextEditingValue(text: '٢٥٠', selection: TextSelection.collapsed(offset: 3)));
    expect(v.text, '250');
    expect(v.selection.baseOffset, 3);
    expect(f.formatEditUpdate(TextEditingValue.empty, const TextEditingValue(text: '12a', selection: TextSelection.collapsed(offset: 3))).text, '12');
  });
}
