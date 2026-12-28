import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../printing.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart';
import '../l10n.dart';

/// إعداد الطابعة (TAS-3284، TAS-3385، BUG-4551): اختيار الطابعة لهذا الجهاز (المدمجة، أو طابعة شبكة من الموقع، أو طابعة بلوتوث،
/// أو AirPrint/طباعة النظام)،
/// والحالة (جاهزة، نفد الورق…)، والتفعيل، والطباعة التلقائية بعد البيع، وطباعة تجريبية.
/// وطابعة البوليصات (TAS-3840): طابعة ملصقات 100 ملم لبوليصات طلبات المتجر، وإلا تُطبع على طابعة الفواتير
class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  String? _problem;
  bool _checked = false;
  List<PrinterTarget>? _network;
  String? _networkError;

  @override
  void initState() {
    super.initState();
    _check();
    _loadNetwork();
  }

  Future<void> _loadNetwork() async {
    try {
      final list = await context.read<AppState>().networkPrinters();
      if (mounted) setState(() => _network = list);
    } catch (e) {
      if (mounted) setState(() => _networkError = '$e');
    }
  }

  Future<void> _choose(PrinterTarget t) async {
    context.read<AppState>().printer.target = t;
    await _check();
  }

  Widget _option(PrinterTarget t, IconData icon, String title, String subtitle, {bool enabled = true}) {
    final selected = context.read<AppState>().printer.target.same(t);
    return ListTile(
      enabled: enabled,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: Icon(selected ? Icons.check_circle_rounded : Icons.circle_outlined),
      selected: selected,
      onTap: selected ? null : () => _choose(t),
    );
  }

  /// يختار طابعة بلوتوث (مقترنة أو قريبة) ثم مقاس ورقها
  Future<void> _pickBluetooth({bool label = false}) async {
    final t = await showModalBottomSheet<PrinterTarget>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => BluetoothPickerSheet(label: label),
    );
    if (t == null || !mounted) return;
    label ? context.read<AppState>().printer.labelTarget = t : await _choose(t);
  }

  static String _paper(String paper) => switch (paper) {
    'a4' => 'A4',
    'thermal58' => tr('58 ملم'),
    'label' || 'label100' => tr('ملصق 100 ملم'),
    _ => tr('80 ملم'),
  };

  /// طابعة البوليصات: نفس طابعة الفواتير، أو طابعة بلوتوث، أو طابعة شبكة، بورق الملصقات 100 ملم
  Widget _labelSection(AppState app) {
    final printer = app.printer;
    final label = printer.labelTarget;
    Widget option(PrinterTarget? t, IconData icon, String title, String subtitle) {
      final selected = t == null ? label == null : label?.same(t) ?? false;
      return ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: Icon(selected ? Icons.check_circle_rounded : Icons.circle_outlined),
        selected: selected,
        onTap: selected ? null : () => printer.labelTarget = t,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
          child: Text(tr('طابعة البوليصات'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        Card(
          key: const Key('label-printer'),
          child: Column(
            children: [
              option(null, Icons.receipt_long_outlined, tr('طابعة الفواتير نفسها'), tr('البوليصة مصغّرة لعرض ورق الإيصالات.')),
              for (final p in _network ?? const <PrinterTarget>[])
                option(PrinterTarget.fromJson({...p.toJson(), 'paper': 'label100'}), Icons.lan_outlined, p.name, '${p.host}:${p.port} · ${_paper('label100')}'),
              if (BluetoothPrinter.supported) ...[
                if (label?.kind == 'bluetooth') option(label, Icons.bluetooth_rounded, label!.name.isEmpty ? '\u2066${label.address}\u2069' : label.name, '${tr('بلوتوث')} · ${_paper(label.paper)} · ${label.cmdName}'),
                ListTile(
                  leading: const Icon(Icons.bluetooth_searching_rounded),
                  title: Text(label?.kind == 'bluetooth' ? tr('تغيير طابعة البوليصات') : tr('طابعة ملصقات بلوتوث')),
                  subtitle: Text(tr('طابعة ملصقات بورق 100×150 ملم لبوليصات الشحن.')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _pickBluetooth(label: true),
                ),
              ],
            ],
          ),
        ),
        if (label != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: printer.busy || app.register == null
                ? null
                : () => _labelTest(app, label),
            icon: const Icon(Icons.local_shipping_outlined),
            label: Text(tr('طباعة تجريبية على طابعة البوليصات')),
          ),
        ],
      ],
    );
  }

  /// طابعات الملصقات تختلف في لغة أوامرها (TSPL أو ESC/POS) ولا ترد بما تفهمه: بعد الورقة التجريبية يؤكد الموظف أنها خرجت،
  /// وإلا تتحول الطابعة إلى اللغة الأخرى وتُعاد الورقة، فتعمل أي طابعة دون أن يعرف أحد لغتها
  Future<void> _labelTest(AppState app, PrinterTarget label) async {
    var t = label;
    for (var round = 0; round < 2; round++) {
      final ok = await printWithFeedback(context, () => app.printOnDevice('test', app.register!.key, via: t));
      if (!ok || !mounted) return;
      final out = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('هل خرجت الورقة التجريبية؟')),
          content: Text(round == 0 ? tr('أُرسلت إلى طابعة البوليصات. إن لم يخرج شيء نجرّب لغة أوامر أخرى تفهمها طابعتك.') : tr('جرّبنا لغة الأوامر الأخرى. هل خرجت الورقة الآن؟')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('لم يخرج شيء'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('خرجت'))),
          ],
        ),
      );
      if (!mounted || out == null) return;
      if (out) {
        toast(context, tr('طابعة البوليصات جاهزة.'));
        return;
      }
      t = t.otherLang();
      app.printer.labelTarget = t;
    }
    if (mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.print_disabled_rounded),
          title: Text(tr('لم تخرج الورقة بلغتي الأوامر')),
          content: Text(tr('تأكد أن في الطابعة ملصقات وأن ضوءها أخضر، ثم اضغط زر التغذية فيها مرة حتى تتعرف على الملصق، وأعد الطباعة التجريبية.')),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('حسنًا')))],
        ),
      );
    }
  }

  Future<void> _check() async {
    final printer = context.read<AppState>().printer;
    await printer.detect(again: _checked);
    final p = await printer.problem();
    if (mounted) {
      setState(() {
        _problem = p;
        _checked = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final printer = app.printer;
    final c = Theme.of(context).colorScheme;
    final sunmi = printer.sunmi == true;
    final avail = printer.available;
    final info = printer.info;
    final target = printer.target;
    final android = defaultTargetPlatform == TargetPlatform.android;
    return Scaffold(
      appBar: AppBar(title: Text(tr('الطابعات'))),
      // على الشاشة العريضة عمودان: طابعة الفواتير وطابعة البوليصات جنبًا إلى جنب (TAS-3840)
      body: LayoutBuilder(
        builder: (context, box) {
          final main = <Widget>[
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
              child: Text(tr('طابعة الفواتير'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            Card(
              child: Column(
                children: [
                  if (android)
                    _option(
                      const PrinterTarget('device'),
                      Icons.point_of_sale_rounded,
                      tr('طابعة الجهاز المدمجة'),
                      printer.builtIn ? (sunmi ? '${printer.model} · ${tr('ورق 58 ملم')}' : tr('عبر خدمة الطباعة في أندرويد')) : tr('لم يُعثر عليها في هذا الجهاز'),
                    ),
                  for (final p in _network ?? const <PrinterTarget>[]) _option(p, Icons.lan_outlined, p.name, '${p.host}:${p.port} · ${_paper(p.paper)}'),
                  if (_network == null && _networkError == null)
                    ListTile(
                      leading: const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      title: Text(tr('جارٍ تحميل طابعات الشبكة…')),
                    ),
                  if (_networkError != null)
                    ListTile(
                      leading: const Icon(Icons.error_outline_rounded),
                      title: Text(tr('تعذّر تحميل طابعات الشبكة.')),
                      subtitle: Text(_networkError!),
                      trailing: IconButton(
                        tooltip: tr('إعادة المحاولة'),
                        onPressed: () {
                          setState(() => _networkError = null);
                          _loadNetwork();
                        },
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ),
                  if (_network != null && _network!.isEmpty)
                    ListTile(
                      leading: const Icon(Icons.lan_outlined),
                      enabled: false,
                      title: Text(tr('لا توجد طابعة شبكة')),
                      subtitle: Text(tr('أضفها من الإعدادات ← الطابعات في لوحة التحكم بنوع «طابعة شبكة (IP)».')),
                    ),
                  if (BluetoothPrinter.supported) ...[
                    if (target.kind == 'bluetooth') _option(target, Icons.bluetooth_rounded, target.name.isEmpty ? '\u2066${target.address}\u2069' : target.name, '${tr('بلوتوث')} · ${_paper(target.paper)}${target.cmd == 'phomemo' ? ' · Phomemo' : ''}'),
                    ListTile(
                      leading: const Icon(Icons.bluetooth_searching_rounded),
                      title: Text(target.kind == 'bluetooth' ? tr('تغيير طابعة البلوتوث') : tr('طابعة بلوتوث')),
                      subtitle: Text(tr('اختر طابعة إيصالات مقترنة بالجهاز أو ابحث عن طابعة قريبة.')),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _pickBluetooth,
                    ),
                  ],
                  if (DevicePrinter.osPrint)
                    _option(const PrinterTarget('os'), Icons.print_outlined, android ? tr('طباعة النظام') : 'AirPrint', tr('نافذة الطباعة في الجهاز: ورق A4 وأي طابعة يعرفها الجهاز.')),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: Icon(
                  !_checked
                      ? Icons.hourglass_empty_rounded
                      : _problem == null && avail
                      ? Icons.print_rounded
                      : Icons.print_disabled_rounded,
                  size: 32,
                ),
                title: Text(
                  !_checked
                      ? tr('جارٍ فحص الطابعة…')
                      : !avail
                      ? tr('لم يُعثر على طابعة')
                      : _problem != null
                      ? tr('الطابعة تحتاج انتباهك')
                      : switch (target.kind) {
                          'network' => trf('طابعة الشبكة «:name» مختارة', {'name': target.name}),
                          'bluetooth' => trf('طابعة البلوتوث «:name» مختارة', {'name': target.name}),
                          'os' => tr('الطباعة عبر نافذة الطباعة في الجهاز'),
                          _ => sunmi ? tr('الطابعة المدمجة جاهزة') : tr('الطباعة عبر خدمة الطباعة في الجهاز'),
                        },
                ),
                subtitle: Text(
                  !avail
                      ? (BluetoothPrinter.supported
                            ? trf('لا توجد طابعة مدمجة في :device. اختر طابعة بلوتوث أو طابعة شبكة من القائمة أعلاه.', {'device': printer.model.isEmpty ? tr('الجهاز') : printer.model})
                            : trf('لم يُعثر في :device على خدمة طابعة Sunmi ولا على خدمة طباعة في أندرويد. أرسل بيانات الجهاز أدناه للدعم.', {
                                'device': printer.model.isEmpty ? tr('الجهاز') : printer.model,
                              }))
                      : _problem ??
                            switch (target.kind) {
                              'network' => tr('يجب أن يكون الجهاز على شبكة الطابعة نفسها. جرّب الطباعة التجريبية.'),
                              'bluetooth' => tr('شغّل الطابعة وأبقها قريبة من الجهاز. جرّب الطباعة التجريبية.'),
                              'os' => tr('تظهر نافذة الطباعة في كل مرة، فاختر الطابعة وحجم الورق منها.'),
                              _ => sunmi ? '${printer.model} · ${tr('ورق 58 ملم')}' : '${printer.model} · ${tr('تظهر نافذة الطباعة، فاختر الطابعة المدمجة مرة واحدة')}',
                            },
                ),
                trailing: IconButton(tooltip: tr('إعادة الفحص'), onPressed: _check, icon: const Icon(Icons.refresh_rounded)),
              ),
            ),
            if (avail) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                value: printer.enabled,
                onChanged: (v) => printer.enabled = v,
                title: Text(tr('الطباعة من التطبيق')),
                subtitle: Text(tr('الفاتورة والمرتجع وتقرير إغلاق الوردية وبطاقة الهدية.')),
              ),
              SwitchListTile(
                value: printer.autoPrint,
                onChanged: printer.enabled ? (v) => printer.autoPrint = v : null,
                title: Text(tr('الطباعة تلقائيًا بعد البيع')),
                subtitle: Text(tr('وإلا يطبع الموظف من زر «طباعة الإيصال».')),
              ),
              if (sunmi && target.kind == 'device')
                SwitchListTile(
                  value: printer.counterMode,
                  onChanged: (v) => printer.counterMode = v,
                  title: Text(tr('وضع جهاز الكاشير')),
                  subtitle: Text(tr('أزرار وتنقّل أكبر للبيع السريع على شاشة الجهاز.')),
                ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: !printer.ready || printer.busy || app.register == null
                    ? null
                    : () async {
                        final ok = await printWithFeedback(context, () => app.printOnDevice('test', app.register!.key));
                        if (ok && context.mounted) toast(context, tr('طُبعت الورقة التجريبية.'));
                        _check();
                      },
                icon: printer.busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.receipt_long_rounded),
                label: Text(tr('طباعة تجريبية')),
              ),
              const SizedBox(height: 12),
              Text(tr('الإيصال يُطبع كما في الموقع: القالب والشعار ورمز QR للزكاة. لتغيير شكله افتح إعدادات الطباعة في لوحة التحكم.'), style: TextStyle(color: c.onSurfaceVariant, height: 1.6)),
            ],
          ];
          final side = <Widget>[
            _labelSection(app),
            if (info.isNotEmpty) ...[
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(tr('بيانات الجهاز'), style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      InfoRow(tr('الشركة والطراز'), '${info['manufacturer'] ?? ''} · ${info['brand'] ?? ''} · ${info['model'] ?? ''}'),
                      InfoRow(tr('أندرويد'), '${info['android'] ?? '—'}'),
                      InfoRow(tr('خدمة Sunmi'), info['sunmi_service'] == true ? tr('موجودة') : tr('غير موجودة')),
                      InfoRow(tr('خدمات الطابعات'), ((info['printer_packages'] ?? []) as List).join(tr('، ')).orDash),
                      InfoRow(tr('خدمات الطباعة'), ((info['print_services'] ?? []) as List).join(tr('، ')).orDash),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await app.reportDevice(force: true);
                          if (context.mounted) toast(context, tr('أُرسلت بيانات الجهاز للدعم.'));
                        },
                        icon: const Icon(Icons.send_outlined),
                        label: Text(tr('إرسال بيانات الجهاز للدعم')),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ];
          if (box.maxWidth < 900) return ListView(padding: const EdgeInsets.all(16), children: [...main, const SizedBox(height: 20), ...side]);
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: main),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: side),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

extension on String {
  String get orDash => isEmpty ? '—' : this;
}

/// نافذة اختيار طابعة البلوتوث (BUG-4551): المقترنة بالجهاز أولًا، والبحث عن القريبة (الكلاسيكي وBLE)، ثم مقاس الورق
class BluetoothPickerSheet extends StatefulWidget {
  const BluetoothPickerSheet({super.key, this.label = false});

  /// طابعة البوليصات: ورقها ملصقات 100 ملم فلا يُسأل عن المقاس
  final bool label;

  @override
  State<BluetoothPickerSheet> createState() => _BluetoothPickerSheetState();
}

class _BluetoothPickerSheetState extends State<BluetoothPickerSheet> {
  List<Map<String, dynamic>> _devices = [];
  String? _problem;
  bool _loading = true;
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await BluetoothPrinter.ensure();
    final list = p == null ? await BluetoothPrinter.paired() : <Map<String, dynamic>>[];
    if (!mounted) return;
    setState(() {
      _problem = p;
      _devices = list;
      _loading = false;
    });
  }

  Future<void> _scan() async {
    setState(() => _scanning = true);
    final p = await BluetoothPrinter.ensure(scan: true);
    final list = p == null ? await BluetoothPrinter.scan() : _devices;
    if (!mounted) return;
    setState(() {
      _problem = p;
      _devices = list;
      _scanning = false;
    });
  }

  Future<void> _pick(Map<String, dynamic> d) async {
    final paper = widget.label
        ? 'label100'
        : await showDialog<String>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: Text(tr('عرض ورق الطابعة')),
              children: [
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, 'thermal80'),
                  child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(tr('80 ملم'))),
                ),
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, 'thermal58'),
                  child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(tr('58 ملم'))),
                ),
              ],
            ),
          );
    if (paper == null || !mounted) return;
    final mode = switch ('${d['type']}') {
      'ble' => 'ble',
      'classic' => 'spp',
      _ => 'auto',
    };
    Navigator.pop(context, PrinterTarget('bluetooth', name: '${d['name']}', address: '${d['address']}', paper: paper, mode: mode));
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(widget.label ? tr('طابعة البوليصات') : tr('طابعة بلوتوث'), style: Theme.of(context).textTheme.titleLarge),
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_problem != null)
              ListTile(
                leading: const Icon(Icons.bluetooth_disabled_rounded),
                title: Text(_problem!),
                trailing: IconButton(
                  tooltip: tr('إعادة المحاولة'),
                  onPressed: () {
                    setState(() => _loading = true);
                    _load();
                  },
                  icon: const Icon(Icons.refresh_rounded),
                ),
              )
            else ...[
              if (_devices.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Text(tr('لا توجد أجهزة مقترنة. شغّل الطابعة ثم ابحث عنها، أو اقرنها من إعدادات البلوتوث في الجهاز.'), style: TextStyle(color: c.onSurfaceVariant, height: 1.6)),
                ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final d in _devices)
                      ListTile(
                        leading: Icon(d['printer'] == true ? Icons.print_rounded : Icons.bluetooth_rounded),
                        title: Text('${d['name']}'.isEmpty ? tr('جهاز بلا اسم') : '${d['name']}'),
                        subtitle: Text(['\u2066${d['address']}\u2069', if (d['bonded'] == true) tr('مقترن') else tr('قريب'), if (d['type'] == 'ble') 'BLE'].join(' · ')),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _pick(d),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: OutlinedButton.icon(
                  onPressed: _scanning ? null : _scan,
                  icon: _scanning ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.bluetooth_searching_rounded),
                  label: Text(_scanning ? tr('جارٍ البحث عن الطابعات القريبة…') : tr('البحث عن طابعات قريبة')),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
