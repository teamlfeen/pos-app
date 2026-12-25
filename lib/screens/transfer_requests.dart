import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);

/// طلبات تحويل المخزون: الموظف يطلب أصناف لموقع فرعه من مستودع/فرع آخر، وأمين المخزون هناك يصرفها بتحويل
class TransferRequestsScreen extends StatefulWidget {
  const TransferRequestsScreen({super.key});

  @override
  State<TransferRequestsScreen> createState() => _TransferRequestsScreenState();
}

class _TransferRequestsScreenState extends State<TransferRequestsScreen> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;
  String? _box; // null = طلباتي ووارد فروعي، to_dispatch = مطلوب مني صرفه
  bool _canDispatch = false;
  int _toDispatch = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = _items.isEmpty);
    try {
      final r = await context.read<AppState>().api.transferRequests(box: _box);
      setState(() {
        _items = (r['data'] as List).cast<Map<String, dynamic>>();
        _canDispatch = r['meta']?['can_dispatch'] == true;
        _toDispatch = (r['meta']?['to_dispatch'] as num?)?.toInt() ?? 0;
        _error = null;
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _new() async {
    final created = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(builder: (_) => const NewTransferRequestScreen()));
    if (created != null && mounted) {
      toast(context, trf('تم إرسال الطلب :n — بانتظار الصرف', {'n': '${created['number']}'}));
      _load();
    }
  }

  void _switch(String? box) {
    setState(() {
      _box = box;
      _items = [];
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final dispatchBox = _box == 'to_dispatch';
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('طلبات التحويل')),
        bottom: _canDispatch
            ? PreferredSize(
                preferredSize: const Size.fromHeight(56),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(value: 'all', label: Text(tr('طلباتي والوارد'))),
                        ButtonSegment(value: 'to_dispatch', label: Text(_toDispatch > 0 ? trf('مطلوب منك (:n)', {'n': _toDispatch}) : tr('مطلوب منك'))),
                      ],
                      selected: {_box ?? 'all'},
                      onSelectionChanged: (v) => _switch(v.first == 'all' ? null : v.first),
                    ),
                  ),
                ),
              )
            : null,
      ),
      floatingActionButton: FloatingActionButton.extended(onPressed: _new, icon: const Icon(Icons.add_rounded), label: Text(tr('طلب تحويل'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _error != null
                  ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)])
                  : _items.isEmpty
                      ? ListView(children: [
                          if (dispatchBox)
                            EmptyState(
                              icon: Icons.task_alt_rounded,
                              title: tr('ما فيه طلبات تنتظر صرفك'),
                              subtitle: tr('لما يطلب فرع أصناف من مواقع فرعك تظهر هنا، تصرفها بالكميات المتوفرة أو ترفضها بسبب.'),
                            )
                          else
                          EmptyState(
                            icon: Icons.swap_horiz_rounded,
                            title: tr('ما عندك طلبات تحويل'),
                            subtitle: tr('اطلب أصناف لفرعك من المستودع أو من فرع ثاني، وأمين المخزون هناك يصرفها لك.'),
                            action: FilledButton.icon(onPressed: _new, icon: const Icon(Icons.add_rounded), label: Text(tr('طلب تحويل'))),
                          ),
                        ])
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                          itemCount: _items.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (_, i) => _RequestCard(_items[i], onChanged: _load),
                        ),
            ),
    );
  }
}

String _status(String s) => s == 'sent' ? 'ordered' : (s == 'received' ? 'accepted' : s);

class _RequestCard extends StatelessWidget {
  const _RequestCard(this.r, {required this.onChanged});

  final Map<String, dynamic> r;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final items = (r['items'] as List).cast<Map<String, dynamic>>();
    final t = r['transfer'] as Map<String, dynamic>?;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _details(context),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('\u2066${r['number']}\u2069', style: const TextStyle(fontWeight: FontWeight.w700)),
              if (r['priority'] == 'urgent') ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: c.error.withValues(alpha: .12), borderRadius: BorderRadius.circular(999)),
                  child: Text(tr('عاجل'), style: TextStyle(color: c.error, fontSize: 12, fontWeight: FontWeight.w700)),
                ),
              ],
              const Spacer(),
              StatusChip(_status('${r['status']}'), '${r['status_label']}'),
            ]),
            const SizedBox(height: 8),
            _Route(r),
            const SizedBox(height: 8),
            Text(items.map((i) => '${i['name']} × ${qty(_d(i['sent_quantity'] ?? i['quantity']))}').join(tr('، ')), maxLines: 2, overflow: TextOverflow.ellipsis),
            if (r['can_dispatch'] == true) ...[
              const SizedBox(height: 6),
              Text([
                trf('طلبه :name', {'name': '${r['requester'] ?? '—'}'}),
                if (r['needed_by'] != null) trf('مطلوب قبل :d', {'d': '\u2066${r['needed_by']}\u2069'}),
              ].join(' · '), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            ],
            if (t != null) ...[
              const SizedBox(height: 6),
              Text(trf('التحويل :n · :s', {'n': '\u2066${t['number']}\u2069', 's': '${t['status_label']}'}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            ],
            if (r['status'] == 'rejected' && r['review']?['note'] != null) ...[
              const SizedBox(height: 6),
              Text(trf('سبب الرفض: :note', {'note': '${r['review']['note']}'}), style: TextStyle(color: c.error, fontSize: 13)),
            ],
          ]),
        ),
      ),
    );
  }

  void _details(BuildContext context) {
    final items = (r['items'] as List).cast<Map<String, dynamic>>();
    final review = r['review'] as Map<String, dynamic>?;
    final t = r['transfer'] as Map<String, dynamic>?;
    final app = context.read<AppState>();
    Future<void> act(BuildContext ctx, Future<Object?> Function() call, String done) async {
      try {
        await call();
        if (ctx.mounted) {
          Navigator.pop(ctx);
          toast(context, done);
        }
        onChanged();
      } on ApiException catch (e) {
        if (ctx.mounted) toast(ctx, e.message);
      }
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .65,
        maxChildSize: .92,
        builder: (_, sc) => ListView(controller: sc, padding: const EdgeInsets.fromLTRB(18, 0, 18, 24), children: [
          Row(children: [
            Text(trf('طلب :n', {'n': '\u2066${r['number']}\u2069'}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const Spacer(),
            StatusChip(_status('${r['status']}'), '${r['status_label']}'),
          ]),
          const SizedBox(height: 12),
          _Route(r),
          const SizedBox(height: 8),
          InfoRow(tr('التاريخ'), dateTime(DateTime.tryParse('${r['created_at']}')?.toLocal())),
          if (r['requester'] != null) InfoRow(tr('الطالب'), '${r['requester']}'),
          if (r['needed_by'] != null) InfoRow(tr('مطلوب قبل'), '\u2066${r['needed_by']}\u2069'),
          if (review?['by'] != null) InfoRow(r['status'] == 'rejected' ? tr('رفضه') : tr('صرفه'), '${review!['by']}'),
          if (t != null) InfoRow(tr('التحويل'), '\u2066${t['number']}\u2069'),
          if (review?['note'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${review!['note']}')),
          if (r['notes'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(trf(r['can_dispatch'] == true ? 'ملاحظات الطالب: :notes' : 'ملاحظاتك: :notes', {'notes': '${r['notes']}'}))),
          const Divider(height: 24),
          for (final i in items)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${i['name']}'),
              subtitle: Text([
                trf('عند المصدر :q :u', {'q': qty(_d(i['src'])), 'u': '${i['unit']}'}),
                if (i['note'] != null) '${i['note']}',
              ].join(' · ')),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('${qty(_d(i['quantity']))} ${i['unit']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                if (i['sent_quantity'] != null)
                  Text(trf('المصروف :q', {'q': qty(_d(i['sent_quantity']))}),
                      style: TextStyle(color: _d(i['sent_quantity']) < _d(i['quantity']) ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
              ]),
            ),
          if (r['can_receive'] == true) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              icon: const Icon(Icons.inventory_rounded),
              label: Text(tr('استلام')),
              onPressed: () async {
                final done = await Navigator.push<bool>(ctx, MaterialPageRoute(builder: (_) => ReceiveTransferScreen(r)));
                if (done == true && ctx.mounted) {
                  Navigator.pop(ctx);
                  toast(context, trf('تم الاستلام — دخلت الكميات :loc', {'loc': '${r['to']['name']}'}));
                  onChanged();
                }
              },
            ),
          ] else if (r['status'] == 'sent') ...[
            const SizedBox(height: 12),
            Text(trf('في الطريق — يستلمه أمين مخزون :branch عند الوصول.', {'branch': '${r['to']['branch']}'}), textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
          if (r['can_dispatch'] == true) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              icon: const Icon(Icons.local_shipping_rounded),
              label: Text(tr('صرف وإرسال')),
              onPressed: () async {
                final t = await Navigator.push<Map<String, dynamic>>(ctx, MaterialPageRoute(builder: (_) => DispatchTransferScreen(r)));
                if (t != null && ctx.mounted) {
                  Navigator.pop(ctx);
                  toast(context, trf('تم الصرف بالتحويل :n — في الطريق إلى :loc', {'n': '${t['transfer']?['number'] ?? ''}', 'loc': '${r['to']['name']}'}));
                  onChanged();
                }
              },
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), foregroundColor: Theme.of(context).colorScheme.error),
              icon: const Icon(Icons.block_rounded),
              label: Text(tr('رفض الطلب')),
              onPressed: () async {
                final note = await _askReason(ctx);
                if (note != null && ctx.mounted) await act(ctx, () => app.api.rejectTransferRequest(r['key'] as String, note), trf('تم رفض الطلب :n', {'n': '${r['number']}'}));
              },
            ),
          ] else if (r['status'] == 'pending') ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.close_rounded),
              label: Text(tr('إلغاء الطلب')),
              onPressed: () => act(ctx, () => app.api.cancelTransferRequest(r['key'] as String), tr('تم إلغاء الطلب')),
            ),
          ],
        ]),
      ),
    );
  }
}

/// سبب رفض الطلب (مطلوب)
Future<String?> _askReason(BuildContext context) {
  final ctl = TextEditingController();
  final quick = [tr('الكمية غير متوفرة'), tr('محجوز لعميل'), tr('اطلبه من مستودع آخر')];
  return showDialog<String>(
    context: context,
    builder: (dctx) => StatefulBuilder(
      builder: (dctx, set) => AlertDialog(
        title: Text(tr('سبب الرفض')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final q in quick) ActionChip(label: Text(q), onPressed: () => set(() => ctl.text = q)),
          ]),
          const SizedBox(height: 10),
          TextField(controller: ctl, autofocus: true, maxLines: 2, maxLength: 500, onChanged: (_) => set(() {}), decoration: InputDecoration(hintText: tr('يوصل للطالب في إشعار'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dctx), child: Text(tr('تراجع'))),
          FilledButton(onPressed: ctl.text.trim().isEmpty ? null : () => Navigator.pop(dctx, ctl.text.trim()), child: Text(tr('رفض'))),
        ],
      ),
    ),
  );
}

/// صرف الطلب: الكمية لكل صنف تبدأ بالمطلوب (أو المتوفر عند المصدر لو أقل)، والصفر = ما يُصرف
class DispatchTransferScreen extends StatefulWidget {
  const DispatchTransferScreen(this.r, {super.key});

  final Map<String, dynamic> r;

  @override
  State<DispatchTransferScreen> createState() => _DispatchTransferScreenState();
}

class _DispatchTransferScreenState extends State<DispatchTransferScreen> {
  late final List<Map<String, dynamic>> _items = (widget.r['items'] as List).cast<Map<String, dynamic>>();
  late final Map<int, double> _q = {
    for (final i in _items) i['item_id'] as int: _d(i['quantity']).clamp(0, _d(i['src']) < 0 ? 0 : _d(i['src'])).toDouble(),
  };
  final _note = TextEditingController();
  // القطع المختارة لكل سطر متتبَّع (IMEI/رقم تسلسلي) — الكمية = عددها
  final Map<int, Set<String>> _sn = {};
  bool _busy = false;
  String? _error;

  bool get _less => _items.any((i) => _q[i['item_id']]! + 0.0005 < _d(i['quantity']));
  bool get _none => _q.values.every((v) => v <= 0);

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await context.read<AppState>().api.dispatchTransferRequest(widget.r['key'] as String, quantities: {for (final e in _q.entries) '${e.key}': e.value}, note: _note.text.trim(),
          serials: {for (final e in _sn.entries) if (e.value.isNotEmpty) '${e.key}': e.value.toList()});
      if (mounted) Navigator.pop(context, r);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(trf('صرف :n', {'n': '\u2066${widget.r['number']}\u2069'}))),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: _busy || _none ? null : _submit,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _busy
                ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Text(_none ? tr('كل الكميات صفر — ارفض الطلب') : (_less ? tr('صرف بكميات أقل وإرسال') : tr('صرف كامل الطلب وإرسال'))),
          ),
        ),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        _Route(widget.r),
        const SizedBox(height: 8),
        Text(trf('تخرج الكميات من :from الآن، وتدخل :to عند الاستلام.', {'from': '${widget.r['from']['name']}', 'to': '${widget.r['to']['name']}'}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
        const SizedBox(height: 12),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: ErrorBox(_error!)),
        for (final i in _items)
          Builder(builder: (_) {
            final id = i['item_id'] as int;
            final want = _d(i['quantity']);
            final src = _d(i['src']);
            final q = _q[id]!;
            final warn = src < want;
            final sn = ((i['sn'] as List?) ?? const []).cast<String>();
            final picked = _sn[id] ?? <String>{};
            final locked = picked.isNotEmpty;
            return Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${i['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text(trf('المطلوب :w · المتوفر :s :u', {'w': qty(want), 's': qty(src), 'u': '${i['unit']}'}), style: TextStyle(color: warn ? c.error : c.onSurfaceVariant, fontSize: 12.5)),
                        if (i['note'] != null) Text('${i['note']}', style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
                      ]),
                    ),
                    IconButton(onPressed: locked || q <= 0 ? null : () => setState(() => _q[id] = (q - 1).clamp(0, src).toDouble()), icon: const Icon(Icons.remove_rounded)),
                    Text(qty(q), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: q + 0.0005 < want ? c.error : null)),
                    IconButton(onPressed: locked || q + 1 > src + 0.0005 ? null : () => setState(() => _q[id] = q + 1), icon: const Icon(Icons.add_rounded)),
                  ]),
                  if (i['track'] == true) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 6),
                      child: Text(locked ? trf('مختار :n — الكمية تتبع الاختيار', {'n': picked.length}) : tr('اختر القطع (بدون اختيار تُصرف الأقدم)'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                    ),
                    if (sn.isEmpty) Text(tr('لا توجد قطع بأرقام في المصدر.'), style: TextStyle(color: c.error, fontSize: 12)),
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final s in sn)
                          FilterChip(
                            label: Text('\u2066$s\u2069', style: TextStyle(fontSize: 12.5, letterSpacing: .5, color: picked.contains(s) ? c.onPrimary : null)),
                            checkmarkColor: c.onPrimary,
                            selectedColor: c.primary,
                            visualDensity: VisualDensity.compact,
                            selected: picked.contains(s),
                            onSelected: (on) => setState(() {
                              final set = _sn.putIfAbsent(id, () => <String>{});
                              on ? set.add(s) : set.remove(s);
                              _q[id] = set.isEmpty ? want.clamp(0, src).toDouble() : set.length.toDouble();
                            }),
                          ),
                      ]),
                    ),
                  ],
                ]),
              ),
            );
          }),
        const SizedBox(height: 12),
        TextField(
          controller: _note,
          maxLines: 2,
          maxLength: 500,
          decoration: InputDecoration(labelText: _less ? tr('ملاحظة للطالب (مثلاً: الباقي الأسبوع الجاي)') : tr('ملاحظة (اختياري)')),
        ),
      ]),
    );
  }
}

/// من ← إلى
class _Route extends StatelessWidget {
  const _Route(this.r);

  final Map<String, dynamic> r;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    Widget side(String label, Map<String, dynamic> l) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: c.onSurfaceVariant, fontSize: 11.5)),
            Text('${l['name']}', style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
            Text('${l['branch']}', style: TextStyle(color: c.onSurfaceVariant, fontSize: 12), overflow: TextOverflow.ellipsis),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        side(tr('من'), r['from']),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward_rounded, color: c.onSurfaceVariant)),
        side(tr('إلى'), r['to']),
      ]),
    );
  }
}

class _Line {
  _Line(this.productId, this.name, this.unit, this.src, this.dst);

  final int productId;
  final String name;
  final String unit;
  double src;
  double dst;
  double quantity = 1;
  String note = '';
}

class NewTransferRequestScreen extends StatefulWidget {
  const NewTransferRequestScreen({super.key});

  @override
  State<NewTransferRequestScreen> createState() => _NewTransferRequestScreenState();
}

class _NewTransferRequestScreenState extends State<NewTransferRequestScreen> {
  List<Map<String, dynamic>> _to = [], _from = [];
  int? _toId, _fromId;
  final List<_Line> _lines = [];
  bool _urgent = false;
  DateTime? _neededBy;
  final _notes = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    app.api.transferRequestLocations().then((r) {
      if (!mounted) return;
      setState(() {
        _to = (r['to'] as List).cast<Map<String, dynamic>>();
        _from = (r['from'] as List).cast<Map<String, dynamic>>();
        // الافتراضي: معرض فرع الصندوق الحالي، والمصدر أول مستودع في فرع ثاني
        final mine = _to.where((l) => l['branch'] == app.register?.branch.name);
        _toId = (mine.where((l) => l['type'] == 'showroom').firstOrNull ?? mine.firstOrNull ?? _to.firstOrNull)?['id'];
        final to = _to.where((l) => l['id'] == _toId).firstOrNull;
        _fromId = (_from.where((l) => l['type'] == 'warehouse' && l['branch_id'] != to?['branch_id']).firstOrNull ??
                _from.where((l) => l['id'] != _toId).firstOrNull)?['id'];
      });
    }).catchError((e) => setState(() => _error = '$e'));
  }

  /// تغيير المصدر/الوجهة يحدّث أرصدة الأسطر
  Future<void> _refreshStock() async {
    if (_fromId == null || _toId == null) return;
    for (final l in _lines) {
      try {
        final r = await context.read<AppState>().api.transferRequestProducts(_fromId!, _toId!, l.name);
        final p = (r).where((p) => p['id'] == l.productId).firstOrNull;
        if (p != null && mounted) setState(() => l..src = _d(p['src'])..dst = _d(p['dst']));
      } on ApiException catch (_) {}
    }
  }

  Future<void> _add() async {
    if (_fromId == null || _toId == null) return;
    final p = await showSearch<Map<String, dynamic>?>(context: context, delegate: _ProductSearch(context.read<AppState>(), _fromId!, _toId!));
    if (p == null) return;
    setState(() {
      final same = _lines.where((l) => l.productId == p['id']).firstOrNull;
      if (same != null) {
        same.quantity += 1;
      } else {
        _lines.add(_Line(p['id'], '${p['name']}', '${p['unit'] ?? ''}', _d(p['src']), _d(p['dst'])));
      }
    });
  }

  Future<void> _submit() async {
    if (_fromId == null || _toId == null || _lines.isEmpty) return;
    setState(() => _busy = true);
    try {
      final r = await context.read<AppState>().api.submitTransferRequest({
        'from_location_id': _fromId,
        'to_location_id': _toId,
        'priority': _urgent ? 'urgent' : 'normal',
        'needed_by': _neededBy == null ? null : DateFormat('yyyy-MM-dd', 'en').format(_neededBy!),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        'items': [for (final l in _lines) {'product_id': l.productId, 'quantity': l.quantity, if (l.note.trim().isNotEmpty) 'note': l.note.trim()}],
      });
      if (mounted) Navigator.pop(context, r);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    DropdownMenuItem<int> item(Map<String, dynamic> l) => DropdownMenuItem(value: l['id'] as int, child: Text('${l['branch']} — ${l['name']}', overflow: TextOverflow.ellipsis));
    return Scaffold(
      appBar: AppBar(title: Text(tr('طلب تحويل مخزون'))),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: _busy || _lines.isEmpty || _fromId == null || _toId == null || _fromId == _toId ? null : _submit,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : Text(trf('إرسال الطلب (:n صنف)', {'n': _lines.length})),
          ),
        ),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: ErrorBox(_error!)),
        DropdownButtonFormField<int>(
          initialValue: _toId,
          key: ValueKey('to-${_toId == null}'),
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('يستلم في (موقعك)'), prefixIcon: const Icon(Icons.call_received_rounded)),
          items: [for (final l in _to) item(l)],
          onChanged: (v) {
            setState(() => _toId = v);
            _refreshStock();
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          initialValue: _fromId,
          key: ValueKey('from-${_fromId == null}'),
          isExpanded: true,
          decoration: InputDecoration(
            labelText: tr('مطلوب من'),
            prefixIcon: const Icon(Icons.call_made_rounded),
            errorText: _fromId != null && _fromId == _toId ? tr('اختر موقعاً غير موقع الاستلام') : null,
          ),
          items: [for (final l in _from) item(l)],
          onChanged: (v) {
            setState(() => _fromId = v);
            _refreshStock();
          },
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: _add, icon: const Icon(Icons.search_rounded), label: Text(tr('أضف صنف'))),
        const SizedBox(height: 12),
        if (_lines.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(tr('أضف الأصناف — يظهر رصيدها عند المصدر وعندك.'), textAlign: TextAlign.center, style: TextStyle(color: c.onSurfaceVariant)),
          ),
        for (final l in _lines)
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Column(children: [
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text(trf('عند المصدر :s · عندك :d :u', {'s': qty(l.src), 'd': qty(l.dst), 'u': l.unit}),
                          style: TextStyle(color: l.quantity > l.src ? c.error : c.onSurfaceVariant, fontSize: 12.5)),
                    ]),
                  ),
                  IconButton(onPressed: () => setState(() => l.quantity > 1 ? l.quantity -= 1 : _lines.remove(l)), icon: Icon(l.quantity > 1 ? Icons.remove_rounded : Icons.delete_outline_rounded)),
                  Text(qty(l.quantity), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  IconButton(onPressed: () => setState(() => l.quantity += 1), icon: const Icon(Icons.add_rounded)),
                ]),
                TextFormField(
                  initialValue: l.note,
                  onChanged: (v) => l.note = v,
                  maxLength: 300,
                  decoration: InputDecoration(isDense: true, hintText: tr('ملاحظة (اختياري)'), counterText: ''),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _urgent,
          onChanged: (v) => setState(() => _urgent = v),
          title: Text(tr('عاجل')),
          subtitle: Text(tr('يظهر أول القائمة عند أمين المخزون')),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_outlined),
          title: Text(tr('مطلوب قبل')),
          subtitle: Text(_neededBy == null ? tr('اختياري') : '\u2066${DateFormat('yyyy-MM-dd', 'en').format(_neededBy!)}\u2069'),
          trailing: _neededBy == null ? null : IconButton(onPressed: () => setState(() => _neededBy = null), icon: const Icon(Icons.close_rounded)),
          onTap: () async {
            final now = DateTime.now();
            final d = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 180)), initialDate: _neededBy ?? now.add(const Duration(days: 1)));
            if (d != null) setState(() => _neededBy = d);
          },
        ),
        TextField(controller: _notes, maxLines: 3, maxLength: 1000, decoration: InputDecoration(labelText: tr('ملاحظات للمرسل'))),
      ]),
    );
  }
}

/// بحث الأصناف مع رصيدها عند المصدر والوجهة
class _ProductSearch extends SearchDelegate<Map<String, dynamic>?> {
  _ProductSearch(this.app, this.from, this.to) : super(searchFieldLabel: tr('اسم الصنف أو الرمز أو الباركود'));

  final AppState app;
  final int from, to;
  Timer? _debounce;

  @override
  List<Widget> buildActions(BuildContext context) => [if (query.isNotEmpty) IconButton(onPressed: () => query = '', icon: const Icon(Icons.clear_rounded))];

  @override
  Widget buildLeading(BuildContext context) => IconButton(onPressed: () => close(context, null), icon: const BackButtonIcon());

  @override
  Widget buildResults(BuildContext context) => _results();

  @override
  Widget buildSuggestions(BuildContext context) => _results();

  Widget _results() {
    _debounce?.cancel();
    final completer = Completer<List<Map<String, dynamic>>>();
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        completer.complete(await app.api.transferRequestProducts(from, to, query.trim()));
      } catch (e) {
        completer.completeError(e);
      }
    });
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: completer.future,
      builder: (context, s) {
        if (s.hasError) return Padding(padding: const EdgeInsets.all(16), child: ErrorBox('${s.error}'));
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final list = s.data!;
        if (list.isEmpty) return EmptyState(icon: Icons.search_off_rounded, title: tr('ما فيه نتائج'));
        final c = Theme.of(context).colorScheme;
        return ListView.separated(
          itemCount: list.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final p = list[i];
            final src = _d(p['src']);
            return ListTile(
              title: Text('${p['name']}'),
              subtitle: Text(trf('عند المصدر :s · عندك :d :u', {'s': qty(src), 'd': qty(_d(p['dst'])), 'u': '${p['unit'] ?? ''}'}), style: TextStyle(color: src <= 0 ? c.error : null)),
              trailing: const Icon(Icons.add_circle_outline_rounded),
              onTap: () => close(context, p),
            );
          },
        );
      },
    );
  }
}

/// المرفوض من صنف عند الاستلام: كمية + سبب + يرجع للمرسل أو يُتلف
class _Reject {
  double qty = 0;
  String reason = 'damaged';
  String action = 'return';
  String note = '';
}

/// استلام التحويل: السليم لكل صنف (يبدأ بالمرسل)، والتالف/غير المطابق يُرفض بسبب، والعجز يحتاج سبب
class ReceiveTransferScreen extends StatefulWidget {
  const ReceiveTransferScreen(this.r, {super.key});

  final Map<String, dynamic> r;

  @override
  State<ReceiveTransferScreen> createState() => _ReceiveTransferScreenState();
}

class _ReceiveTransferScreenState extends State<ReceiveTransferScreen> {
  late final List<Map<String, dynamic>> _items =
      (widget.r['items'] as List).cast<Map<String, dynamic>>().where((i) => _d(i['sent_quantity']) > 0).toList();
  late final Map<int, double> _got = {for (final i in _items) i['product_id'] as int: _d(i['sent_quantity'])};
  late final Map<int, _Reject> _rej = {for (final i in _items) i['product_id'] as int: _Reject()};
  late final Map<String, String> _reasons = (widget.r['reject_reasons'] as Map?)?.cast<String, String>() ??
      {'damaged': tr('تالف'), 'expired': tr('منتهي الصلاحية'), 'mismatch': tr('غير مطابق للطلب'), 'quality': tr('مشكلة في الجودة'), 'other': tr('سبب آخر')};
  late final Map<String, String> _actions = (widget.r['reject_actions'] as Map?)?.cast<String, String>() ?? {'return': tr('يرجع للمرسل'), 'waste': tr('إتلاف')};
  final _notes = TextEditingController();
  bool _busy = false;
  String? _error;

  double _short(Map<String, dynamic> i) {
    final id = i['product_id'] as int;
    return (_d(i['sent_quantity']) - _got[id]! - _rej[id]!.qty).clamp(0, double.infinity).toDouble();
  }

  bool get _hasShort => _items.any((i) => _short(i) > 0.0005);
  bool get _hasRejected => _rej.values.any((r) => r.qty > 0);

  Future<void> _submit() async {
    if (_hasShort && _notes.text.trim().isEmpty) {
      setState(() => _error = tr('فيه عجز: اكتب السبب.'));
      return;
    }
    setState(() => _busy = true);
    try {
      await context.read<AppState>().api.receiveTransferRequest(widget.r['key'] as String, lines: {
        for (final i in _items)
          '${i['product_id']}': _rej[i['product_id']]!.qty > 0
              ? {
                  'received': _got[i['product_id']]!,
                  'rejected': _rej[i['product_id']]!.qty,
                  'reason': _rej[i['product_id']]!.reason,
                  'action': _rej[i['product_id']]!.action,
                  if (_rej[i['product_id']]!.note.trim().isNotEmpty) 'note': _rej[i['product_id']]!.note.trim(),
                }
              : _got[i['product_id']]!,
      }, notes: _notes.text.trim());
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// نافذة رفض كمية: الكمية تنقص من السليم
  Future<void> _reject(Map<String, dynamic> i) async {
    final id = i['product_id'] as int;
    final sent = _d(i['sent_quantity']);
    final cur = _rej[id]!;
    final d = _Reject()
      ..qty = cur.qty > 0 ? cur.qty : 1.0.clamp(0, sent).toDouble()
      ..reason = cur.reason
      ..action = cur.action
      ..note = cur.note;
    final note = TextEditingController(text: d.note);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sctx) => StatefulBuilder(
        builder: (sctx, set) => Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.viewInsetsOf(sctx).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(trf('رفض كمية من :name', {'name': '${i['name']}'}), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(trf('المرسل :q :u', {'q': qty(sent), 'u': '${i['unit']}'}), style: TextStyle(color: Theme.of(sctx).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: Text(tr('الكمية المرفوضة'), style: const TextStyle(fontWeight: FontWeight.w600))),
              IconButton(onPressed: d.qty <= 1 ? null : () => set(() => d.qty -= 1), icon: const Icon(Icons.remove_rounded)),
              Text(qty(d.qty), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              IconButton(onPressed: d.qty + 1 > sent + 0.0005 ? null : () => set(() => d.qty += 1), icon: const Icon(Icons.add_rounded)),
            ]),
            const SizedBox(height: 6),
            Text(tr('السبب'), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final e in _reasons.entries) ChoiceChip(label: Text(e.value), selected: d.reason == e.key, onSelected: (_) => set(() => d.reason = e.key)),
            ]),
            const SizedBox(height: 12),
            Text(tr('المرفوض'), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [for (final e in _actions.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                selected: {d.action},
                onSelectionChanged: (v) => set(() => d.action = v.first),
              ),
            ),
            const SizedBox(height: 4),
            Text(d.action == 'return' ? trf('يرجع لرصيد :loc.', {'loc': '${widget.r['from']['name']}'}) : tr('يخرج من المخزون نهائياً (إتلاف).'),
                style: TextStyle(color: Theme.of(sctx).colorScheme.onSurfaceVariant, fontSize: 12.5)),
            const SizedBox(height: 10),
            TextField(controller: note, maxLength: 500, decoration: InputDecoration(labelText: tr('ملاحظة (اختياري)'))),
            Row(children: [
              if (cur.qty > 0)
                TextButton(
                  onPressed: () {
                    d.qty = 0;
                    Navigator.pop(sctx, true);
                  },
                  child: Text(tr('إلغاء الرفض')),
                ),
              const Spacer(),
              FilledButton(onPressed: () => Navigator.pop(sctx, true), child: Text(tr('تم'))),
            ]),
          ]),
        ),
      ),
    );
    if (ok != true) return;
    d.note = note.text;
    setState(() {
      _rej[id] = d;
      // السليم + المرفوض ما يتجاوز المرسل
      _got[id] = _got[id]!.clamp(0, sent - d.qty).toDouble();
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = widget.r['transfer'] as Map<String, dynamic>?;
    return Scaffold(
      appBar: AppBar(title: Text(trf('استلام :n', {'n': '\u2066${t?['number'] ?? widget.r['number']}\u2069'}))),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _busy
                ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Text(_hasShort ? tr('استلام مع تسجيل العجز') : (_hasRejected ? tr('استلام السليم ورفض الباقي') : tr('استلام كامل الكمية'))),
          ),
        ),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        _Route(widget.r),
        const SizedBox(height: 12),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: ErrorBox(_error!)),
        for (final i in _items)
          Builder(builder: (_) {
            final id = i['product_id'] as int;
            final sent = _d(i['sent_quantity']);
            final got = _got[id]!;
            final rej = _rej[id]!;
            final short = _short(i);
            final max = sent - rej.qty;
            return Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${i['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text(
                            [
                              trf('المرسل :q :u', {'q': qty(sent), 'u': '${i['unit']}'}),
                              if (short > 0.0005) trf('عجز :q', {'q': qty(short)}),
                            ].join(' · '),
                            style: TextStyle(color: short > 0.0005 ? c.error : c.onSurfaceVariant, fontSize: 12.5)),
                      ]),
                    ),
                    IconButton(onPressed: got <= 0 ? null : () => setState(() => _got[id] = (got - 1).clamp(0, max).toDouble()), icon: const Icon(Icons.remove_rounded)),
                    Text(qty(got), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    IconButton(onPressed: got >= max ? null : () => setState(() => _got[id] = (got + 1).clamp(0, max).toDouble()), icon: const Icon(Icons.add_rounded)),
                  ]),
                  Row(children: [
                    if (rej.qty > 0)
                      Expanded(
                        child: Text(trf('مرفوض :q · :reason · :action', {'q': qty(rej.qty), 'reason': '${_reasons[rej.reason]}', 'action': '${_actions[rej.action]}'}),
                            style: TextStyle(color: c.error, fontSize: 12.5, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                      )
                    else
                      const Spacer(),
                    TextButton.icon(
                      onPressed: () => _reject(i),
                      icon: Icon(rej.qty > 0 ? Icons.edit_rounded : Icons.report_gmailerrorred_rounded, size: 18),
                      label: Text(rej.qty > 0 ? tr('تعديل') : tr('رفض كمية')),
                    ),
                  ]),
                ]),
              ),
            );
          }),
        const SizedBox(height: 12),
        TextField(
          controller: _notes,
          maxLines: 2,
          maxLength: 500,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: _hasShort ? tr('سبب العجز (مطلوب)') : tr('ملاحظات الاستلام (اختياري)')),
        ),
      ]),
    );
  }
}
