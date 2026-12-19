import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../printing.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart';
import '../l10n.dart';

/// إعداد الطابعة (TAS-3284، TAS-3385): اختيار الطابعة لهذا الجهاز (المدمجة، أو طابعة شبكة من الموقع، أو AirPrint/طباعة النظام)،
/// والحالة (جاهزة، نفد الورق…)، والتفعيل، والطباعة التلقائية بعد البيع، وطباعة تجريبية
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

  static String _paper(String paper) => switch (paper) { 'a4' => 'A4', 'thermal58' => tr('58 ملم'), _ => tr('80 ملم') };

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
      appBar: AppBar(title: Text(tr('الطابعة'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
          child: Text(tr('الطابعة على هذا الجهاز'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        Card(
          child: Column(children: [
            if (android)
              _option(const PrinterTarget('device'), Icons.point_of_sale_rounded, tr('طابعة الجهاز المدمجة'),
                  printer.builtIn ? (sunmi ? '${printer.model} · ${tr('ورق 58 ملم')}' : tr('عبر خدمة الطباعة في أندرويد')) : tr('لم يُعثر عليها في هذا الجهاز')),
            for (final p in _network ?? const <PrinterTarget>[])
              _option(p, Icons.lan_outlined, p.name, '${p.host}:${p.port} · ${_paper(p.paper)}'),
            if (_network == null && _networkError == null)
              ListTile(leading: const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)), title: Text(tr('جارٍ تحميل طابعات الشبكة…'))),
            if (_networkError != null)
              ListTile(leading: const Icon(Icons.error_outline_rounded), title: Text(tr('تعذّر تحميل طابعات الشبكة.')), subtitle: Text(_networkError!),
                  trailing: IconButton(tooltip: tr('إعادة المحاولة'), onPressed: () {
                    setState(() => _networkError = null);
                    _loadNetwork();
                  }, icon: const Icon(Icons.refresh_rounded))),
            if (_network != null && _network!.isEmpty)
              ListTile(leading: const Icon(Icons.lan_outlined), enabled: false, title: Text(tr('لا توجد طابعة شبكة')), subtitle: Text(tr('أضفها من الإعدادات ← الطابعات في لوحة التحكم بنوع «طابعة شبكة (IP)».'))),
            if (DevicePrinter.osPrint)
              _option(const PrinterTarget('os'), Icons.print_outlined, android ? tr('طباعة النظام') : 'AirPrint',
                  tr('نافذة الطباعة في الجهاز: ورق A4 وأي طابعة يعرفها الجهاز.')),
          ]),
        ),
        const SizedBox(height: 8),
        Card(
          child: ListTile(
            leading: Icon(!_checked ? Icons.hourglass_empty_rounded : _problem == null && avail ? Icons.print_rounded : Icons.print_disabled_rounded, size: 32),
            title: Text(!_checked
                ? tr('جارٍ فحص الطابعة…')
                : !avail
                    ? tr('لم يُعثر على طابعة')
                    : _problem != null
                        ? tr('الطابعة تحتاج انتباهك')
                        : switch (target.kind) {
                            'network' => trf('طابعة الشبكة «:name» مختارة', {'name': target.name}),
                            'os' => tr('الطباعة عبر نافذة الطباعة في الجهاز'),
                            _ => sunmi ? tr('الطابعة المدمجة جاهزة') : tr('الطباعة عبر خدمة الطباعة في الجهاز'),
                          }),
            subtitle: Text(!avail
                ? trf('لم يُعثر في :device على خدمة طابعة Sunmi ولا على خدمة طباعة في أندرويد. أرسل بيانات الجهاز أدناه للدعم.', {'device': printer.model.isEmpty ? tr('الجهاز') : printer.model})
                : _problem ??
                    switch (target.kind) {
                      'network' => tr('يجب أن يكون الجهاز على شبكة الطابعة نفسها. جرّب الطباعة التجريبية.'),
                      'os' => tr('تظهر نافذة الطباعة في كل مرة، فاختر الطابعة وحجم الورق منها.'),
                      _ => sunmi ? '${printer.model} · ${tr('ورق 58 ملم')}' : '${printer.model} · ${tr('تظهر نافذة الطباعة، فاختر الطابعة المدمجة مرة واحدة')}',
                    }),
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
          Text(tr('الإيصال يُطبع كما في الموقع: القالب والشعار ورمز QR للزكاة. لتغيير شكله افتح إعدادات الطباعة في لوحة التحكم.'),
              style: TextStyle(color: c.onSurfaceVariant, height: 1.6)),
        ],
        if (info.isNotEmpty) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
              ]),
            ),
          ),
        ],
      ]),
    );
  }
}

extension on String {
  String get orDash => isEmpty ? '—' : this;
}
