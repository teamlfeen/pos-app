import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../l10n.dart';
import '../state.dart';
import 'second_screen.dart';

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

/// الدفع اللاتلامسي (TAS-3614): أندرويد يستدعي تطبيق SoftPOS للمزوّد (android/…/SoftPos.kt)
const kSoftPos = MethodChannel('lfeen/softpos');

class _CustomerDisplayScreenState extends State<CustomerDisplayScreen> {
  late final WebViewController _web;
  late final AppState _app = context.read<AppState>();
  bool _down = false, _failed = false;
  Timer? _retry;

  /// جهاز بشاشتين (BUG-4064): شاشة العميل على الشاشة الأمامية، وهذه الشاشة للكاشير. null حتى يُعرف
  bool? _second;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final info = await SecondScreen.info();
    if (!mounted) return;
    if (info?.display ?? false) {
      // تعمل الشاشة الأمامية بخدمة أندرويد، ولا يصير التطبيق «الشاشة الرئيسية» فلا يُحجز الكاشير فيه
      final r = await SecondScreen.set(true, _app.server);
      if (r == 'on' || r == 'permission') {
        if (mounted) setState(() => _second = true);
        return;
      }
    }
    if (!mounted) return;
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      // الدفع اللاتلامسي من خلف شاشة العميل (TAS-3614): الصفحة ترسل الطلب، فيُستدعى تطبيق SoftPOS للمزوّد وتعود النتيجة إليها
      ..addJavaScriptChannel('LfeenSoftPos', onMessageReceived: (m) => _softPos(m.message))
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
    setState(() => _second = false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _kiosk('keepOn', true);
    // نسخة شاشة العميل تطلب في أول فتح إذن الظهور واختيار الشاشة الرئيسية، وبعدها يبقى التطبيق خيارًا للشاشة الرئيسية ولو أعاد تحديثٌ ضبطه
    _kiosk(_app.takeCustomerDisplaySetup() ? 'home' : 'alias', true);
    _open();
  }

  Future<void> _softPos(String request) async {
    String result;
    try {
      result = await kSoftPos.invokeMethod<String>('pay', request) ?? '{"status":"failed"}';
    } on MissingPluginException {
      result = jsonEncode({'status': 'failed', 'response_code': 'NO_NFC_APP', 'message': tr('هذا الجهاز لا يدعم الدفع اللاتلامسي. ادفع على جهاز الشبكة.')});
    } on PlatformException catch (e) {
      result = jsonEncode({'status': 'failed', 'message': e.message ?? tr('تعذّر فتح الدفع على هذا الجهاز.')});
    }
    if (!mounted) return;
    await _web.runJavaScript('window.lfeenSoftPosResult && window.lfeenSoftPosResult(${jsonEncode(result)})').catchError((_) {});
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
    if (_second == false) {
      _kiosk('keepOn', false);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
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

  /// على جهاز بشاشتين: الشاشة الرئيسية للكاشير، وعليها حالة الشاشة الأمامية
  Widget _secondPanel(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                key: const Key('csSecond'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.connected_tv_rounded, size: 56),
                  const SizedBox(height: 16),
                  Text(tr('شاشة العميل تعمل على الشاشة الأمامية'), style: t.titleLarge, textAlign: TextAlign.center),
                  const SizedBox(height: 10),
                  Text(
                    tr('اربطها من نقطة البيع ← شاشة العميل بالكود الظاهر عليها. وتعود وحدها بعد كل تشغيل، وهذه الشاشة للكاشير.'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const SecondScreenTile(),
                  const SizedBox(height: 12),
                  TextButton(
                    // الشاشة الأمامية تبقى تعمل، وإيقافها من المفتاح أعلاه أو من الحساب
                    onPressed: () => _app.setCustomerDisplay(false),
                    child: Text(tr('الخروج إلى دخول الموظف')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_second == null) return const Scaffold(backgroundColor: Colors.black);
    if (_second!) return _secondPanel(context);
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
