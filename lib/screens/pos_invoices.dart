import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart';
import 'shift.dart';
import '../l10n.dart';

/// فواتير الصندوق (TAS-3284): حالة الوردية (فتحها وإغلاقها في ShiftScreen)، وإعادة طباعة أي فاتورة على طابعة الجهاز
class PosInvoicesScreen extends StatefulWidget {
  const PosInvoicesScreen({super.key, this.embedded = false});

  /// داخل «طلباتي» (TAS-3840): القائمة وحدها بلا شريط عنوان
  final bool embedded;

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

  Future<void> _shift() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ShiftScreen()));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final session = _session?['session'] as Map<String, dynamic>?;
    final canOpen = _session?['can_open'] == true;
    final summary = session?['summary'] as Map<String, dynamic>?;
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: Text(trf('الوردية والفواتير · :name', {'name': app.register?.name ?? ''}))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (_error != null) ...[ErrorBox(_error!), const SizedBox(height: 12)],
          // الوردية وإغلاقها في شاشتها (TAS-3705)، وهنا حالتها فقط
          Card(
            child: ListTile(
              key: const Key('invoices-shift'),
              leading: Icon(session == null ? Icons.lock_outline_rounded : Icons.schedule_rounded),
              title: Text(session == null ? tr('الوردية مغلقة') : trf('وردية مفتوحة منذ :time', {'time': '\u2066${session['opened_at']}\u2069'}), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: session == null
                  ? Text(tr('افتح وردية لتبدأ البيع من هذا الجهاز.'))
                  : Text('${trf('المبيعات (:n)', {'n': summary?['sales']?['count'] ?? 0})} · ${money(((summary?['sales']?['total'] ?? 0) as num).toDouble())}'),
              trailing: FilledButton.tonal(onPressed: _shift, child: Text(session == null ? (canOpen ? tr('فتح الوردية') : tr('الوردية')) : tr('الوردية / الإغلاق'))),
              onTap: _shift,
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
