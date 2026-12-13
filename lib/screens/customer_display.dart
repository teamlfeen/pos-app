import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../l10n.dart';
import '../state.dart';

/// وضع شاشة العميل (TAS-3445): الجهاز كله شاشة للعميل. يعرض صفحة الربط /cs ثم الشاشة المربوطة بملء الشاشة،
/// ويفتح عليها في كل تشغيل (وبعد تشغيل الجهاز في أندرويد، وبوضع التطبيق الواحد في الآيباد). الشاشة لا تنطفئ،
/// وانقطاع الشبكة يعيد المحاولة وحده. الخروج بضغطة مطوّلة على الزاوية العلوية ثم تأكيد.
class CustomerDisplayScreen extends StatefulWidget {
  const CustomerDisplayScreen({super.key});

  @override
  State<CustomerDisplayScreen> createState() => _CustomerDisplayScreenState();
}

/// قناة الجهاز: إبقاء الشاشة مضاءة، وفي أندرويد جعل التطبيق «الشاشة الرئيسية»
const kKiosk = MethodChannel('lfeen/kiosk');

class _CustomerDisplayScreenState extends State<CustomerDisplayScreen> {
  late final WebViewController _web;
  late final AppState _app = context.read<AppState>();
  bool _down = false, _failed = false;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _kiosk('keepOn', true);
    // نسخة شاشة العميل تطلب في أول فتح إذن الظهور واختيار الشاشة الرئيسية، وبعدها يبقى التطبيق خيارًا للشاشة الرئيسية ولو أعاد تحديثٌ ضبطه
    _kiosk(_app.takeCustomerDisplaySetup() ? 'home' : 'alias', true);
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) => _failed = false,
          onPageFinished: (url) {
            // صفحة الخطأ تنتهي أيضًا: تبقى الشارة ويُعاد فتح الشاشة نفسها بعد قليل
            if (_failed) return _later();
            _retry?.cancel();
            _app.rememberCustomerDisplay(url);
            // دليل التثبيت وزر ملء الشاشة للمتصفح فقط، والتطبيق بملء الشاشة أصلًا
            _web.runJavaScript("document.querySelectorAll('[data-install-guide],#dFull').forEach(e => e.remove())").catchError((_) {});
            if (mounted && _down) setState(() => _down = false);
          },
          onWebResourceError: (e) {
            if (!(e.isForMainFrame ?? true)) return;
            _failed = true;
            _later();
          },
          onHttpError: (e) {
            // الخادم متوقف مؤقتًا (5xx) أثناء النشر مثلًا
            if ((e.response?.statusCode ?? 0) >= 500 && e.request?.uri.toString() == _target) {
              _failed = true;
              _later();
            }
          },
        ),
      );
    _open();
  }

  /// الشاشة المحفوظة أو صفحة الربط
  String get _target => _app.customerDisplayUrl;

  /// بعد تشغيل الجهاز قد تتأخر الشبكة: كل محاولة لها مهلة، وتُعاد حتى تُفتح الشاشة
  void _open() {
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 25), () {
      _failed = true;
      _later();
    });
    _web.loadRequest(Uri.parse(_target));
  }

  void _later() {
    if (mounted && !_down) setState(() => _down = true);
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 5), _open);
  }

  @override
  void dispose() {
    _retry?.cancel();
    _kiosk('keepOn', false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  static Future<void> _kiosk(String method, [Object? args]) async {
    try {
      await kKiosk.invokeMethod(method, args);
    } on MissingPluginException {
      // نسخة الويب والاختبارات بلا قناة الجهاز
    } on PlatformException {
      // جهاز لا يدعمها
    }
  }

  Future<void> _exit() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('الخروج من وضع شاشة العميل؟')),
        content: Text(tr('يعود الجهاز إلى شاشة دخول الموظف، ولا يفتح على شاشة العميل بعد التشغيل.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('خروج من الوضع'))),
        ],
      ),
    );
    if (ok != true) return;
    await _kiosk('home', false);
    await _app.setCustomerDisplay(false);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(child: WebViewWidget(controller: _web)),
            // قبل أن تُفتح الشاشة (الشبكة بعد التشغيل، أو انقطاعها): غطاء أسود برسالة بدل صفحة الخطأ
            if (_down)
              Positioned.fill(
                child: ColoredBox(
                  key: const Key('csReconnect'),
                  color: Colors.black,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white70)),
                        const SizedBox(height: 18),
                        Text(tr('جارٍ إعادة الاتصال…'), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ),
            // زاوية مخفية: ضغطة مطوّلة للخروج، فلا يخرج العميل بلمسة عابرة
            PositionedDirectional(
              top: 0,
              start: 0,
              width: 72,
              height: 72,
              child: GestureDetector(key: const Key('csExit'), behavior: HitTestBehavior.translucent, onLongPress: _exit),
            ),
          ],
        ),
      ),
    );
  }
}
