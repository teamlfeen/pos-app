import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';


/// هوية لفين: أبيض وأسود فقط (فاتح/داكن)، الحبر ينقلب مع الوضع.
/// counter = جهاز كاشير بطابعة مدمجة (Sunmi وما يشبهه): أزرار وتنقّل أكبر لليد على الشاشة الصغيرة (TAS-3286)
ThemeData buildTheme(Brightness b, {bool counter = false}) {
  final btn = counter ? 58.0 : 50.0;
  final btnFont = counter ? 18.0 : 16.0;
  final dark = b == Brightness.dark;
  final ink = dark ? const Color(0xFFF5F5F5) : const Color(0xFF0A0A0A);
  final onInk = dark ? const Color(0xFF0A0A0A) : Colors.white;
  final bg = dark ? const Color(0xFF0A0A0A) : const Color(0xFFF6F6F6);
  final surface = dark ? const Color(0xFF161616) : Colors.white;
  final line = dark ? const Color(0xFF2A2A2A) : const Color(0xFFE5E5E5);
  final muted = dark ? const Color(0xFFA3A3A3) : const Color(0xFF6B6B6B);

  final scheme = ColorScheme(
    brightness: b,
    primary: ink,
    onPrimary: onInk,
    secondary: ink,
    onSecondary: onInk,
    error: dark ? const Color(0xFFFF8A80) : const Color(0xFFB3261E),
    onError: Colors.white,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainerLowest: bg,
    surfaceContainerLow: surface,
    surfaceContainer: dark ? const Color(0xFF1C1C1C) : const Color(0xFFF1F1F1),
    surfaceContainerHigh: dark ? const Color(0xFF222222) : const Color(0xFFEBEBEB),
    surfaceContainerHighest: dark ? const Color(0xFF2A2A2A) : const Color(0xFFE3E3E3),
    outline: line,
    outlineVariant: line,
    secondaryContainer: dark ? const Color(0xFF2A2A2A) : const Color(0xFFE8E8E8),
    onSecondaryContainer: ink,
  );

  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Riyaz',
    fontFamilyFallback: kFontFallback,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 19, fontWeight: FontWeight.w700, color: ink),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: line)),
    ),
    dividerTheme: DividerThemeData(color: line, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: Size(48, btn), shape: shape, textStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: btnFont, fontWeight: FontWeight.w700)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(foregroundColor: ink, minimumSize: Size(48, btn), shape: shape, side: BorderSide(color: line), textStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: btnFont, fontWeight: FontWeight.w600)),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: ink)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: ink, width: 1.4)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: ink,
      side: BorderSide(color: line),
      labelStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, color: ink),
      secondaryLabelStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, color: onInk),
      checkmarkColor: onInk,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: ink,
      height: counter ? 76 : 66,
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(size: counter ? 28 : 24, color: s.contains(WidgetState.selected) ? onInk : muted)),
      labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: counter ? 14 : 12, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w400, color: s.contains(WidgetState.selected) ? ink : muted)),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface, showDragHandle: true),
    dialogTheme: DialogThemeData(backgroundColor: surface),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: ink, contentTextStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, color: onInk)),
    badgeTheme: BadgeThemeData(backgroundColor: ink, textColor: onInk),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: ink),
    // عناصر iOS (شريط التبويبات، والعنوان الكبير، والسحب للتحديث) بخط لفين وألوانه (TAS-3384)
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: b,
      primaryColor: ink,
      barBackgroundColor: surface.withValues(alpha: .92),
      scaffoldBackgroundColor: bg,
      textTheme: CupertinoTextThemeData(
        primaryColor: ink,
        textStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 16, color: ink),
        navTitleTextStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 17, fontWeight: FontWeight.w700, color: ink),
        navLargeTitleTextStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 30, fontWeight: FontWeight.w700, color: ink, height: 1.25),
        navActionTextStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 16, color: ink),
        tabLabelTextStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 11, color: muted),
        actionTextStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 16, color: ink),
        pickerTextStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 20, color: ink),
      ),
    ),
  );
}

final _money = NumberFormat('#,##0.00', 'en');
final _qty = NumberFormat('#,##0.###', 'en');

/// رمز الريال السعودي الرسمي (U+20C1) بخط SaudiRiyal الاحتياطي (assets/fonts، رخصة OFL)، كما في الموقع، لا «ر.س»
const sar = '\u20C1';

/// الخط الاحتياطي لكل نص: خط رياض لا يحوي رمز الريال، فيُرسم من SaudiRiyal
const kFontFallback = ['SaudiRiyal'];

String money(double v) => '${_money.format(v)} $sar';
String qty(double v) => _qty.format(v);
// بدون «/» (خط رياض يحوّل 1/2 لكسر ½)، ومعزول LTR حتى ما ينقلب ترتيبه داخل النص العربي
String dateTime(DateTime? d) => d == null ? '—' : '\u2066${DateFormat('yyyy-MM-dd  HH:mm', 'en').format(d)}\u2069';

/// لون الحالة: كله رمادي/حبر، والمرفوض بلون الخطأ فقط
({Color bg, Color fg, IconData icon}) statusStyle(BuildContext context, String status) {
  final c = Theme.of(context).colorScheme;
  return switch (status) {
    'accepted' || 'approved' => (bg: c.primary, fg: c.onPrimary, icon: Icons.check_circle_rounded),
    'ordered' => (bg: c.primary, fg: c.onPrimary, icon: Icons.local_shipping_rounded),
    'rejected' => (bg: c.error.withValues(alpha: .12), fg: c.error, icon: Icons.cancel_rounded),
    'late' => (bg: c.error.withValues(alpha: .12), fg: c.error, icon: Icons.timer_off_outlined),
    'cancelled' => (bg: c.surfaceContainerHigh, fg: c.onSurfaceVariant, icon: Icons.block_rounded),
    _ => (bg: c.surfaceContainerHighest, fg: c.onSurface, icon: Icons.schedule_rounded),
  };
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, this.label, {super.key});

  final String status;
  final String label;

  @override
  Widget build(BuildContext context) {
    final s = statusStyle(context, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: s.bg, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(s.icon, size: 15, color: s.fg),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: s.fg, fontSize: 12.5, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

/// إضافة صنف للسلة (طلب حسن 20/12): لا تنبيه يغطي الشاشة. السلة الجانبية أو عدّاد زر السلة يظهر الإضافة، ومعها نقرة خفيفة
void added(BuildContext context) => HapticFeedback.selectionClick();

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
}
