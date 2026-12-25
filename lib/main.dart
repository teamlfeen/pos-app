import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/customer_display.dart';
import 'screens/home.dart';
import 'screens/login.dart';
import 'screens/merchant.dart';
import 'screens/registers.dart';
import 'state.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  // نسخة الويب تُخدم من نفس سيرفر الكاشير، فعنوانه هو الافتراضي
  final state = AppState(prefs, defaultServer: kIsWeb ? Uri.base.origin : null);
  runApp(ChangeNotifierProvider.value(value: state..boot(), child: const LfeenStaffApp()));
}

class LfeenStaffApp extends StatelessWidget {
  const LfeenStaffApp({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return MaterialApp(
      title: 'لفين plus',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light, counter: app.printer.counterMode),
      darkTheme: buildTheme(Brightness.dark, counter: app.printer.counterMode),
      themeMode: app.themeMode,
      locale: app.locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // حجم العرض يشمل النوافذ والقوائم (فوق الـ Navigator)، والتخطيط يتبع العرض بعد التكبير (TAS-3714)
      builder: (context, child) => UiScale(scale: app.uiScale, child: child!),
      home: app.booting
          ? const _Splash()
          // جهاز مخصص شاشةً للعميل (TAS-3445): يفتح عليها مباشرة بلا دخول موظف
          : app.customerDisplay
              ? const CustomerDisplayScreen()
          : !app.signedIn
              ? const LoginScreen()
              // المالك ومن له التقارير: لوحة التاجر، والبيع من «المزيد» (TAS-3384)
              : app.merchantMode
                  ? const MerchantShell()
              // موظف الاستقبال لا يحتاج صندوقًا: يبدأ بالاستلام مباشرة
              : app.register == null && !(app.user?.intakeOnly ?? false)
                  ? const RegistersScreen()
                  : const HomeShell(),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator()));
}

/// يرسم الواجهة بحجم [scale]: تُبنى على مساحة منطقية أصغر أو أكبر ثم تُمدّ على الشاشة، فتكبر الخطوط والأزرار واللمس معًا،
/// وتتكيف الأعمدة والسلة والتصنيفات مع العرض الجديد فلا يُقص شيء
class UiScale extends StatelessWidget {
  const UiScale({super.key, required this.scale, required this.child});

  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (scale == 1) return child;
    final mq = MediaQuery.of(context);
    final size = mq.size / scale;
    return MediaQuery(
      data: mq.copyWith(
        size: size,
        devicePixelRatio: mq.devicePixelRatio * scale,
        padding: mq.padding / scale,
        viewPadding: mq.viewPadding / scale,
        viewInsets: mq.viewInsets / scale,
        systemGestureInsets: mq.systemGestureInsets / scale,
      ),
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(width: size.width, height: size.height, child: child),
      ),
    );
  }
}
