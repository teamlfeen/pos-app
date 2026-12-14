import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../state.dart';
import 'customer_display.dart' show kKiosk;

/// شاشة العميل على الشاشة الثانية (BUG-4064): أجهزة الكاشير ذات الشاشتين (رواء، Sunmi D2/T2، iMin…) تعدّ الشاشة
/// الأمامية المواجهة للعميل «شاشة ثانية» في أندرويد. خدمة أندرويد (SecondScreenService) تعرض عليها صفحة الربط /cs
/// ثم الشاشة المربوطة، وتبقى بعد إعادة التشغيل، والكاشير يعمل على الشاشة الرئيسية.
class SecondScreen {
  /// حالة الجهاز: display = فيه شاشة ثانية، وon = العرض عليها مفعّل. null في الويب والآيباد والاختبارات
  static Future<({bool display, bool on, String? mode})?> info() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final m = await kKiosk.invokeMapMethod<String, Object?>('secondInfo');
      if (m == null) return null;
      return (display: m['display'] == true, on: m['on'] == true, mode: m['mode'] as String?);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// يفعّل العرض أو يوقفه: on (يعمل)، permission (فُتح إذن «الظهور فوق التطبيقات» ويبدأ بعد الرجوع)، nodisplay، off
  static Future<String> set(bool on, String server) async {
    try {
      return await kKiosk.invokeMethod<String>('secondScreen', {'on': on, 'server': server}) ?? 'off';
    } on MissingPluginException {
      return 'off';
    } on PlatformException {
      return 'off';
    }
  }

  /// حالة العرض الفعلية تحت المفتاح، فيعرف الموظف هل تعمل الشاشة الأمامية أو لماذا لم تعمل
  static String status(String? mode) => switch (mode) {
    'activity' || 'overlay' => tr('الحالة: تعمل على الشاشة الأمامية.'),
    'error:overlay permission' => tr('الحالة: لا تعمل. اسمح للتطبيق «بالظهور فوق التطبيقات الأخرى».'),
    final m? when m.startsWith('error:') => '${tr('الحالة: تعذّر العرض على الشاشة الأمامية')} (${m.substring(6)})',
    _ => tr('الحالة: جارٍ التشغيل…'),
  };

  /// رسالة نتيجة التفعيل للموظف
  static String message(String r) => switch (r) {
    'on' => tr('شاشة العميل تعمل الآن على الشاشة الأمامية. اربطها من نقطة البيع ← شاشة العميل بالكود الظاهر عليها.'),
    'permission' => tr('اسمح للتطبيق «بالظهور فوق التطبيقات الأخرى» ثم ارجع، فتعمل شاشة العميل على الشاشة الأمامية.'),
    'nodisplay' => tr('لا توجد شاشة ثانية في هذا الجهاز الآن. تعمل وحدها عند توصيلها.'),
    _ => tr('أُوقفت شاشة العميل على الشاشة الأمامية.'),
  };
}

/// إعداد «شاشة العميل على الشاشة الأمامية»: يظهر فقط في جهاز أندرويد فيه شاشة ثانية
class SecondScreenTile extends StatefulWidget {
  const SecondScreenTile({super.key, this.divider = false});

  /// فاصل قبل البلاطة (في قائمة الحساب)
  final bool divider;

  @override
  State<SecondScreenTile> createState() => _SecondScreenTileState();
}

class _SecondScreenTileState extends State<SecondScreenTile> with WidgetsBindingObserver {
  ({bool display, bool on, String? mode})? _info;
  bool _busy = false;
  int _polls = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // بعد الرجوع من إذن «الظهور فوق التطبيقات»
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final i = await SecondScreen.info();
    if (!mounted) return;
    setState(() => _info = i);
    // الخدمة تتحقق من العرض بعد ثوانٍ من التشغيل: تُقرأ الحالة مرة أخرى حتى تتضح
    if (i != null && i.display && i.on && i.mode == null && _polls++ < 5) {
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) _load();
      });
    }
  }

  Future<void> _toggle(bool on) async {
    setState(() => _busy = true);
    _polls = 0;
    final r = await SecondScreen.set(on, context.read<AppState>().server);
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(SecondScreen.message(r))));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final i = _info;
    if (i == null || !i.display) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.divider) const Divider(),
        SwitchListTile(
          key: const Key('secondScreen'),
          secondary: const Icon(Icons.connected_tv_rounded),
          title: Text(tr('شاشة العميل على الشاشة الأمامية')),
          subtitle: Text(
            [tr('يعرض الجهاز سلة العميل وإجماليها على شاشته الثانية، وتبقى هذه الشاشة للكاشير.'), if (i.on) SecondScreen.status(i.mode)].join('\n'),
          ),
          value: i.on,
          onChanged: _busy ? null : _toggle,
        ),
      ],
    );
  }
}
