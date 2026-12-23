import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../api.dart';
import '../l10n.dart';
import '../printing.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

/// صفحة من الموقع داخل التطبيق (TAS-3384): رابط لمرة واحدة من POST /merchant/web-session يفتحها بجلسة المستخدم نفسه،
/// والصفحة بلا قائمة الموقع ولا رأسه، فالتنقل من شريط التطبيق. الروابط الخارجية تُفتح في المتصفح.
/// يفتح صفحة الموقع: داخل التطبيق على الجوال، وفي تبويب جديد في نسخة الويب (هي نفسها على الموقع)
Future<void> openWebPage(BuildContext context, String title, String url) async {
  if (openNativeSell(context, url)) return;
  if (kIsWeb) {
    await launchUrl(Uri.parse(url), webOnlyWindowName: '_blank');
    return;
  }
  await Navigator.of(context).push(
    CupertinoPageRoute(
      builder: (_) => WebPageScreen(title: title, url: url),
    ),
  );
}

/// نقطة البيع في الموقع (/pos) تفتح شاشة البيع في التطبيق نفسه (BUG-4671): طابعته وإعداداته، لا صفحة الويب.
/// true = فُتحت شاشة البيع. أمر بيع محدد (?order=) يبقى في صفحة الموقع
bool openNativeSell(BuildContext context, String url) {
  final app = context.read<AppState>();
  final u = Uri.tryParse(url);
  if (kIsWeb || u == null || u.path != '/pos' || u.queryParameters.containsKey('order') || !app.canSell || !app.merchantTab('sell')) return false;
  if (u.host.isNotEmpty && u.host != Uri.parse(app.server).host) return false;
  Navigator.of(context).popUntil((r) => r.isFirst);
  app.setSellMode(true);
  return true;
}

class WebPageScreen extends StatefulWidget {
  const WebPageScreen({super.key, required this.title, required this.url});

  final String title;
  final String url;

  @override
  State<WebPageScreen> createState() => _WebPageScreenState();
}

class _WebPageScreenState extends State<WebPageScreen> {
  late final WebViewController _web;
  late final String _host = Uri.parse(context.read<AppState>().server).host;
  double _progress = 0;
  String? _error;
  bool _canBack = false;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      // الصفحة تعرف أنها داخل التطبيق: نقطة البيع لا تحوّل إلى إعداد أجهزة المتصفح (BUG-4671)
      ..addJavaScriptChannel('LfeenApp', onMessageReceived: (_) {});
    // طباعة المستند من الصفحة (TAS-3779): الفاتورة وورقة التجهيز والبوليصة تُطبع فورًا على طابعة التطبيق المحفوظة،
    // إن اختار الموظف طابعة لهذا الجهاز (BUG-4671)، وإلا بقيت على طابعة الصندوق في الموقع
    if (context.read<AppState>().printer.chosen) {
      _web.addJavaScriptChannel('LfeenPrint', onMessageReceived: (m) => _print(m.message));
    }
    _web.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) => mounted ? setState(() => _progress = p / 100) : null,
          onPageFinished: (_) async {
            // المستندات التي لها طابعة مختارة هنا (طابعة البوليصات وحدها تكفي للبوليصة): غيرها يبقى على طباعة الموقع
            final kinds = printKinds.where(context.read<AppState>().printer.choseFor).map((k) => "'$k'").join(',');
            _web.runJavaScript('window.LfeenPrintKinds=[$kinds]').catchError((_) {});
            final back = await _web.canGoBack();
            if (mounted) setState(() => _canBack = back);
          },
          onNavigationRequest: (r) {
            if (r.isMainFrame && openNativeSell(context, r.url)) return NavigationDecision.prevent;
            final u = Uri.tryParse(r.url);
            if (u == null || u.host.isEmpty || u.host == _host || u.scheme == 'about' || u.scheme == 'data' || u.scheme == 'blob') return NavigationDecision.navigate;
            launchUrl(u, mode: LaunchMode.externalApplication);
            return NavigationDecision.prevent;
          },
          onWebResourceError: (e) {
            if (e.isForMainFrame ?? true) setState(() => _error = tr('تعذّر فتح الصفحة. تأكد من الاتصال ثم أعد المحاولة.'));
          },
        ),
      );
    _open();
  }

  /// أنواع المستندات التي ترسلها الصفحة ({kind, key, copy})
  static const printKinds = {'invoice', 'pick-list', 'waybill'};

  Future<void> _print(String message) async {
    final Map<String, dynamic> m;
    try {
      m = (jsonDecode(message) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }
    final kind = '${m['kind']}', key = '${m['key']}';
    if (!printKinds.contains(kind) || !RegExp(r'^[a-z0-9]{20}$').hasMatch(key)) return;
    final app = context.read<AppState>();
    if (!app.printer.readyFor(kind)) {
      toast(context, kind == 'waybill' ? tr('اختر طابعة البوليصات من «الطابعات» أولًا.') : tr('اختر طابعة الفواتير من «الطابعات» أولًا.'));
      return;
    }
    toast(context, tr('جارٍ الطباعة…'));
    try {
      await app.printOnDevice(kind, key, reprint: m['copy'] == 'reprint');
      if (mounted) toast(context, tr('أُرسل المستند إلى الطابعة.'));
    } on PrinterException catch (e) {
      if (mounted) toast(context, e.message);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _open() async {
    setState(() => _error = null);
    try {
      final r = await context.read<AppState>().api.post('/merchant/web-session', {'url': widget.url});
      await _web.loadRequest(Uri.parse('${r['url']}'));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_canBack,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && await _web.canGoBack()) await _web.goBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          centerTitle: true,
          actions: [
            IconButton(tooltip: tr('تحديث'), icon: const Icon(CupertinoIcons.arrow_clockwise), onPressed: () => _web.reload()),
            IconButton(
              tooltip: tr('فتح في المتصفح'),
              icon: const Icon(CupertinoIcons.compass),
              onPressed: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication),
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _progress > 0 && _progress < 1 ? LinearProgressIndicator(value: _progress, minHeight: 2, backgroundColor: c.surface) : const SizedBox(height: 2),
          ),
        ),
        body: _error != null
            ? EmptyState(
                icon: CupertinoIcons.wifi_exclamationmark,
                title: tr('تعذّر فتح الصفحة'),
                subtitle: _error,
                action: FilledButton(onPressed: _open, child: Text(tr('إعادة المحاولة'))),
              )
            : SafeArea(top: false, child: WebViewWidget(controller: _web)),
      ),
    );
  }
}
