import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);
String _ago(int m) => m < 1 ? tr('الآن') : (m < 60 ? trf('منذ :m د', {'m': m}) : trf('منذ :h س :m د', {'h': m ~/ 60, 'm': m % 60}));

/// وضع النادل: خريطة طاولات فرع الصندوق والطلبات المفتوحة. الطاولة المشغولة بلون الحبر،
/// وفتحها يعرض طلبها لإضافة أصناف وإرسالها للمطبخ. الدفع على الصندوق من «الطاولات» في نقطة البيع.
class TablesScreen extends StatefulWidget {
  const TablesScreen({super.key});

  @override
  State<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends State<TablesScreen> {
  List<Map<String, dynamic>> _tables = [], _orders = [], _requests = [];

  /// طرق الجلوس (TAS-3703): الحرة يكتب النادل رقمها، والمنظمة وحداتها في الشبكة
  List<Map<String, dynamic>> _seating = [];
  final _free = <String, TextEditingController>{};
  final Set<int> _handling = {};
  bool _loading = true;
  String? _error;
  int? _registerId;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // تحديث دوري: نادل آخر أو الكاشير يفتح طاولة أو يغلقها
    _timer = Timer.periodic(const Duration(seconds: 25), (_) => _load(silent: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final id = context.watch<AppState>().register?.id;
    if (id != _registerId) {
      _registerId = id;
      _load();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in _free.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    final id = _registerId;
    if (id == null || !mounted) return;
    if (!silent) setState(() => _loading = true);
    try {
      final r = await context.read<AppState>().api.restaurant(id);
      if (!mounted) return;
      setState(() {
        _tables = (r['tables'] as List).cast<Map<String, dynamic>>();
        _orders = (r['orders'] as List).cast<Map<String, dynamic>>();
        _requests = ((r['requests'] as List?) ?? const []).cast<Map<String, dynamic>>();
        _seating = ((r['seating'] as List?) ?? const []).cast<Map<String, dynamic>>();
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted && !silent) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// تأكيد طلب الضيف (يصل المطبخ على طلب الطاولة) أو رفضه، والاستدعاء وطلب الحساب «تم»
  Future<void> _handle(Map<String, dynamic> r, bool accept) async {
    final id = (r['id'] as num).toInt();
    final messenger = ScaffoldMessenger.of(context);
    if (!accept) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(trf('رفض طلب «:t»؟', {'t': '${r['table']}'})),
          content: Text(tr('يظهر للضيف أن المطعم اعتذر عن طلبه.')),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('رفض')))],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _handling.add(id));
    try {
      final order = await context.read<AppState>().api.handleTableRequest(r['key'] as String, _registerId!, accept: accept);
      if (order != null) {
        final args = <String, Object>{'t': '${r['table']}', 'n': '${order['number']}'};
        messenger.showSnackBar(SnackBar(content: Text(order['held'] == true ? trf('حُفظ طلب «:t» (رقم :n)، ويصل المطبخ بعد الدفع.', args) : order['waiting'] == true ? trf('أُضيف طلب «:t» إلى الطلب رقم :n، ويرسله الكاشير إلى المطبخ.', args) : trf('أُرسل طلب «:t» إلى المطبخ (الطلب رقم :n).', args))));
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _handling.remove(id));
      _load(silent: true);
    }
  }

  Future<void> _openTable(Map<String, dynamic> t) async {
    final order = _orders.where((o) => o['id'] == t['order_id']).firstOrNull;
    if (order != null) return _open(order: order);
    final guests = await showModalBottomSheet<int>(context: context, showDragHandle: true, builder: (_) => GuestsSheet(table: '${t['name']}', seats: (t['seats'] as num?)?.toInt() ?? 4));
    if (guests != null) _open(table: t, guests: guests);
  }

  /// المكان بالإدخال الحر: الرقم الذي عليه طلب مفتوح يُفتح طلبه، وإلا يُسأل عن عدد الأشخاص ثم يُفتح طلب جديد
  Future<void> _openFree(Map<String, dynamic> way) async {
    final v = _free[way['key']]?.text.trim() ?? '';
    if (v.isEmpty) return;
    final taken = _orders.where((o) => o['table_id'] == null && o['seat_type'] == way['key'] && '${o['seat_label'] ?? ''}'.toLowerCase() == v.toLowerCase()).firstOrNull;
    if (taken != null) return _open(order: taken);
    final name = RegExp(r'^[\p{N}A-Za-z#\-\s]{1,8}$', unicode: true).hasMatch(v) ? '${way['unit']} $v' : v;
    final guests = await showModalBottomSheet<int>(context: context, showDragHandle: true, builder: (_) => GuestsSheet(table: name, seats: 4));
    if (guests == null) return;
    _free[way['key']]?.clear();
    _open(table: {'id': null, 'free': true, 'seat_type': way['key'], 'seat_label': v, 'name': name}, guests: guests);
  }

  Future<void> _newOther() async {
    final service = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(tr('طلب جديد'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
          ListTile(leading: const Icon(Icons.takeout_dining_outlined), title: Text(tr('سفري')), onTap: () => Navigator.pop(ctx, 'takeaway')),
          ListTile(leading: const Icon(Icons.delivery_dining_outlined), title: Text(tr('توصيل')), onTap: () => Navigator.pop(ctx, 'delivery')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (service != null) _open(service: service);
  }

  Future<void> _open({Map<String, dynamic>? order, Map<String, dynamic>? table, int? guests, String service = 'dine_in'}) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => TableOrderScreen(registerId: _registerId!, order: order, table: table, guests: guests, service: order?['service'] ?? service)),
    );
    if (changed == true) _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final others = _orders.where((o) => o['table_id'] == null).toList();
    final freeWays = _seating.where((w) => w['mode'] == 'free').toList();
    final multi = _tables.map((t) => t['unit_type'] ?? 'table').toSet().length > 1;
    final busy = _tables.where((t) => t['order_id'] != null).length;
    Widget body;
    if (app.register == null) {
      body = EmptyState(icon: Icons.point_of_sale_outlined, title: tr('اختر الصندوق أولًا'), subtitle: tr('من «حسابي» ← الصندوق، لتظهر طاولات فرعه.'));
    } else if (_loading && _tables.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null && _tables.isEmpty) {
      body = ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)]);
    } else if (_tables.isEmpty && others.isEmpty && _requests.isEmpty && freeWays.isEmpty) {
      body = ListView(children: [
        const SizedBox(height: 80),
        EmptyState(icon: Icons.table_restaurant_outlined, title: tr('لا توجد طاولات في هذا الفرع'), subtitle: tr('يضيفها المدير من الإعدادات ← الطاولات. ويمكنك الآن فتح طلب سفري أو توصيل.')),
      ]);
    } else {
      body = CustomScrollView(slivers: [
        if (_requests.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            sliver: SliverToBoxAdapter(child: Text(tr('طلبات من الطاولات'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          ),
          SliverList.builder(itemCount: _requests.length, itemBuilder: (_, i) => _RequestCard(request: _requests[i], busy: _handling.contains((_requests[i]['id'] as num).toInt()), onDone: (ok) => _handle(_requests[i], ok))),
        ],
        for (final w in freeWays)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _free.putIfAbsent('${w['key']}', TextEditingController.new),
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _openFree(w),
                    decoration: InputDecoration(labelText: '${w['unit']}: ${tr('الرقم أو الاسم')}', hintText: tr('مثل: 7'), border: const OutlineInputBorder(), isDense: true),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(onPressed: () => _openFree(w), child: Text(tr('فتح'))),
              ]),
            ),
          ),
        if (_tables.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          sliver: SliverToBoxAdapter(
            child: Text(trf(':n طاولة · :b مشغولة', {'n': _tables.length, 'b': busy}), style: TextStyle(color: c.onSurfaceVariant)),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 130, mainAxisExtent: 96, crossAxisSpacing: 10, mainAxisSpacing: 10),
            itemCount: _tables.length,
            itemBuilder: (_, i) => _TableTile(table: _tables[i], order: _orders.where((o) => o['id'] == _tables[i]['order_id']).firstOrNull, showUnit: multi, onTap: () => _openTable(_tables[i])),
          ),
        ),
        if (others.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
            sliver: SliverToBoxAdapter(child: Text(freeWays.isEmpty ? tr('سفري وتوصيل') : tr('طلبات أخرى مفتوحة'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          ),
          SliverList.builder(
            itemCount: others.length,
            itemBuilder: (_, i) {
              final o = others[i];
              return Card(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  title: Text('#${o['number']} · ${o['seat_label'] != null ? o['place'] : o['service_label']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${o['party'] ?? tr('بدون عميل')} · ${trf(':n صنف', {'n': (o['items'] as List).length})} · ${_ago((o['minutes'] as num).toInt())}'),
                  trailing: Text(money(_d(o['total'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () => _open(order: o),
                ),
              );
            },
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ]);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('الطاولات')),
        actions: [IconButton(tooltip: tr('تحديث'), onPressed: _load, icon: const Icon(Icons.refresh_rounded))],
      ),
      body: RefreshIndicator(onRefresh: _load, child: body),
      floatingActionButton: app.register == null
          ? null
          : FloatingActionButton.extended(onPressed: _newOther, icon: const Icon(Icons.add_rounded), label: Text(tr('سفري أو توصيل'))),
    );
  }
}

/// طلب ضيف من رمز QR الطاولة: الأصناف بإضافاتها، وزر التأكيد (أو «تم» للاستدعاء وطلب الحساب)
class _RequestCard extends StatelessWidget {
  final Map<String, dynamic> request;
  final bool busy;
  final ValueChanged<bool> onDone;
  const _RequestCard({required this.request, required this.busy, required this.onDone});

  @override
  Widget build(BuildContext context) {
    final r = request, c = Theme.of(context).colorScheme;
    final isOrder = r['kind'] == 'order';
    final items = ((r['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final meta = [if (r['guests'] != null) trf(':n أشخاص', {'n': r['guests']}), if (r['notes'] != null) '${r['notes']}', if (isOrder) trf('تقديري :v', {'v': money(_d(r['total']))})];
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.onSurface, width: 1.5)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${r['table']} · ${r['kind_label']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
            Text(_ago((r['minutes'] as num).toInt()), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
          ]),
          for (final it in items)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${it['quantity']} × ${it['name']}${it['mods'] != null ? ' (${it['mods']})' : ''}${it['note'] != null ? ' — ${it['note']}' : ''}'),
            ),
          if (meta.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(meta.join(' · '), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant))),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: FilledButton(onPressed: busy ? null : () => onDone(true), child: Text(isOrder ? tr('تأكيد وإرسال للمطبخ') : tr('تم')))),
            if (isOrder) ...[const SizedBox(width: 8), OutlinedButton(onPressed: busy ? null : () => onDone(false), child: Text(tr('رفض')))],
          ]),
        ]),
      ),
    );
  }
}

class _TableTile extends StatelessWidget {
  const _TableTile({required this.table, required this.order, required this.onTap, this.showUnit = false});

  final Map<String, dynamic> table;
  final Map<String, dynamic>? order;
  final VoidCallback onTap;
  final bool showUnit;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final o = order;
    final fg = o != null ? c.onPrimary : c.onSurface;
    return Material(
      color: o != null ? c.primary : c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: o != null ? c.primary : c.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${table['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
            if (table['area'] != null || showUnit)
              Text(
                [if (showUnit && table['unit'] != null && !'${table['name']}'.contains('${table['unit']}')) '${table['unit']}', ?table['area']].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg.withValues(alpha: .75), fontSize: 12)),
            const Spacer(),
            if (o != null) ...[
              Text('#${o['number']} · ${money(_d(o['total']))}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
              Text(_ago((o['minutes'] as num).toInt()), style: TextStyle(color: fg.withValues(alpha: .8), fontSize: 11)),
            ] else
              Text(trf(':n مقاعد · فارغة', {'n': '${table['seats']}'}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
          ]),
        ),
      ),
    );
  }
}

class GuestsSheet extends StatefulWidget {
  const GuestsSheet({super.key, required this.table, required this.seats});

  final String table;
  final int seats;

  @override
  State<GuestsSheet> createState() => GuestsSheetState();
}

class GuestsSheetState extends State<GuestsSheet> {
  late int _n = widget.seats.clamp(1, 2);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(trf('فتح :t', {'t': widget.table}), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(tr('عدد الأشخاص')),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton.outlined(onPressed: _n > 1 ? () => setState(() => _n--) : null, icon: const Icon(Icons.remove_rounded)),
            SizedBox(width: 64, child: Text('$_n', textAlign: TextAlign.center, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700))),
            IconButton.outlined(onPressed: _n < 500 ? () => setState(() => _n++) : null, icon: const Icon(Icons.add_rounded)),
          ]),
          const SizedBox(height: 16),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: () => Navigator.pop(context, _n), child: Text(tr('فتح الطلب')))),
        ]),
      ),
    );
  }
}

/// سطر في طلب الطاولة. [sent] = ما وصل المطبخ من هذا السطر (من آخر حفظ)
class OrderLine {
  OrderLine({required this.productId, required this.name, required this.unitPrice, this.quantity = 1, this.note = '', this.mods = const [], this.sent = 0, this.product});

  final int productId;
  final String name;
  final double unitPrice;
  double quantity;
  String note;
  List<({int id, String name, double price})> mods;
  double sent;
  Product? product;

  /// خصم السطر كما في نقطة البيع بالويب: نسبة من إجمالي السطر (تتبع الكمية) أو مبلغ ثابت. يُرسل مع البيع فقط، والمطبخ لا يراه
  double discountValue = 0;
  bool discountPct = false;

  String get key => '$productId|$note|${(mods.map((m) => m.id).toList()..sort()).join(',')}';
  double get gross => quantity * (unitPrice + mods.fold(0.0, (s, m) => s + m.price));
  double get discount => discountValue <= 0 ? 0 : (discountPct ? gross * discountValue.clamp(0, 100) / 100 : discountValue).clamp(0, gross).toDouble();
  double get total => gross - discount;

  /// «كلاسيك ×2، ماربل ×3»: الخيار المكرر بعدد يظهر مرة واحدة بعدده
  String get modsLabel {
    final n = <int, int>{}, names = <int, String>{};
    for (final m in mods) {
      n[m.id] = (n[m.id] ?? 0) + 1;
      names[m.id] = m.name;
    }
    return [for (final id in n.keys) n[id]! > 1 ? '${names[id]} ×${n[id]}' : names[id]!].join('، ');
  }
}

/// إضافات سطر محفوظ في الخادم: الخيار المكرر يأتي مرة واحدة بـ qty وسعره للعدد كله، فيُفرد هنا بعدده
/// (يُرسل رقمه مكررًا عند الحفظ، ومفتاح السطر يطابق ما اختير في الجهاز)
List<({int id, String name, double price})> orderMods(dynamic list) => [
      for (final m in (list ?? []) as List)
        for (var k = 0, q = ((m['qty'] as num?)?.toInt() ?? 1).clamp(1, 1000); k < q; k++) (id: m['id'] as int, name: '${m['name']}', price: _d(m['price']) / q),
    ];

/// طلب الطاولة (أو السفري): الأصناف بإضافاتها وملاحظة المطبخ، و«إرسال للمطبخ» يرسل ما تغيّر فقط
class TableOrderScreen extends StatefulWidget {
  const TableOrderScreen({super.key, required this.registerId, this.order, this.table, this.guests, required this.service});

  final int registerId;
  final Map<String, dynamic>? order;
  final Map<String, dynamic>? table;
  final int? guests;
  final String service;

  @override
  State<TableOrderScreen> createState() => _TableOrderScreenState();
}

class _TableOrderScreenState extends State<TableOrderScreen> {
  Map<String, dynamic>? _order;
  final List<OrderLine> _lines = [];
  late int? _guests = widget.guests;
  final _notes = TextEditingController();
  bool _busy = false, _changed = false;

  static Map<String, String> get _services => {'dine_in': tr('محلي'), 'takeaway': tr('سفري'), 'pickup': trIn('استلام', 'service'), 'delivery': tr('توصيل')};

  @override
  void initState() {
    super.initState();
    _use(widget.order);
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  void _use(Map<String, dynamic>? o) {
    _order = o;
    if (o == null) return;
    _guests = (o['guests'] as num?)?.toInt();
    _notes.text = '${o['notes'] ?? ''}';
    _lines
      ..clear()
      ..addAll((o['items'] as List).map((i) {
        final q = _d(i['quantity']);
        // سعر الوحدة التقديري: من إجمالي الطلب لا يُستخرج، فيُحسب من الصنف عند تحميل القائمة؛ وحتى ذلك من السعر المحفوظ إن وُجد
        return OrderLine(
          productId: i['product_id'],
          name: '${i['name']}',
          unitPrice: _d(i['price']),
          quantity: q,
          note: '${i['note'] ?? ''}',
          mods: orderMods(i['modifiers']),
          sent: _d(i['sent'] ?? q),
        );
      }));
    _reprice();
  }

  /// أسعار الأصناف الحالية بسعر الفرع (الإجمالي تقديري، والصندوق يحسب الفاتورة النهائية)
  Future<void> _reprice() async {
    final ids = _lines.where((l) => l.product == null).map((l) => l.productId).toSet().toList();
    if (ids.isEmpty) return;
    try {
      final page = await context.read<AppState>().api.products(registerId: widget.registerId, ids: ids);
      final byId = {for (final p in page.items) p.id: p};
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _lines.length; i++) {
          final l = _lines[i], p = byId[l.productId];
          if (p == null || l.product != null) continue;
          _lines[i] = OrderLine(productId: l.productId, name: l.name, unitPrice: p.price, quantity: l.quantity, note: l.note, mods: l.mods, sent: l.sent, product: p);
        }
      });
    } on ApiException catch (_) {}
  }

  String get _place {
    final o = _order;
    if (o != null) return '#${o['number']} · ${o['place'] ?? _services[o['service']]}';
    return widget.table != null ? '${widget.table!['name']}' : trf('طلب :s', {'s': _services[widget.service] ?? ''});
  }

  double get _total => _lines.fold(0.0, (s, l) => s + l.total);

  /// ما تغيّر عن آخر إرسال للمطبخ (إضافة أو نقص أو حذف)
  bool get _dirty {
    final o = _order;
    if (o == null) return _lines.isNotEmpty;
    final sent = <String, double>{};
    for (final i in o['items'] as List) {
      final mods = orderMods(i['modifiers']).map((m) => m.id).toList()..sort();
      final k = '${i['product_id']}|${i['note'] ?? ''}|${mods.join(',')}';
      sent[k] = (sent[k] ?? 0) + _d(i['sent'] ?? i['quantity']);
    }
    final now = <String, double>{};
    for (final l in _lines) {
      now[l.key] = (now[l.key] ?? 0) + l.quantity;
    }
    if (sent.length != now.length) return true;
    return now.entries.any((e) => (sent[e.key] ?? -1) != e.value) || _notes.text.trim() != '${o['notes'] ?? ''}'.trim() || _guests != (o['guests'] as num?)?.toInt();
  }

  Future<void> _add() async {
    final picked = await Navigator.push<OrderLine>(context, MaterialPageRoute(builder: (_) => _MenuScreen(registerId: widget.registerId)));
    if (picked == null || !mounted) return;
    setState(() {
      final same = _lines.where((l) => l.key == picked.key).firstOrNull;
      same != null ? same.quantity += picked.quantity : _lines.add(picked);
    });
  }

  Future<void> _editNote(OrderLine l) async {
    final note = await editKitchenNote(context, l);
    if (note != null && note != l.note) setState(() => l.note = note);
  }

  Future<void> _send() async {
    if (_lines.isEmpty) return toast(context, tr('أضف صنفًا واحدًا على الأقل.'));
    setState(() => _busy = true);
    final o = _order;
    try {
      final saved = await context.read<AppState>().api.saveRestaurantOrder({
        'cash_register_id': widget.registerId,
        'service': o?['service'] ?? widget.service,
        'table_id': o?['table_id'] ?? widget.table?['id'],
        // المكان بالإدخال الحر (TAS-3703): من الطلب المحفوظ أو مما كتبه النادل
        if ((o?['seat_label'] ?? (widget.table?['free'] == true ? widget.table!['seat_label'] : null)) case final label?) ...{'seat_type': o?['seat_type'] ?? widget.table?['seat_type'], 'seat_label': label},
        'guests': _guests,
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        'revision': o?['revision'],
        'items': [
          for (final l in _lines)
            {'product_id': l.productId, 'quantity': l.quantity, if (l.note.isNotEmpty) 'note': l.note, 'modifiers': l.mods.map((m) => m.id).toList()},
        ],
      }, key: o?['key'] as String?);
      if (!mounted) return;
      _changed = true;
      final n = <String, Object>{'n': '${saved['number']}'};
      toast(context, saved['held'] == true ? trf('حُفظ الطلب #:n. يصل المطبخ بعد الدفع على الصندوق.', n) : saved['waiting'] == true ? trf('حُفظ الطلب #:n. يرسله الكاشير إلى المطبخ.', n) : trf('أُرسل الطلب #:n إلى المطبخ.', n));
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      toast(context, e.message);
      // نسخة أقدم (عدّله جهاز آخر): تُحمّل آخر نسخة
      if (o != null && e.status == 422 && e.message.contains('جهاز آخر')) _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reload() async {
    try {
      final fresh = await context.read<AppState>().api.restaurantOrder(_order!['key'] as String);
      if (mounted) setState(() => _use(fresh));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(trf('إلغاء الطلب #:n؟', {'n': '${_order!['number']}'})),
        content: Text(tr('تصل المطبخ تذكرة بإلغاء ما أُرسل، وتفرغ الطاولة. وإذا وصل شيء إلى المطبخ يحتاج الإلغاء إلى المدير.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('إلغاء الطلب'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().api.cancelRestaurantOrder(_order!['key'] as String, (_order!['revision'] as num).toInt());
      if (!mounted) return;
      toast(context, tr('أُلغي الطلب.'));
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dirty = _dirty;
    return PopScope(
      canPop: !dirty || _busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('لم يُرسل التعديل إلى المطبخ')),
            content: Text(tr('هل تخرج دون إرسال؟')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('البقاء'))),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('خروج دون إرسال'))),
            ],
          ),
        );
        if (leave == true && context.mounted) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_place),
          actions: [
            if (_order != null)
              PopupMenuButton<String>(
                onSelected: (v) => v == 'cancel' ? _cancel() : _reload(),
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'reload', child: Text(tr('تحديث الطلب'))),
                  PopupMenuItem(value: 'cancel', child: Text(tr('إلغاء الطلب'))),
                ],
              ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 120), children: [
          if ((_order?['service'] ?? widget.service) == 'dine_in')
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Row(children: [
                  const Icon(Icons.groups_outlined),
                  const SizedBox(width: 10),
                  Expanded(child: Text(tr('عدد الأشخاص'))),
                  IconButton(onPressed: (_guests ?? 1) > 1 ? () => setState(() => _guests = (_guests ?? 1) - 1) : null, icon: const Icon(Icons.remove_rounded)),
                  Text('${_guests ?? '—'}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  IconButton(onPressed: () => setState(() => _guests = (_guests ?? 0) + 1), icon: const Icon(Icons.add_rounded)),
                ]),
              ),
            ),
          if (_lines.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: EmptyState(icon: Icons.restaurant_menu_rounded, title: tr('الطلب فارغ'), subtitle: tr('أضف الأصناف من القائمة، ثم أرسلها إلى المطبخ.')),
            ),
          for (final (i, l) in _lines.indexed)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                    Text(money(l.total), style: const TextStyle(fontWeight: FontWeight.w600)),
                    PopupMenuButton<String>(
                      onSelected: (v) => v == 'note' ? _editNote(l) : setState(() => _lines.removeAt(i)),
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'note', child: Text(tr('ملاحظة للمطبخ'))),
                        PopupMenuItem(value: 'remove', child: Text(tr('حذف'))),
                      ],
                    ),
                  ]),
                  if (l.mods.isNotEmpty) Text(l.modsLabel, style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
                  if (l.note.isNotEmpty) Text(trf('ملاحظة: :v', {'v': l.note}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
                  Row(children: [
                    IconButton(onPressed: l.quantity > 1 ? () => setState(() => l.quantity--) : null, icon: const Icon(Icons.remove_circle_outline_rounded)),
                    Text(qty(l.quantity), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    IconButton(onPressed: () => setState(() => l.quantity++), icon: const Icon(Icons.add_circle_outline_rounded)),
                    const Spacer(),
                    if (_order?['held'] == true && l.sent > 0)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: Text(tr('بعد الدفع'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                      )
                    else if (l.sent > 0)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: Text(l.quantity == l.sent ? tr('في المطبخ') : trf('في المطبخ :q', {'q': qty(l.sent)}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                      )
                    else
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: Text(tr('جديد'), style: TextStyle(color: c.primary, fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                  ]),
                ]),
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: _add, icon: const Icon(Icons.add_rounded), label: Text(tr('إضافة صنف'))),
          const SizedBox(height: 12),
          TextField(controller: _notes, maxLength: 500, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: tr('ملاحظة على الطلب (اختيارية)'))),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('الإجمالي التقديري'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                  Text(money(_total), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ]),
              ),
              FilledButton.icon(
                onPressed: _busy || !dirty ? null : _send,
                icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.soup_kitchen_outlined),
                label: Text(tr('إرسال للمطبخ')),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// قائمة الطعام: البحث والتصنيفات، والصنف ذو الإضافات يفتح اختيارها
class _MenuScreen extends StatefulWidget {
  const _MenuScreen({required this.registerId});

  final int registerId;

  @override
  State<_MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends State<_MenuScreen> {
  List<Category> _categories = [];
  List<Product> _items = [];
  int? _category;
  String _q = '';
  bool _loading = true;
  String? _error;
  Timer? _debounce;
  int _seq = 0;
  Set<int> _out = {}; // أصناف نفدت اليوم في الفرع: تظهر معطّلة (والخادم يرفض طلبها)

  @override
  void initState() {
    super.initState();
    final api = context.read<AppState>().api;
    api.categories().then((c) => mounted ? setState(() => _categories = c) : null, onError: (_) {});
    api.restaurant(widget.registerId).then((d) {
      if (mounted) setState(() => _out = {for (final id in (d['sold_out'] as List? ?? const [])) (id as num).toInt()});
    }, onError: (_) {});
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() => _loading = true);
    try {
      final page = await context.read<AppState>().api.products(registerId: widget.registerId, q: _q, categoryId: _category);
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = page.items;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e.message);
    } finally {
      if (mounted && seq == _seq) setState(() => _loading = false);
    }
  }

  Future<void> _pick(Product p) async {
    final group = p.group;
    if (group == null && p.modifiers.isEmpty) return Navigator.pop(context, OrderLine(productId: p.id, name: p.name, unitPrice: p.price, product: p));
    // صنف بأحجام أو متغيرات (TAS-3404): الحجم ثم الإضافات في النافذة نفسها
    final line = await showModalBottomSheet<OrderLine>(
        context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => ModifiersSheet(product: p, parentKey: group?.parentKey, registerId: widget.registerId, out: _out));
    if (line != null && mounted) Navigator.pop(context, line);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('القائمة'))),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            autofocus: false,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('ابحث باسم الصنف أو رقمه')),
            onChanged: (v) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 300), () {
                _q = v.trim();
                _load();
              });
            },
          ),
        ),
        if (_categories.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final cat in [null, ..._categories])
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(cat?.name ?? tr('الكل')),
                    selected: _category == cat?.id,
                    onSelected: (_) {
                      _category = cat?.id;
                      _load();
                    },
                  ),
                ),
            ]),
          ),
        Expanded(
          child: _error != null
              ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)])
              : _loading && _items.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _items.isEmpty
                      ? EmptyState(icon: Icons.search_off_rounded, title: tr('لا توجد أصناف مطابقة'))
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
                          itemCount: _items.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final p = _items[i], out = _out.contains(p.id);
                            return ListTile(
                              enabled: !out,
                              leading: Opacity(opacity: out ? .4 : 1, child: ProductThumb(image: p.image, child: Icon(Icons.restaurant_rounded, color: c.onSurfaceVariant))),
                              title: Text(p.group?.name ?? p.name, style: TextStyle(fontWeight: FontWeight.w600, decoration: out ? TextDecoration.lineThrough : null)),
                              subtitle: out
                                  ? Text(tr('نفد اليوم'))
                                  : p.group != null
                                      ? Text(trf(':n أحجام', {'n': p.group!.count}))
                                      : p.modifiers.isEmpty
                                          ? null
                                          : Text(p.modifiers.map((g) => g.name).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
                              trailing: out
                                  ? Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(border: Border.all(color: c.outline), borderRadius: BorderRadius.circular(6)),
                                      child: Text(tr('نفد'), style: const TextStyle(fontWeight: FontWeight.w700)),
                                    )
                                  : Text(p.group != null && p.group!.priceMax > p.group!.priceMin ? trf('يبدأ من :v', {'v': money(p.group!.priceMin)}) : money(p.group?.priceMin ?? p.price),
                                      style: const TextStyle(fontWeight: FontWeight.w700)),
                              onTap: out ? null : () => _pick(p),
                            );
                          },
                        ),
        ),
      ]),
    );
  }
}

/// اختيار الحجم (إن كان للصنف أحجام) ثم الإضافات والكمية والملاحظة. المجموعة الإجبارية تُختار قبل الإضافة، والخيار الافتراضي مختار مسبقًا،
/// وتبديل الحجم يبقي ما اختير من إضافات موجودة فيه
class ModifiersSheet extends StatefulWidget {
  const ModifiersSheet({super.key, required this.product, this.parentKey, this.registerId, this.out = const {}});

  final Product product;
  final String? parentKey;
  final int? registerId;
  final Set<int> out;

  @override
  State<ModifiersSheet> createState() => ModifiersSheetState();
}

class ModifiersSheetState extends State<ModifiersSheet> {
  late Product _p = widget.product;
  VariantSet? _set;
  String? _error;
  /// الخيارات المختارة لكل مجموعة، والخيار المكرر بعدد يتكرر رقمه (allowQty)
  late Map<int, List<int>> _picked = _defaults(_p);
  double _qty = 1;
  final _note = TextEditingController();

  static Map<int, List<int>> _defaults(Product p, [Set<int> keep = const {}]) => {
        for (final g in p.modifiers)
          g.id: (keep.isEmpty ? g.options.where((o) => o.isDefault) : g.options.where((o) => keep.contains(o.id))).take(g.max ?? 1000).map((o) => o.id).toList(),
      };

  bool _isOut(Product v) => widget.out.contains(v.id) || (v.stock != null && v.stock! <= 0 && v.type == 'stock');

  @override
  void initState() {
    super.initState();
    if (widget.parentKey != null) _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    try {
      final set = await app.api.variants(widget.parentKey!, widget.registerId ?? app.register!.id);
      if (!mounted) return;
      setState(() {
        _set = set;
        final first = set.variants.where((v) => !_isOut(v)).firstOrNull ?? set.variants.firstOrNull;
        if (first != null) _choose(first);
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _choose(Product v) {
    final keep = {for (final s in _picked.values) ...s};
    _p = v;
    _picked = _defaults(v, keep);
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _toggle(ModifierGroup g, ModifierOption o) {
    setState(() {
      final s = _picked[g.id]!;
      if (g.single) {
        s
          ..clear()
          ..add(o.id);
      } else if (!s.remove(o.id) && (g.max == null || s.length < g.max!)) {
        s.add(o.id);
      }
    });
  }

  int _count(ModifierGroup g, ModifierOption o) => _picked[g.id]!.where((id) => id == o.id).length;

  bool _canAdd(ModifierGroup g, ModifierOption o) => (g.max == null || _picked[g.id]!.length < g.max!) && (o.maxQty == null || _count(g, o) < o.maxQty!);

  void _step(ModifierGroup g, ModifierOption o, int d) => setState(() => d > 0 ? _picked[g.id]!.add(o.id) : _picked[g.id]!.remove(o.id));

  List<ModifierGroup> get _missing => _p.modifiers.where((g) => _picked[g.id]!.length < g.min).toList();

  @override
  Widget build(BuildContext context) {
    final p = _p, c = Theme.of(context).colorScheme, set = _set;
    if (widget.parentKey != null && set == null) {
      return SafeArea(child: SizedBox(height: 180, child: Center(child: _error != null ? Padding(padding: const EdgeInsets.all(20), child: ErrorBox(_error!)) : const CircularProgressIndicator())));
    }
    final title = set?.name ?? p.name;
    final chosen = [
      for (final g in p.modifiers)
        for (final o in g.options)
          for (var k = _count(g, o); k > 0; k--) (id: o.id, name: o.name, price: o.price),
    ];
    final total = _qty * (p.price + chosen.fold(0.0, (s, m) => s + m.price));
    final missing = _missing;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(children: [
                Expanded(child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                Text(money(p.price), style: TextStyle(color: c.onSurfaceVariant)),
              ]),
            ),
            Flexible(
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 8, 20, 8), children: [
                if (set != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 6),
                    child: Text('${set.options.map((o) => tr(o.name)).join(' / ')} · ${tr('إجباري')} · ${tr('خيار واحد')}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final v in set.variants)
                      ChoiceChip(
                        label: Text('${v.variantShown}  ${money(v.price)}'),
                        selected: v.id == p.id,
                        showCheckmark: false,
                        onSelected: _isOut(v) ? null : (_) => setState(() => _choose(v)),
                      ),
                  ]),
                ],
                for (final g in p.modifiers) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 6),
                    child: Text(
                      '${g.name} · ${g.min > 0 ? tr('إجباري') : tr('اختياري')}${g.allowQty ? ' · ${g.min > 0 && g.min == g.max ? trf('اختر :n', {'n': g.max!}) : (g.max != null ? trf('حتى :n', {'n': g.max!}) : tr('بالعدد'))}' : g.single ? ' · ${tr('خيار واحد')}' : (g.max != null ? ' · ${trf('حتى :n', {'n': g.max!})}' : '')}',
                      style: TextStyle(fontWeight: FontWeight.w700, color: missing.contains(g) ? c.error : null),
                    ),
                  ),
                  if (g.allowQty) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        g.max != null ? trf('اخترت :n من :m', {'n': _picked[g.id]!.length, 'm': g.max!}) : trf('اخترت :n', {'n': _picked[g.id]!.length}),
                        style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
                      ),
                    ),
                    for (final o in g.options)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(children: [
                          if (o.image != null) ...[ProductThumb(image: o.image, size: 36, child: const SizedBox()), const SizedBox(width: 8)],
                          Expanded(child: Text(o.price > 0 ? '${o.name}  +${money(o.price)}' : o.name)),
                          IconButton.outlined(
                            visualDensity: VisualDensity.compact,
                            onPressed: _count(g, o) > 0 ? () => _step(g, o, -1) : null,
                            icon: const Icon(Icons.remove_rounded, size: 18),
                          ),
                          SizedBox(width: 36, child: Text('${_count(g, o)}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
                          IconButton.outlined(
                            visualDensity: VisualDensity.compact,
                            onPressed: _canAdd(g, o) ? () => _step(g, o, 1) : null,
                            icon: const Icon(Icons.add_rounded, size: 18),
                          ),
                        ]),
                      ),
                  ] else
                    Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final o in g.options)
                      FilterChip(
                        avatar: o.image != null ? ProductThumb(image: o.image, size: 24, child: const SizedBox()) : null,
                        label: Text(o.price > 0 ? '${o.name}  +${money(o.price)}' : o.name),
                        selected: _picked[g.id]!.contains(o.id),
                        labelStyle: TextStyle(color: _picked[g.id]!.contains(o.id) ? c.onPrimary : null),
                        showCheckmark: !g.single,
                        onSelected: (_) => _toggle(g, o),
                      ),
                  ]),
                ],
                const SizedBox(height: 14),
                TextField(controller: _note, maxLength: 120, decoration: InputDecoration(labelText: tr('ملاحظة للمطبخ (اختيارية)'), hintText: kitchenNoteHint(context))),
                NoteChips(_note),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(children: [
                IconButton.outlined(onPressed: _qty > 1 ? () => setState(() => _qty--) : null, icon: const Icon(Icons.remove_rounded)),
                SizedBox(width: 44, child: Text(qty(_qty), textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                IconButton.outlined(onPressed: () => setState(() => _qty++), icon: const Icon(Icons.add_rounded)),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: missing.isNotEmpty
                        ? () => toast(context, trf('اختر «:n».', {'n': missing.first.name}))
                        : () => Navigator.pop(context, OrderLine(productId: p.id, name: p.name, unitPrice: p.price, quantity: _qty, note: _note.text.trim(), mods: chosen, product: p)),
                    child: Text(trf('إضافة · :v', {'v': money(total)})),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// تلميح ملاحظة المطبخ لصندوق الموظف: حسب نشاط الفرع (TAS-3700)، وإلا تلميح عام لا يذكر مكوّنًا
String kitchenNoteHint(BuildContext context) => _noteRegister(context)?.noteHint ?? tr('ملاحظة للتجهيز: طلب خاص بالصنف…');

/// صندوق الموظف إن وُجد فوق النافذة (نافذة الصنف تُفتح أحيانًا بلا حالة التطبيق، كما في الاختبارات)
Register? _noteRegister(BuildContext context) {
  try {
    return context.read<AppState>().register;
  } on ProviderNotFoundException {
    return null;
  }
}

/// اقتراحات سريعة تحت حقل الملاحظة كما في الويب: الضغط يضيف الاقتراح أو يزيله
class NoteChips extends StatefulWidget {
  const NoteChips(this.controller, {super.key});

  final TextEditingController controller;

  @override
  State<NoteChips> createState() => _NoteChipsState();
}

class _NoteChipsState extends State<NoteChips> {
  List<String> get _parts => widget.controller.text.split('،').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();

  void _toggle(String chip) {
    final parts = _parts;
    parts.contains(chip) ? parts.remove(chip) : parts.add(chip);
    var text = parts.join('، ');
    if (text.length > 120) return;
    widget.controller.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final chips = _noteRegister(context)?.noteChips ?? const [];
    if (chips.isEmpty) return const SizedBox.shrink();
    final parts = _parts;
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final chip in chips) FilterChip(label: Text(chip), selected: parts.contains(chip), showCheckmark: false, visualDensity: VisualDensity.compact, onSelected: (_) => _toggle(chip)),
    ]);
  }
}

/// نافذة ملاحظة المطبخ لسطر في الطلب (التلميح والاقتراحات حسب النشاط)
Future<String?> editKitchenNote(BuildContext context, OrderLine l) =>
    showDialog<String>(context: context, builder: (_) => _KitchenNoteDialog(l, kitchenNoteHint(context)));

class _KitchenNoteDialog extends StatefulWidget {
  const _KitchenNoteDialog(this.line, this.hint);

  final OrderLine line;
  final String hint;

  @override
  State<_KitchenNoteDialog> createState() => _KitchenNoteDialogState();
}

class _KitchenNoteDialogState extends State<_KitchenNoteDialog> {
  // يُتلف مع النافذة بعد انتهاء حركة إغلاقها
  late final _ctrl = TextEditingController(text: widget.line.note);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(trf('ملاحظة للمطبخ: :n', {'n': widget.line.name})),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _ctrl, autofocus: true, maxLength: 120, decoration: InputDecoration(hintText: widget.hint)),
            NoteChips(_ctrl),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(context, _ctrl.text.trim()), child: Text(tr('حفظ'))),
        ],
      );
}
