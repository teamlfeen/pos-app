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
import 'screens/web_engine.dart';
import 'state.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  // نسخة الويب تُخدم من نفس سيرفر الكاشير، فعنوانه هو الافتراضي
  final state = AppState(prefs, defaultServer: kIsWeb ? Uri.base.origin : null);
  runApp(ChangeNotifierProvider.value(value: state..boot(), child: const SabeelStaffApp()));
}

class SabeelStaffApp extends StatelessWidget {
  const SabeelStaffApp({super.key});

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
      // تنبيه محرك الويب القديم فوق أي شاشة (TAS-3482)
      builder: (context, child) => WebEngineGate(child: child!),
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
