import 'package:flutter/services.dart';

/// الأرقام العربية (٠-٩) والفارسية (۰-۹) وفواصلها إلى لاتينية: لوحة مفاتيح الجهاز بالعربية تكتبها، وdouble.tryParse لا يفهمها
/// فكان حقل المبلغ يبقى فارغًا ولا يحدث شيء عند «تأكيد» (إغلاق الوردية، طلب حسن 21/12)
String latinDigits(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      b.writeCharCode(0x30 + r - 0x0660);
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      b.writeCharCode(0x30 + r - 0x06F0);
    } else if (r == 0x066B) {
      b.write('.'); // ٫ الفاصلة العشرية
    } else if (r == 0x066C) {
      // ٬ فاصل الآلاف
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

/// مبلغ مكتوب بأي أرقام، والفاصلة «,» عشرية كما في حقول التطبيق. null إن لم يكن رقمًا
double? parseAmount(String s) {
  final t = latinDigits(s.trim()).replaceAll(' ', '').replaceAll(',', '.');
  return t.isEmpty ? null : double.tryParse(t);
}

/// حقل مبلغ: يحوّل الأرقام العربية والفارسية إلى لاتينية أثناء الكتابة، ويقبل الأرقام والفاصلة فقط
class AmountInputFormatter extends TextInputFormatter {
  const AmountInputFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = latinDigits(newValue.text).replaceAll(RegExp(r'[^0-9.,]'), '');
    if (text == newValue.text) return newValue;
    final offset = latinDigits(newValue.text.substring(0, newValue.selection.end.clamp(0, newValue.text.length))).replaceAll(RegExp(r'[^0-9.,]'), '').length;
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: offset));
  }
}
