import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../state.dart';
import 'customer_display.dart' show kKiosk;

/// محرك الويب في الجهاز (TAS-3482): التطبيق يعرض صفحات النظام وشاشة العميل بـ Android System WebView، ونسخته
/// تختلف عن متصفح الجهاز (جهاز رواء V10 POS: Chrome 97). الصفحات تعمل على القديم بنسخة CSS متوافقة (BUG-4064)،
/// والتنبيه يطلب تحديثه مرة لكل نسخة، ويبقى في الحساب.
typedef WebViewVersion = ({String? version, String? package, int? major});

class WebEngine {
  /// أقدم نسخة تعمل عليها الصفحات بتنسيقها الكامل (طبقات CSS والألوان الحديثة في Tailwind 4)
  static const minMajor = 111;

  static bool isOld(int? major) => major != null && major < minMajor;

  /// null في الويب والآيباد والاختبارات، أو إذا تعذّرت القراءة
  static Future<WebViewVersion?> read() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final m = await kKiosk.invokeMapMethod<String, Object?>('webview');
      if (m == null || m.isEmpty) return null;
      return (version: m['version'] as String?, package: m['package'] as String?, major: (m['major'] as num?)?.toInt());
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// يفتح صفحة المحرك في المتجر. false إن لم يكن في الجهاز متجر
  static Future<bool> openStore(String? package) async {
    try {
      return await kKiosk.invokeMethod<bool>('webviewStore', package) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static String label(WebViewVersion w) => w.major != null ? 'Chrome ${w.major}' : (w.version ?? '');
}

/// تنبيه المحرك القديم فوق التطبيق، بعد التشغيل وقبل أي شاشة: تحديث من المتجر أو متابعة
class WebEngineGate extends StatefulWidget {
  const WebEngineGate({super.key, required this.child});

  final Widget child;

  @override
  State<WebEngineGate> createState() => _WebEngineGateState();
}

class _WebEngineGateState extends State<WebEngineGate> {
  bool _noStore = false;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final w = app.webview;
    if (app.booting || w == null || !app.webviewWarn) return widget.child;
    final t = Theme.of(context).textTheme;
    return Stack(
      children: [
        widget.child,
        const ModalBarrier(dismissible: false, color: Colors.black54),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Material(
                key: const Key('webviewGate'),
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.system_update_rounded, size: 44),
                      const SizedBox(height: 12),
                      Text(tr('محرك الويب في هذا الجهاز قديم'), style: t.titleLarge, textAlign: TextAlign.center),
                      const SizedBox(height: 10),
                      Text(
                        trf('يعرض التطبيق صفحات النظام وشاشة العميل بمحرك الويب في الجهاز (Android System WebView). نسخته هنا :v، والمدعوم :min فأحدث. الصفحات تعمل عليه، وتحديثه يجعلها أسرع وأدق عرضًا.',
                            {'v': WebEngine.label(w), 'min': 'Chrome ${WebEngine.minMajor}'}),
                        textAlign: TextAlign.center,
                      ),
                      if (_noStore) ...[
                        const SizedBox(height: 10),
                        Text(
                          tr('لا يوجد متجر تطبيقات في هذا الجهاز. حدّث «Android System WebView» من إعدادات الجهاز أو اطلب التحديث من الشركة المصنّعة.'),
                          key: const Key('webviewNoStore'),
                          textAlign: TextAlign.center,
                          style: t.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        icon: const Icon(Icons.open_in_new_rounded),
                        label: Text(tr('تحديث المحرك')),
                        onPressed: () async {
                          final ok = await WebEngine.openStore(w.package);
                          if (!ok && mounted) setState(() => _noStore = true);
                        },
                      ),
                      const SizedBox(height: 8),
                      TextButton(onPressed: app.dismissWebView, child: Text(tr('متابعة'))),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// نسخة المحرك في صفحة الحساب، وزر تحديثه إن كان قديمًا (أندرويد فقط)
class WebEngineTile extends StatelessWidget {
  const WebEngineTile({super.key});

  @override
  Widget build(BuildContext context) {
    final w = context.watch<AppState>().webview;
    if (w == null) return const SizedBox.shrink();
    final old = WebEngine.isOld(w.major);
    return ListTile(
      key: const Key('webviewTile'),
      leading: Icon(old ? Icons.warning_amber_rounded : Icons.web_rounded),
      title: Text(tr('محرك الويب في الجهاز')),
      subtitle: Text('${WebEngine.label(w)} · ${old ? trf('قديم، والمدعوم :min فأحدث', {'min': 'Chrome ${WebEngine.minMajor}'}) : tr('محدّث')}'),
      trailing: old ? TextButton(onPressed: () => WebEngine.openStore(w.package), child: Text(tr('تحديث المحرك'))) : null,
    );
  }
}
