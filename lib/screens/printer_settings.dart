import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state.dart';
import '../theme.dart';
import 'checkout.dart';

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
    final p = await context.read<AppState>().printer.problem();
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
    return Scaffold(
      appBar: AppBar(title: const Text('طابعة الجهاز')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: ListTile(
            leading: Icon(!_checked ? Icons.hourglass_empty_rounded : _problem == null ? Icons.print_rounded : Icons.print_disabled_rounded, size: 32),
            title: Text(!_checked ? 'جارٍ فحص الطابعة…' : sunmi ? (_problem == null ? 'الطابعة المدمجة جاهزة' : 'الطابعة تحتاج انتباهك') : 'لا طابعة مدمجة'),
            subtitle: Text(sunmi ? (_problem ?? 'Sunmi ${printer.model} · ورق 58 ملم') : 'الطباعة المباشرة متاحة على أجهزة Sunmi بطابعة مدمجة (مثل V2s).'),
            trailing: IconButton(tooltip: 'إعادة الفحص', onPressed: _check, icon: const Icon(Icons.refresh_rounded)),
          ),
        ),
        if (sunmi) ...[
          const SizedBox(height: 8),
          SwitchListTile(
            value: printer.enabled,
            onChanged: (v) => printer.enabled = v,
            title: const Text('الطباعة على طابعة الجهاز'),
            subtitle: const Text('الفاتورة والمرتجع وتقرير إغلاق الوردية وبطاقة الهدية.'),
          ),
          SwitchListTile(
            value: printer.autoPrint,
            onChanged: printer.enabled ? (v) => printer.autoPrint = v : null,
            title: const Text('الطباعة تلقائيًا بعد البيع'),
            subtitle: const Text('وإلا يطبع الموظف من زر «طباعة الإيصال».'),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: !printer.ready || printer.busy || app.register == null
                ? null
                : () async {
                    final ok = await printWithFeedback(context, () => app.printOnDevice('test', app.register!.key));
                    if (ok && context.mounted) toast(context, 'طُبعت الورقة التجريبية.');
                    _check();
                  },
            icon: printer.busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.receipt_long_rounded),
            label: const Text('طباعة تجريبية'),
          ),
          const SizedBox(height: 12),
          Text('الإيصال يُطبع كما في الموقع: القالب والشعار ورمز QR للزكاة. لتغيير شكله افتح إعدادات الطباعة في لوحة التحكم.',
              style: TextStyle(color: c.onSurfaceVariant, height: 1.6)),
        ],
      ]),
    );
  }
}
