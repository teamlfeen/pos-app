import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import '../l10n.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);
String _time(String iso, bool withDate) =>
    '\u2066${DateFormat(withDate ? 'MM-dd HH:mm' : 'HH:mm', 'en').format(DateTime.parse(iso).toLocal())}\u2069';

/// بطاقة صغيرة أعلى حسابات العملاء: عهدتك النقدية وتحصيلات اليوم (للمحصّل)
class CollectionsSummaryCard extends StatefulWidget {
  const CollectionsSummaryCard({super.key});

  @override
  State<CollectionsSummaryCard> createState() => CollectionsSummaryCardState();
}

class CollectionsSummaryCardState extends State<CollectionsSummaryCard> {
  Map<String, dynamic>? _s;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final s = await context.read<AppState>().api.myCollections();
      if (mounted) setState(() => _s = s);
    } on ApiException {
      // البطاقة اختيارية: لو فشل التحميل ما نعرضها
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (s == null) return const SizedBox.shrink();
    final c = Theme.of(context).colorScheme;
    // رصيد العهدة كامل (تحصيلات العملاء + نقد طلبات التوصيل)
    final custody = _d(s['custody']['balance'] ?? s['custody']['amount']);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const MyCollectionsScreen()));
            reload();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(children: [
              Icon(Icons.payments_outlined, color: c.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(custody > 0 ? trf('عهدتك :amount', {'amount': money(custody)}) : tr('ما عليك عهدة نقدية'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(trf('تحصيلات اليوم :n · :amount', {'n': s['today']['count'], 'amount': money(_d(s['today']['total']))}), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                  if ((s['cheques_held']?['count'] ?? 0) > 0)
                    Text(trf(':n ورقة شيك معك · :amount', {'n': s['cheques_held']['count'], 'amount': money(_d(s['cheques_held']['amount']))}),
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.onSurface)),
                ]),
              ),
              Text(tr('تحصيلاتي')),
              const Icon(Icons.chevron_right_rounded),
            ]),
          ),
        ),
      ),
    );
  }
}

/// «تحصيلاتي»: تحصيلات الفترة حسب الطريقة، النقد اللي في عهدتك حتى تسلّمه للصندوق، وحالة كل سند
class MyCollectionsScreen extends StatefulWidget {
  const MyCollectionsScreen({super.key});

  @override
  State<MyCollectionsScreen> createState() => _MyCollectionsScreenState();
}

class _MyCollectionsScreenState extends State<MyCollectionsScreen> {
  Map<String, dynamic>? _s;
  String? _error;
  int _days = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await context.read<AppState>().api.myCollections(days: _days);
      if (mounted) setState(() => (_s = s, _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: Text(tr('تحصيلاتي'))),
      body: s == null && _error == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _error != null ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)]) : _body(c, s!),
            ),
    );
  }

  Widget _body(ColorScheme c, Map<String, dynamic> s) {
    final fromCustomers = _d(s['custody']['amount']);
    final custody = _d(s['custody']['balance'] ?? fromCustomers);
    final items = (s['items'] as List).cast<Map<String, dynamic>>();
    final total = items.fold<double>(0, (t, m) => t + _d(m['amount']));
    final muted = TextStyle(color: c.onSurfaceVariant, fontSize: 12);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
      Card(
        color: custody > 0 ? c.primary : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(custody > 0 ? tr('نقد في عهدتك') : tr('ما عليك عهدة نقدية'), style: TextStyle(color: custody > 0 ? c.onPrimary.withValues(alpha: .8) : c.onSurfaceVariant)),
            const SizedBox(height: 4),
            Text(money(custody), style: TextStyle(color: custody > 0 ? c.onPrimary : c.onSurface, fontSize: 26, fontWeight: FontWeight.w800)),
            if (s['custody']['limit'] != null) ...[
              const SizedBox(height: 6),
              Text(
                  _d(s['custody']['balance']) > _d(s['custody']['limit'])
                      ? trf('تجاوزت حد العهدة :limit — سلّم للصندوق', {'limit': money(_d(s['custody']['limit']))})
                      : trf('حد العهدة :limit · المتاح :available', {'limit': money(_d(s['custody']['limit'])), 'available': money(_d(s['custody']['limit']) - _d(s['custody']['balance']))}),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: custody > 0 ? c.onPrimary : c.onSurfaceVariant)),
            ],
            if (custody - fromCustomers >= 0.01) ...[
              const SizedBox(height: 6),
              Text(trf('تحصيلات عملاء :customers · نقد طلبات توصيل :deliveries', {'customers': money(fromCustomers), 'deliveries': money(custody - fromCustomers)}),
                  style: TextStyle(fontSize: 13, color: c.onPrimary.withValues(alpha: .85))),
            ],
            if (custody > 0) ...[
              const SizedBox(height: 6),
              Text(tr('سلّمها للكاشير، وتنقفل من «عهدة المندوبين» بسند تسليم'),
                  style: TextStyle(fontSize: 13, color: c.onPrimary)),
            ],
          ]),
        ),
      ),
      if ((s['cheques_held']?['count'] ?? 0) > 0) ...[
        const SizedBox(height: 8),
        Card(
          shape: RoundedRectangleBorder(side: BorderSide(color: c.onSurface, width: 1.5), borderRadius: BorderRadius.circular(12)),
          child: ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(trf(':n ورقة شيك معك · :amount', {'n': s['cheques_held']['count'], 'amount': money(_d(s['cheques_held']['amount']))}), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(tr('سلّم أوراق الشيكات للمكتب، ما تنودع في البنك قبل ما يستلمها المحاسب')),
          ),
        ),
      ],
      const SizedBox(height: 8),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(tr('تحصيلات اليوم'), style: TextStyle(fontWeight: FontWeight.w700))),
              Text(trf(':n سند · :amount', {'n': s['today']['count'], 'amount': money(_d(s['today']['total']))}), style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              for (final m in (s['today']['by_method'] as List).cast<Map<String, dynamic>>())
                Expanded(
                  child: Column(children: [
                    Text(m['label'], style: muted),
                    const SizedBox(height: 2),
                    Text(money(_d(m['amount'])), style: const TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                ),
            ]),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      SegmentedButton<int>(
        segments: [ButtonSegment(value: 1, label: Text(tr('اليوم'))), ButtonSegment(value: 7, label: Text(tr('7 أيام'))), ButtonSegment(value: 30, label: Text(tr('30 يوم')))],
        selected: {_days},
        showSelectedIcon: false,
        onSelectionChanged: (v) {
          setState(() => _days = v.first);
          _load();
        },
      ),
      const SizedBox(height: 8),
      if (items.isEmpty)
        Padding(padding: EdgeInsets.only(top: 24), child: EmptyState(icon: Icons.receipt_long_outlined, title: tr('ما فيه تحصيلات في الفترة')))
      else ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(trf(':n سند · :amount', {'n': items.length, 'amount': money(total)}), style: muted),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (i, m) in items.indexed) ...[
              if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                title: Text(m['party']?['name'] ?? tr('عميل')),
                subtitle: Text([
                  m['method_label'],
                  if (m['via'] != null) m['via'],
                  if (m['reference'] != null) '\u2066${m['reference']}\u2069',
                  _time(m['at'], _days > 1 || m['status'] == 'custody' || m['status'] == 'cheque_held'),
                ].join(' · ')),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(money(_d(m['amount'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                  _StatusChip(m),
                ]),
              ),
            ],
          ]),
        ),
      ],
    ]);
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.m);

  final Map<String, dynamic> m;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final custody = m['status'] == 'custody' || m['status'] == 'cheque_held';
    final label = m['settlement'] != null ? trf('تسلّم · :n', {'n': m['settlement']['number']}) : (m['status'] == 'cheque_held' ? tr('الورقة معك') : m['status_label']);
    return Container(
      margin: const EdgeInsets.only(top: 2),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: custody ? c.primary : null,
        border: custody ? null : Border.all(color: c.outlineVariant),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, color: custody ? c.onPrimary : c.onSurfaceVariant)),
    );
  }
}
