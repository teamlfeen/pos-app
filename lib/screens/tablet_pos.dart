import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart' show printWithFeedback;
import 'tables.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);

/// الكاشير اللوحي للمطاعم والمقاهي (TAS-3624): شاشة أفقية للمس على أندرويد وآيباد.
/// القائمة بالتصنيفات والصور، والإضافات والأحجام في نافذة، والسلة ثابتة على الجانب، والدفع (نقد، شبكة، تقسيم) يصدر الفاتورة ويغلق الطلب،
/// ثم رقم الطلب للنداء وطباعة الإيصال وتذكرة المطبخ على طابعة الجهاز.
/// نوع المحل من إعداد الجهاز: بلا طاولات (سفري ومحلي برقم الطلب، كالمقهى) أو بطاولات (الصالة، والطلب على طاولة، والإرسال للمطبخ قبل الدفع).
class TabletPosScreen extends StatefulWidget {
  const TabletPosScreen({super.key});

  @override
  State<TabletPosScreen> createState() => _TabletPosScreenState();
}

class _TabletPosScreenState extends State<TabletPosScreen> {
  List<Category> _categories = [];
  List<Product> _items = [];
  int? _category;
  String _q = '';
  int _page = 1;
  bool _more = false, _loading = true, _busy = false;
  String? _error;
  Timer? _debounce;
  int _seq = 0;
  Set<int> _out = {};
  int? _registerId;

  /// القائمة المعروضة من نسخة الجهاز (لا اتصال)
  bool _offlineMenu = false;

  // الطلب الحالي
  final List<OrderLine> _lines = [];
  String _service = 'takeaway';
  Map<String, dynamic>? _table, _order;
  int? _guests;

  /// بيانات الزبون للاستلام والتوصيل (الجوال مطلوب للاستلام، والعنوان للتوصيل)
  final _cName = TextEditingController(), _cPhone = TextEditingController(), _cAddress = TextEditingController();

  /// أنواع الطلب المتاحة في فرع الصندوق كما في الويب، وسفري أولًا إن وُجد
  List<String> get _allowed => context.read<AppState>().register?.services ?? const ['takeaway', 'dine_in'];

  /// الطاولات لفرع يقدّم «محلي» فقط (المطبخ السحابي بلا صالة فلا يُسأل عنها)
  bool get _dineIn => _allowed.contains('dine_in');
  bool _tablesOn(AppState app) => _dineIn && (app.tabletTables ?? false);
  String get _firstService => _allowed.contains('takeaway') ? 'takeaway' : _allowed.first;
  bool get _contact => _service == 'pickup' || _service == 'delivery';
  Map<String, dynamic>? get _delivery {
    if (!_contact) return null;
    final d = {'name': _cName.text.trim(), 'phone': _cPhone.text.trim(), if (_service == 'delivery') 'address': _cAddress.text.trim()}..removeWhere((_, v) => v.isEmpty);
    return d.isEmpty ? null : d;
  }

  /// رسالة إن نقصت بيانات النوع المختار (يرفضها الخادم أيضًا)
  String? get _missing {
    if (_order != null || !_contact) return null;
    if (_service == 'pickup' && _cPhone.text.trim().isEmpty) return tr('اكتب جوال الزبون لطلب الاستلام.');
    if (_service == 'delivery' && _cAddress.text.trim().isEmpty && _cPhone.text.trim().isEmpty) return tr('اكتب جوال الزبون أو عنوان التوصيل.');
    return null;
  }

  final _search = TextEditingController();
  final _scroll = ScrollController();

  /// القفل التلقائي بعد خمس دقائق بلا لمس، متى استُخدم رمز الموظف على هذا الجهاز مرة (المحل يعمل بالرموز)
  Timer? _idle;
  static const _idleAfter = Duration(minutes: 5);

  void _touch() {
    _idle?.cancel();
    final app = context.read<AppState>();
    if (!app.tabletPinUsed || app.tabletLocked) return;
    _idle = Timer(_idleAfter, () => mounted ? app.lockTablet() : null);
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_more && !_loading && _scroll.position.extentAfter < 400) _load(next: true);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _askSetup());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final id = context.watch<AppState>().register?.id;
    if (id != _registerId) {
      _registerId = id;
      if (id != null) _start(id);
      if (_order == null && !_allowed.contains(_service)) _service = _firstService;
    }
  }

  @override
  void dispose() {
    _idle?.cancel();
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    _cName.dispose();
    _cPhone.dispose();
    _cAddress.dispose();
    super.dispose();
  }

  void _start(int id) {
    final app = context.read<AppState>();
    // التصنيفات والأصناف تُحفظ على الجهاز: دون اتصال تظهر آخر قائمة محمّلة
    app.api
        .get('/categories')
        .then(
          (r) {
            app.cache('categories', r);
            if (mounted) setState(() => _categories = Api.parseCategories(r));
          },
          onError: (_) {
            final r = app.cached('categories');
            if (r != null && mounted) setState(() => _categories = Api.parseCategories(r));
          },
        );
    _refreshSoldOut();
    _load();
  }

  void _refreshSoldOut() {
    final id = _registerId;
    if (id == null) return;
    context.read<AppState>().api.restaurant(id).then((d) {
      if (mounted) setState(() => _out = {for (final v in (d['sold_out'] as List? ?? const [])) (v as num).toInt()});
    }, onError: (_) {});
  }

  /// أول تشغيل على هذا الجهاز: نوع المحل (بطاولات أو بدونها)، ويُغيَّر بعدها من القائمة
  Future<void> _askSetup({bool force = false}) async {
    final app = context.read<AppState>();
    if (!_dineIn || (!force && app.tabletTables != null)) return;
    final tables = await showDialog<bool>(
      context: context,
      barrierDismissible: force,
      builder: (_) => _SetupDialog(current: app.tabletTables),
    );
    if (tables == null || !mounted) return;
    await app.setTabletTables(tables);
    if (!tables && _table != null) _newOrder();
  }

  Future<void> _load({bool next = false}) async {
    final id = _registerId;
    if (id == null) return;
    final seq = ++_seq;
    setState(() => _loading = true);
    try {
      final app = context.read<AppState>();
      final key = 'menu:$id:${_category ?? 'all'}';
      final first = !next && _q.isEmpty;
      Map<String, dynamic> raw;
      try {
        raw = await app.api.productsRaw(registerId: id, q: _q, categoryId: _category, page: next ? _page + 1 : 1);
        if (first) app.cache(key, raw);
        _offlineMenu = false;
      } on ApiException catch (e) {
        final saved = first && e.offline ? app.cached(key) : null;
        if (saved == null) rethrow;
        raw = saved;
        _offlineMenu = true;
      }
      final page = Api.parseProducts(raw);
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = next ? [..._items, ...page.items] : page.items;
        _page = page.page;
        _more = page.hasMore;
        _error = null;
      });
      if (!next && _scroll.hasClients) _scroll.jumpTo(0);
    } on ApiException catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e.message);
    } finally {
      if (mounted && seq == _seq) setState(() => _loading = false);
    }
  }

  void _pickCategory(int? id) {
    if (_category == id) return;
    _category = id;
    _load();
  }

  // ── السلة ──
  double get _total => _lines.fold(0.0, (s, l) => s + l.total);
  double get _count => _lines.fold(0.0, (s, l) => s + l.quantity);
  double _inCart(int productId) => _lines.where((l) => l.productId == productId).fold(0.0, (s, l) => s + l.quantity);

  void _addLine(OrderLine line) => setState(() {
    final same = _lines.where((l) => l.key == line.key).firstOrNull;
    same != null ? same.quantity += line.quantity : _lines.add(line);
  });

  Future<void> _tap(Product p) async {
    if (_out.contains(p.id)) return;
    final group = p.group;
    if (group == null && p.modifiers.isEmpty) return _addLine(OrderLine(productId: p.id, name: p.name, unitPrice: p.price, product: p));
    final line = await showDialog<OrderLine>(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.only(top: 20),
            child: ModifiersSheet(product: p, parentKey: group?.parentKey, registerId: _registerId, out: _out),
          ),
        ),
      ),
    );
    if (line != null && mounted) _addLine(line);
  }

  Future<void> _editNote(OrderLine l) async {
    final ctrl = TextEditingController(text: l.note);
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(trf('ملاحظة للمطبخ: :n', {'n': l.name})),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 120,
          decoration: InputDecoration(hintText: tr('بدون بصل، حار، مستوى الاستواء…')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(tr('حفظ'))),
        ],
      ),
    );
    ctrl.dispose();
    if (note != null && note != l.note) setState(() => l.note = note);
  }

  void _newOrder() => setState(() {
    _lines.clear();
    _table = null;
    _order = null;
    _guests = null;
    _service = _firstService;
    _cName.clear();
    _cPhone.clear();
    _cAddress.clear();
  });

  Future<bool> _confirmDiscard() async {
    if (_lines.isEmpty || _order != null) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('تفريغ الطلب الحالي؟')),
        content: Text(tr('الأصناف التي لم تُرسل ولم تُدفع ستُحذف.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('تفريغ'))),
        ],
      ),
    );
    return ok == true;
  }

  // ── الطاولات ──
  Future<void> _openTables() async {
    final id = _registerId;
    if (id == null) return;
    final picked = await showDialog<_TablePick>(
      context: context,
      builder: (_) => _TablesDialog(registerId: id),
    );
    if (picked == null || !mounted) return;
    if (picked.order != null) {
      if (!await _confirmDiscard()) return;
      _useOrder(picked.order!);
      return;
    }
    final t = picked.table!;
    final guests = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (_) => GuestsSheet(table: '${t['name']}', seats: (t['seats'] as num?)?.toInt() ?? 4),
    );
    if (guests == null || !mounted) return;
    setState(() {
      _order = null;
      _table = t;
      _guests = guests;
      _service = 'dine_in';
    });
  }

  /// طلب محفوظ (طاولة أو سفري مفتوح) يُحمّل في السلة: يُعدَّل ويُرسل الفرق للمطبخ، أو يُدفع ويُغلق
  void _useOrder(Map<String, dynamic> o) {
    final byId = {for (final p in _items) p.id: p};
    setState(() {
      _order = o;
      _service = '${o['service']}';
      _guests = (o['guests'] as num?)?.toInt();
      final d = (o['delivery'] as Map?) ?? const {};
      _cName.text = '${d['name'] ?? ''}';
      _cPhone.text = '${d['phone'] ?? ''}';
      _cAddress.text = '${d['address'] ?? ''}';
      _table = o['table_id'] == null ? null : {'id': o['table_id'], 'name': o['place']};
      _lines
        ..clear()
        ..addAll(
          (o['items'] as List).map((i) {
            final q = _d(i['quantity']);
            return OrderLine(
              productId: i['product_id'],
              name: '${i['name']}',
              unitPrice: byId[i['product_id']]?.price ?? _d(i['price']),
              quantity: q,
              note: '${i['note'] ?? ''}',
              mods: orderMods(i['modifiers']),
              sent: _d(i['sent'] ?? q),
              product: byId[i['product_id']],
            );
          }),
        );
    });
  }

  List<Map<String, dynamic>> get _orderItems => [
    for (final l in _lines) {'product_id': l.productId, 'quantity': l.quantity, if (l.note.isNotEmpty) 'note': l.note, 'modifiers': l.mods.map((m) => m.id).toList()},
  ];

  /// الطلب كما يُغلق بالفاتورة (الخادم يرسل للمطبخ ما لم يصله في المعاملة نفسها)
  Map<String, dynamic> get _restaurant => {'service': _service, 'order_id': ?_order?['id'], 'revision': ?_order?['revision'], 'table_id': ?_table?['id'], 'guests': ?_guests, 'delivery': ?_delivery, 'items': _orderItems};

  /// إرسال للمطبخ قبل الدفع (الطاولات): يحفظ الطلب ويطبع تذاكره على الجهاز إن كانت الطباعة من الجهاز
  Future<void> _sendToKitchen() async {
    if (_lines.isEmpty) return;
    if (_missing case final m?) return toast(context, m);
    setState(() => _busy = true);
    final app = context.read<AppState>();
    try {
      final o = _order;
      final r = await app.api.sendRestaurantOrder({
        'cash_register_id': _registerId,
        'service': _service,
        'table_id': _table?['id'],
        'guests': _guests,
        'delivery': ?_delivery,
        'revision': o?['revision'],
        'items': _orderItems,
      }, key: o?['key'] as String?);
      if (!mounted) return;
      final saved = (r['order'] as Map).cast<String, dynamic>();
      toast(context, saved['held'] == true ? trf('حُفظ الطلب #:n. يصل المطبخ بعد الدفع.', {'n': '${saved['number']}'}) : trf('أُرسل الطلب #:n إلى المطبخ.', {'n': '${saved['number']}'}));
      await _printKitchen(r['ticket_keys'], r['kitchen_print']);
      if (mounted) _newOrder();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _printKitchen(dynamic keys, dynamic where) async {
    final app = context.read<AppState>();
    if (where != 'device' || keys is! List || keys.isEmpty || !app.printer.ready) return;
    for (final k in keys) {
      if (!mounted) return;
      await printWithFeedback(context, () => app.printOnDevice('kitchen', '$k'));
    }
  }

  Future<void> _pay() async {
    if (_lines.isEmpty) return;
    if (_missing case final m?) return toast(context, m);
    final sale = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PayDialog(registerId: _registerId!, items: _orderItems, restaurant: _restaurant, place: _place, estimate: _total),
    );
    if (sale == null || !mounted) return;
    _newOrder();
    _refreshSoldOut();
    await showDialog(
      context: context,
      builder: (_) => _DoneDialog(sale: sale, onKitchen: () => _printKitchen(sale['kitchen_keys'], sale['kitchen_print'])),
    );
  }

  /// البيع المحفوظ على الجهاز: مزامنته الآن، والمرفوض من الخادم بسببه (يُعاد أو يُحذف بعد تسجيله يدويًا)
  Future<void> _showQueue() async {
    final q = context.read<AppState>().offlineSales;
    await showDialog(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: q,
        builder: (ctx, _) => AlertDialog(
          title: Text(tr('بيع بانتظار المزامنة')),
          content: SizedBox(
            width: 520,
            child: q.count == 0
                ? Text(tr('زُومن كل البيع المحفوظ.'))
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final e in q.pending)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(e['error'] != null ? Icons.error_outline_rounded : Icons.schedule_rounded),
                          title: Text(money(_d(e['total'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text(e['error'] != null ? '${e['error']}' : _time('${e['sale']['offline_at']}')),
                          trailing: e['error'] == null
                              ? null
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(tooltip: tr('إعادة المحاولة'), onPressed: () => q.retry('${e['sale']['client_uuid']}'), icon: const Icon(Icons.refresh_rounded)),
                                    IconButton(tooltip: tr('حذف'), onPressed: () => q.discard('${e['sale']['client_uuid']}'), icon: const Icon(Icons.delete_outline_rounded)),
                                  ],
                                ),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إغلاق'))),
            if (q.count > 0)
              FilledButton.icon(
                onPressed: () async {
                  final n = await q.sync();
                  if (ctx.mounted) toast(ctx, n > 0 ? trf('زُومن :n.', {'n': n}) : tr('لا يوجد اتصال بعد، أو رفض الخادم البيع.'));
                },
                icon: const Icon(Icons.sync_rounded),
                label: Text(tr('مزامنة الآن')),
              ),
          ],
        ),
      ),
    );
  }

  static String _time(String iso) {
    final t = DateTime.tryParse(iso)?.toLocal();
    return t == null ? '' : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  static Map<String, String> get _services => {'dine_in': tr('محلي'), 'takeaway': tr('سفري'), 'pickup': tr('استلام'), 'delivery': tr('توصيل')};
  static const _serviceIcons = {
    'dine_in': Icons.local_cafe_outlined,
    'takeaway': Icons.takeout_dining_outlined,
    'pickup': Icons.storefront_outlined,
    'delivery': Icons.delivery_dining_outlined,
  };

  String get _place {
    if (_order != null) return '#${_order!['number']} · ${_order!['place'] ?? _services[_service] ?? ''}';
    if (_table != null) return '${_table!['name']}';
    return _services[_service] ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    if (app.register == null) {
      return Scaffold(
        body: EmptyState(icon: Icons.point_of_sale_outlined, title: tr('اختر الصندوق أولًا'), subtitle: tr('من «حسابي» ← الصندوق.')),
      );
    }
    if (app.tabletLocked) return const TabletLockView();
    final width = MediaQuery.sizeOf(context).width;
    final cartWidth = width >= 1200 ? 400.0 : 340.0;
    return Listener(
      onPointerDown: (_) => _touch(),
      child: Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  children: [
                    _topBar(app, c),
                    _categoryStrip(c),
                    Expanded(child: _grid(c)),
                  ],
                ),
              ),
              VerticalDivider(width: 1, color: c.outlineVariant),
              SizedBox(width: cartWidth, child: _cart(app, c)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(AppState app, ColorScheme c) {
    final tables = _tablesOn(app);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: tr('ابحث باسم الصنف أو رقمه'),
                isDense: true,
                suffixIcon: _q.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _search.clear();
                          _q = '';
                          _load();
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 300), () {
                  _q = v.trim();
                  _load();
                });
              },
            ),
          ),
          const SizedBox(width: 10),
          if (app.offlineSales.count > 0) ...[
            ActionChip(
              avatar: Icon(app.offlineSales.failed > 0 ? Icons.error_outline_rounded : Icons.cloud_upload_outlined, size: 18),
              label: Text(trf(':n بانتظار المزامنة', {'n': app.offlineSales.count})),
              onPressed: _showQueue,
            ),
            const SizedBox(width: 6),
          ] else if (_offlineMenu) ...[
            Chip(avatar: const Icon(Icons.cloud_off_rounded, size: 18), label: Text(tr('دون اتصال'))),
            const SizedBox(width: 6),
          ],
          if (tables) ...[FilledButton.tonalIcon(onPressed: _openTables, icon: const Icon(Icons.table_restaurant_outlined), label: Text(tr('الطاولات'))), const SizedBox(width: 6)],
          ActionChip(avatar: const Icon(Icons.lock_outline_rounded, size: 18), label: Text(app.user?.name ?? ''), tooltip: tr('قفل الجهاز وتبديل الموظف'), onPressed: app.lockTablet),
          const SizedBox(width: 4),
          PopupMenuButton<String>(
            tooltip: tr('المزيد'),
            onSelected: (v) {
              if (v == 'setup') _askSetup(force: true);
              if (v == 'reload') {
                _start(_registerId!);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'reload',
                child: ListTile(leading: const Icon(Icons.refresh_rounded), title: Text(tr('تحديث القائمة'))),
              ),
              if (_dineIn)
                PopupMenuItem(
                  value: 'setup',
                  child: ListTile(leading: const Icon(Icons.tune_rounded), title: Text(tr('إعداد الجهاز'))),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _categoryStrip(ColorScheme c) {
    if (_categories.isEmpty) return const SizedBox(height: 4);
    return SizedBox(
      height: 58,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          for (final cat in [null, ..._categories])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ChoiceChip(
                label: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(cat?.name ?? tr('الكل'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ),
                selected: _category == cat?.id,
                showCheckmark: false,
                onSelected: (_) => _pickCategory(cat?.id),
              ),
            ),
        ],
      ),
    );
  }

  Widget _grid(ColorScheme c) {
    if (_error != null && _items.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ErrorBox(_error!),
          const SizedBox(height: 12),
          OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: Text(tr('إعادة المحاولة'))),
        ],
      );
    }
    if (_loading && _items.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_items.isEmpty) return EmptyState(icon: Icons.search_off_rounded, title: tr('لا توجد أصناف مطابقة'));
    return RefreshIndicator(
      onRefresh: () async {
        _refreshSoldOut();
        await _load();
      },
      child: GridView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 190, mainAxisExtent: 210, crossAxisSpacing: 12, mainAxisSpacing: 12),
        itemCount: _items.length + (_more ? 1 : 0),
        itemBuilder: (_, i) {
          if (i >= _items.length) return const Center(child: CircularProgressIndicator());
          final p = _items[i];
          return _ProductTile(product: p, out: _out.contains(p.id), inCart: _inCart(p.id), onTap: () => _tap(p));
        },
      ),
    );
  }

  Widget _cart(AppState app, ColorScheme c) {
    final tables = _tablesOn(app);
    final unsent = _order == null ? _lines.isNotEmpty : _lines.any((l) => l.quantity != l.sent) || _lines.length != (_order!['items'] as List).length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _place,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_lines.isNotEmpty || _table != null || _order != null)
                IconButton(
                  tooltip: tr('طلب جديد'),
                  onPressed: () async {
                    if (await _confirmDiscard()) _newOrder();
                  },
                  icon: const Icon(Icons.add_box_outlined),
                ),
            ],
          ),
        ),
        if (_order == null && _table == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                // ثلاثة أنواع فأكثر لا تتسع بأيقوناتها في عمود السلة، فيبقى الاسم كاملًا بلا أيقونة، ويصغر خطه إن ضاق
                style: SegmentedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6)),
                segments: [
                  // بترتيب الويب، وما يتيحه الفرع فقط
                  for (final s in _services.keys.where(_allowed.contains))
                    ButtonSegment(
                      value: s,
                      icon: _allowed.where(_services.containsKey).length > 2 ? null : Icon(_serviceIcons[s]),
                      label: FittedBox(fit: BoxFit.scaleDown, child: Text(_services[s]!, maxLines: 1, softWrap: false)),
                    ),
                ],
                selected: {_allowed.contains(_service) ? _service : _firstService},
                onSelectionChanged: (s) => setState(() => _service = s.first),
              ),
            ),
          ),
        if (_order == null && _contact)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: _field(_cName, tr('اسم الزبون'), Icons.person_outline_rounded)),
                    const SizedBox(width: 8),
                    Expanded(child: _field(_cPhone, tr('الجوال'), Icons.phone_outlined, phone: true)),
                  ],
                ),
                if (_service == 'delivery') ...[const SizedBox(height: 8), _field(_cAddress, tr('عنوان التوصيل'), Icons.location_on_outlined)],
              ],
            ),
          ),
        if (_table != null && _order == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Row(
              children: [
                const Icon(Icons.groups_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(trf(':n أشخاص', {'n': _guests ?? 1}))),
                IconButton(onPressed: (_guests ?? 1) > 1 ? () => setState(() => _guests = (_guests ?? 1) - 1) : null, icon: const Icon(Icons.remove_rounded)),
                IconButton(onPressed: () => setState(() => _guests = (_guests ?? 0) + 1), icon: const Icon(Icons.add_rounded)),
              ],
            ),
          ),
        const Divider(height: 12),
        Expanded(
          child: _lines.isEmpty
              ? EmptyState(icon: Icons.restaurant_menu_rounded, title: tr('الطلب فارغ'), subtitle: tr('اضغط على الأصناف لإضافتها.'))
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  itemCount: _lines.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) => _cartLine(_lines[i], i, c),
                ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.outlineVariant)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Text(trf(':n صنف', {'n': qty(_count)}), style: TextStyle(color: c.onSurfaceVariant)),
                  const Spacer(),
                  Text(money(_total), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                ],
              ),
              const SizedBox(height: 10),
              // الطاولات: الإرسال للمطبخ قبل الدفع في سطر مستقل فوق «الدفع»
              if (tables && (_table != null || _order != null)) ...[
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy || !unsent ? null : _sendToKitchen,
                  icon: const Icon(Icons.soup_kitchen_outlined),
                  label: Text(tr('إرسال للمطبخ')),
                ),
                const SizedBox(height: 8),
              ],
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                onPressed: _busy || _lines.isEmpty || !app.canSell ? null : _pay,
                icon: const Icon(Icons.payments_outlined),
                label: Text(tr('الدفع')),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _field(TextEditingController ctl, String label, IconData icon, {bool phone = false}) => TextField(
        controller: ctl,
        keyboardType: phone ? TextInputType.phone : TextInputType.text,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(isDense: true, labelText: label, prefixIcon: Icon(icon, size: 20), border: const OutlineInputBorder()),
      );

  Widget _cartLine(OrderLine l, int i, ColorScheme c) {
    final locked = l.sent > 0 && l.quantity <= l.sent && _order != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                if (l.mods.isNotEmpty) Text(l.modsLabel, style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
                if (l.note.isNotEmpty) Text(trf('ملاحظة: :v', {'v': l.note}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
                if (_order != null && l.sent > 0) Text(l.quantity == l.sent ? tr('في المطبخ') : trf('في المطبخ :q', {'q': qty(l.sent)}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                if (_order != null && l.sent == 0)
                  Text(
                    tr('جديد'),
                    style: TextStyle(color: c.primary, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                Text(money(l.total), style: const TextStyle(fontWeight: FontWeight.w600)),
              ],
            ),
          ),
          _Stepper(value: l.quantity, onMinus: () => setState(() => l.quantity > 1 ? l.quantity-- : _lines.removeAt(i)), onPlus: () => setState(() => l.quantity++)),
          PopupMenuButton<String>(
            onSelected: (v) => v == 'note' ? _editNote(l) : setState(() => _lines.removeAt(i)),
            itemBuilder: (_) => [if (!locked) PopupMenuItem(value: 'note', child: Text(tr('ملاحظة للمطبخ'))), PopupMenuItem(value: 'remove', child: Text(tr('حذف')))],
          ),
        ],
      ),
    );
  }
}

/// بطاقة الصنف: صورة كبيرة للمس، والاسم والسعر، وعدد ما في السلة، و«نفد» معطّلة
class _ProductTile extends StatelessWidget {
  const _ProductTile({required this.product, required this.out, required this.inCart, required this.onTap});

  final Product product;
  final bool out;
  final double inCart;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final p = product;
    final g = p.group;
    final price = g != null && g.priceMax > g.priceMin ? trf('يبدأ من :v', {'v': money(g.priceMin)}) : money(g?.priceMin ?? p.price);
    final name = g?.name ?? p.name;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: inCart > 0 ? c.primary : c.outlineVariant, width: inCart > 0 ? 2 : 1),
      ),
      child: InkWell(
        onTap: out ? null : onTap,
        child: Opacity(
          opacity: out ? .45 : 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    p.image != null && p.image!.isNotEmpty
                        ? Container(
                            color: Colors.white,
                            padding: const EdgeInsets.all(6),
                            child: Image.network(p.image!, fit: BoxFit.contain, errorBuilder: (_, _, _) => _initial(name, c)),
                          )
                        : _initial(name, c),
                    if (inCart > 0)
                      PositionedDirectional(
                        top: 8,
                        end: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(20)),
                          child: Text(
                            qty(inCart),
                            style: TextStyle(color: c.onPrimary, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    if (out)
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: c.surface,
                            border: Border.all(color: c.outline),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(tr('نفد'), style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, height: 1.25),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            price,
                            style: TextStyle(color: c.onSurfaceVariant, fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (g != null || p.modifiers.isNotEmpty) Icon(Icons.tune_rounded, size: 16, color: c.onSurfaceVariant),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _initial(String name, ColorScheme c) => Container(
    color: c.surfaceContainerHighest,
    alignment: Alignment.center,
    child: Text(
      name.isEmpty ? '?' : name.characters.first,
      style: TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: c.onSurfaceVariant),
    ),
  );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.onMinus, required this.onPlus});

  final double value;
  final VoidCallback onMinus, onPlus;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton.outlined(visualDensity: VisualDensity.compact, onPressed: onMinus, icon: const Icon(Icons.remove_rounded, size: 18)),
      SizedBox(
        width: 34,
        child: Text(
          qty(value),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
      ),
      IconButton.outlined(visualDensity: VisualDensity.compact, onPressed: onPlus, icon: const Icon(Icons.add_rounded, size: 18)),
    ],
  );
}

/// إعداد الجهاز: هل في المحل طاولات؟
class _SetupDialog extends StatefulWidget {
  const _SetupDialog({this.current});

  final bool? current;

  @override
  State<_SetupDialog> createState() => _SetupDialogState();
}

class _SetupDialogState extends State<_SetupDialog> {
  late bool? _tables = widget.current;

  @override
  Widget build(BuildContext context) {
    Widget option(bool v, IconData icon, String title, String sub) {
      final c = Theme.of(context).colorScheme;
      final on = _tables == v;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => _tables = v),
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: on ? c.primary : c.outlineVariant, width: on ? 2 : 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 36),
                const SizedBox(height: 10),
                Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(sub, style: TextStyle(color: c.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      );
    }

    return AlertDialog(
      title: Text(tr('إعداد الكاشير على هذا الجهاز')),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('هل يخدم المحل زبائنه على طاولات؟')),
            const SizedBox(height: 14),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  option(false, Icons.local_cafe_outlined, tr('بدون طاولات'), tr('سفري ومحلي برقم الطلب، والدفع عند الطلب. مناسب للمقاهي والاستلام السريع.')),
                  const SizedBox(width: 12),
                  option(true, Icons.table_restaurant_outlined, tr('مع طاولات'), tr('الصالة بطاولاتها، والطلب على طاولة يُرسل للمطبخ ويُدفع عند المغادرة.')),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.current != null) TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء'))),
        FilledButton(onPressed: _tables == null ? null : () => Navigator.pop(context, _tables), child: Text(tr('حفظ'))),
      ],
    );
  }
}

class _TablePick {
  _TablePick({this.table, this.order});

  final Map<String, dynamic>? table, order;
}

/// الصالة: الطاولات الفارغة تُفتح بعدد الأشخاص، والمشغولة تُحمّل بطلبها، والطلبات المفتوحة بلا طاولة (سفري محفوظ) أسفلها
class _TablesDialog extends StatefulWidget {
  const _TablesDialog({required this.registerId});

  final int registerId;

  @override
  State<_TablesDialog> createState() => _TablesDialogState();
}

class _TablesDialogState extends State<_TablesDialog> {
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    context
        .read<AppState>()
        .api
        .restaurant(widget.registerId)
        .then(
          (d) {
            if (mounted) setState(() => _data = d);
          },
          onError: (e) {
            if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final d = _data;
    final tables = ((d?['tables'] ?? []) as List).cast<Map<String, dynamic>>();
    final orders = ((d?['orders'] ?? []) as List).cast<Map<String, dynamic>>();
    final others = orders.where((o) => o['table_id'] == null).toList();
    // الطاولات مجمّعة بالطابق والقسم كما يرسلها الخادم
    final areas = <String, List<Map<String, dynamic>>>{};
    for (final t in tables) {
      areas.putIfAbsent([t['floor'], t['area']].where((v) => v != null && '$v'.isNotEmpty).join(' · '), () => []).add(t);
    }
    return Dialog(
      insetPadding: const EdgeInsets.all(28),
      child: SizedBox(
        width: 900,
        height: MediaQuery.sizeOf(context).height * .8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(tr('الطاولات'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Expanded(
              child: _error != null
                  ? Padding(padding: const EdgeInsets.all(20), child: ErrorBox(_error!))
                  : d == null
                  ? const Center(child: CircularProgressIndicator())
                  : tables.isEmpty && others.isEmpty
                  ? EmptyState(icon: Icons.table_restaurant_outlined, title: tr('لا توجد طاولات في هذا الفرع'), subtitle: tr('يضيفها المدير من الإعدادات ← الطاولات.'))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                      children: [
                        for (final e in areas.entries) ...[
                          if (e.key.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 10, bottom: 8),
                              child: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          Wrap(spacing: 10, runSpacing: 10, children: [for (final t in e.value) _tableTile(t, orders.where((o) => o['id'] == t['order_id']).firstOrNull, c)]),
                        ],
                        if (others.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 18, bottom: 6),
                            child: Text(tr('طلبات مفتوحة بلا طاولة'), style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          for (final o in others)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text('#${o['number']} · ${o['service_label']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(o['party'] != null ? '${o['party']}' : tr('بدون عميل')),
                              trailing: Text(money(_d(o['total'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                              onTap: () => Navigator.pop(context, _TablePick(order: o)),
                            ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tableTile(Map<String, dynamic> t, Map<String, dynamic>? order, ColorScheme c) {
    final busy = order != null;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.pop(context, busy ? _TablePick(order: order) : _TablePick(table: t)),
      child: Container(
        width: 120,
        height: 92,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: busy ? c.primary : null,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: busy ? c.primary : c.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${t['name']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w800, color: busy ? c.onPrimary : null),
            ),
            const Spacer(),
            Text(
              busy ? '#${order['number']} · ${money(_d(order['total']))}' : trf(':n مقاعد', {'n': (t['seats'] as num?)?.toInt() ?? 0}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: busy ? c.onPrimary : c.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// الدفع: الإجمالي من الخادم، ثم نقد (بالمبلغ المستلم والباقي) أو شبكة أو تقسيم بينهما
class _PayDialog extends StatefulWidget {
  const _PayDialog({required this.registerId, required this.items, required this.restaurant, required this.place, required this.estimate});

  final int registerId;
  final List<Map<String, dynamic>> items;
  final Map<String, dynamic> restaurant;
  final String place;

  /// إجمالي السلة بأسعار القائمة: يُستخدم دون اتصال بدل إجمالي الخادم
  final double estimate;

  @override
  State<_PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends State<_PayDialog> {
  double? _total;
  List<Map<String, dynamic>> _terminals = [];
  int? _terminal;
  String? _error;
  String _method = 'cash';
  bool _sending = false, _offline = false;
  final _received = TextEditingController();
  final _cashPart = TextEditingController();
  final _uuid = AppState.newUuid();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _received.dispose();
    _cashPart.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final t = await context.read<AppState>().api.saleTotal({'cash_register_id': widget.registerId, 'items': widget.items});
      if (!mounted) return;
      setState(() {
        _total = _d(t['total']);
        _terminals = ((t['terminals'] ?? []) as List).cast<Map<String, dynamic>>();
        _terminal = _terminals.length == 1 ? _terminals.first['id'] as int : null;
        _offline = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      // دون اتصال: الدفع نقدًا بإجمالي القائمة، ويُحفظ البيع على الجهاز حتى يعود الاتصال
      setState(() {
        if (!e.offline) {
          _error = e.message;
          return;
        }
        _total = widget.estimate;
        _terminals = [];
        _method = 'cash';
        _offline = true;
      });
    }
  }

  static double _num(TextEditingController c) => double.tryParse(c.text.trim().replaceAll(',', '.')) ?? 0;

  double get _paid => _received.text.trim().isEmpty ? (_total ?? 0) : _num(_received);

  /// مبالغ سريعة: المبلغ نفسه ثم أقرب الفئات الأعلى منه
  List<double> get _quick {
    final t = _total ?? 0;
    final out = <double>{t};
    for (final step in [5.0, 10.0, 50.0, 100.0, 500.0]) {
      final v = (t / step).ceil() * step;
      if (v > t) out.add(v);
    }
    return out.take(5).toList();
  }

  Future<void> _confirm() async {
    final total = _total!;
    List<Map<String, dynamic>> payments;
    switch (_method) {
      case 'cash':
        if (_paid + 0.009 < total) return toast(context, tr('المبلغ المستلم أقل من الإجمالي.'));
        payments = [
          {'method': 'cash', 'amount': _paid},
        ];
      case 'card':
        if (_terminal == null) return toast(context, tr('اختر جهاز الشبكة.'));
        payments = [
          {'method': 'card', 'amount': total, 'payment_terminal_id': _terminal},
        ];
      default:
        final cash = _num(_cashPart);
        if (cash <= 0 || cash >= total) return toast(context, tr('اكتب المبلغ النقدي، والباقي يُدفع بالشبكة.'));
        if (_terminal == null) return toast(context, tr('اختر جهاز الشبكة.'));
        payments = [
          {'method': 'cash', 'amount': cash},
          {'method': 'card', 'amount': double.parse((total - cash).toStringAsFixed(2)), 'payment_terminal_id': _terminal},
        ];
    }
    setState(() => _sending = true);
    final app = context.read<AppState>();
    final sale = {'cash_register_id': widget.registerId, 'client_uuid': _uuid, 'items': widget.items, 'restaurant': widget.restaurant, 'payments': payments};
    try {
      final r = await app.api.sell(sale);
      if (mounted) Navigator.pop(context, r);
    } on ApiException catch (e) {
      if (e.offline) {
        // انقطع الاتصال: يُحفظ البيع بوقته ويُرسل عند عودته (المعرّف نفسه لا يكرر الفاتورة إن كان قد وصل)
        await app.offlineSales.add({...sale, 'offline_at': DateTime.now().toUtc().toIso8601String()}, total);
        final change = payments.first['method'] == 'cash' ? (_d(payments.first['amount']) - total).clamp(0, double.infinity) : 0;
        if (mounted) Navigator.pop(context, {'offline': true, 'total': total, 'change_due': change});
        return;
      }
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final total = _total;
    final card = _terminals.isNotEmpty;
    final change = _method == 'cash' && total != null ? (_paid - total).clamp(0, double.infinity).toDouble() : 0.0;
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(trf('الدفع · :p', {'p': widget.place}))),
          IconButton(onPressed: _sending ? null : () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
        ],
      ),
      content: SizedBox(
        width: 620,
        child: _error != null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ErrorBox(_error!),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: Text(tr('إعادة المحاولة'))),
                ],
              )
            : total == null
            ? const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()))
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr('الإجمالي'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.onSurfaceVariant),
                    ),
                    Text(
                      money(total),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 14),
                    SegmentedButton<String>(
                      segments: [
                        ButtonSegment(value: 'cash', icon: const Icon(Icons.payments_outlined), label: Text(tr('نقد'))),
                        ButtonSegment(value: 'card', enabled: card, icon: const Icon(Icons.credit_card_rounded), label: Text(tr('شبكة'))),
                        ButtonSegment(value: 'split', enabled: card, icon: const Icon(Icons.call_split_rounded), label: Text(tr('تقسيم'))),
                      ],
                      selected: {_method},
                      onSelectionChanged: (s) => setState(() => _method = s.first),
                    ),
                    if (_offline)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            const Icon(Icons.cloud_off_rounded, size: 20),
                            const SizedBox(width: 8),
                            Expanded(child: Text(tr('لا يوجد اتصال: الإجمالي بأسعار القائمة، ويُحفظ البيع على الجهاز ويُرسل عند عودة الاتصال.'))),
                          ],
                        ),
                      ),
                    if (!card && !_offline)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(tr('لا يوجد جهاز شبكة في هذا الفرع، فالدفع نقدًا.'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                      ),
                    const SizedBox(height: 16),
                    if (_method == 'cash') ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final v in _quick)
                            ChoiceChip(
                              label: Text(v == total ? tr('المبلغ نفسه') : money(v), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                              selected: (_paid - v).abs() < .005,
                              showCheckmark: false,
                              onSelected: (_) => setState(() => _received.text = v == total ? '' : v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2)),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _received,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(labelText: tr('المبلغ المستلم'), hintText: total.toStringAsFixed(2)),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Text(tr('الباقي للعميل'), style: TextStyle(color: c.onSurfaceVariant)),
                          const Spacer(),
                          Text(money(change), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ],
                    if (_method == 'split') ...[
                      TextField(
                        controller: _cashPart,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(labelText: tr('المبلغ النقدي')),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Text(tr('بالشبكة'), style: TextStyle(color: c.onSurfaceVariant)),
                          const Spacer(),
                          Text(money((total - _num(_cashPart)).clamp(0, total).toDouble()), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ],
                    if (_method != 'cash' && _terminals.length > 1) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int>(
                        initialValue: _terminal,
                        decoration: InputDecoration(labelText: tr('جهاز الشبكة')),
                        items: [for (final t in _terminals) DropdownMenuItem(value: t['id'] as int, child: Text('${t['name']}'))],
                        onChanged: (v) => setState(() => _terminal = v),
                      ),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(58),
              textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            onPressed: total == null || _sending ? null : _confirm,
            icon: _sending ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded),
            label: Text(tr('تأكيد الدفع')),
          ),
        ),
      ],
    );
  }
}

/// بعد الدفع: رقم الطلب كبيرًا للنداء، والباقي، وطباعة الإيصال وتذكرة المطبخ (تلقائيًا إن كانت الطابعة مضبوطة)
class _DoneDialog extends StatefulWidget {
  const _DoneDialog({required this.sale, required this.onKitchen});

  final Map<String, dynamic> sale;
  final Future<void> Function() onKitchen;

  @override
  State<_DoneDialog> createState() => _DoneDialogState();
}

class _DoneDialogState extends State<_DoneDialog> {
  bool _printed = false;

  @override
  void initState() {
    super.initState();
    final printer = context.read<AppState>().printer;
    if (widget.sale['offline'] != true && printer.ready && printer.autoPrint) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _print();
        await widget.onKitchen();
      });
    }
  }

  Future<void> _print() async {
    final app = context.read<AppState>();
    final s = widget.sale;
    final ok = await printWithFeedback(
      context,
      () => _printed ? app.printOnDevice('invoice', '${s['key']}', reprint: true) : app.printOnDevice('invoice', '${s['key']}', link: (s['print'] as Map?)?.cast<String, dynamic>()),
    );
    if (ok && mounted) setState(() => _printed = true);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final s = widget.sale;
    final r = (s['restaurant'] as Map?)?.cast<String, dynamic>();
    final change = _d(s['change_due']);
    final printer = context.watch<AppState>().printer;
    final offline = s['offline'] == true;
    return AlertDialog(
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(offline ? Icons.cloud_off_rounded : Icons.check_circle_rounded, size: 56, color: c.primary),
            const SizedBox(height: 8),
            if (offline) ...[
              Text(tr('حُفظ البيع على الجهاز'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              Text(
                tr('يُرسل إلى الخادم والمطبخ عند عودة الاتصال، ويأخذ رقم طلب وفاتورة حينها.'),
                textAlign: TextAlign.center,
                style: TextStyle(color: c.onSurfaceVariant),
              ),
            ],
            if (r?['number'] != null) ...[
              Text(tr('رقم الطلب'), style: TextStyle(color: c.onSurfaceVariant)),
              Text('${r!['number']}', style: const TextStyle(fontSize: 64, fontWeight: FontWeight.w900, height: 1.1)),
            ],
            if (!offline) ...[
              Text(money(_d(s['total'])), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(
                '${s['number']}',
                textDirection: TextDirection.ltr,
                style: TextStyle(color: c.onSurfaceVariant),
              ),
            ],
            if (change > 0) ...[
              const SizedBox(height: 14),
              Text(tr('الباقي للعميل'), style: TextStyle(color: c.onSurfaceVariant)),
              Text(money(change), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900)),
            ],
          ],
        ),
      ),
      actions: [
        if (printer.available && !offline) OutlinedButton.icon(onPressed: _print, icon: const Icon(Icons.print_outlined), label: Text(_printed ? tr('إعادة الطباعة') : tr('طباعة الإيصال'))),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('طلب جديد'))),
      ],
    );
  }
}

/// قفل الكاشير اللوحي: يدخل الموظف رمزه السريع (رمز الموافقة) فيصير هو المستخدم على الجهاز بالصندوق نفسه
class TabletLockView extends StatefulWidget {
  const TabletLockView({super.key});

  @override
  State<TabletLockView> createState() => _TabletLockViewState();
}

class _TabletLockViewState extends State<TabletLockView> {
  String _pin = '';
  String? _error;
  bool _busy = false;

  void _press(String k) {
    if (_busy) return;
    if (k == 'ok') {
      _submit();
      return;
    }
    setState(() {
      _error = null;
      if (k == 'del') {
        _pin = _pin.isEmpty ? '' : _pin.substring(0, _pin.length - 1);
      } else if (_pin.length < 6) {
        _pin += k;
      }
    });
  }

  Future<void> _submit() async {
    if (_pin.length < 4) return setState(() => _error = tr('الرمز من 4 إلى 6 أرقام.'));
    setState(() => _busy = true);
    try {
      await context.read<AppState>().unlockTablet(_pin);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _pin = '';
        });
      }
    }
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('الخروج من الحساب على هذا الجهاز؟')),
        content: Text(tr('يحتاج الدخول بعدها إلى البريد أو الجوال وكلمة المرور.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('خروج'))),
        ],
      ),
    );
    if (ok == true && mounted) await context.read<AppState>().logout();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final app = context.watch<AppState>();
    Widget key(String k) => Padding(
      padding: const EdgeInsets.all(6),
      child: SizedBox(
        width: 84,
        height: 64,
        child: k == 'ok'
            ? FilledButton(
                onPressed: _busy ? null : () => _press(k),
                child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.arrow_forward_rounded),
              )
            : OutlinedButton(
                onPressed: () => _press(k),
                child: k == 'del' ? const Icon(Icons.backspace_outlined) : Text(k, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              ),
      ),
    );
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const BrandMark(size: 56),
                const SizedBox(height: 14),
                Text(tr('أدخل رمزك للمتابعة'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(app.register?.name ?? '', style: TextStyle(color: c.onSurfaceVariant)),
                const SizedBox(height: 18),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 6; i++)
                      Container(
                        width: 16,
                        height: 16,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < _pin.length ? c.primary : null,
                          border: Border.all(color: i < 4 || i < _pin.length ? c.primary : c.outlineVariant, width: 2),
                        ),
                      ),
                  ],
                ),
                SizedBox(
                  height: 34,
                  child: Center(
                    child: Text(_error ?? '', style: TextStyle(color: c.error)),
                  ),
                ),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Column(
                    children: [
                      for (final row in const [
                        ['1', '2', '3'],
                        ['4', '5', '6'],
                        ['7', '8', '9'],
                        ['del', '0', 'ok'],
                      ])
                        Row(mainAxisSize: MainAxisSize.min, children: [for (final k in row) key(k)]),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(onPressed: _logout, child: Text(tr('الخروج من الحساب'))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
