import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../numbers.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart';
import '../l10n.dart';

/// وردية الصندوق وفواتيرها (TAS-3284): فتح الوردية وإغلاقها مع طباعة تقرير الإغلاق، وإعادة طباعة أي فاتورة على طابعة الجهاز
class PosInvoicesScreen extends StatefulWidget {
  const PosInvoicesScreen({super.key});

  @override
  State<PosInvoicesScreen> createState() => _PosInvoicesScreenState();
}

class _PosInvoicesScreenState extends State<PosInvoicesScreen> {
  Map<String, dynamic>? _session;
  List<Map<String, dynamic>> _items = [];
  String _scope = 'shift';
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await app.api.registerSession(app.register!.id);
      final inv = await app.api.posInvoices(app.register!.id, scope: _scope);
      if (!mounted) return;
      setState(() {
        _session = s;
        _items = (inv['items'] as List).cast<Map<String, dynamic>>();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open() async {
    final app = context.read<AppState>();
    final cash = await _askAmount(context, tr('فتح الوردية'), tr('العهدة النقدية في الدرج'));
    if (cash == null || !mounted) return;
    try {
      await app.api.openSession(app.register!.id, cash);
      await app.loadRegisters();
      if (mounted) toast(context, tr('تم فتح الوردية.'));
      _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _close(Map<String, dynamic> session) async {
    final app = context.read<AppState>();
    final expected = (session['summary']?['expected_cash'] as num?)?.toDouble() ?? 0;
    final counted = await _askAmount(context, tr('إغلاق الوردية'), tr('النقد المعدود في الدرج'), hint: trf('المتوقع :amount', {'amount': money(expected)}));
    if (counted == null || !mounted) return;
    try {
      final r = await app.api.closeSession('${session['key']}', counted);
      await app.loadRegisters();
      if (!mounted) return;
      final d = (r['difference'] as num).toDouble();
      toast(context, d.abs() < 0.01 ? tr('أُغلقت الوردية بلا فروقات.') : d < 0 ? trf('أُغلقت الوردية بعجز :amount.', {'amount': money(-d)}) : trf('أُغلقت الوردية بزيادة :amount.', {'amount': money(d)}));
      if (app.printer.ready) {
        await printWithFeedback(context, () => app.printOnDevice('session', '${r['key']}', link: (r['print'] as Map).cast<String, dynamic>()));
      }
      _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final session = _session?['session'] as Map<String, dynamic>?;
    final canOpen = _session?['can_open'] == true;
    final summary = session?['summary'] as Map<String, dynamic>?;
    return Scaffold(
      appBar: AppBar(title: Text(trf('الوردية والفواتير · :name', {'name': app.register?.name ?? ''}))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (_error != null) ...[ErrorBox(_error!), const SizedBox(height: 12)],
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _loading && _session == null
                  ? const Center(child: CircularProgressIndicator())
                  : session == null
                      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text(tr('الوردية مغلقة'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          Text(tr('افتح وردية لتبدأ البيع من هذا الجهاز.'), style: TextStyle(color: c.onSurfaceVariant)),
                          if (canOpen) ...[
                            const SizedBox(height: 12),
                            FilledButton.icon(onPressed: _open, icon: const Icon(Icons.lock_open_rounded), label: Text(tr('فتح الوردية'))),
                          ],
                        ])
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text(trf('وردية مفتوحة منذ :time', {'time': session['opened_at']}), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                          if (session['opened_by'] != null) Text(trf('فتحها :name', {'name': session['opened_by']}), style: TextStyle(color: c.onSurfaceVariant)),
                          const SizedBox(height: 10),
                          InfoRow(trf('المبيعات (:n)', {'n': summary?['sales']?['count'] ?? 0}), money(((summary?['sales']?['total'] ?? 0) as num).toDouble())),
                          if (((summary?['returns']?['count'] ?? 0) as num) > 0)
                            InfoRow(trf('المرتجعات (:n)', {'n': '${summary?['returns']?['count']}'}), money(((summary?['returns']?['total'] ?? 0) as num).toDouble())),
                          InfoRow(tr('النقد المتوقع في الدرج'), money(((summary?['expected_cash'] ?? 0) as num).toDouble()), bold: true),
                          if (canOpen) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(onPressed: () => _close(session), icon: const Icon(Icons.lock_outline_rounded), label: Text(tr('إغلاق الوردية وطباعة التقرير'))),
                          ],
                        ]),
            ),
          ),
          const SizedBox(height: 16),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'shift', label: Text(tr('الوردية'))),
              ButtonSegment(value: 'today', label: Text(tr('اليوم'))),
              ButtonSegment(value: 'register', label: Text(tr('الصندوق'))),
            ],
            selected: {_scope},
            onSelectionChanged: (v) {
              setState(() => _scope = v.first);
              _load();
            },
          ),
          const SizedBox(height: 8),
          if (!_loading && _items.isEmpty) EmptyState(icon: Icons.receipt_long_outlined, title: tr('لا فواتير'), subtitle: tr('الفواتير الصادرة من هذا الصندوق تظهر هنا.')),
          for (final i in _items) _InvoiceTile(i),
        ]),
      ),
    );
  }
}

class _InvoiceTile extends StatelessWidget {
  const _InvoiceTile(this.i);

  final Map<String, dynamic> i;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final returned = i['kind'] != 'sale';
    final reprints = (i['reprints'] as num?)?.toInt() ?? 0;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(returned ? Icons.assignment_return_outlined : Icons.receipt_outlined),
      title: Text('${i['number']}${returned ? ' · ${tr('مرتجع')}' : ''}', textDirection: TextDirection.rtl),
      subtitle: Text([i['time'], i['party'], if (reprints > 0) trf('طُبعت نسخة :n مرة', {'n': reprints})].whereType<String>().join(' · '), style: TextStyle(color: c.onSurfaceVariant)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(money((i['total'] as num).toDouble()), style: const TextStyle(fontWeight: FontWeight.w700)),
        if (app.printer.ready && i['key'] != null)
          IconButton(
            tooltip: tr('إعادة الطباعة'),
            onPressed: app.printer.busy ? null : () => printWithFeedback(context, () => app.printOnDevice('invoice', '${i['key']}', reprint: true)),
            icon: const Icon(Icons.print_rounded),
          ),
      ]),
    );
  }
}

/// مبلغ إجباري (العهدة أو النقد المعدود): يقبل الأرقام العربية، وحقل فارغ أو غير صحيح يعرض رسالة بدل أن يُغلق بلا شيء
Future<double?> _askAmount(BuildContext context, String title, String label, {String? hint}) {
  final ctrl = TextEditingController();
  String? error;
  return showDialog<double>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void submit() {
          final v = parseAmount(ctrl.text);
          if (v == null || v < 0) return setState(() => error = tr('اكتب المبلغ بالأرقام، ولو صفرًا.'));
          Navigator.pop(ctx, v);
        }

        return AlertDialog(
          title: Text(title),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: const [AmountInputFormatter()],
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (error != null) setState(() => error = null);
            },
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(labelText: label, helperText: hint, errorText: error),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء'))),
            FilledButton(onPressed: submit, child: Text(tr('تأكيد'))),
          ],
        );
      },
    ),
  );
}
