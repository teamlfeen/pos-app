import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../l10n.dart';
import '../nearpay.dart';
import '../state.dart';
import '../theme.dart';
import 'checkout.dart' show printWithFeedback;
import 'printer_settings.dart';
import 'second_screen.dart';
import 'shift.dart';
import 'web_page.dart';

/// «الأجهزة والربط» في «العمليات» (TAS-3715): تفحص فعليًا كل ما يرتبط به الجهاز وتعرض لكل عنصر حالته وسببه وحله.
/// الخادم يفحص ما يعرفه (GET /pos/diagnostics: الصندوق والوردية وأجهزة الشبكة والمطبخ وشاشات العميل)،
/// والجهاز يفحص نفسه: سرعة الرد، والمبيعات بانتظار المزامنة، والطابعة المختارة (والاتصال بطابعة الشبكة)، والشاشة الأمامية.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});

  /// للاختبار: بديل عن الاتصال الفعلي بطابعة الشبكة (null = متصلة، وإلا السبب)
  @visibleForTesting
  static Future<String?> Function(String host, int port)? reach;

  /// رد أبطأ من هذا تنبيه (مللي ثانية)
  static const slowMs = 1500;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

/// نتيجة فحص عنصر: ok | warn | error | off | checking
class _Check {
  _Check(this.state, this.headline, {this.problem, this.fix, this.details = const [], this.actions = const []});

  final String state;
  final String headline;
  final String? problem;
  final String? fix;
  final List<String> details;
  final List<Widget> actions;
}

class _DevicesScreenState extends State<DevicesScreen> {
  bool _checking = false;
  Map<String, dynamic>? _diag;
  ApiException? _serverError;
  int? _ms;
  String? _printerIssue;
  ({bool display, bool on, String? mode})? _second;
  DateTime? _at;

  @override
  void initState() {
    super.initState();
    _run();
  }

  static Future<String?> _reach(String host, int port) async {
    if (DevicesScreen.reach != null) return DevicesScreen.reach!(host, port);
    try {
      final s = await Socket.connect(host, port, timeout: const Duration(seconds: 4));
      s.destroy();
      return null;
    } catch (_) {
      return trf('لا يصل الجهاز إلى الطابعة :address. تأكد أنها مشغّلة وأن الجهاز على شبكتها نفسها.', {'address': '$host:$port'});
    }
  }

  /// الفحص كله: الخادم والجهاز معًا
  Future<void> _run() async {
    if (_checking) return;
    final app = context.read<AppState>();
    setState(() => _checking = true);
    final printer = app.printer;
    final device = () async {
      String? issue;
      try {
        if (printer.enabled) {
          issue = await printer.problem();
          final t = printer.target;
          // طابعة الشبكة: يُفتح اتصال فعلي بمنفذها، لا يكفي أن عنوانها محفوظ
          if (issue == null && t.isNetwork && t.host != null) issue = await _reach(t.host!, t.port);
        }
      } catch (e) {
        issue = '$e';
      }
      final second = await SecondScreen.info();
      return (issue, second);
    }();
    final watch = Stopwatch()..start();
    Map<String, dynamic>? diag;
    ApiException? error;
    final id = app.register?.id;
    if (id != null) {
      try {
        diag = await app.api.diagnostics(id);
      } on ApiException catch (e) {
        error = e;
      }
    }
    watch.stop();
    final (issue, second) = await device;
    // جهاز نير باي في الفرع: هل يقبل هذا الجوال البطاقة عليه (TAS-4030)
    final phone = ((diag?['terminal'] as Map?)?['terminals'] as List?)?.any((t) => t is Map && t['softpos'] != null) ?? false;
    final np = phone ? await NearPay.instance.support() : null;
    if (!mounted) return;
    setState(() {
      _checking = false;
      _diag = diag;
      _serverError = error;
      _ms = diag == null ? null : watch.elapsedMilliseconds;
      _printerIssue = issue;
      _second = second;
      _np = np;
      _at = DateTime.now();
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (mounted) _run();
  }

  Widget _settings(Map<String, dynamic>? item, String title) {
    final url = item?['url'];
    if (url is! String || url.isEmpty) return const SizedBox.shrink();
    return OutlinedButton.icon(
      onPressed: () async {
        await openWebPage(context, title, url);
        if (mounted) _run();
      },
      icon: const Icon(Icons.open_in_new_rounded, size: 18),
      label: Text(tr('فتح الإعدادات')),
    );
  }

  // ── العناصر ──

  _Check _server(AppState app) {
    final host = Uri.tryParse(app.server)?.host ?? app.server;
    final e = _serverError;
    if (e != null) {
      return _Check('error', e.offline ? tr('لا اتصال بالخادم') : tr('الخادم رد بخطأ'),
          problem: e.message,
          fix: e.offline
              ? tr('تأكد أن الجهاز متصل بالإنترنت (الواي فاي أو الشريحة) ثم أعد الفحص. البيع النقدي يستمر ويُرفع عند عودة الاتصال.')
              : tr('أعد الفحص بعد قليل، وإن تكرر الخطأ فتواصل مع الدعم.'),
          details: [host]);
    }
    if (app.register == null) return _Check('error', tr('لم يُختر صندوق'), fix: tr('اختر الصندوق من نقطة البيع ثم أعد الفحص.'));
    final ms = _ms ?? 0;
    final time = trf('الرد في :ms مللي ثانية', {'ms': ms});
    if (ms > DevicesScreen.slowMs) {
      return _Check('warn', tr('الاتصال بطيء'),
          problem: time, fix: tr('قرّب الجهاز من الراوتر أو انقله إلى شبكة أسرع، فالبيع والطباعة ينتظران رد الخادم.'), details: [host]);
    }
    return _Check('ok', tr('متصل'), details: [time, host]);
  }

  _Check _sync(AppState app) {
    final q = app.offlineSales;
    final sync = FilledButton.tonalIcon(
      onPressed: _serverError?.offline == true
          ? null
          : () async {
              final n = await q.sync();
              if (!mounted) return;
              toast(context, trf('رُفع :n من البيع المحفوظ.', {'n': n}));
              setState(() {});
            },
      icon: const Icon(Icons.cloud_upload_outlined, size: 18),
      label: Text(tr('مزامنة الآن')),
    );
    if (q.failed > 0) {
      final errors = [for (final e in q.pending.where((e) => e['error'] != null)) '${e['error']}'];
      return _Check('error', trf(':n بيع رفضه الخادم', {'n': q.failed}),
          problem: errors.first,
          fix: tr('عالج السبب (افتح الوردية مثلًا) ثم أعد المحاولة من «بانتظار المزامنة» في رأس نقطة البيع، أو احذف ما سجّلته يدويًا.'),
          details: errors.skip(1).toList(),
          actions: [sync]);
    }
    if (q.count > 0) {
      return _Check('warn', trf(':n بانتظار المزامنة', {'n': q.count}),
          problem: tr('بيع حُفظ على الجهاز وقت انقطاع الاتصال ولم يُرفع بعد.'), fix: tr('يُرفع وحده عند عودة الاتصال، أو اضغط «مزامنة الآن».'), actions: [sync]);
    }
    return _Check('ok', tr('لا مبيعات بانتظار المزامنة'));
  }

  String _printerName(AppState app) {
    final p = app.printer;
    final t = p.target;
    return switch (t.kind) {
      // العنوان معزول LTR فلا ينقلب داخل النص العربي
      'network' => '${t.name.isEmpty ? tr('طابعة شبكة') : '${t.name} — ${tr('طابعة شبكة')}'} \u2066${t.host ?? '—'}:${t.port}\u2069',
      'bluetooth' => '${tr('طابعة بلوتوث')} ${t.name}',
      'os' => tr('طباعة النظام (AirPrint ونافذة الطباعة)'),
      _ => p.model.isEmpty ? tr('طابعة الجهاز المدمجة') : '${tr('طابعة الجهاز المدمجة')} — ${p.model}',
    };
  }

  _Check _printer(AppState app) {
    final p = app.printer;
    final setup = OutlinedButton.icon(onPressed: () => _open(const PrinterSettingsScreen()), icon: const Icon(Icons.settings_outlined, size: 18), label: Text(tr('إعداد الطابعة')));
    final key = app.register?.key ?? '';
    final test = FilledButton.tonalIcon(
      onPressed: key.isEmpty || p.busy || !p.ready
          ? null
          : () async {
              final ok = await printWithFeedback(context, () => app.printOnDevice('test', key));
              if (ok && mounted) toast(context, tr('أُرسلت الطباعة التجريبية. تأكد أنها خرجت من الطابعة.'));
              if (mounted) _run();
            },
      icon: const Icon(Icons.print_outlined, size: 18),
      label: Text(tr('طباعة تجريبية')),
    );
    final name = _printerName(app);
    if (!p.enabled) {
      return _Check('off', tr('الطباعة موقوفة على هذا الجهاز'), fix: tr('فعّل «الطباعة من هذا الجهاز» في إعداد الطابعة.'), details: [name], actions: [setup]);
    }
    if (_printerIssue != null) {
      return _Check('error', tr('الطابعة غير جاهزة'),
          problem: _printerIssue, fix: tr('عالج السبب ثم أعد الفحص، أو اختر طابعة أخرى من إعداد الطابعة.'), details: [name], actions: [test, setup]);
    }
    return _Check('ok', tr('جاهزة'),
        details: [name, p.autoPrint ? tr('الإيصال يُطبع تلقائيًا بعد البيع.') : tr('الإيصال يُطبع عند الضغط على «طباعة».')], actions: [test, setup]);
  }

  _Check _fromServer(Map<String, dynamic>? item, {List<String> details = const [], List<Widget> actions = const []}) {
    if (item == null) return _Check('off', tr('لم يُفحص'), problem: tr('يحتاج هذا الفحص الاتصال بالخادم.'));
    return _Check('${item['state']}', '${item['title']}',
        problem: item['problem'] as String?, fix: item['fix'] as String?, details: details, actions: actions);
  }

  /// دعم هذا الجوال للدفع بالبطاقة عليه (نير باي، TAS-4030)
  NearPaySupport? _np;

  _Check _terminal() {
    var item = _diag?['terminal'] as Map<String, dynamic>?;
    final rows = (item?['terminals'] as List?)?.cast<Map>() ?? const [];
    final phone = rows.any((t) => t['softpos'] != null);
    // جهاز نير باي والجوال لا يدعمه: تنبيه بالسبب، والطرق الأخرى تبقى في البيع
    if (phone && _np != null && !_np!.ok && item != null && item['state'] == 'ok') {
      item = {...item, 'state': 'warn', 'problem': _np!.reason, 'fix': tr('ادفع بجهاز الشبكة أو النقد، أو استخدم جوالًا أندرويد فيه NFC.')};
    }
    return _fromServer(item,
        details: [
          for (final t in rows)
            [
              '${t['name']}',
              if ('${t['tid'] ?? ''}'.isNotEmpty) '(${t['tid']})',
              if (t['register'] == true) tr('— لهذا الصندوق'),
              if (t['softpos'] != null) (_np?.ok ?? false) ? tr('— بالبطاقة على هذا الجوال: جاهز') : tr('— بالبطاقة على الجوال'),
              if (t['integrated'] == true && t['softpos'] == null) tr('— مربوط آليًا'),
            ].join(' '),
        ],
        actions: [_settings(item, tr('طرق الدفع'))]);
  }

  _Check _screen(AppState app) {
    final item = _diag?['screen'] as Map<String, dynamic>?;
    final rows = (item?['screens'] as List?)?.cast<Map>() ?? const [];
    final link = FilledButton.tonalIcon(onPressed: item == null ? null : _link, icon: const Icon(Icons.link_rounded, size: 18), label: Text(tr('ربط شاشة بالكود')));
    final details = [
      for (final s in rows) '${s['device']} — ${s['online'] == true ? tr('متصلة') : tr('غير متصلة')}',
    ];
    final actions = <Widget>[
      link,
      for (final s in rows)
        TextButton.icon(onPressed: () => _unlink('${s['key']}'), icon: const Icon(Icons.link_off_rounded, size: 18), label: Text(trf('فك ربط :device', {'device': '${s['device']}'}))),
    ];
    final second = _second;
    // جهاز بشاشتين: الشاشة الأمامية موجودة والعرض عليها موقوف أو متعطل
    if (second != null && second.display && (!second.on || (second.mode ?? '').startsWith('error:'))) {
      return _Check('warn', item == null ? tr('الشاشة الأمامية لا تعمل') : '${item['title']}',
          problem: second.on ? SecondScreen.status(second.mode) : tr('في هذا الجهاز شاشة أمامية للعميل والعرض عليها موقوف.'),
          fix: tr('شغّلها، ثم اكتب كود الربط الظاهر عليها في «ربط شاشة بالكود».'),
          details: details,
          actions: [
            FilledButton.icon(
              onPressed: () async {
                final r = await SecondScreen.set(true, app.server);
                if (!mounted) return;
                toast(context, SecondScreen.message(r));
                _run();
              },
              icon: const Icon(Icons.connected_tv_rounded, size: 18),
              label: Text(tr('تشغيل الشاشة الأمامية')),
            ),
            ...actions,
          ]);
    }
    final c = _fromServer(item, details: [
      ...details,
      if (second != null && second.display && second.on) SecondScreen.status(second.mode),
    ], actions: actions);
    return c;
  }

  _Check _kitchen(AppState app) {
    final item = _diag?['kitchen'] as Map<String, dynamic>?;
    if (item == null) return _fromServer(null);
    final p = app.printer;
    final at = item['print_at'];
    final stations = (item['stations'] as List?)?.cast<Map>() ?? const [];
    String receive(Object? r) => switch (r) { 'printer' => tr('طابعة'), 'both' => tr('شاشة وطابعة'), _ => tr('شاشة المطبخ') };
    final details = [
      for (final s in stations) ['${s['name']}: ${receive(s['receive'])}', if (s['printer'] != null) '(${s['printer']})'].join(' '),
      if (at == 'device') p.ready && p.autoPrint ? tr('وتُطبع التذاكر على هذا الجهاز أيضًا.') : tr('لا تُطبع التذاكر على هذا الجهاز (الطباعة التلقائية موقوفة أو لا طابعة جاهزة).'),
    ];
    final actions = [_settings(item, tr('أقسام المطبخ'))];
    // الطباعة الواحدة عند الكاشير: تذاكر المطبخ لا تخرج إلا من طابعة هذا الجهاز
    if (at == 'always' && (!p.ready || _printerIssue != null)) {
      return _Check('error', '${item['title']}',
          problem: [tr('تذاكر المطبخ تُطبع على هذا الجهاز ولا طابعة جاهزة فيه، فلن يصل الطلب إلى المطبخ مطبوعًا.'), if (item['problem'] != null) '${item['problem']}'].join('\n'),
          fix: tr('اضبط الطابعة من «إعداد الطابعة» ثم أعد الفحص.'),
          details: details,
          actions: [OutlinedButton.icon(onPressed: () => _open(const PrinterSettingsScreen()), icon: const Icon(Icons.settings_outlined, size: 18), label: Text(tr('إعداد الطابعة'))), ...actions]);
    }
    return _fromServer(item, details: details, actions: actions);
  }

  _Check _shift() {
    final reg = _diag?['register'] as Map<String, dynamic>?;
    final shift = _diag?['shift'] as Map<String, dynamic>?;
    if (reg == null || shift == null) return _fromServer(null);
    const rank = {'error': 3, 'warn': 2, 'off': 1, 'ok': 0};
    final worst = (rank[reg['state']] ?? 0) >= (rank[shift['state']] ?? 0) ? reg : shift;
    final problems = [for (final i in [reg, shift]) if (i['problem'] != null) '${i['problem']}'];
    return _Check('${worst['state']}', '${reg['title']}',
        problem: problems.isEmpty ? null : problems.join('\n'),
        fix: reg['fix'] as String? ?? shift['fix'] as String?,
        details: ['${shift['title']}', if (shift['opened_by'] != null) trf('فتحها :name', {'name': '${shift['opened_by']}'})],
        actions: [
          FilledButton.tonalIcon(
            onPressed: () => _open(const ShiftScreen()),
            icon: const Icon(Icons.schedule_rounded, size: 18),
            label: Text(shift['open'] == true ? tr('الوردية / الإغلاق') : tr('فتح الوردية')),
          ),
        ]);
  }

  // ── شاشة العميل: الربط بالكود الظاهر عليها، وفك الربط ──

  Future<void> _link() async {
    final app = context.read<AppState>();
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ربط شاشة العميل')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(trf('افتح :link على جهاز الشاشة (أو شغّل الشاشة الأمامية)، ثم اكتب الكود الظاهر عليها.', {'link': '${Uri.tryParse(app.server)?.host ?? 'pos.lfeen.com'}/cs'})),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('screen-code'),
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 28, letterSpacing: 6, fontWeight: FontWeight.w800),
                decoration: InputDecoration(hintText: '000 000', labelText: tr('كود الشاشة')),
                onSubmitted: (v) => Navigator.pop(ctx, v),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('ربط'))),
        ],
      ),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    try {
      final r = await app.api.claimScreen(app.register!.id, code.trim());
      if (mounted) toast(context, '${r['message'] ?? tr('رُبطت الشاشة بهذا الصندوق.')}');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
    if (mounted) _run();
  }

  Future<void> _unlink(String key) async {
    final app = context.read<AppState>();
    try {
      await app.api.unlinkScreen(key);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
    if (mounted) _run();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final checking = _checking && _at == null;
    _Check pending() => _Check('checking', tr('جارٍ الفحص…'));
    final items = <(IconData, String, _Check)>[
      (Icons.cloud_outlined, tr('الاتصال بالخادم'), checking ? pending() : _server(app)),
      (Icons.point_of_sale_rounded, tr('الصندوق والوردية'), checking ? pending() : _shift()),
      (Icons.sync_rounded, tr('المزامنة'), _sync(app)),
      (Icons.print_outlined, tr('الطابعة'), checking ? pending() : _printer(app)),
      (Icons.credit_card_rounded, tr('جهاز الشبكة'), checking ? pending() : _terminal()),
      (Icons.connected_tv_rounded, tr('شاشة العميل'), checking ? pending() : _screen(app)),
      (Icons.soup_kitchen_outlined, tr('طباعة المطبخ'), checking ? pending() : _kitchen(app)),
    ];
    final problems = items.where((i) => i.$3.state == 'error').length;
    final warnings = items.where((i) => i.$3.state == 'warn').length;
    final off = items.where((i) => i.$3.state == 'off').length;
    final ok = items.where((i) => i.$3.state == 'ok').length;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('الأجهزة والربط')),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: FilledButton.icon(
              key: const ValueKey('recheck'),
              onPressed: _checking ? null : _run,
              icon: _checking ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh_rounded, size: 18),
              label: Text(tr('إعادة الفحص')),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([app.offlineSales, app.printer]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, box) {
            final cols = box.maxWidth >= 1100 ? 3 : box.maxWidth >= 700 ? 2 : 1;
            final w = (box.maxWidth - 32 - (cols - 1) * 12) / cols;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!checking)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      [
                        if (problems > 0) trf(':n فيها مشكلة', {'n': problems}),
                        if (warnings > 0) trf(':n تحتاج انتباهًا', {'n': warnings}),
                        if (off > 0) trf(':n غير مضبوطة', {'n': off}),
                        trf(':n تعمل', {'n': ok}),
                        if (_at != null) trf('آخر فحص :time', {'time': '\u2066${_at!.hour.toString().padLeft(2, '0')}:${_at!.minute.toString().padLeft(2, '0')}\u2069'}),
                      ].join(' · '),
                      style: TextStyle(color: problems > 0 ? c.error : c.onSurfaceVariant, fontWeight: FontWeight.w700),
                    ),
                  ),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [for (final i in items) SizedBox(width: w, child: _CheckCard(icon: i.$1, title: i.$2, check: i.$3))],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CheckCard extends StatelessWidget {
  const _CheckCard({required this.icon, required this.title, required this.check});

  final IconData icon;
  final String title;
  final _Check check;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final bad = check.state == 'error';
    final (label, badge) = switch (check.state) {
      'ok' => (tr('يعمل'), Icons.check_circle_rounded),
      'warn' => (tr('تنبيه'), Icons.warning_amber_rounded),
      'error' => (tr('فيه مشكلة'), Icons.error_outline_rounded),
      'off' => (tr('غير مضبوط'), Icons.remove_circle_outline_rounded),
      _ => (tr('جارٍ الفحص…'), Icons.hourglass_top_rounded),
    };
    final (bg, fg) = switch (check.state) {
      'ok' => (c.primary, c.onPrimary),
      'error' => (c.error.withValues(alpha: .12), c.error),
      'warn' => (c.surfaceContainerHighest, c.onSurface),
      _ => (c.surfaceContainerHigh, c.onSurfaceVariant),
    };
    final actions = check.actions.where((a) => a is! SizedBox).toList();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: bad ? c.error : c.outlineVariant, width: bad ? 1.4 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 22),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (check.state == 'checking')
                    SizedBox.square(dimension: 13, child: CircularProgressIndicator(strokeWidth: 1.6, color: fg))
                  else
                    Icon(badge, size: 15, color: fg),
                  const SizedBox(width: 4),
                  Text(label, style: TextStyle(color: fg, fontSize: 12.5, fontWeight: FontWeight.w700)),
                ]),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(check.headline, style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final d in check.details)
            Padding(padding: const EdgeInsets.only(top: 3), child: Text(d, style: TextStyle(color: c.onSurfaceVariant, fontSize: 13))),
          if (check.problem != null) ...[
            const SizedBox(height: 8),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.error_outline_rounded, size: 18, color: bad ? c.error : c.onSurface),
              const SizedBox(width: 6),
              Expanded(child: Text(check.problem!, style: TextStyle(color: bad ? c.error : c.onSurface))),
            ]),
          ],
          if (check.fix != null) ...[
            const SizedBox(height: 6),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.lightbulb_outline_rounded, size: 18),
              const SizedBox(width: 6),
              Expanded(child: Text('${tr('الحل:')} ${check.fix}')),
            ]),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
        ],
      ),
    );
  }
}
