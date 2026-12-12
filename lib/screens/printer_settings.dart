import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart';
import '../l10n.dart';

/// إعداد طابعة الجهاز (TAS-3284): الحالة (جاهزة، نفد الورق…)، والتفعيل، والطباعة التلقائية بعد البيع، وطباعة تجريبية
class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  String? _problem;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _check();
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
    return Scaffold(
      appBar: AppBar(title: Text(tr('طابعة الجهاز'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: ListTile(
            leading: Icon(!_checked ? Icons.hourglass_empty_rounded : _problem == null ? Icons.print_rounded : Icons.print_disabled_rounded, size: 32),
            title: Text(!_checked ? tr('جارٍ فحص الطابعة…') : avail ? (_problem == null ? (sunmi ? tr('الطابعة المدمجة جاهزة') : tr('الطباعة عبر خدمة الطباعة في الجهاز')) : tr('الطابعة تحتاج انتباهك')) : tr('لم يُعثر على طابعة')),
            subtitle: Text(avail
                ? (_problem ?? (sunmi ? '${printer.model} · ${tr('ورق 58 ملم')}' : '${printer.model} · ${tr('تظهر نافذة الطباعة، فاختر الطابعة المدمجة مرة واحدة')}'))
                : trf('لم يُعثر في :device على خدمة طابعة Sunmi ولا على خدمة طباعة في أندرويد. أرسل بيانات الجهاز أدناه للدعم.', {'device': printer.model.isEmpty ? tr('الجهاز') : printer.model})),
            trailing: IconButton(tooltip: tr('إعادة الفحص'), onPressed: _check, icon: const Icon(Icons.refresh_rounded)),
          ),
        ),
        if (avail) ...[
          const SizedBox(height: 8),
          SwitchListTile(
            value: printer.enabled,
            onChanged: (v) => printer.enabled = v,
            title: Text(tr('الطباعة على طابعة الجهاز')),
            subtitle: Text(tr('الفاتورة والمرتجع وتقرير إغلاق الوردية وبطاقة الهدية.')),
          ),
          SwitchListTile(
            value: printer.autoPrint,
            onChanged: printer.enabled ? (v) => printer.autoPrint = v : null,
            title: Text(tr('الطباعة تلقائيًا بعد البيع')),
            subtitle: Text(tr('وإلا يطبع الموظف من زر «طباعة الإيصال».')),
          ),
          if (sunmi)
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
