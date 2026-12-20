import 'l10n_en.dart';

/// لغة التطبيق (TAS-3384): النص العربي هو المفتاح كما في الموقع (lang/en.json)، والإنجليزية من [kEn].
/// نص بلا ترجمة يظهر بالعربية كما هو.
class L10n {
  static String code = 'ar';
  static bool get en => code == 'en';
}

String tr(String ar) => L10n.en ? (kEn[ar] ?? ar) : ar;

/// نص له أكثر من معنى بالإنجليزية: «استلام» نوع الطلب (Pickup) غير استلام البضاعة (Receive). المفتاح «النص@السياق» ثم النص وحده
String trIn(String ar, String context) => L10n.en ? (kEn['$ar@$context'] ?? kEn[ar] ?? ar) : ar;

/// نص بمتغيرات: tr2('بقي :n يوم', {'n': 3})
String trf(String ar, Map<String, Object> args) {
  var s = tr(ar);
  args.forEach((k, v) => s = s.replaceAll(':$k', '$v'));
  return s;
}
