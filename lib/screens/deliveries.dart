import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import '../l10n.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);
String _time(String? iso) => iso == null ? '' : '\u2066${DateFormat('HH:mm').format(DateTime.parse(iso).toLocal())}\u2069';

/// توصيلاتي (المندوب): الطلبات المعيّنة له، الاستلام من الفرع، التسليم والتحصيل، والعهدة اللي عليه
class DeliveriesScreen extends StatefulWidget {
  const DeliveriesScreen({super.key});

  @override
  State<DeliveriesScreen> createState() => _DeliveriesScreenState();
}

class _DeliveriesScreenState extends State<DeliveriesScreen> {
  List<Map<String, dynamic>> _active = [], _done = [], _terminals = [];
  Map<String, dynamic> _custody = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<AppState>().api.deliveries();
      setState(() {
        _active = (r['data'] as List).cast<Map<String, dynamic>>();
        _done = (r['done'] as List).cast<Map<String, dynamic>>();
        _terminals = (r['terminals'] as List).cast<Map<String, dynamic>>();
        _custody = (r['custody'] as Map).cast<String, dynamic>();
        _error = null;
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickup(Map<String, dynamic> o) async {
    try {
      await context.read<AppState>().api.pickupDelivery(o['key'] as String);
      if (mounted) toast(context, trf('بالتوفيق — الطلب :n معك الآن', {'n': o['number']}));
      _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _arrived(Map<String, dynamic> o) async {
    try {
      final r = await context.read<AppState>().api.arrivedDelivery(o['key'] as String);
      if (!mounted) return;
      _load();
      await _open(context, '${r['whatsapp_url']}');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _deliver(Map<String, dynamic> o) async {
    final done = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DeliverSheet(order: o, terminals: _terminals),
    );
    if (done != null && mounted) {
      toast(context, done['collected_method'] == 'card' ? tr('تم التسليم — حُصّل بالشبكة') : trf('تم التسليم — :amount في عهدتك', {'amount': money(_d(done['collected_amount']))}));
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final custody = _d(_custody['amount']);
    return Scaffold(
      appBar: AppBar(title: Text(tr('توصيلاتي'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _error != null
                  ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)])
                  : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                      Card(
                        color: custody > 0 ? c.primary : null,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(children: [
                            Icon(Icons.account_balance_wallet_outlined, color: custody > 0 ? c.onPrimary : c.onSurfaceVariant),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(tr('في عهدتك'), style: TextStyle(color: custody > 0 ? c.onPrimary : c.onSurfaceVariant, fontSize: 13)),
                                Text(money(custody), style: TextStyle(color: custody > 0 ? c.onPrimary : c.onSurface, fontSize: 22, fontWeight: FontWeight.w800)),
                              ]),
                            ),
                            if (custody > 0)
                              Text(trf(':n طلب نقدي\nسلّمها للكاشير', {'n': _custody['count']}), textAlign: TextAlign.end, style: TextStyle(color: c.onPrimary, fontSize: 12.5)),
                          ]),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(trf('الطلبات الحالية (:n)', {'n': _active.length}), style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      if (_active.isEmpty)
                        EmptyState(icon: Icons.delivery_dining_outlined, title: tr('ما عليك توصيلات الآن'), subtitle: tr('لما يعيّنك الفرع على طلب يوصلك إشعار ويظهر هنا بالعنوان والمبلغ المطلوب تحصيله.'))
                      else
                        for (final o in _active) ...[
                          _OrderCard(o, onPickup: () => _pickup(o), onDeliver: () => _deliver(o), onArrived: () => _arrived(o)),
                          const SizedBox(height: 10),
                        ],
                      if (_done.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(tr('سلّمتها'), style: TextStyle(fontWeight: FontWeight.w700, color: c.onSurfaceVariant)),
                        const SizedBox(height: 6),
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: Column(children: [
                            for (final o in _done)
                              ListTile(
                                dense: true,
                                title: Text('${o['customer']}${o['zone'] != null ? ' · ${o['zone']}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text('\u2066${o['number']}\u2069 · ${_time(o['delivered_at'])} · ${o['collected_method'] == 'card' ? tr('شبكة') : (o['in_custody'] == true ? tr('نقد في عهدتك') : tr('نقد سُلّم للصندوق'))}'),
                                trailing: Text(money(_d(o['collected_amount'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                                onTap: () => _details(context, o),
                              ),
                          ]),
                        ),
                      ],
                    ]),
            ),
    );
  }
}

Future<void> _open(BuildContext context, String url) async {
  if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) toast(context, tr('تعذّر فتح الرابط'));
}

String _wa(String phone) => 'https://wa.me/966${phone.replaceFirst(RegExp(r'^0'), '')}';

class _OrderCard extends StatelessWidget {
  const _OrderCard(this.o, {required this.onPickup, required this.onDeliver, required this.onArrived});

  final Map<String, dynamic> o;
  final VoidCallback onPickup, onDeliver, onArrived;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final out = o['status'] == 'out_for_delivery';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _details(context, o),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('\u2066${o['number']}\u2069', style: const TextStyle(fontWeight: FontWeight.w700)),
              const Spacer(),
              if (o['late'] == true) ...[StatusChip('late', tr('متأخر')), const SizedBox(width: 6)],
              StatusChip(out ? 'ordered' : 'pending', o['arrived_at'] != null ? trf('وصلت :time', {'time': _time(o['arrived_at'])}) : '${o['status_label']}'),
            ]),
            const SizedBox(height: 10),
            Text('${o['customer']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (o['zone'] != null) Text('${o['zone']}', style: TextStyle(color: c.onSurfaceVariant)),
            if (o['address'] != null) ...[
              const SizedBox(height: 4),
              Text('${o['address']}', maxLines: 3, overflow: TextOverflow.ellipsis),
            ],
            if (o['notes'] != null) ...[
              const SizedBox(height: 6),
              Text(trf('ملاحظة: :notes', {'notes': o['notes']}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            ],
            const SizedBox(height: 10),
            Row(children: [
              Text(tr('حصّل'), style: TextStyle(color: c.onSurfaceVariant)),
              const SizedBox(width: 6),
              Text(money(_d(o['total'])), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const Spacer(),
              if (o['eta_at'] != null) Text(trf('قبل :time', {'time': _time(o['eta_at'])}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              IconButton.outlined(tooltip: tr('اتصال'), onPressed: () => _open(context, 'tel:${o['phone']}'), icon: const Icon(Icons.call_outlined)),
              const SizedBox(width: 6),
              IconButton.outlined(tooltip: tr('واتساب'), onPressed: () => _open(context, _wa('${o['phone']}')), icon: const Icon(Icons.chat_outlined)),
              if (o['map_url'] != null) ...[
                const SizedBox(width: 6),
                IconButton.outlined(
                  tooltip: o['pinned'] == true ? tr('الموقع الدقيق') : tr('الخريطة (بالعنوان)'),
                  onPressed: () => _open(context, '${o['map_url']}'),
                  icon: Icon(o['pinned'] == true ? Icons.location_on_rounded : Icons.map_outlined),
                ),
              ],
              const SizedBox(width: 10),
              Expanded(
                child: o['can_deliver'] == true
                    ? FilledButton.icon(onPressed: onDeliver, icon: const Icon(Icons.task_alt_rounded), label: Text(tr('تم التسليم')))
                    : FilledButton.tonalIcon(onPressed: o['can_pickup'] == true ? onPickup : null, icon: const Icon(Icons.delivery_dining_rounded), label: Text(tr('استلمته وطلعت'))),
              ),
            ]),
            if (o['can_arrive'] == true) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: onArrived,
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                icon: const Icon(Icons.where_to_vote_outlined),
                label: Text(tr('وصلت — أبلغ العميل بواتساب')),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

void _details(BuildContext context, Map<String, dynamic> o) {
  final items = (o['items'] as List).cast<Map<String, dynamic>>();
  final inv = o['invoice'] as Map<String, dynamic>?;
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .6,
      maxChildSize: .92,
      builder: (_, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
        Text(trf('طلب \u2066:n\u2069', {'n': o['number']}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        InfoRow(tr('العميل'), '${o['customer']}'),
        InfoRow(tr('الجوال'), '\u2066${o['phone']}\u2069'),
        if (o['zone'] != null) InfoRow(tr('المنطقة'), '${o['zone']}'),
        if (o['address'] != null) InfoRow(tr('العنوان'), '${o['address']}'),
        InfoRow(tr('من'), '${o['store'] ?? o['branch']}'),
        const Divider(height: 24),
        for (final i in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Expanded(child: Text('${i['name']}')),
              Text('× ${qty(_d(i['quantity']))}${i['unit'] != null ? ' ${i['unit']}' : ''}'),
              const SizedBox(width: 12),
              Text(money(_d(i['total']))),
            ]),
          ),
        if (_d(o['delivery_fee']) > 0) InfoRow(tr('التوصيل'), money(_d(o['delivery_fee']))),
        const Divider(height: 24),
        InfoRow(tr('المطلوب تحصيله'), money(_d(o['total']))),
        if (inv != null) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(onPressed: () => _open(ctx, '${inv['url']}'), icon: const Icon(Icons.receipt_long_outlined), label: Text(trf('الفاتورة \u2066:n\u2069', {'n': inv['number']}))),
        ],
      ]),
    ),
  );
}

/// التسليم: طريقة التحصيل (نقد = عهدة عليك، شبكة = جهاز الفرع المتنقل) والفاتورة تصدر فوراً
class _DeliverSheet extends StatefulWidget {
  const _DeliverSheet({required this.order, required this.terminals});

  final Map<String, dynamic> order;
  final List<Map<String, dynamic>> terminals;

  @override
  State<_DeliverSheet> createState() => _DeliverSheetState();
}

class _DeliverSheetState extends State<_DeliverSheet> {
  String _method = 'cash';
  int? _terminal;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.terminals.isNotEmpty) _terminal = widget.terminals.first['id'] as int;
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await context.read<AppState>().api.deliverOrder(widget.order['key'] as String, _method, terminalId: _method == 'card' ? _terminal : null);
      if (mounted) Navigator.pop(context, r);
    } on ApiException catch (e) {
      setState(() {
        _error = e.message;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final o = widget.order;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(trf('تسليم \u2066:n\u2069', {'n': o['number']}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text('${o['customer']}', style: TextStyle(color: c.onSurfaceVariant)),
        const SizedBox(height: 16),
        Center(child: Text(money(_d(o['total'])), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800))),
        const SizedBox(height: 16),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'cash', icon: Icon(Icons.payments_outlined), label: Text(tr('نقد'))),
            ButtonSegment(value: 'card', icon: const Icon(Icons.credit_card_rounded), label: Text(tr('شبكة')), enabled: widget.terminals.isNotEmpty),
          ],
          selected: {_method},
          onSelectionChanged: (v) => setState(() => _method = v.first),
        ),
        const SizedBox(height: 12),
        if (_method == 'card')
          DropdownButtonFormField<int>(
            initialValue: _terminal,
            decoration: InputDecoration(labelText: tr('جهاز الشبكة')),
            items: [for (final t in widget.terminals) DropdownMenuItem(value: t['id'] as int, child: Text('${t['name']} · ${t['terminal_id']}'))],
            onChanged: (v) => setState(() => _terminal = v),
          )
        else
          Text(tr('المبلغ يُسجّل في عهدتك لين تسلّمه للكاشير.'), textAlign: TextAlign.center, style: TextStyle(color: c.onSurfaceVariant)),
        if (_error != null) ...[const SizedBox(height: 12), ErrorBox(_error!)],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _submit,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : Text(tr('تأكيد التسليم وإصدار الفاتورة')),
        ),
      ]),
    );
  }
}
