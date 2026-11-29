import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);

/// طلبات الشراء الداخلية: الموظف يطلب أصناف يحتاجها موقع فرعه، ومسؤول المشتريات يعتمدها ويطلبها من المورد
class PurchaseRequestsScreen extends StatefulWidget {
  const PurchaseRequestsScreen({super.key});

  @override
  State<PurchaseRequestsScreen> createState() => _PurchaseRequestsScreenState();
}

class _PurchaseRequestsScreenState extends State<PurchaseRequestsScreen> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = _items.isEmpty);
    try {
      final r = await context.read<AppState>().api.purchaseRequests();
      setState(() {
        _items = (r['data'] as List).cast<Map<String, dynamic>>();
        _error = null;
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _new() async {
    final created = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(builder: (_) => const NewPurchaseRequestScreen()));
    if (created != null && mounted) {
      toast(context, 'تم إرسال الطلب ${created['number']} للاعتماد');
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('طلبات الشراء')),
      floatingActionButton: FloatingActionButton.extended(onPressed: _new, icon: const Icon(Icons.add_rounded), label: const Text('طلب جديد')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _error != null
                  ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)])
                  : _items.isEmpty
                      ? ListView(children: [
                          EmptyState(
                            icon: Icons.inventory_2_outlined,
                            title: 'ما عندك طلبات شراء',
                            subtitle: 'اطلب الأصناف اللي نقصت في فرعك، ومسؤول المشتريات يعتمدها ويطلبها من المورد.',
                            action: FilledButton.icon(onPressed: _new, icon: const Icon(Icons.add_rounded), label: const Text('طلب جديد')),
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

class _RequestCard extends StatelessWidget {
  const _RequestCard(this.r, {required this.onChanged});

  final Map<String, dynamic> r;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final items = (r['items'] as List).cast<Map<String, dynamic>>();
    final po = r['purchase_order'] as Map<String, dynamic>?;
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
                  child: Text('عاجل', style: TextStyle(color: c.error, fontSize: 12, fontWeight: FontWeight.w700)),
                ),
              ],
              const Spacer(),
              StatusChip('${r['status']}', '${r['status_label']}'),
            ]),
            const SizedBox(height: 6),
            Text('${r['location']['branch']} — ${r['location']['name']}', style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 6),
            Text(items.map((i) => '${i['name']} × ${qty(_d(i['approved_quantity'] ?? i['quantity']))}').join('، '), maxLines: 2, overflow: TextOverflow.ellipsis),
            if (po != null) ...[
              const SizedBox(height: 6),
              Text('أمر الشراء \u2066${po['number']}\u2069 · ${po['status_label']}', style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            ],
            if (r['status'] == 'rejected' && r['review']?['note'] != null) ...[
              const SizedBox(height: 6),
              Text('سبب الرفض: ${r['review']['note']}', style: TextStyle(color: c.error, fontSize: 13)),
            ],
          ]),
        ),
      ),
    );
  }

  void _details(BuildContext context) {
    final items = (r['items'] as List).cast<Map<String, dynamic>>();
    final review = r['review'] as Map<String, dynamic>?;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .6,
        maxChildSize: .92,
        builder: (_, sc) => ListView(controller: sc, padding: const EdgeInsets.fromLTRB(18, 0, 18, 24), children: [
          Row(children: [
            Text('طلب \u2066${r['number']}\u2069', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const Spacer(),
            StatusChip('${r['status']}', '${r['status_label']}'),
          ]),
          const SizedBox(height: 10),
          InfoRow('الموقع', '${r['location']['branch']} — ${r['location']['name']}'),
          InfoRow('التاريخ', dateTime(DateTime.tryParse('${r['created_at']}')?.toLocal())),
          if (r['needed_by'] != null) InfoRow('مطلوب قبل', '\u2066${r['needed_by']}\u2069'),
          if (review != null) InfoRow(r['status'] == 'rejected' ? 'رفضه' : 'اعتمده', '${review['by'] ?? '—'}'),
          if (review?['note'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${review!['note']}')),
          if (r['notes'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('ملاحظاتك: ${r['notes']}')),
          const Divider(height: 24),
          for (final i in items)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${i['name']}'),
              subtitle: Text([
                'الرصيد ${qty(_d(i['stock']))} ${i['unit']}',
                if (i['note'] != null) '${i['note']}',
              ].join(' · ')),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('${qty(_d(i['quantity']))} ${i['unit']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                if (i['approved_quantity'] != null) Text('المعتمد ${qty(_d(i['approved_quantity']))}', style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
              ]),
            ),
          if (r['status'] == 'pending') ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.close_rounded),
              label: const Text('إلغاء الطلب'),
              onPressed: () async {
                try {
                  await context.read<AppState>().api.cancelPurchaseRequest(r['key'] as String);
                  if (ctx.mounted) Navigator.pop(ctx);
                  onChanged();
                } on ApiException catch (e) {
                  if (ctx.mounted) toast(ctx, e.message);
                }
              },
            ),
          ],
        ]),
      ),
    );
  }
}

/// سطر في الطلب الجديد
class _Line {
  _Line(this.productId, this.name, this.unit, this.stock, {this.quantity = 1});

  final int productId;
  final String name;
  final String unit;
  final double stock;
  double quantity;
  String note = '';
}

class NewPurchaseRequestScreen extends StatefulWidget {
  const NewPurchaseRequestScreen({super.key});

  @override
  State<NewPurchaseRequestScreen> createState() => _NewPurchaseRequestScreenState();
}

class _NewPurchaseRequestScreenState extends State<NewPurchaseRequestScreen> {
  List<Map<String, dynamic>> _locations = [];
  int? _location;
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
    app.api.purchaseRequestLocations().then((l) {
      if (!mounted) return;
      setState(() {
        _locations = l.cast<Map<String, dynamic>>();
        // الافتراضي: موقع فرع الصندوق الحالي
        _location = (_locations.where((x) => x['branch'] == app.register?.branch.name).firstOrNull ?? _locations.firstOrNull)?['id'];
      });
    }).catchError((e) => setState(() => _error = '$e'));
  }

  Map<String, dynamic>? get _loc => _locations.where((l) => l['id'] == _location).firstOrNull;

  void _fillLow() {
    final low = ((_loc?['low'] ?? []) as List).cast<Map<String, dynamic>>();
    if (low.isEmpty) {
      toast(context, 'ما فيه أصناف تحت حد الطلب في هذا الموقع');
      return;
    }
    setState(() {
      for (final s in low) {
        if (_lines.any((l) => l.productId == s['product_id'])) continue;
        _lines.add(_Line(s['product_id'], '${s['name']}', '', _d(s['stock']), quantity: _d(s['quantity'])));
      }
    });
  }

  Future<void> _add() async {
    final p = await showSearch<Map<String, dynamic>?>(context: context, delegate: _ProductSearch(context.read<AppState>()));
    if (p == null) return;
    setState(() {
      final same = _lines.where((l) => l.productId == p['id']).firstOrNull;
      if (same != null) {
        same.quantity += 1;
      } else {
        _lines.add(_Line(p['id'], '${p['name']}', '${p['unit'] ?? ''}', _d(p['stock'])));
      }
    });
  }

  Future<void> _submit() async {
    if (_location == null || _lines.isEmpty) return;
    setState(() => _busy = true);
    try {
      final r = await context.read<AppState>().api.submitPurchaseRequest({
        'location_id': _location,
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
    return Scaffold(
      appBar: AppBar(title: const Text('طلب شراء جديد')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: _busy || _lines.isEmpty || _location == null ? null : _submit,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : Text('إرسال للاعتماد (${_lines.length} صنف)'),
          ),
        ),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: ErrorBox(_error!)),
        DropdownButtonFormField<int>(
          initialValue: _location,
          key: ValueKey(_location == null ? 'loading' : 'ready'),
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'الموقع اللي يحتاج البضاعة'),
          items: [for (final l in _locations) DropdownMenuItem(value: l['id'] as int, child: Text('${l['branch']} — ${l['name']}', overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => _location = v),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: OutlinedButton.icon(onPressed: _add, icon: const Icon(Icons.search_rounded), label: const Text('أضف صنف'))),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _loc == null ? null : _fillLow,
              icon: const Icon(Icons.trending_down_rounded),
              label: Text('تحت حد الطلب (${((_loc?['low'] ?? []) as List).length})'),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        if (_lines.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text('أضف الأصناف اللي يحتاجها الموقع.', textAlign: TextAlign.center, style: TextStyle(color: c.onSurfaceVariant)),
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
                      Text('الرصيد ${qty(l.stock)} ${l.unit}', style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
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
                  decoration: const InputDecoration(isDense: true, hintText: 'ملاحظة (لون، مقاس، ماركة…)', counterText: ''),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _urgent,
          onChanged: (v) => setState(() => _urgent = v),
          title: const Text('عاجل'),
          subtitle: const Text('يظهر أول القائمة عند مسؤول المشتريات'),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_outlined),
          title: const Text('مطلوب قبل'),
          subtitle: Text(_neededBy == null ? 'اختياري' : '\u2066${DateFormat('yyyy-MM-dd', 'en').format(_neededBy!)}\u2069'),
          trailing: _neededBy == null ? null : IconButton(onPressed: () => setState(() => _neededBy = null), icon: const Icon(Icons.close_rounded)),
          onTap: () async {
            final now = DateTime.now();
            final d = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 180)), initialDate: _neededBy ?? now.add(const Duration(days: 2)));
            if (d != null) setState(() => _neededBy = d);
          },
        ),
        TextField(controller: _notes, maxLines: 3, maxLength: 1000, decoration: const InputDecoration(labelText: 'ملاحظات لمسؤول المشتريات')),
      ]),
    );
  }
}

/// بحث الأصناف المخزنية (المتغيرات كأصناف مستقلة)
class _ProductSearch extends SearchDelegate<Map<String, dynamic>?> {
  _ProductSearch(this.app) : super(searchFieldLabel: 'اسم الصنف أو الرمز أو الباركود');

  final AppState app;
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
    final q = query.trim();
    final completer = Completer<List<Map<String, dynamic>>>();
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final r = await app.api.get('/products', {'register_id': app.register?.id, 'q': q, 'per_page': 30});
        completer.complete((r['data'] as List).cast<Map<String, dynamic>>().where((p) => p['type'] != 'service').toList());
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
        if (list.isEmpty) return const EmptyState(icon: Icons.search_off_rounded, title: 'ما فيه نتائج');
        return ListView.separated(
          itemCount: list.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final p = list[i];
            return ListTile(
              title: Text('${p['name']}'),
              subtitle: Text('\u2066${p['sku'] ?? ''}\u2069 · الرصيد ${qty(_d(p['stock']))} ${p['unit'] ?? ''}'),
              trailing: const Icon(Icons.add_circle_outline_rounded),
              onTap: () => close(context, p),
            );
          },
        );
      },
    );
  }
}
