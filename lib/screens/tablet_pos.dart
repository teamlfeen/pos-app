import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../adaptive.dart';
import '../api.dart';
import '../l10n.dart';
import '../nearpay.dart';
import '../models.dart';
import '../state.dart';
import '../numbers.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart' show printWithFeedback;
import 'devices.dart';
import 'pos_invoices.dart';
import 'pos_parts.dart';
import 'printer_settings.dart';
import 'registers.dart' show pickRegister;
import 'shift.dart';
import 'softpos.dart';
import 'tables.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);

/// شاشة البيع لوضع المطعم والمقهى (TAS-3624، وبمستوى نقطة البيع في الويب TAS-3695) على التابلت والجوال.
/// الشريط: شعار المنشأة وفرعها وصندوقها ووقت الوردية، وتبويبات الفواتير المفتوحة و«+ فاتورة»، و«الطلبات» (الطاولات والطلبات المفتوحة والمعلقة)، و«العمليات».
/// التصنيفات عمود جانبي أو صف أعلى الأصناف حسب إعداد الصندوق، والسلة ثابتة على الجانب: نوع الطلب، والعميل (بحث أو إضافة) وعنوانه من عناوينه المحفوظة أو من الخريطة،
/// والأصناف، ثم مسح وتعليق والمعلقة، و«إرسال للمطبخ» و«الدفع» (نقد، شبكة، تحويل، آجل، تقسيم)، و«إصدار مباشر نقدًا».
/// على الجوال: الأصناف بالشاشة كلها، وشريط سفلي بالإجمالي يفتح السلة.
class TabletPosScreen extends StatefulWidget {
  const TabletPosScreen({super.key});

  @override
  State<TabletPosScreen> createState() => _TabletPosScreenState();
}

class _TabletPosScreenState extends State<TabletPosScreen> {
  List<Category> _categories = [];
  List<Product> _items = [];

  /// شريط «الأكثر استخدامًا» كما في الويب: المثبتة ثم الأكثر مبيعًا في فرع الصندوق
  List<Product> _favs = [];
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

  /// الطلبات المفتوحة في الفرع (عدّاد «الطلبات»)
  int _openOrders = 0;

  /// طرق الجلوس المفعّلة في الفرع (TAS-3703): طاولات أو جلسات أو غرف، منظمة أو بإدخال حر
  List<Map<String, dynamic>> _seating = const [];

  // ── الفواتير المفتوحة (تبويبات) والمعلقة ──
  static const _maxTabs = 8;
  final List<PosTicket> _tabs = [];
  int _cur = 0;
  List<PosTicket> _parked = [];
  PosTicket get _t => _tabs[_cur];
  List<OrderLine> get _lines => _t.lines;
  String get _service => _t.service;

  /// آخر فاتورة صدرت من هذا الجهاز (طباعة آخر فاتورة)
  Map<String, dynamic>? _lastSale;

  /// الجوال والاسم والعنوان والعلامة المميزة للفاتورة الحالية
  final _cName = TextEditingController(), _cPhone = TextEditingController(), _cAddress = TextEditingController(), _cMark = TextEditingController();
  bool _binding = false;

  /// عناوين عميل الفاتورة الحالية، والعميل المسجل بالجوال المكتوب (يُقترح اختياره)
  List<SavedAddress>? _addresses;
  int? _addressesFor;
  Customer? _phoneMatch;

  /// قائمة عناوين العميل مفتوحة كلها (وإلا يظهر المختار وحده)، وحقلا الجوال والاسم ظاهران مع عميل مختار
  bool _allAddresses = false, _editContact = false;
  Timer? _phoneT, _saveT;

  /// الجوال: السلة مفتوحة بالشاشة كلها
  bool _cartOpen = false;

  /// أنواع الطلب المتاحة في فرع الصندوق كما في الويب
  List<String> get _allowed => context.read<AppState>().register?.services ?? const ['takeaway', 'dine_in'];

  /// الطاولات لفرع يقدّم «محلي» (المطبخ السحابي بلا صالة فلا يُسأل عنها)
  bool get _dineIn => _allowed.contains('dine_in');
  bool _tablesOn(AppState app) => _dineIn && (app.tabletTables ?? false);
  String get _firstService => _allowed.contains('takeaway') ? 'takeaway' : _allowed.first;
  bool get _contact => _service == 'pickup' || _service == 'delivery';

  Map<String, dynamic>? get _delivery {
    if (!_contact) return null;
    final t = _t;
    final d = <String, dynamic>{
      'name': t.name.trim(),
      'phone': t.phone.trim(),
      if (t.service == 'delivery') ...{'address': t.address.trim(), 'landmark': t.landmark.trim(), 'lat': t.lat, 'lng': t.lng},
      if (t.service == 'pickup') 'time': t.time,
    }..removeWhere((_, v) => v == null || (v is String && v.isEmpty));
    return d.isEmpty ? null : d;
  }

  /// رسالة إن نقصت بيانات النوع المختار (يرفضها الخادم أيضًا). جوال العميل المختار وعنوانه يكملهما الخادم من ملفه
  String? get _missing {
    if (_t.order != null || !_contact) return null;
    final c = _t.customer;
    if (_service == 'pickup' && _t.phone.trim().isEmpty && (c?.phone ?? '').isEmpty) return tr('اختر عميلًا بجوال لطلب الاستلام.');
    if (_service == 'delivery' && _t.address.trim().isEmpty && _t.phone.trim().isEmpty && c == null && _t.lat == null) return tr('اختر العميل أو اكتب عنوان التوصيل.');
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

  /// كل تغيير في الفواتير يُحفظ على الجهاز (بعد لحظة)، فلا تضيع التبويبات والمعلقة بإغلاق التطبيق
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _saveT?.cancel();
    _saveT = Timer(const Duration(milliseconds: 400), _persist);
  }

  /// مرجع الحالة للحفظ عند الإغلاق (dispose لا يقرأ من الشجرة)
  AppState? _app;

  void _persist() {
    final id = _registerId, app = _app;
    if (id == null || app == null || _tabs.isEmpty) return;
    // الطلب المحفوظ على الخادم لا يُنسخ: يُفتح من «الطلبات» بأحدث نسخة
    app.cache('pos-tabs:$id', {
      'cur': _cur,
      'tabs': [for (final t in _tabs) t.order == null ? t.toJson() : PosTicket(t.service).toJson()],
    });
    app.cache('pos-parked:$id', {
      'list': [for (final t in _parked) t.toJson()],
    });
    if (_lastSale != null) app.cache('pos-last:$id', _lastSale!);
  }

  void _restore(int id) {
    final app = context.read<AppState>();
    final saved = app.cached('pos-tabs:$id');
    _tabs
      ..clear()
      ..addAll([for (final j in (saved?['tabs'] as List? ?? const [])) PosTicket.fromJson((j as Map).cast<String, dynamic>())]);
    for (final t in _tabs) {
      if (!_allowed.contains(t.service)) t.service = _firstService;
    }
    if (_tabs.isEmpty) _tabs.add(PosTicket(_firstService));
    _cur = ((saved?['cur'] as num?)?.toInt() ?? 0).clamp(0, _tabs.length - 1);
    _parked = [for (final j in (app.cached('pos-parked:$id')?['list'] as List? ?? const [])) PosTicket.fromJson((j as Map).cast<String, dynamic>())];
    _lastSale = app.cached('pos-last:$id');
    _bind();
  }

  /// حقول الفاتورة الحالية من بياناتها (عند تبديل التبويب أو استرجاع معلقة)
  void _bind() {
    _binding = true;
    _cName.text = _t.name;
    _cPhone.text = _t.phone;
    _cAddress.text = _t.address;
    _cMark.text = _t.landmark;
    _binding = false;
    _phoneMatch = null;
    _allAddresses = false;
    _editContact = false;
    if (_t.customer?.id != _addressesFor) {
      _addresses = null;
      _addressesFor = null;
      _loadAddresses();
    }
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_more && !_loading && _scroll.position.extentAfter < 400) _load(next: true);
    });
    _cName.addListener(() => _binding || _tabs.isEmpty ? null : _t.name = _cName.text);
    _cAddress.addListener(() {
      if (_binding || _tabs.isEmpty) return;
      // عنوان كُتب يدويًا بعد اختيار عنوان محفوظ: لم يعد ذلك العنوان
      if (_t.addressId != null && _cAddress.text != _t.address) _t.addressId = null;
      _t.address = _cAddress.text;
    });
    _cMark.addListener(() => _binding || _tabs.isEmpty ? null : _t.landmark = _cMark.text);
    _cPhone.addListener(() {
      if (_binding || _tabs.isEmpty) return;
      _t.phone = _cPhone.text;
      _lookupPhone();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _askSetup());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = context.watch<AppState>();
    final id = _app!.register?.id;
    if (id != _registerId) {
      if (_registerId != null) _persist();
      _registerId = id;
      if (id != null) {
        _restore(id);
        _start(id);
      }
    }
  }

  @override
  void dispose() {
    _idle?.cancel();
    _debounce?.cancel();
    _phoneT?.cancel();
    _saveT?.cancel();
    _castT?.cancel();
    _persist();
    for (final c in [_search, _cName, _cPhone, _cAddress, _cMark]) {
      c.dispose();
    }
    _scroll.dispose();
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
    _refreshRestaurant();
    _load();
    _loadFavorites(id);
    _screenCheck();
  }

  // ── شاشة العميل (TAS-3715): السلة وإجماليها تُرسل إلى الشاشات المربوطة بالصندوق كما في نقطة البيع بالويب، و«شكرًا» بعد الدفع ──
  bool _screens = false;
  Timer? _castT;
  String _castSig = '';

  /// هل للصندوق شاشة عميل مربوطة؟ عند الفتح وبعد «الأجهزة والربط»
  Future<void> _screenCheck() async {
    final app = context.read<AppState>();
    final id = app.register?.id;
    if (id == null) return;
    try {
      final r = await app.api.get('/pos/screens', {'register': id});
      _screens = (r['screens'] as List? ?? const []).isNotEmpty;
      _castSig = '';
      if (_screens && mounted) setState(() {});
    } on ApiException {
      // دون اتصال: لا شاشة تُحدَّث
    }
  }

  /// حالة السلة كما تعرضها شاشة العميل (pos-display): الأسطر والصافي والضريبة والإجمالي والعميل
  Map<String, dynamic> _screenState() {
    final incl = context.read<AppState>().pricesIncludeVat;
    var vat = 0.0, total = 0.0, save = 0.0;
    for (final l in _lines) {
      final r = l.product?.vatRate ?? 15;
      final v = incl ? l.total * r / (100 + r) : l.total * r / 100;
      vat += v;
      total += incl ? l.total : l.total + v;
      save += l.discount;
    }
    final party = _t.customer?.name ?? '';
    return {
      'type': 'cart', 'party': party, 'goal': '', 'net': total - vat, 'vat': vat, 'total': total, 'paid': 0, 'rest': total, 'paying': false, 'methods': const [], 'save': save, 'points': null,
      'lines': [
        for (final l in _lines)
          {
            'name': l.mods.isEmpty ? l.name : '${l.name} (${l.modsLabel})',
            'unit': l.product?.unit ?? '',
            'qty': l.quantity,
            'price': l.quantity == 0 ? l.unitPrice : l.gross / l.quantity,
            'total': l.total,
            'promo': null,
            'save': l.discount,
          },
      ],
    };
  }

  /// يُستدعى مع كل بناء: يرسل السلة إن تغيّرت (بعد 300 مللي ثانية من آخر تغيير)
  void _cast() {
    if (!_screens || _tabs.isEmpty) return;
    final st = _screenState();
    final sig = jsonEncode(st);
    if (sig == _castSig) return;
    _castSig = sig;
    _castT?.cancel();
    _castT = Timer(const Duration(milliseconds: 300), () => _push(st));
  }

  Future<void> _push(Map<String, dynamic> st) async {
    final app = context.read<AppState>();
    final id = app.register?.id;
    if (id == null) return;
    try {
      final r = await app.api.pushScreen(id, st);
      if (r['screens'] == 0) _screens = false;
    } on ApiException {
      _castSig = ''; // يُعاد الإرسال مع التغيير التالي
    }
  }

  /// «شكرًا» برقم الفاتورة وإجماليها والباقي للعميل
  void _castDone(Map<String, dynamic> sale) {
    if (!_screens || sale['offline'] == true) return;
    _castT?.cancel();
    _push({'type': 'done', 'methods': const [], 'number': '${sale['number'] ?? ''}', 'total': _d(sale['total']), 'change': _d(sale['change_due']), 'qr': sale['public_qr']});
  }

  /// أصناف «الأكثر استخدامًا» بترتيب الخادم (تُحفظ على الجهاز لتظهر دون اتصال)
  Future<void> _loadFavorites(int id) async {
    final app = context.read<AppState>();
    final ids = app.register?.favorites ?? const <int>[];
    _favs = [];
    if (ids.isEmpty) return;
    final key = 'favs:$id';
    Map<String, dynamic>? raw;
    try {
      raw = await app.api.productsRaw(registerId: id, ids: ids);
      app.cache(key, raw);
    } on ApiException {
      raw = app.cached(key);
    }
    if (raw == null || !mounted || id != _registerId) return;
    final byId = {for (final p in Api.parseProducts(raw).items) p.id: p};
    setState(() => _favs = [for (final i in ids) ?byId[i]]);
  }

  /// النافد اليوم، وعدد الطلبات المفتوحة في الفرع
  void _refreshRestaurant() {
    final id = _registerId;
    if (id == null) return;
    context.read<AppState>().api.restaurant(id).then((d) {
      if (mounted) {
        setState(() {
          _out = {for (final v in (d['sold_out'] as List? ?? const [])) (v as num).toInt()};
          _openOrders = (d['orders'] as List? ?? const []).length;
          _seating = ((d['seating'] as List?) ?? const []).cast<Map<String, dynamic>>();
        });
      }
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
    if (!tables && _t.table != null) _newOrder();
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

  /// مسح الباركود بالكاميرا: الصنف يُضاف مباشرة (أو نافذة إضافاته)
  Future<void> _scan() async {
    final code = await scanCode(context);
    if (code == null || !mounted || _registerId == null) return;
    try {
      final (p, _) = await context.read<AppState>().api.barcode(code, _registerId!, partyId: _t.customer?.id);
      if (mounted) await _tap(p);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  // ── السلة ──
  double get _total => _t.total;
  double get _count => _t.count;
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
    final note = await editKitchenNote(context, l);
    if (note != null && note != l.note) setState(() => l.note = note);
  }

  /// الفاتورة الحالية تبدأ من جديد (يبقى تبويبها)
  void _newOrder() => setState(() {
    _tabs[_cur] = PosTicket(_firstService);
    _bind();
  });

  /// فاتورة جديدة في تبويب (Alt+N في الويب)، حتى ثمانية
  void _newTab() {
    if (_tabs.length >= _maxTabs) return toast(context, trf('الحد :n فواتير مفتوحة. ادفع إحداها أو علّقها.', {'n': _maxTabs}));
    setState(() {
      _tabs.add(PosTicket(_firstService));
      _cur = _tabs.length - 1;
      _bind();
    });
  }

  void _switchTab(int i) {
    if (i == _cur) return;
    setState(() {
      _cur = i;
      _bind();
    });
  }

  Future<void> _closeTab(int i) async {
    final t = _tabs[i];
    if (t.lines.isNotEmpty && t.order == null && !await _confirm(tr('إغلاق الفاتورة؟'), tr('الأصناف التي لم تُرسل ولم تُدفع ستُحذف.'), tr('إغلاق'))) return;
    setState(() {
      _tabs.removeAt(i);
      if (_tabs.isEmpty) _tabs.add(PosTicket(_firstService));
      if (_cur >= _tabs.length || i < _cur) _cur = (_cur - (i < _cur ? 1 : 0)).clamp(0, _tabs.length - 1);
      _bind();
    });
  }

  Future<bool> _confirm(String title, String body, String ok) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ok)),
          ],
        ),
      ) ==
      true;

  Future<bool> _confirmDiscard() async {
    if (_lines.isEmpty || _t.order != null) return true;
    return _confirm(tr('تفريغ الطلب الحالي؟'), tr('الأصناف التي لم تُرسل ولم تُدفع ستُحذف.'), tr('تفريغ'));
  }

  Future<void> _clear() async {
    if (_t.isBlank) return;
    if (await _confirmDiscard()) _newOrder();
  }

  // ── التعليق ──
  void _park() {
    if (_lines.isEmpty) return toast(context, tr('لا يوجد أصناف لتعليقها'));
    if (_t.order != null) return toast(context, tr('الطلب محفوظ في «الطلبات» ويُفتح منها، فلا يحتاج إلى تعليق.'));
    setState(() {
      _parked.insert(0, _t..parkedAt = DateTime.now());
      _tabs[_cur] = PosTicket(_firstService);
      _bind();
    });
    toast(context, tr('عُلّقت الفاتورة. استرجعها من «المعلقة».'));
  }

  Future<void> _showParked() async {
    final pick = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(tr('الفواتير المعلقة')),
          content: SizedBox(
            width: 520,
            child: _parked.isEmpty
                ? Text(tr('لا توجد فواتير معلقة.'))
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: _parked.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final t = _parked[i];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(_serviceIcons[t.service] ?? Icons.receipt_long_outlined),
                        title: Text(money(t.total), style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text(
                          [
                            _services[t.service],
                            trf(':n صنف', {'n': qty(t.count)}),
                            ?t.customer?.name,
                            _time(t.parkedAt.toIso8601String()),
                          ].whereType<String>().join(' · '),
                          maxLines: 2,
                        ),
                        onTap: () => Navigator.pop(ctx, i),
                        trailing: IconButton(
                          tooltip: tr('حذف'),
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () {
                            setState(() => _parked.removeAt(i));
                            set(() {});
                          },
                        ),
                      );
                    },
                  ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إغلاق')))],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    // المعلقة تُسترجع في الفاتورة الحالية إن كانت فارغة، وإلا في تبويب جديد
    setState(() {
      final t = _parked.removeAt(pick);
      if (!_allowed.contains(t.service)) t.service = _firstService;
      if (_t.isBlank) {
        _tabs[_cur] = t;
      } else if (_tabs.length < _maxTabs) {
        _tabs.add(t);
        _cur = _tabs.length - 1;
      } else {
        _parked.insert(pick, t);
        toast(context, trf('الحد :n فواتير مفتوحة. ادفع إحداها أو علّقها.', {'n': _maxTabs}));
        return;
      }
      _bind();
    });
  }

  // ── العميل والعنوان ──
  void _setService(String s) => setState(() {
    _t.service = s;
    // التوصيل لعميل مختار: عنوانه الافتراضي إن لم يُكتب عنوان
    if (s == 'delivery' && _t.address.trim().isEmpty) _applyDefaultAddress();
  });

  Future<void> _chooseCustomer() async {
    final c = await pickCustomer(context, initialPhone: _t.customer == null ? _cPhone.text.trim() : '');
    if (c != null && mounted) _setCustomer(c);
  }

  void _setCustomer(Customer c) {
    setState(() {
      final prev = _t.customer;
      if (prev != null && prev.id != c.id) _clearCustomerFields(prev);
      _t.customer = c;
      _phoneMatch = null;
      _binding = true;
      if (_cPhone.text.trim().isEmpty && (c.phone ?? '').isNotEmpty) _cPhone.text = _t.phone = c.phone!;
      if (_cName.text.trim().isEmpty) _cName.text = _t.name = c.name;
      _binding = false;
      _addresses = null;
      _addressesFor = null;
    });
    _loadAddresses();
  }

  void _removeCustomer() => setState(() {
    final prev = _t.customer;
    if (prev != null) _clearCustomerFields(prev);
    _t.customer = null;
    _addresses = null;
    _addressesFor = null;
  });

  /// إزالة العميل أو تبديله تمسح ما أُخذ من ملفه (BUG-4673): عنوانه المحفوظ وموقعه، وجواله واسمه إن لم يغيّرهما الكاشير،
  /// فلا ينتقل عنوانه إلى طلب عميل آخر، ويُختار عنوان العميل التالي الافتراضي، وتبدأ نافذة البحث فارغة
  void _clearCustomerFields(Customer c) {
    _binding = true;
    if (_t.addressId != null) {
      _t
        ..addressId = null
        ..address = ''
        ..lat = null
        ..lng = null
        ..zone = null;
      _cAddress.text = '';
    }
    if ((c.phone ?? '').isNotEmpty && _t.phone.trim() == c.phone) _cPhone.text = _t.phone = '';
    if (_t.name.trim() == c.name) _cName.text = _t.name = '';
    _binding = false;
  }

  Future<void> _loadAddresses() async {
    final c = _tabs.isEmpty ? null : _t.customer;
    if (c == null) return;
    try {
      final r = await context.read<AppState>().api.get('/customers/${c.id}/addresses');
      if (!mounted || _t.customer?.id != c.id) return;
      setState(() {
        _addresses = [for (final a in (r['addresses'] as List? ?? const [])) (a as Map).cast<String, dynamic>()];
        _addressesFor = c.id;
        if (_service == 'delivery' && _t.address.trim().isEmpty) _applyDefaultAddress();
      });
    } on ApiException {
      // بلا اتصال: يُكتب العنوان يدويًا، والخادم يكمله من ملف العميل
    }
  }

  void _applyDefaultAddress() {
    final list = _addresses;
    if (list == null || list.isEmpty) return;
    _useAddress(list.firstWhere((a) => a['default'] == true, orElse: () => list.first));
  }

  /// عنوان محفوظ يملأ طلب التوصيل: النص والموقع (فتُحسب منطقة التوصيل منه)، وجواله واسم المستلم إن كانا فارغين
  void _useAddress(SavedAddress a) {
    _binding = true;
    _t
      ..addressId = '${a['id']}'
      ..address = addressText(a)
      ..lat = (a['lat'] as num?)?.toDouble()
      ..lng = (a['lng'] as num?)?.toDouble()
      ..zone = null;
    _cAddress.text = _t.address;
    if (_t.phone.trim().isEmpty && '${a['phone'] ?? ''}'.isNotEmpty) _cPhone.text = _t.phone = '${a['phone']}';
    if (_t.name.trim().isEmpty && '${a['contact'] ?? ''}'.isNotEmpty) _cName.text = _t.name = '${a['contact']}';
    _binding = false;
  }

  Future<void> _newAddress() async {
    final c = _t.customer;
    if (c == null || _registerId == null) return;
    final a = await addCustomerAddress(context, customer: c, registerId: _registerId!, phone: _t.phone);
    if (a == null || !mounted) return;
    setState(() {
      _addresses = [...?_addresses, a];
      _useAddress(a);
    });
  }

  Future<void> _map() async {
    if (_registerId == null) return;
    final p = await pickOnMap(context, registerId: _registerId!, lat: _t.lat, lng: _t.lng);
    if (p == null || !mounted) return;
    setState(() {
      _t
        ..lat = p.lat
        ..lng = p.lng
        ..zone = p.zone
        ..addressId = null;
      // العنوان المجلوب يملأ الحقل إن كان فارغًا، ولا يمسح ما كتبه الكاشير
      if (_cAddress.text.trim().isEmpty && (p.address ?? '').isNotEmpty) _cAddress.text = p.address!;
    });
  }

  /// الجوال المكتوب لعميل مسجل: يُقترح اختياره فيُعبّأ الاسم والعنوان من ملفه
  void _lookupPhone() {
    _phoneT?.cancel();
    final phone = _cPhone.text.replaceAll(RegExp(r'\D'), '');
    if (_t.customer != null || phone.length < 9) {
      if (_phoneMatch != null) setState(() => _phoneMatch = null);
      return;
    }
    _phoneT = Timer(const Duration(milliseconds: 500), () async {
      try {
        final list = await context.read<AppState>().api.customers(phone);
        final tail = phone.substring(phone.length - 9);
        final hit = list.where((p) => (p.phone ?? '').replaceAll(RegExp(r'\D'), '').endsWith(tail)).firstOrNull;
        if (mounted && _t.customer == null) setState(() => _phoneMatch = hit);
      } on ApiException {
        // بلا اتصال: لا اقتراح
      }
    });
  }

  Future<void> _pickTime() async {
    final now = TimeOfDay.now();
    final parts = _t.time.split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: parts.length == 2 ? TimeOfDay(hour: int.tryParse(parts[0]) ?? now.hour, minute: int.tryParse(parts[1]) ?? now.minute) : now,
    );
    if (t != null && mounted) setState(() => _t.time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
  }

  // ── الطاولات والطلبات المفتوحة ──
  Future<void> _openTables() async {
    final id = _registerId;
    if (id == null) return;
    final picked = await showDialog<_TablePick>(
      context: context,
      builder: (_) => _TablesDialog(registerId: id),
    );
    _refreshRestaurant();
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
      _t
        ..order = null
        ..table = t
        ..guests = guests
        ..service = 'dine_in';
    });
  }

  /// طلب محفوظ (طاولة أو سفري مفتوح) يُحمّل في الفاتورة الحالية: يُعدَّل ويُرسل الفرق للمطبخ، أو يُدفع ويُغلق
  void _useOrder(Map<String, dynamic> o) {
    final byId = {for (final p in _items) p.id: p};
    final d = (o['delivery'] as Map?) ?? const {};
    final t = PosTicket('${o['service']}')
      ..order = o
      ..guests = (o['guests'] as num?)?.toInt()
      ..name = '${d['name'] ?? ''}'
      ..phone = '${d['phone'] ?? ''}'
      ..address = '${d['address'] ?? ''}'
      ..landmark = '${d['landmark'] ?? ''}'
      ..time = '${d['time'] ?? ''}'
      ..lat = (d['lat'] as num?)?.toDouble()
      ..lng = (d['lng'] as num?)?.toDouble()
      ..zone = d['zone'] as String?
      ..table = o['table_id'] != null
          ? {'id': o['table_id'], 'name': o['place']}
          : o['seat_label'] != null
          ? {'id': null, 'free': true, 'seat_type': o['seat_type'], 'seat_label': o['seat_label'], 'name': o['place']}
          : null;
    if (o['party_id'] is int) t.customer = Customer(o['party_id'] as int, '${o['party'] ?? ''}', d['phone']?.toString(), null);
    t.lines.addAll(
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
    setState(() {
      _tabs[_cur] = t;
      _bind();
    });
  }

  /// إلغاء الطلب المفتوح المحمّل (ما وصل المطبخ يحتاج صلاحية الموافقة، والخادم يتحقق)
  Future<void> _cancelOrder() async {
    final o = _t.order;
    if (o == null) return;
    if (!await _confirm(trf('إلغاء الطلب #:n؟', {'n': '${o['number']}'}), tr('يُلغى الطلب ويُبلَّغ المطبخ بما وصله منه.'), tr('إلغاء الطلب'))) return;
    if (!mounted) return;
    try {
      await context.read<AppState>().api.cancelRestaurantOrder('${o['key']}', (o['revision'] as num?)?.toInt() ?? 0);
      if (!mounted) return;
      toast(context, trf('أُلغي الطلب #:n.', {'n': '${o['number']}'}));
      _newOrder();
      _refreshRestaurant();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  List<Map<String, dynamic>> get _orderItems => [
    for (final l in _lines) {'product_id': l.productId, 'quantity': l.quantity, if (l.note.isNotEmpty) 'note': l.note, 'modifiers': l.mods.map((m) => m.id).toList()},
  ];

  /// سطور البيع: سطور الطلب ومعها خصم السطر (الطلب المحفوظ والمطبخ بلا خصم، كما في الويب)
  List<Map<String, dynamic>> get _saleItems => [
    for (final (i, item) in _orderItems.indexed) {...item, if (_lines[i].discount > 0) 'discount': double.parse(_lines[i].discount.toStringAsFixed(2))},
  ];

  /// الطلب كما يُغلق بالفاتورة (الخادم يرسل للمطبخ ما لم يصله في المعاملة نفسها)
  Map<String, dynamic> get _restaurant => {
    'service': _service,
    'order_id': ?_t.order?['id'],
    'revision': ?_t.order?['revision'],
    'table_id': ?_t.table?['id'],
    ..._seat,
    'guests': ?_t.guests,
    'delivery': ?_delivery,
    'items': _orderItems,
  };

  /// المكان بالإدخال الحر (جلسة 4): طريقته وما كتبه الكاشير، والوحدة المنظمة برقمها فقط
  Map<String, dynamic> get _seat => _t.table?['free'] == true ? {'seat_type': _t.table!['seat_type'], 'seat_label': _t.table!['seat_label']} : const {};

  /// زر الاختيار بتسمية ما فعّله التاجر: «اختر الطاولة» أو «اختر الجلسة»، و«اختر المكان» لأكثر من طريقة
  String get _pickLabel {
    if (_seating.length > 1) return tr('اختر المكان');
    final s = _seating.firstOrNull;
    const fixed = {'table': 'اختر الطاولة', 'session': 'اختر الجلسة', 'room': 'اختر الغرفة'};
    const names = {'طاولة', 'جلسة', 'غرفة', 'Table', 'Lounge', 'Private room'};
    if (s == null) return tr('اختر الطاولة');
    return names.contains(s['unit']) ? tr(fixed[s['key']] ?? 'اختر الطاولة') : trf('اختر :unit', {'unit': '${s['unit']}'});
  }

  /// نقص بيانات الاستلام أو التوصيل: بلا عميل تُفتح نافذة اختياره مباشرة (كما في الويب)، وإلا رسالة. true = يكمل
  Future<bool> _ensureContact() async {
    if (_missing == null) return true;
    if (_t.customer == null) await _chooseCustomer();
    if (!mounted) return false;
    if (_missing case final m?) {
      toast(context, m);
      return false;
    }
    return true;
  }

  /// إرسال للمطبخ قبل الدفع: يحفظ الطلب (يظهر في «الطلبات» لكل أجهزة الفرع) ويطبع تذاكره على الجهاز إن كانت الطباعة من الجهاز
  Future<void> _sendToKitchen() async {
    if (_lines.isEmpty) return;
    if (!await _ensureContact() || !mounted) return;
    setState(() => _busy = true);
    final app = context.read<AppState>();
    try {
      final o = _t.order;
      final r = await app.api.sendRestaurantOrder({
        'cash_register_id': _registerId,
        'service': _service,
        'table_id': _t.table?['id'],
        ..._seat,
        'guests': _t.guests,
        'party_id': ?_t.customer?.id,
        'delivery': ?_delivery,
        'revision': o?['revision'],
        'items': _orderItems,
      }, key: o?['key'] as String?);
      if (!mounted) return;
      final saved = (r['order'] as Map).cast<String, dynamic>();
      toast(context, saved['held'] == true ? trf('حُفظ الطلب #:n. يصل المطبخ بعد الدفع.', {'n': '${saved['number']}'}) : trf('أُرسل الطلب #:n إلى المطبخ.', {'n': '${saved['number']}'}));
      // الفاتورة تبدأ من جديد قبل الطباعة، فلا تنتظر الشاشة الطابعة
      _newOrder();
      _refreshRestaurant();
      setState(() => _busy = false);
      await _printKitchen(r['ticket_keys'], r['kitchen_print']);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  Future<void> _printKitchen(dynamic keys, dynamic where) async {
    final app = context.read<AppState>();
    // تلقائيًا كإيصال الفاتورة: طابعة الجهاز مضبوطة والطباعة التلقائية مفعّلة (نافذة طباعة النظام لا تُفتح وحدها)
    if (where != 'device' || keys is! List || keys.isEmpty || !app.printer.ready || !app.printer.autoPrint) return;
    for (final k in keys) {
      if (!mounted) return;
      await printWithFeedback(context, () => app.printOnDevice('kitchen', '$k'));
    }
  }

  Future<void> _pay({bool direct = false}) async {
    if (_lines.isEmpty) return;
    if (!await _ensureContact() || !mounted) return;
    final sale = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PayDialog(registerId: _registerId!, items: _saleItems, restaurant: _restaurant, place: _place, estimate: _total, customer: _t.customer, note: _t.note, direct: direct,
          codes: context.read<AppState>().register?.discCodes ?? true),
    );
    if (sale == null || !mounted) return;
    if (sale['offline'] != true) _lastSale = {'key': sale['key'], 'number': sale['number'], 'total': sale['total']};
    _castDone(sale);
    // الفاتورة المدفوعة تُغلق: تبويبها يُحذف إن كانت هناك فواتير أخرى، وإلا يبدأ من جديد
    if (_tabs.length > 1) {
      setState(() {
        _tabs.removeAt(_cur);
        _cur = _cur.clamp(0, _tabs.length - 1);
        _bind();
      });
    } else {
      _newOrder();
    }
    _cartOpen = false;
    _refreshRestaurant();
    await showDialog(
      context: context,
      builder: (_) => _DoneDialog(sale: sale, onKitchen: () => _printKitchen(sale['kitchen_keys'], sale['kitchen_print'])),
    );
  }

  Future<void> _reprintLast() async {
    final s = _lastSale;
    if (s == null) return toast(context, tr('لا توجد فاتورة صدرت من هذا الجهاز بعد.'));
    final app = context.read<AppState>();
    if (!app.printer.available) return toast(context, tr('اضبط الطابعة أولًا من «العمليات» ← إعداد الطابعة.'));
    await printWithFeedback(context, () => app.printOnDevice('invoice', '${s['key']}', reprint: true));
  }

  Future<void> _editInvoiceNote() async {
    final ctrl = TextEditingController(text: _t.note);
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ملاحظة على الفاتورة')),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 500, maxLines: 3, minLines: 1),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(tr('حفظ'))),
        ],
      ),
    );
    ctrl.dispose();
    if (note != null) setState(() => _t.note = note);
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

  static Map<String, String> get _services => {'dine_in': tr('محلي'), 'takeaway': tr('سفري'), 'pickup': trIn('استلام', 'service'), 'delivery': tr('توصيل')};
  static const _serviceIcons = {'dine_in': Icons.local_cafe_outlined, 'takeaway': Icons.takeout_dining_outlined, 'pickup': Icons.storefront_outlined, 'delivery': Icons.delivery_dining_outlined};

  String get _place {
    final o = _t.order;
    if (o != null) return '#${o['number']} · ${o['place'] ?? _services[_service] ?? ''}';
    if (_t.table != null) return '${_t.table!['name']}';
    return _services[_service] ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    _cast();
    if (app.register == null) {
      return Scaffold(
        body: EmptyState(icon: Icons.point_of_sale_outlined, title: tr('اختر الصندوق أولًا'), subtitle: tr('من «حسابي» ← الصندوق.')),
      );
    }
    if (app.tabletLocked) return const TabletLockView();
    if (_tabs.isEmpty) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final size = MediaQuery.sizeOf(context);
    final phone = size.width < 760;
    // التصنيفات عمود جانبي كما في الويب (والأجهزة اللوحية الأفقية)، إلا إذا اختار الصندوق صفًا أعلى الأصناف، أو ضاقت الشاشة
    final catSide = !app.register!.catTop && size.width >= 900 && _categories.isNotEmpty;
    final cartWidth = size.width >= 1500 ? 440.0 : (size.width >= 1200 ? 400.0 : 350.0);
    Widget body;
    if (phone) {
      body = _cartOpen
          ? PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, _) => didPop ? null : setState(() => _cartOpen = false),
              child: Column(
                children: [
                  _phoneCartBar(c),
                  Expanded(child: _cart(app, c)),
                ],
              ),
            )
          : Column(
              children: [
                _header(app, c, compact: true),
                _searchRow(c),
                _categoryStrip(c),
                _favBar(app, c),
                Expanded(child: _grid(c)),
                _phoneTotalBar(app, c),
              ],
            );
    } else {
      body = Column(
        children: [
          _header(app, c),
          Expanded(
            child: Row(
              children: [
                if (catSide) ...[SizedBox(width: size.width >= 1500 ? 190 : (size.width >= 1200 ? 160 : 140), child: _categoryColumn(c)), VerticalDivider(width: 1, color: c.outlineVariant)],
                Expanded(
                  child: Column(
                    children: [
                      _searchRow(c),
                      if (!catSide) _categoryStrip(c),
                      _favBar(app, c),
                      Expanded(child: _grid(c)),
                    ],
                  ),
                ),
                VerticalDivider(width: 1, color: c.outlineVariant),
                SizedBox(width: cartWidth, child: _cart(app, c)),
              ],
            ),
          ),
        ],
      );
    }
    return Listener(
      onPointerDown: (_) => _touch(),
      child: Scaffold(body: SafeArea(child: body)),
    );
  }

  // ── الشريط العلوي ──
  Widget _header(AppState app, ColorScheme c, {bool compact = false}) {
    final r = app.register!;
    final logo = app.user?.logo;
    final since = r.openedAt == null ? null : _time(r.openedAt!.toIso8601String());
    final identity = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // الشعار مرة واحدة (طلب حسن 21/12): في الشريط الجانبي إن ظهر، وإلا في الرأس (الجوال وملء الشاشة)
        if (logo != null && logo.isNotEmpty && (!isWide(context) || app.posFullscreen)) ...[StoreLogo(logo), const SizedBox(width: 10)],
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: compact ? 220 : (MediaQuery.sizeOf(context).width >= 1500 ? 260 : 190)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  app.user?.establishment ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                Text(
                  [r.branch.name, r.name].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final registerChip = ActionChip(
      tooltip: tr('تغيير الصندوق'),
      avatar: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(color: r.isOpen ? Colors.green.shade600 : c.outline, shape: BoxShape.circle),
      ),
      label: Text(since == null ? r.name : '${r.name} · $since', style: const TextStyle(fontWeight: FontWeight.w600)),
      onPressed: () => pickRegister(context),
    );
    final orders = _openOrders + _parked.length;
    final ordersMenu = PopupMenuButton<String>(
      tooltip: tr('الطلبات'),
      onSelected: (v) => v == 'tables' ? _openTables() : _showParked(),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'tables',
          child: ListTile(leading: const Icon(Icons.table_restaurant_outlined), title: Text(_tablesOn(app) ? tr('الطاولات والطلبات') : tr('الطلبات المفتوحة')), trailing: _count0(_openOrders, c)),
        ),
        PopupMenuItem(
          value: 'parked',
          child: ListTile(leading: const Icon(Icons.pause_circle_outline_rounded), title: Text(tr('الفواتير المعلقة')), trailing: _count0(_parked.length, c)),
        ),
      ],
      child: _MenuPill(icon: Icons.receipt_long_outlined, label: compact ? null : tr('الطلبات'), badge: orders),
    );
    final opsMenu = PopupMenuButton<String>(
      tooltip: tr('العمليات'),
      onSelected: (v) {
        if (v.startsWith('z:')) return app.setUiScale(double.parse(v.substring(2)));
        switch (v) {
          case 'invoices':
            Navigator.push(context, MaterialPageRoute(builder: (_) => const PosInvoicesScreen()));
          case 'last':
            _reprintLast();
          case 'sessions':
            // الوردية لا الأجهزة المتصلة (TAS-3705): كان العنصر يفتح SessionsScreen فلا يجد الكاشير الإغلاق
            Navigator.push(context, MaterialPageRoute(builder: (_) => const ShiftScreen()));
          case 'devices':
            Navigator.push(context, MaterialPageRoute(builder: (_) => const DevicesScreen())).then((_) => _screenCheck());
          case 'printer':
            Navigator.push(context, MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()));
          case 'reload':
            _start(_registerId!);
          case 'setup':
            _askSetup(force: true);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'invoices',
          child: ListTile(leading: const Icon(Icons.receipt_outlined), title: Text(tr('الفواتير'))),
        ),
        PopupMenuItem(
          value: 'last',
          child: ListTile(leading: const Icon(Icons.print_outlined), title: Text(tr('طباعة آخر فاتورة'))),
        ),
        PopupMenuItem(
          value: 'sessions',
          child: ListTile(leading: const Icon(Icons.schedule_rounded), title: Text(tr('الوردية / الإغلاق'))),
        ),
        const PopupMenuDivider(),
        // الأجهزة والربط (TAS-3715): فحص الخادم والمزامنة والطابعة وجهاز الشبكة وشاشة العميل والمطبخ والوردية، ومعه شارة إن كان هناك ما لم يُرفع
        PopupMenuItem(
          value: 'devices',
          child: ListTile(leading: const Icon(Icons.settings_input_component_outlined), title: Text(tr('الأجهزة والربط'))),
        ),
        PopupMenuItem(
          value: 'printer',
          child: ListTile(leading: const Icon(Icons.settings_outlined), title: Text(tr('إعداد الطابعة'))),
        ),
        PopupMenuItem(
          value: 'reload',
          child: ListTile(leading: const Icon(Icons.refresh_rounded), title: Text(tr('تحديث القائمة'))),
        ),
        if (_dineIn)
          PopupMenuItem(
            value: 'setup',
            child: ListTile(leading: const Icon(Icons.tune_rounded), title: Text(tr('إعداد الجهاز'))),
          ),
        // حجم العرض (TAS-3714): تكبير لكاشير لا يرى جيدًا أو تصغير لتتسع الأصناف، ويُحفظ على الجهاز
        const PopupMenuDivider(),
        PopupMenuItem(
          enabled: false,
          height: 36,
          child: Row(
            children: [
              const Icon(Icons.zoom_in_rounded, size: 20),
              const SizedBox(width: 8),
              Text(tr('حجم العرض'), style: TextStyle(fontWeight: FontWeight.w800, color: c.onSurface)),
            ],
          ),
        ),
        PopupMenuItem(
          enabled: false,
          child: Wrap(
            spacing: 6,
            children: [
              for (final z in AppState.uiScales)
                ChoiceChip(
                  key: ValueKey('ui-scale-$z'),
                  label: Text('${(z * 100).round()}٪'),
                  selected: z == app.uiScale,
                  showCheckmark: false,
                  onSelected: (_) => Navigator.pop(context, 'z:$z'),
                ),
            ],
          ),
        ),
      ],
      child: compact ? const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.more_vert_rounded)) : _MenuPill(icon: Icons.apps_rounded, label: tr('العمليات')),
    );
    final status = <Widget>[
      if (app.offlineSales.count > 0)
        ActionChip(
          avatar: Icon(app.offlineSales.failed > 0 ? Icons.error_outline_rounded : Icons.cloud_upload_outlined, size: 18),
          label: Text(trf(':n بانتظار المزامنة', {'n': app.offlineSales.count})),
          onPressed: _showQueue,
        )
      else if (_offlineMenu)
        Chip(avatar: const Icon(Icons.cloud_off_rounded, size: 18), label: Text(tr('دون اتصال'))),
    ];
    // ملء الشاشة (TAS-3714) كزر الويب، وحجم العرض في «العمليات» فلا يزدحم الرأس
    final fullBtn = IconButton.outlined(
      key: const ValueKey('fullscreen'),
      tooltip: app.posFullscreen ? tr('الخروج من ملء الشاشة') : tr('ملء الشاشة'),
      style: IconButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), side: BorderSide(color: c.outlineVariant), minimumSize: const Size(40, 40)),
      onPressed: () => app.setPosFullscreen(!app.posFullscreen),
      icon: Icon(app.posFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
    );
    final user = ActionChip(
      avatar: const Icon(Icons.lock_outline_rounded, size: 18),
      label: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 110),
        child: Text(app.user?.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      tooltip: tr('قفل الجهاز وتبديل الموظف'),
      onPressed: app.lockTablet,
    );
    if (compact) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
            child: Row(
              children: [
                Expanded(child: identity),
                fullBtn,
                ordersMenu,
                opsMenu,
              ],
            ),
          ),
          SizedBox(
            height: 50,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [registerChip, const SizedBox(width: 6), ..._tabChips(c), ...status],
            ),
          ),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.outlineVariant)),
      ),
      child: Row(
        children: [
          identity,
          const SizedBox(width: 14),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: _tabChips(c)),
            ),
          ),
          const SizedBox(width: 8),
          for (final w in status) ...[w, const SizedBox(width: 6)],
          ordersMenu,
          const SizedBox(width: 6),
          opsMenu,
          const SizedBox(width: 6),
          registerChip,
          const SizedBox(width: 6),
          user,
          const SizedBox(width: 6),
          fullBtn,
        ],
      ),
    );
  }

  static Widget? _count0(int n, ColorScheme c) => n == 0 ? null : Badge(label: Text('$n'));

  /// تبويبات الفواتير: الرقم والإجمالي، والحالية بالحبر، و«+ فاتورة»
  List<Widget> _tabChips(ColorScheme c) => [
    for (final (i, t) in _tabs.indexed)
      Padding(
        padding: const EdgeInsetsDirectional.only(end: 6),
        child: InputChip(
          selected: i == _cur,
          showCheckmark: false,
          selectedColor: c.primary,
          labelStyle: TextStyle(color: i == _cur ? c.onPrimary : null, fontWeight: FontWeight.w700),
          label: Text(
            [
              t.order != null ? '#${t.order!['number']}' : trf('فاتورة :n', {'n': i + 1}),
              if (t.lines.isNotEmpty) money(t.total),
            ].join('  '),
          ),
          onPressed: () => _switchTab(i),
          onDeleted: _tabs.length > 1 ? () => _closeTab(i) : null,
          deleteIconColor: i == _cur ? c.onPrimary : null,
          deleteButtonTooltipMessage: tr('إغلاق الفاتورة'),
        ),
      ),
    if (_tabs.length < _maxTabs) ActionChip(avatar: const Icon(Icons.add_rounded, size: 18), label: Text(tr('فاتورة')), tooltip: tr('فاتورة جديدة'), onPressed: _newTab),
  ];

  Widget _searchRow(ColorScheme c) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
    child: TextField(
      controller: _search,
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search_rounded),
        hintText: tr('امسح الباركود أو اكتب اسم الصنف أو رقمه…'),
        isDense: true,
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_q.isNotEmpty)
              IconButton(
                tooltip: tr('مسح البحث'),
                onPressed: () {
                  _search.clear();
                  _q = '';
                  _load();
                },
                icon: const Icon(Icons.close_rounded),
              ),
            IconButton(tooltip: tr('مسح الباركود بالكاميرا'), onPressed: _scan, icon: const Icon(Icons.qr_code_scanner_rounded)),
          ],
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
  );

  /// التصنيفات عمودًا بجانب الأصناف كما في نقطة البيع بالويب
  Widget _categoryColumn(ColorScheme c) => ListView(
    padding: const EdgeInsets.all(10),
    children: [
      for (final cat in [null, ..._categories])
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Material(
            color: _category == cat?.id ? c.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => _pickCategory(cat?.id)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                child: Row(
                  children: [
                    if (cat == null) ...[Icon(Icons.home_outlined, size: 20, color: _category == null ? c.onPrimary : c.onSurfaceVariant), const SizedBox(width: 8)],
                    Expanded(
                      child: Text(
                        cat?.name ?? tr('الكل'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w700, color: _category == cat?.id ? c.onPrimary : null),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );

  /// «الأكثر استخدامًا» كما في الويب: صف أزرار بالاسم والسعر (والمثبت بنجمة)، واللمسة تضيف الصنف. يختفي أثناء البحث
  Widget _favBar(AppState app, ColorScheme c) {
    if (_favs.isEmpty || _q.isNotEmpty) return const SizedBox.shrink();
    final pinned = app.register?.pinned ?? const <int>[];
    final phone = MediaQuery.sizeOf(context).width < 760;
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        children: [
          if (!phone)
            Center(
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 10),
                child: Text(
                  tr('الأكثر استخدامًا'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.onSurfaceVariant),
                ),
              ),
            ),
          for (final p in _favs)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ActionChip(
                key: ValueKey('fav-${p.id}'),
                visualDensity: VisualDensity.compact,
                shape: const StadiumBorder(),
                avatar: pinned.contains(p.id) ? const Icon(Icons.star_rounded, size: 16) : null,
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: 6),
                    Text(money(p.price), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                  ],
                ),
                onPressed: _out.contains(p.id) ? null : () => _tap(p),
              ),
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
                onSelected: (_) => setState(() => _pickCategory(cat?.id)),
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
    final phone = MediaQuery.sizeOf(context).width < 760;
    return RefreshIndicator(
      onRefresh: () async {
        _refreshRestaurant();
        await _load();
      },
      child: GridView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: phone ? 180 : 200, mainAxisExtent: phone ? 200 : 220, crossAxisSpacing: 12, mainAxisSpacing: 12),
        itemCount: _items.length + (_more ? 1 : 0),
        itemBuilder: (_, i) {
          if (i >= _items.length) return const Center(child: CircularProgressIndicator());
          final p = _items[i];
          return _ProductTile(product: p, out: _out.contains(p.id), inCart: _inCart(p.id), onTap: () => _tap(p));
        },
      ),
    );
  }

  // ── الجوال: شريط الإجمالي، ورأس السلة ──
  Widget _phoneTotalBar(AppState app, ColorScheme c) => Container(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
    decoration: BoxDecoration(
      color: c.surface,
      border: Border(top: BorderSide(color: c.outlineVariant)),
    ),
    child: Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () => setState(() => _cartOpen = true),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$_place · ${trf(':n صنف', {'n': qty(_count)})}',
                  style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(money(_total), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
          onPressed: () => setState(() => _cartOpen = true),
          icon: const Icon(Icons.shopping_bag_outlined),
          label: Text(tr('السلة')),
        ),
        const SizedBox(width: 8),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 50),
            textStyle: const TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 17, fontWeight: FontWeight.w800),
          ),
          onPressed: _busy || _lines.isEmpty || !app.canSell ? null : _pay,
          child: Text(tr('الدفع')),
        ),
      ],
    ),
  );

  Widget _phoneCartBar(ColorScheme c) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
    child: Row(
      children: [
        IconButton(tooltip: tr('رجوع إلى الأصناف'), onPressed: () => setState(() => _cartOpen = false), icon: const BackButtonIcon()),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: _tabChips(c)),
          ),
        ),
      ],
    ),
  );

  // ── السلة ──
  Widget _cart(AppState app, ColorScheme c) {
    final tables = _tablesOn(app);
    final o = _t.order;
    final unsent = o == null ? _lines.isNotEmpty : _lines.any((l) => l.quantity != l.sent) || _lines.length != (o['items'] as List).length;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            children: [
              // العنوان للطاولة أو الطلب المحمّل فقط (النوع ظاهر في أزراره)، ومعه اختيار الطاولة لمحل بطاولات
              if (_t.table != null || (tables && o == null))
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _t.table != null ? _place : tr('طلب جديد'),
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (tables && o == null && _t.table == null) TextButton.icon(onPressed: _openTables, icon: const Icon(Icons.table_restaurant_outlined, size: 20), label: Text(_pickLabel)),
                  ],
                ),
              const SizedBox(height: 6),
              // نوع واحد يتيحه الفرع يُختار تلقائيًا بلا شريط (TAS-3699)
              if (o == null && _t.table == null && _allowed.where(_services.containsKey).length > 1) _serviceSwitch(),
              if (o != null) _orderCard(o, c),
              if (_t.table != null && o == null) _guestsRow(),
              const SizedBox(height: 8),
              _customerCard(c),
              if (_contact && o == null) ...[const SizedBox(height: 8), _contactFields(c)],
              const Divider(height: 22),
              if (_lines.isEmpty)
                // كما في الويب: صندوق بإطار، وأيقونة الإيصال في دائرة
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 12),
                  decoration: BoxDecoration(
                    border: Border.all(color: c.outlineVariant),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.outlineVariant), color: c.surfaceContainerHighest),
                        child: Icon(Icons.receipt_long_outlined, size: 20, color: c.onSurfaceVariant),
                      ),
                      const SizedBox(height: 8),
                      Text(tr('الطلب فارغ'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text(tr('اضغط على الأصناف لإضافتها.'), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                    ],
                  ),
                )
              else
                for (final (i, l) in _lines.indexed) ...[_cartLine(l, i, c), if (i < _lines.length - 1) const Divider(height: 1)],
              if (_t.note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: InkWell(
                    onTap: _editInvoiceNote,
                    child: Row(
                      children: [
                        Icon(Icons.notes_rounded, size: 18, color: c.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Expanded(child: Text(_t.note, maxLines: 2, overflow: TextOverflow.ellipsis)),
                        IconButton(tooltip: tr('حذف الملاحظة'), onPressed: () => setState(() => _t.note = ''), icon: const Icon(Icons.close_rounded, size: 18)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.outlineVariant)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Text(tr('الإجمالي'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      trf(':n صنف', {'n': qty(_count)}),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.onSurfaceVariant),
                    ),
                  ),
                  Flexible(
                    flex: 3,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(money(_total), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: _smallBtn(tr('مسح'), Icons.delete_sweep_outlined, _t.isBlank ? null : _clear)),
                  const SizedBox(width: 6),
                  Expanded(child: _smallBtn(tr('تعليق'), Icons.pause_circle_outline_rounded, _lines.isEmpty || o != null ? null : _park)),
                  const SizedBox(width: 6),
                  Expanded(child: _smallBtn(tr('المعلقة'), Icons.inventory_2_outlined, _showParked, badge: _parked.length)),
                  const SizedBox(width: 6),
                  IconButton.outlined(tooltip: tr('ملاحظة على الفاتورة'), onPressed: _editInvoiceNote, icon: const Icon(Icons.edit_note_rounded)),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(56),
                        shape: const StadiumBorder(),
                        side: BorderSide(color: c.onSurface, width: 2),
                        textStyle: const TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                      onPressed: _busy || !unsent ? null : _sendToKitchen,
                      icon: const Icon(Icons.soup_kitchen_outlined),
                      label: FittedBox(child: Text(tr('إرسال للمطبخ'))),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(56),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                      onPressed: _busy || _lines.isEmpty || !app.canSell ? null : _pay,
                      icon: const Icon(Icons.payments_outlined),
                      label: Text(tr('الدفع')),
                    ),
                  ),
                ],
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _busy || _lines.isEmpty || !app.canSell ? null : () => _pay(direct: true),
                  icon: const Icon(Icons.bolt_rounded, size: 18),
                  label: Text(tr('إصدار مباشر نقدًا')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _smallBtn(String label, IconData icon, VoidCallback? onTap, {int badge = 0}) => OutlinedButton(
    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), padding: const EdgeInsets.symmetric(horizontal: 6), shape: const StadiumBorder()),
    onPressed: onTap,
    child: FittedBox(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 4),
          Text(label),
          if (badge > 0) ...[const SizedBox(width: 4), Badge(label: Text('$badge'))],
        ],
      ),
    ),
  );

  /// أنواع الطلب كما في الويب: شريط بإطار، والمختار كبسولة ممتلئة. الاسم كامل بلا أيقونة، ويصغر خطه إن ضاق العمود
  Widget _serviceSwitch() {
    final c = Theme.of(context).colorScheme;
    final sel = _allowed.contains(_service) ? _service : _firstService;
    return Container(
      key: const ValueKey('service-switch'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        border: Border.all(color: c.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          // بترتيب الويب، وما يتيحه الفرع فقط
          for (final s in _services.keys.where(_allowed.contains))
            Expanded(
              child: Material(
                color: s == sel ? c.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: s == sel ? null : () => _setService(s),
                  child: SizedBox(
                    height: 42,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _services[s]!,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(fontSize: 15, fontWeight: s == sel ? FontWeight.w800 : FontWeight.w600, color: s == sel ? c.onPrimary : c.onSurface),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// حقل يشبه حقل الإدخال في الويب، واللمسة تفتح ما يناسبه (اختيار العميل، أو الوقت)
  Widget _fieldButton({Key? key, required IconData icon, required String hint, String? value, required VoidCallback onTap, Widget? trailing}) => InkWell(
    key: key,
    borderRadius: BorderRadius.circular(14),
    onTap: onTap,
    child: InputDecorator(
      isEmpty: value == null,
      decoration: InputDecoration(
        prefixIcon: Icon(icon, size: 20),
        hintText: hint,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        suffixIcon: trailing,
      ),
      child: Text(value ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
  );

  Widget _guestsRow() => Row(
    children: [
      const Icon(Icons.groups_outlined, size: 20),
      const SizedBox(width: 8),
      Expanded(child: Text(trf(':n أشخاص', {'n': _t.guests ?? 1}))),
      IconButton(onPressed: (_t.guests ?? 1) > 1 ? () => setState(() => _t.guests = (_t.guests ?? 1) - 1) : null, icon: const Icon(Icons.remove_rounded)),
      IconButton(onPressed: () => setState(() => _t.guests = (_t.guests ?? 0) + 1), icon: const Icon(Icons.add_rounded)),
    ],
  );

  /// الطلب المفتوح المحمّل: رقمه ونوعه وعميله، وطلب جديد (يبقى الطلب مفتوحًا) وإلغاؤه
  Widget _orderCard(Map<String, dynamic> o, ColorScheme c) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 6, 4),
    decoration: BoxDecoration(
      border: Border.all(color: c.outline),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(trf('طلب رقم :n', {'n': '${o['number']}'}), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        Text(
          [o['service_label'] ?? _services[_service], o['party'], o['user'] is Map ? o['user']['name'] : null].where((v) => v != null && '$v'.isNotEmpty).join(' · '),
          style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Row(
          children: [
            TextButton(onPressed: _newOrder, child: Text(tr('طلب جديد'))),
            const Spacer(),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: c.error),
              onPressed: _cancelOrder,
              child: Text(tr('إلغاء الطلب')),
            ),
          ],
        ),
      ],
    ),
  );

  /// العميل كما في التجزئة: اختياره أو إضافته، ثم يُعبّأ الجوال والاسم والعنوان من ملفه
  Widget _customerCard(ColorScheme c) {
    final cu = _t.customer;
    if (cu == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // كما في الويب: حقل «ابحث عن العميل أو أضفه» يفتح البحث والإضافة
          _fieldButton(icon: Icons.search_rounded, hint: tr('ابحث عن العميل أو أضفه'), onTap: _chooseCustomer),
          if (_phoneMatch != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: ActionChip(
                avatar: const Icon(Icons.how_to_reg_outlined, size: 18),
                label: Text(trf('عميل مسجل بهذا الجوال: :n', {'n': _phoneMatch!.name}), overflow: TextOverflow.ellipsis),
                onPressed: () => _setCustomer(_phoneMatch!),
              ),
            ),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        border: Border.all(color: c.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: c.primary,
            child: Text(
              cu.name.isEmpty ? '?' : cu.name.characters.first,
              style: TextStyle(color: c.onPrimary, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: InkWell(
              onTap: _chooseCustomer,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    cu.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  if ((cu.phone ?? '').isNotEmpty)
                    Text(
                      cu.phone!,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
                    ),
                ],
              ),
            ),
          ),
          if (_contact && _t.order == null)
            IconButton(tooltip: tr('تعديل جوال المستلم واسمه'), isSelected: _editContact, onPressed: () => setState(() => _editContact = !_editContact), icon: const Icon(Icons.edit_outlined)),
          IconButton(tooltip: tr('تغيير العميل'), onPressed: _chooseCustomer, icon: const Icon(Icons.swap_horiz_rounded)),
          IconButton(tooltip: tr('إزالة العميل'), onPressed: _removeCustomer, icon: const Icon(Icons.close_rounded)),
        ],
      ),
    );
  }

  /// الاستلام: الجوال والاسم ووقت الاستلام. التوصيل: الجوال والاسم، وعناوين العميل المحفوظة، والعنوان والخريطة، والعلامة المميزة
  Widget _contactFields(ColorScheme c) {
    final delivery = _service == 'delivery';
    final saved = _addresses ?? const <SavedAddress>[];
    final picked = saved.where((a) => '${a['id']}' == _t.addressId).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // الجوال والاسم من ملف العميل (حقل عميل واحد كما في الويب)، ويُعدَّلان لمستلم آخر من زر القلم في بطاقته
        if (_t.customer != null && _editContact)
          Row(
            children: [
              Expanded(child: _field(_cPhone, tr('جوال العميل'), Icons.phone_outlined, phone: true)),
              const SizedBox(width: 8),
              Expanded(child: _field(_cName, tr('اسم المستلم'), Icons.person_outline_rounded)),
            ],
          ),
        if (!delivery) ...[
          if (_t.customer != null && _editContact) const SizedBox(height: 8),
          // كما في الويب: «وقت الاستلام» وبجانبه حقل الوقت (اختياري)
          Row(
            children: [
              Text(tr('وقت الاستلام'), style: TextStyle(color: c.onSurfaceVariant)),
              const SizedBox(width: 10),
              Expanded(
                child: _fieldButton(
                  key: const ValueKey('pickup-time'),
                  icon: Icons.schedule_rounded,
                  hint: 'hh:mm',
                  value: _t.time.isEmpty ? null : _t.time,
                  onTap: _pickTime,
                  trailing: _t.time.isEmpty ? null : IconButton(tooltip: tr('إزالة'), onPressed: () => setState(() => _t.time = ''), icon: const Icon(Icons.close_rounded, size: 18)),
                ),
              ),
            ],
          ),
        ],
        if (delivery) ...[
          if (_t.customer != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(tr('عنوان التوصيل'), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                // العنوان المختار سطر واحد، والقائمة تُفتح بـ«تغيير» فلا تدفع الأصناف بعيدًا
                if (picked != null && !_allAddresses && saved.length > 1) TextButton(onPressed: () => setState(() => _allAddresses = true), child: Text(trf('تغيير (:n)', {'n': saved.length}))),
                if (picked != null)
                  IconButton(
                    tooltip: tr('عنوان آخر أو من الخريطة'),
                    onPressed: () => setState(() {
                      _t
                        ..addressId = null
                        ..lat = null
                        ..lng = null
                        ..zone = null;
                      _binding = true;
                      _cAddress.text = _t.address = '';
                      _binding = false;
                    }),
                    icon: const Icon(Icons.edit_location_alt_outlined),
                  ),
                // بلا عنوان مختار يتسع الرأس لاسم الزر، ومعه يبقى أيقونة فلا يزدحم العمود
                if (picked == null)
                  TextButton.icon(onPressed: _newAddress, icon: const Icon(Icons.add_rounded, size: 18), label: Text(tr('عنوان جديد')))
                else
                  IconButton(tooltip: tr('عنوان جديد'), onPressed: _newAddress, icon: const Icon(Icons.add_location_alt_outlined)),
              ],
            ),
            if (_addresses == null)
              const LinearProgressIndicator(minHeight: 2)
            else if (saved.isEmpty)
              Text(tr('لا توجد عناوين محفوظة لهذا العميل. أضف عنوانًا أو حدده على الخريطة.'), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant))
            else
              for (final a in (picked != null && !_allAddresses ? [picked] : saved)) Padding(padding: const EdgeInsets.only(bottom: 6), child: _addressTile(a, c)),
          ],
          // بلا عنوان محفوظ مختار: العنوان يُكتب أو يُحدد من الخريطة
          if (picked == null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _field(_cAddress, tr('عنوان التوصيل (الحي، الشارع)'), Icons.location_on_outlined)),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    side: _t.lat != null ? BorderSide(color: c.onSurface, width: 2) : null,
                  ),
                  onPressed: _map,
                  icon: const Icon(Icons.map_outlined),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 90),
                    child: FittedBox(child: Text(tr('الخريطة'))),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          _field(_cMark, tr('علامة مميزة (اختياري)، مثل: بجوار المسجد'), Icons.flag_outlined),
          if (_t.lat != null && picked == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  const Icon(Icons.location_on_rounded, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(_t.zone != null ? trf('منطقة :z', {'z': _t.zone!}) : tr('حُدد الموقع على الخريطة'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _t
                        ..lat = null
                        ..lng = null
                        ..zone = null;
                    }),
                    child: Text(tr('إزالة')),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _addressTile(SavedAddress a, ColorScheme c) {
    final on = _t.addressId == '${a['id']}';
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() {
        _useAddress(a);
        _allAddresses = false;
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: on ? c.onSurface : c.outlineVariant, width: on ? 2 : 1),
        ),
        child: Row(
          children: [
            Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text([a['label'], if (a['default'] == true) tr('الافتراضي')].whereType<Object>().join(' · '), style: const TextStyle(fontWeight: FontWeight.w700)),
                  if ('${a['line'] ?? ''}'.isNotEmpty)
                    NaAddress('${a['line']}', style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                ],
              ),
            ),
            if (a['pin'] == true) Icon(Icons.location_on_outlined, size: 18, color: c.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController ctl, String label, IconData icon, {bool phone = false}) => TextField(
    controller: ctl,
    keyboardType: phone ? TextInputType.phone : TextInputType.text,
    textInputAction: TextInputAction.next,
    decoration: InputDecoration(isDense: true, labelText: label, prefixIcon: Icon(icon, size: 20), border: const OutlineInputBorder()),
  );

  bool _lineLocked(OrderLine l) => l.sent > 0 && l.quantity <= l.sent && _t.order != null;

  void _minus(OrderLine l) => setState(() => l.quantity > 1 ? l.quantity-- : _lines.remove(l));

  /// قائمة ⋮ للسطر كما في الويب: زيادة، وإنقاص، وملاحظة للمطبخ، وخصم، وحذف
  void _lineAction(OrderLine l, String v) {
    switch (v) {
      case 'plus':
        setState(() => l.quantity++);
      case 'minus':
        _minus(l);
      case 'note':
        _editNote(l);
      case 'discount':
        _editDiscount(l);
      case 'edit':
        _editLine(l);
      case 'remove':
        setState(() => _lines.remove(l));
    }
  }

  bool get _canDiscount => (context.read<AppState>().user?.can('discount') ?? false) && (context.read<AppState>().register?.discLine ?? true);

  Future<void> _editDiscount(OrderLine l) async {
    final r = await showDialog<({double value, bool pct})>(
      context: context,
      builder: (_) => _DiscountDialog(line: l),
    );
    if (r != null && mounted) {
      setState(() {
        l.discountValue = r.value;
        l.discountPct = r.pct;
      });
    }
  }

  /// نافذة الصنف في السلة: الكمية، والملاحظة باقتراحاتها، و«+ خصم»، والإجمالي
  Future<void> _editLine(OrderLine l) async {
    final r = await showDialog<_LineEdit>(
      context: context,
      builder: (_) => _LineDialog(line: l, locked: _lineLocked(l), canDiscount: _canDiscount),
    );
    if (r == null || !mounted) return;
    setState(() {
      if (r.remove) {
        _lines.remove(l);
        return;
      }
      l
        ..quantity = r.quantity
        ..note = r.note
        ..discountValue = r.discount
        ..discountPct = r.pct;
    });
  }

  Widget _cartLine(OrderLine l, int i, ColorScheme c) {
    final locked = _lineLocked(l);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _editLine(l),
      child: Padding(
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
                  if (_t.order != null && l.sent > 0) Text(l.quantity == l.sent ? tr('في المطبخ') : trf('في المطبخ :q', {'q': qty(l.sent)}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                  if (_t.order != null && l.sent == 0)
                    Text(
                      tr('جديد'),
                      style: TextStyle(color: c.primary, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  if (l.discount > 0)
                    Text(
                      l.discountPct ? trf('خصم :p٪: :v', {'p': qty(l.discountValue), 'v': money(l.discount)}) : trf('خصم: :v', {'v': money(l.discount)}),
                      style: TextStyle(color: c.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  Text(money(l.total), style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            _Stepper(value: l.quantity, onMinus: () => _minus(l), onPlus: () => setState(() => l.quantity++)),
            PopupMenuButton<String>(
              tooltip: tr('خيارات الصنف'),
              onSelected: (v) => _lineAction(l, v),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'plus',
                  child: ListTile(leading: const Icon(Icons.add_rounded), title: Text(tr('زيادة'))),
                ),
                PopupMenuItem(
                  value: 'minus',
                  child: ListTile(leading: const Icon(Icons.remove_rounded), title: Text(tr('إنقاص'))),
                ),
                if (!locked)
                  PopupMenuItem(
                    value: 'note',
                    child: ListTile(leading: const Icon(Icons.edit_note_rounded), title: Text(tr('ملاحظة للمطبخ'))),
                  ),
                if (_canDiscount)
                  PopupMenuItem(
                    value: 'discount',
                    child: ListTile(leading: const Icon(Icons.percent_rounded), title: Text(l.discount > 0 ? tr('تعديل الخصم') : tr('خصم'))),
                  ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'remove',
                  child: ListTile(
                    leading: Icon(Icons.delete_outline_rounded, color: c.error),
                    title: Text(tr('حذف'), style: TextStyle(color: c.error)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// زر قائمة في الشريط العلوي باسمه وعدّاده (الطلبات، العمليات)
class _MenuPill extends StatelessWidget {
  const _MenuPill({required this.icon, required this.label, this.badge = 0});

  final IconData icon;
  final String? label;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: c.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          if (label != null) ...[const SizedBox(width: 6), Text(label!, style: const TextStyle(fontWeight: FontWeight.w600))],
          if (badge > 0) ...[const SizedBox(width: 6), Badge(label: Text('$badge'))],
          const Icon(Icons.expand_more_rounded, size: 18),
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
                    p.image != null && p.image!.isNotEmpty ? Image.network(p.image!, fit: BoxFit.cover, errorBuilder: (_, _, _) => _initial(name, c)) : _initial(name, c),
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

  /// صنف بلا صورة: أول حرف في دائرة على خلفية هادئة، فلا تطغى البطاقة الفارغة على صور الأصناف
  Widget _initial(String name, ColorScheme c) => Container(
    color: c.surfaceContainerLow,
    alignment: Alignment.center,
    child: Container(
      width: 64,
      height: 64,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.surface,
        shape: BoxShape.circle,
        border: Border.all(color: c.outlineVariant),
      ),
      child: Text(
        name.isEmpty ? '?' : name.characters.first,
        style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: c.onSurfaceVariant),
      ),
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

/// حقول خصم السطر كما في الويب: نسبة أو مبلغ، والقيمة
class _DiscountFields extends StatelessWidget {
  const _DiscountFields({required this.ctrl, required this.pct, required this.onPct, required this.onChanged, this.autofocus = false});

  final TextEditingController ctrl;
  final bool pct;
  final ValueChanged<bool> onPct;
  final VoidCallback onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: true, label: Text(tr('نسبة ٪'))),
          ButtonSegment(value: false, label: Text(tr('مبلغ'))),
        ],
        selected: {pct},
        onSelectionChanged: (s) => onPct(s.first),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: TextField(
          controller: ctrl,
          autofocus: autofocus,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [AmountInputFormatter()],
          decoration: InputDecoration(isDense: true, labelText: pct ? tr('النسبة') : tr('المبلغ'), suffixText: pct ? '٪' : null, border: const OutlineInputBorder()),
          onChanged: (_) => onChanged(),
        ),
      ),
    ],
  );
}

double _num(String s) => parseAmount(s) ?? 0;

String _numText(double v) => v <= 0 ? '' : qty(v);

/// نافذة خصم السطر (من قائمة ⋮)
class _DiscountDialog extends StatefulWidget {
  const _DiscountDialog({required this.line});

  final OrderLine line;

  @override
  State<_DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends State<_DiscountDialog> {
  late bool _pct = widget.line.discountValue > 0 ? widget.line.discountPct : true;
  late final _ctrl = TextEditingController(text: _numText(widget.line.discountValue));

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  double get _amount {
    final v = _num(_ctrl.text), gross = widget.line.gross;
    return (_pct ? gross * v.clamp(0, 100) / 100 : v).clamp(0, gross).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.line;
    return AlertDialog(
      title: Text(trf('خصم على السطر: :n', {'n': l.name})),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DiscountFields(ctrl: _ctrl, pct: _pct, autofocus: true, onPct: (v) => setState(() => _pct = v), onChanged: () => setState(() {})),
            const SizedBox(height: 12),
            Text(trf('قبل الخصم :a · الخصم :d · بعده :t', {'a': money(l.gross), 'd': money(_amount), 't': money(l.gross - _amount)})),
          ],
        ),
      ),
      actions: [
        if (l.discountValue > 0) TextButton(onPressed: () => Navigator.pop(context, (value: 0.0, pct: false)), child: Text(tr('إزالة الخصم'))),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء'))),
        FilledButton(onPressed: () => Navigator.pop(context, (value: _pct ? _num(_ctrl.text).clamp(0, 100).toDouble() : _amount, pct: _pct)), child: Text(tr('تطبيق'))),
      ],
    );
  }
}

/// نتيجة نافذة الصنف في السلة
typedef _LineEdit = ({double quantity, String note, double discount, bool pct, bool remove});

/// نافذة الصنف في السلة: الكمية، والملاحظة باقتراحات النشاط، و«+ خصم»، والإجمالي، وحذف
class _LineDialog extends StatefulWidget {
  const _LineDialog({required this.line, required this.locked, required this.canDiscount});

  final OrderLine line;
  final bool locked;
  final bool canDiscount;

  @override
  State<_LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<_LineDialog> {
  late double _qty = widget.line.quantity;
  late final _note = TextEditingController(text: widget.line.note);
  late final _disc = TextEditingController(text: _numText(widget.line.discountValue));
  late bool _pct = widget.line.discountValue > 0 ? widget.line.discountPct : true;
  late bool _discOpen = widget.line.discountValue > 0;

  @override
  void dispose() {
    _note.dispose();
    _disc.dispose();
    super.dispose();
  }

  double get _unit => widget.line.unitPrice + widget.line.mods.fold(0.0, (s, m) => s + m.price);
  double get _gross => _qty * _unit;
  double get _discount {
    if (!_discOpen) return 0;
    final v = _num(_disc.text);
    return (_pct ? _gross * v.clamp(0, 100) / 100 : v).clamp(0, _gross).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.line, c = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.name, style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(money(_unit), style: TextStyle(fontSize: 14, color: c.onSurfaceVariant)),
          if (l.mods.isNotEmpty) Text(l.modsLabel, style: TextStyle(fontSize: 13, color: c.onSurfaceVariant)),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(tr('الكمية'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  _Stepper(value: _qty, onMinus: () => setState(() => _qty = _qty > 1 ? _qty - 1 : 1), onPlus: () => setState(() => _qty++)),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _note,
                enabled: !widget.locked,
                maxLength: 120,
                decoration: InputDecoration(labelText: tr('ملاحظة للمطبخ'), hintText: kitchenNoteHint(context), border: const OutlineInputBorder()),
              ),
              if (!widget.locked) NoteChips(_note),
              if (widget.canDiscount) ...[
                const SizedBox(height: 14),
                if (_discOpen)
                  _DiscountFields(ctrl: _disc, pct: _pct, onPct: (v) => setState(() => _pct = v), onChanged: () => setState(() {}))
                else
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(onPressed: () => setState(() => _discOpen = true), icon: const Icon(Icons.percent_rounded, size: 18), label: Text(tr('+ خصم'))),
                  ),
              ],
              const Divider(height: 28),
              if (_discount > 0)
                Row(
                  children: [
                    Text(tr('الخصم'), style: TextStyle(color: c.onSurfaceVariant)),
                    const Spacer(),
                    Text(money(_discount), style: TextStyle(color: c.onSurfaceVariant)),
                  ],
                ),
              Row(
                children: [
                  Text(tr('الإجمالي'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  const Spacer(),
                  Text(money(_gross - _discount), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                ],
              ),
            ],
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton.icon(
          onPressed: () => Navigator.pop(context, (quantity: _qty, note: l.note, discount: 0.0, pct: false, remove: true)),
          icon: Icon(Icons.delete_outline_rounded, color: c.error),
          label: Text(tr('حذف'), style: TextStyle(color: c.error)),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء'))),
            const SizedBox(width: 6),
            FilledButton(
              onPressed: () => Navigator.pop(context, (
                quantity: _qty,
                note: widget.locked ? l.note : _note.text.trim(),
                discount: _discount <= 0 ? 0.0 : (_pct ? _num(_disc.text).clamp(0, 100).toDouble() : _discount),
                pct: _pct,
                remove: false,
              )),
              child: Text(tr('حفظ')),
            ),
          ],
        ),
      ],
    );
  }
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

  /// تصفية المخطط بطريقة الجلوس (TAS-3703)، وحقل لكل طريقة بالإدخال الحر
  String _type = '';
  final _free = <String, TextEditingController>{};

  @override
  void dispose() {
    for (final c in _free.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// «جلسة 4» من رقم قصير، والاسم الذي يكتبه الكاشير كما هو (مثل الخادم)
  static String freeName(String unit, String label) => RegExp(r'^[\p{N}A-Za-z#\-\s]{1,8}$', unicode: true).hasMatch(label) ? '$unit $label'.trim() : label;

  void _pickFree(Map<String, dynamic> way, List<Map<String, dynamic>> orders) {
    final v = _free[way['key']]?.text.trim() ?? '';
    if (v.isEmpty) return;
    // الرقم عليه طلب مفتوح: يُفتح لتضيف إليه
    final taken = orders.where((o) => o['table_id'] == null && o['seat_type'] == way['key'] && '${o['seat_label'] ?? ''}'.toLowerCase() == v.toLowerCase()).firstOrNull;
    if (taken != null) return Navigator.pop(context, _TablePick(order: taken));
    Navigator.pop(context, _TablePick(table: {'id': null, 'free': true, 'seat_type': way['key'], 'seat_label': v, 'name': freeName('${way['unit']}', v), 'seats': 4}));
  }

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
    final seating = ((d?['seating'] ?? []) as List).cast<Map<String, dynamic>>();
    final freeWays = seating.where((w) => w['mode'] == 'free').toList();
    final labels = {for (final w in seating) '${w['key']}': '${w['label']}'};
    final others = orders.where((o) => o['table_id'] == null && o['seat_label'] == null).toList();
    final seated = orders.where((o) => o['table_id'] == null && o['seat_label'] != null).toList();
    final types = tables.map((t) => '${t['unit_type'] ?? 'table'}').toSet().toList();
    if (!types.contains(_type)) _type = '';
    // الطاولات مجمّعة بالطابق والقسم كما يرسلها الخادم
    final areas = <String, List<Map<String, dynamic>>>{};
    for (final t in tables.where((t) => _type.isEmpty || '${t['unit_type'] ?? 'table'}' == _type)) {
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
                    child: Text(seating.length > 1 ? tr('أماكن الجلوس') : tr('الطاولات'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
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
                  : tables.isEmpty && others.isEmpty && seated.isEmpty && freeWays.isEmpty
                  ? EmptyState(icon: Icons.table_restaurant_outlined, title: tr('لا توجد طاولات في هذا الفرع'), subtitle: tr('يضيفها المدير من الإعدادات ← الطاولات.'))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                      children: [
                        for (final w in freeWays)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    key: ValueKey('free-${w['key']}'),
                                    controller: _free.putIfAbsent('${w['key']}', TextEditingController.new),
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _pickFree(w, orders),
                                    decoration: InputDecoration(labelText: '${w['unit']}: ${tr('الرقم أو الاسم')}', hintText: tr('مثل: 7'), border: const OutlineInputBorder()),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                FilledButton(onPressed: () => _pickFree(w, orders), child: Text(tr('اختيار'))),
                              ],
                            ),
                          ),
                        if (types.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ChoiceChip(label: Text(tr('الكل')), selected: _type.isEmpty, onSelected: (_) => setState(() => _type = '')),
                                for (final k in types)
                                  ChoiceChip(
                                    label: Text('${labels[k] ?? k} ${tables.where((t) => '${t['unit_type'] ?? 'table'}' == k && t['order_id'] == null).length}'),
                                    selected: _type == k,
                                    onSelected: (_) => setState(() => _type = k),
                                  ),
                              ],
                            ),
                          ),
                        for (final e in areas.entries) ...[
                          if (e.key.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 10, bottom: 8),
                              child: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          Wrap(spacing: 10, runSpacing: 10, children: [for (final t in e.value) _tableTile(t, orders.where((o) => o['id'] == t['order_id']).firstOrNull, c, types.length > 1)]),
                        ],
                        if (seated.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 18, bottom: 6),
                            child: Text(tr('طلبات مفتوحة بإدخال حر'), style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          for (final o in seated)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text('#${o['number']} · ${o['place']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(o['party'] != null ? '${o['party']}' : tr('بدون عميل')),
                              trailing: Text(money(_d(o['total'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                              onTap: () => Navigator.pop(context, _TablePick(order: o)),
                            ),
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

  Widget _tableTile(Map<String, dynamic> t, Map<String, dynamic>? order, ColorScheme c, bool showUnit) {
    final busy = order != null;
    final unit = showUnit && t['unit'] != null && !'${t['name']}'.contains('${t['unit']}') ? '${t['unit']}' : '';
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
            if (unit.isNotEmpty) Text(unit, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: busy ? c.onPrimary : c.onSurfaceVariant)),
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

/// الدفع كما في نافذة الدفع بالويب: الإجمالي من الخادم (بقائمة أسعار العميل)، ثم الطرق المتاحة فقط بترتيبها:
/// نقد (بالمبلغ المستلم والباقي)، وشبكة (إن وُجد جهاز)، والتحويلات (البنوك والمحافظ وتابي وتمارا وتطبيقات التوصيل برقم العملية)،
/// والآجل لعميل مختار، والتقسيم بين النقد وطريقة أخرى. وملاحظة الفاتورة، و«إصدار مباشر» يصدرها نقدًا بالمبلغ نفسه بلا خطوات.
/// إدخال كود الخصم (TAS-3702): يُتحقق منه على الخادم قبل الإغلاق، والخطأ يظهر تحت الحقل
class _CodeDialog extends StatefulWidget {
  const _CodeDialog({required this.check});

  /// يرجّع null للكود الصالح، وإلا سبب رفضه
  final Future<String?> Function(String code) check;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _ctrl = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final code = _ctrl.text.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    if (code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await widget.check(code);
    if (!mounted) return;
    if (err == null) return Navigator.pop(context, code);
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('كود الخصم')),
    content: SizedBox(
      width: 360,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: _ctrl,
          autofocus: true,
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(fontSize: 20, letterSpacing: 3, fontWeight: FontWeight.w700),
          decoration: InputDecoration(hintText: 'WINTER25', errorText: _error, errorMaxLines: 3, border: const OutlineInputBorder()),
          onSubmitted: (_) => _apply(),
        ),
        const SizedBox(height: 8),
        Text(tr('يتحقق الخادم من صلاحية الكود وحده الأدنى وعدد مرات استخدامه.'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء'))),
      FilledButton(onPressed: _busy ? null : _apply, child: Text(tr('تطبيق'))),
    ],
  );
}

class _PayDialog extends StatefulWidget {
  const _PayDialog({required this.registerId, required this.items, required this.restaurant, required this.place, required this.estimate, this.customer, this.note = '', this.direct = false, this.codes = true});

  /// كود الخصم ظاهر في سياسات البيع (TAS-3702)
  final bool codes;

  final int registerId;
  final List<Map<String, dynamic>> items;
  final Map<String, dynamic> restaurant;
  final String place;
  final Customer? customer;
  final String note;
  final bool direct;

  /// إجمالي السلة بأسعار القائمة: يُستخدم دون اتصال بدل إجمالي الخادم
  final double estimate;

  @override
  State<_PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends State<_PayDialog> {
  double? _total;

  /// كود الخصم (TAS-3702): يتحقق منه الخادم في /pos/total ويرجّع اسمه وخصمه، ويُرسل مع البيع
  String? _code;
  Map<String, dynamic>? _promo;
  List<Map<String, dynamic>> _terminals = [], _accounts = [];
  int? _terminal, _account;
  String? _error;
  String _method = 'cash';

  /// الطريقة الثانية في التقسيم: card أو transfer
  String _other = 'card';
  bool _sending = false, _offline = false;
  final _received = TextEditingController();
  final _cashPart = TextEditingController();
  final _ref = TextEditingController();
  late final _note = TextEditingController(text: widget.note);
  final _uuid = AppState.newUuid();

  /// الدفع بالبطاقة على الجوال (نير باي، TAS-4030): دعم الجهاز، والعملية المقبولة تبقى لإعادة الإصدار بعد انقطاع
  NearPaySupport? _np;
  String? _charged;
  late final _softPos = SoftPos(context.read<AppState>().api);

  Map<String, dynamic>? get _selectedTerminal => _terminals.where((t) => t['id'] == _terminal).firstOrNull;

  bool _usable(Map<String, dynamic> t) => !SoftPos.isPhone(t) || (_np?.ok ?? false);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_received, _cashPart, _ref, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final t = await context.read<AppState>().api.saleTotal({'cash_register_id': widget.registerId, 'party_id': ?widget.customer?.id, 'promo_code': ?_code, 'items': widget.items});
      if (((t['terminals'] ?? []) as List).any((e) => SoftPos.isPhone((e as Map).cast<String, dynamic>()))) _np ??= await NearPay.instance.support();
      if (!mounted) return;
      setState(() {
        _total = _d(t['total']);
        _promo = t['promo'] is Map ? (t['promo'] as Map).cast<String, dynamic>() : null;
        _terminals = ((t['terminals'] ?? []) as List).cast<Map<String, dynamic>>();
        _accounts = ((t['accounts'] ?? []) as List).cast<Map<String, dynamic>>();
        final usable = _terminals.where(_usable).toList();
        _terminal = usable.length == 1 ? usable.first['id'] as int : null;
        _account = _accounts.length == 1 ? _accounts.first['id'] as int : null;
        _other = _terminals.isNotEmpty ? 'card' : 'transfer';
        _offline = false;
      });
      if (widget.direct) await _confirm();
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
        _accounts = [];
        _method = 'cash';
        _offline = true;
      });
      if (widget.direct && _offline) await _confirm();
    }
  }

  static double _num(TextEditingController c) => parseAmount(c.text) ?? 0;

  double get _paid => _received.text.trim().isEmpty ? (_total ?? 0) : _num(_received);

  Map<String, dynamic>? get _acc => _accounts.where((a) => a['id'] == _account).firstOrNull;

  /// اسم رقم المرجع للحساب (رقم التحويل، رقم العملية، رقم الطلب) وهل هو مطلوب
  ({String label, bool required}) get _refSpec {
    final f = ((_acc?['req']?['fields'] as List?) ?? const []).cast<Map>().where((f) => f['key'] == 'reference').firstOrNull;
    return (label: '${f?['label'] ?? tr('رقم العملية')}', required: f == null || f['required'] == true);
  }

  /// الحساب يطلب مرفقًا إجباريًا (إيصال التحويل): يُسجَّل من نقطة البيع على الموقع
  bool get _needsAttachment => ((_acc?['req']?['attachments'] as List?) ?? const []).any((a) => a is Map && a['required'] == true);

  static String _typeLabel(String t) => switch (t) {
    'bank' => tr('تحويل بنكي'),
    'wallet' => tr('محفظة'),
    'bnpl' => tr('ادفع لاحقًا'),
    'delivery' => tr('تطبيقات التوصيل'),
    _ => tr('تحويل'),
  };

  static IconData _typeIcon(String t) => switch (t) {
    'bank' => Icons.account_balance_outlined,
    'wallet' => Icons.account_balance_wallet_outlined,
    'bnpl' => Icons.schedule_rounded,
    _ => Icons.delivery_dining_outlined,
  };

  static bool _isTransfer(String m) => m.startsWith('transfer:') || m.startsWith('acc:');

  /// حسابات الطريقة المختارة: حسابات النوع، أو حساب المزود وحده
  List<Map<String, dynamic>> get _groupAccounts =>
      _method.startsWith('transfer:') ? _accounts.where((a) => a['type'] == _method.substring(9)).toList() : _accounts.where((a) => 'acc:${a['id']}' == _method).toList();

  void _pickMethod(String key) {
    _method = key;
    if (!_isTransfer(key)) return;
    final list = _groupAccounts;
    if (!list.any((a) => a['id'] == _account)) _account = list.length == 1 ? list.first['id'] as int : null;
  }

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

  Map<String, dynamic>? _otherPayment(double amount) {
    if (_other == 'card') {
      if (_terminal == null) return null;
      return {'method': 'card', 'amount': amount, 'payment_terminal_id': _terminal};
    }
    if (_account == null) return null;
    return {'method': 'transfer', 'amount': amount, 'financial_account_id': _account, if (_ref.text.trim().isNotEmpty) 'reference': _ref.text.trim()};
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
          {'method': 'card', 'amount': total, 'payment_terminal_id': _terminal, if (_ref.text.trim().isNotEmpty && !SoftPos.isPhone(_selectedTerminal)) 'reference': _ref.text.trim()},
        ];
      case final m when _isTransfer(m):
        if (_account == null) return toast(context, tr('اختر الحساب.'));
        if (_needsAttachment) return toast(context, tr('هذه الطريقة تتطلب إرفاق إيصال، فتُسجَّل من نقطة البيع على الموقع.'));
        if (_refSpec.required && _ref.text.trim().isEmpty) return toast(context, trf('اكتب :x.', {'x': _refSpec.label}));
        payments = [_otherPayment(total)!];
      case 'credit':
        payments = [
          {'method': 'credit', 'amount': total},
        ];
      default:
        final cash = _num(_cashPart);
        if (cash <= 0 || cash >= total) return toast(context, tr('اكتب المبلغ النقدي، والباقي بالطريقة الأخرى.'));
        final rest = _otherPayment(double.parse((total - cash).toStringAsFixed(2)));
        if (rest == null) return toast(context, _other == 'card' ? tr('اختر جهاز الشبكة.') : tr('اختر الحساب.'));
        if (_other == 'transfer' && _refSpec.required && _ref.text.trim().isEmpty) return toast(context, trf('اكتب :x.', {'x': _refSpec.label}));
        payments = [
          {'method': 'cash', 'amount': cash},
          rest,
        ];
    }
    setState(() => _sending = true);
    final app = context.read<AppState>();
    // البطاقة على الجوال قبل الإصدار (TAS-4030): دفعة الشبكة تُرسل بالعملية المقبولة
    final phoneAt = SoftPos.isPhone(_selectedTerminal) ? payments.indexWhere((p) => p['method'] == 'card') : -1;
    if (phoneAt >= 0) {
      _charged ??= await _softPos.charge(context, terminalId: _terminal!, registerId: widget.registerId, amount: _d(payments[phoneAt]['amount']));
      if (_charged == null) {
        if (mounted) setState(() => _sending = false);
        return;
      }
      payments[phoneAt] = {...payments[phoneAt], 'terminal_transaction': _charged}..remove('reference');
    }
    final sale = {
      'cash_register_id': widget.registerId,
      'client_uuid': _uuid,
      'party_id': ?widget.customer?.id,
      if (_note.text.trim().isNotEmpty) 'notes': _note.text.trim(),
      'items': widget.items,
      'promo_code': ?_code,
      'restaurant': widget.restaurant,
      'payments': payments,
    };
    try {
      final r = await app.api.sell(sale);
      if (mounted) Navigator.pop(context, r);
    } on ApiException catch (e) {
      if (phoneAt >= 0) {
        // البطاقة قُبلت: لا يُحفظ دون اتصال (الخادم يرفض الجهاز المربوط فيه). الانقطاع يُعاد بالعملية نفسها، والرفض يلغي البطاقة
        final undo = e.offline ? tr('انقطع الاتصال بعد قبول البطاقة. أعد الإصدار عند عودته بالعملية نفسها.') : await _softPos.undo(_charged!, e.message);
        if (!e.offline) _charged = null;
        if (mounted) toast(context, '${e.message}\n$undo');
        return;
      }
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

  Widget _accountChips([List<Map<String, dynamic>>? list]) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final a in list ?? _accounts)
        ChoiceChip(
          showCheckmark: false,
          selected: _account == a['id'],
          label: Text(
            '${a['name']}${a['type'] == 'bank' && (a['bank_name'] ?? '').toString().isNotEmpty && a['bank_name'] != a['name'] ? ' · ${a['bank_name']}' : ''}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          avatar: Icon(switch ('${a['type']}') {
            'bank' => Icons.account_balance_outlined,
            'wallet' => Icons.account_balance_wallet_outlined,
            'bnpl' => Icons.schedule_rounded,
            _ => Icons.delivery_dining_outlined,
          }, size: 18),
          tooltip: _typeLabel('${a['type']}'),
          onSelected: (_) => setState(() => _account = a['id'] as int),
        ),
    ],
  );

  Widget _terminalPick() => _terminals.length > 1
      ? DropdownButtonFormField<int>(
          initialValue: _terminal,
          decoration: InputDecoration(labelText: tr('جهاز الشبكة')),
          items: [
            for (final t in _terminals)
              DropdownMenuItem(
                value: t['id'] as int,
                enabled: _usable(t),
                child: Text(SoftPos.isPhone(t) ? '${t['name']} · ${_usable(t) ? tr('على الجوال') : tr('لا يدعمه هذا الجوال')}' : '${t['name']}'),
              ),
          ],
          onChanged: _charged != null ? null : (v) => setState(() => _terminal = v),
        )
      : _phoneNote();

  /// سبب عدم توفر الدفع بالجوال على هذا الجهاز، فيختار الكاشير طريقة أخرى (TAS-4030)
  Widget _phoneNote() {
    final reason = _terminals.any(SoftPos.isPhone) ? _np?.reason : null;
    if (reason == null) return const SizedBox.shrink();
    return Row(children: [const Icon(Icons.info_outline_rounded, size: 18), const SizedBox(width: 6), Expanded(child: Text(reason))]);
  }

  Widget _refField({String? label}) => TextField(
    controller: _ref,
    textDirection: TextDirection.ltr,
    decoration: InputDecoration(labelText: label ?? (_refSpec.required ? _refSpec.label : '${_refSpec.label} ${tr('(اختياري)')}')),
  );

  /// سطر كود الخصم: «+ كود خصم»، أو الكود وخصمه وزر إزالته
  Widget _codeRow(ColorScheme c) {
    final p = _promo;
    if (p == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Center(child: TextButton.icon(onPressed: _total == null ? null : _askCode, icon: const Icon(Icons.local_offer_outlined, size: 18), label: Text(tr('+ كود خصم')))),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 4, 6),
      decoration: BoxDecoration(border: Border.all(color: c.outlineVariant), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        const Icon(Icons.local_offer_outlined, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
        const SizedBox(width: 8),
        Text('${p['code']}', textDirection: TextDirection.ltr, style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1, color: c.onSurfaceVariant)),
        const SizedBox(width: 10),
        Text('−${money(_d(p['discount']))}', textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w800)),
        IconButton(
          tooltip: tr('إزالة الكود'),
          icon: const Icon(Icons.close_rounded, size: 18),
          onPressed: () {
            setState(() => _code = null);
            _load();
          },
        ),
      ]),
    );
  }

  Future<void> _askCode() async {
    final api = context.read<AppState>().api;
    final code = await showDialog<String>(
      context: context,
      builder: (_) => _CodeDialog(
        check: (code) async {
          try {
            await api.saleTotal({'cash_register_id': widget.registerId, 'party_id': ?widget.customer?.id, 'promo_code': code, 'items': widget.items});
            return null;
          } on ApiException catch (e) {
            return e.offline ? tr('التحقق من الكود يحتاج اتصالًا بالإنترنت.') : e.message;
          }
        },
      ),
    );
    if (code == null || !mounted) return;
    setState(() => _code = code);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final total = _total;
    final card = _terminals.isNotEmpty, transfer = _accounts.isNotEmpty, credit = widget.customer != null && !_offline;
    final change = _method == 'cash' && total != null ? (_paid - total).clamp(0, double.infinity).toDouble() : 0.0;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final methods = [
      ('cash', Icons.payments_outlined, tr('نقد'), true),
      if (card) ('card', Icons.credit_card_rounded, tr('شبكة'), true),
      // التحويلات بأنواعها كما في الويب: البنوك، والمحافظ، وتطبيقات التوصيل، وزر لكل مزود «ادفع لاحقًا» (تابي، تمارا)
      for (final type in const ['bank', 'wallet', 'delivery'])
        if (_accounts.any((a) => a['type'] == type)) ('transfer:$type', _typeIcon(type), _typeLabel(type), true),
      for (final a in _accounts.where((a) => a['type'] == 'bnpl')) ('acc:${a['id']}', Icons.schedule_rounded, '${a['name']}', true),
      if (credit) ('credit', Icons.event_note_outlined, tr('آجل'), true),
      if (card || transfer) ('split', Icons.call_split_rounded, tr('تقسيم'), true),
    ];
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          tr('الإجمالي'),
          textAlign: TextAlign.center,
          style: TextStyle(color: c.onSurfaceVariant),
        ),
        Text(
          money(total ?? 0),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w900),
        ),
        if (widget.customer != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              trf('العميل: :n', {'n': widget.customer!.name}),
              textAlign: TextAlign.center,
              style: TextStyle(color: c.onSurfaceVariant),
            ),
          ),
        if (widget.codes && !_offline) _codeRow(c),
        const SizedBox(height: 14),
        // الطرق المتاحة فقط، عمودًا في الشاشة العريضة كقائمة الويب
        for (final (key, icon, label, _) in methods)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Material(
              color: _method == key ? c.primary : Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: _method == key ? c.primary : c.outlineVariant),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() => _pickMethod(key)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Row(
                    children: [
                      Icon(icon, color: _method == key ? c.onPrimary : null),
                      const SizedBox(width: 10),
                      Text(
                        label,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _method == key ? c.onPrimary : null),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (_offline)
          Row(
            children: [
              const Icon(Icons.cloud_off_rounded, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(tr('لا يوجد اتصال: الإجمالي بأسعار القائمة، ويُحفظ البيع على الجهاز ويُرسل عند عودة الاتصال.'))),
            ],
          ),
      ],
    );
    final detail = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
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
            decoration: InputDecoration(labelText: tr('المبلغ المستلم'), hintText: (total ?? 0).toStringAsFixed(2)),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(tr('الباقي للعميل'), style: TextStyle(color: c.onSurfaceVariant)),
              const Spacer(),
              Text(money(change), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            ],
          ),
        ],
        if (_method == 'card') ...[
          _terminalPick(),
          if (_terminals.length > 1) _phoneNote(),
          const SizedBox(height: 10),
          // البطاقة على الجوال: رقم الموافقة يرجع من الجهاز نفسه (TAS-4030)
          if (SoftPos.isPhone(_selectedTerminal))
            Row(children: [const Icon(Icons.contactless_rounded, size: 18), const SizedBox(width: 6), Expanded(child: Text(tr('عند الإصدار يقرّب العميل بطاقته أو جواله من ظهر هذا الجوال.')))])
          else
            _refField(label: tr('رقم الموافقة من جهاز الشبكة (اختياري)')),
        ],
        if (_isTransfer(_method)) ...[
          if (_groupAccounts.length > 1) _accountChips(_groupAccounts),
          const SizedBox(height: 12),
          if (_needsAttachment) Text(tr('هذه الطريقة تتطلب إرفاق إيصال، فتُسجَّل من نقطة البيع على الموقع.'), style: TextStyle(color: c.error)) else if (_account != null) _refField(),
        ],
        if (_method == 'credit') Text(trf('يُسجَّل المبلغ دينًا على :n، ويُتحقق من حد الائتمان عند الإصدار.', {'n': widget.customer?.name ?? ''}), style: TextStyle(color: c.onSurfaceVariant)),
        if (_method == 'split') ...[
          TextField(
            controller: _cashPart,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: tr('المبلغ النقدي')),
          ),
          const SizedBox(height: 10),
          if (card && transfer)
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'card', icon: const Icon(Icons.credit_card_rounded), label: Text(tr('الباقي بالشبكة'))),
                ButtonSegment(value: 'transfer', icon: const Icon(Icons.account_balance_outlined), label: Text(tr('الباقي تحويلًا'))),
              ],
              selected: {_other},
              onSelectionChanged: (s) => setState(() => _other = s.first),
            ),
          const SizedBox(height: 10),
          if (_other == 'card')
            _terminalPick()
          else ...[
            _accountChips(),
            if (_account != null) ...[const SizedBox(height: 10), _refField()],
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Text(_other == 'card' ? tr('بالشبكة') : tr('تحويلًا'), style: TextStyle(color: c.onSurfaceVariant)),
              const Spacer(),
              Text(money(((total ?? 0) - _num(_cashPart)).clamp(0, total ?? 0).toDouble()), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            ],
          ),
        ],
        const SizedBox(height: 14),
        TextField(
          controller: _note,
          maxLength: 500,
          minLines: 1,
          maxLines: 2,
          decoration: InputDecoration(labelText: tr('ملاحظة على الفاتورة (اختياري)'), prefixIcon: const Icon(Icons.notes_rounded), counterText: ''),
        ),
      ],
    );
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(trf('الدفع · :p', {'p': widget.place}))),
          IconButton(onPressed: _sending ? null : () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
        ],
      ),
      content: SizedBox(
        width: wide ? 820 : 560,
        child: _error != null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ErrorBox(_error!),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: Text(tr('إعادة المحاولة'))),
                ],
              )
            : total == null || (widget.direct && _sending)
            ? SizedBox(
                height: 160,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      if (widget.direct) ...[const SizedBox(height: 12), Text(tr('جارٍ إصدار الفاتورة نقدًا…'))],
                    ],
                  ),
                ),
              )
            : SingleChildScrollView(
                // النافذة عرضية على التابلت: الإجمالي والطرق في عمود، وتفاصيل الطريقة في الآخر، فلا تطول ولا يُقص زر التأكيد
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(width: 300, child: summary),
                          const SizedBox(width: 24),
                          Expanded(child: detail),
                        ],
                      )
                    : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [summary, const SizedBox(height: 8), detail]),
              ),
      ),
      actions: [
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(58),
              // الخط الاحتياطي لرمز الريال: بدونه يظهر مربعًا مكان ⃁
              textStyle: const TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontSize: 18, fontWeight: FontWeight.w800),
            ),
            onPressed: total == null || _sending ? null : _confirm,
            icon: _sending ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded),
            label: Text(total == null ? tr('تأكيد الدفع') : trf('تأكيد الدفع · :t', {'t': money(total)})),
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

/// قفل الكاشير اللوحي: يدخل الموظف رمزه السريع (رمز الموافقة) فيصير هو المستخدم على الجهاز بالصندوق نفسه.
/// ومن لا رمز له تطلب منه الشاشة تعيينه وتأكيده ثم يكمل (BUG-4670)، ويبقى «موظف آخر له رمز» للتبديل
class TabletLockView extends StatefulWidget {
  const TabletLockView({super.key});

  @override
  State<TabletLockView> createState() => _TabletLockViewState();
}

class _TabletLockViewState extends State<TabletLockView> {
  String _pin = '';
  String? _error;
  bool _busy = false;
  /// الرمز الأول أثناء التعيين، وننتظر تأكيده
  String? _first;
  /// اختار موظف آخر الدخول برمزه بدل تعيين رمز لصاحب الجلسة
  bool _other = false;

  bool get _setting => !_other && context.read<AppState>().user?.hasPin == false;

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
    final setting = _setting;
    if (setting && _first == null) {
      return setState(() {
        _first = _pin;
        _pin = '';
      });
    }
    if (setting && _pin != _first) {
      return setState(() {
        _error = tr('الرمزان غير متطابقين، أعد إدخاله.');
        _first = null;
        _pin = '';
      });
    }
    setState(() => _busy = true);
    try {
      final app = context.read<AppState>();
      setting ? await app.setOwnPin(_first!, _pin) : await app.unlockTablet(_pin);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _first = null;
        });
      }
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
    final setting = _setting;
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
                Text(
                  !setting ? tr('أدخل رمزك للمتابعة') : (_first == null ? tr('عيّن رمزك السري') : tr('أكّد رمزك السري')),
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                if (setting)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      _first == null ? trf('ليس لـ«:name» رمز بعد: اختر من 4 إلى 6 أرقام تفتح بها الجهاز.', {'name': app.user?.name ?? ''}) : tr('أدخل الرمز نفسه مرة أخرى.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.onSurfaceVariant),
                    ),
                  ),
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
                if (app.user?.hasPin == false)
                  TextButton(
                    onPressed: () => setState(() {
                      _other = !_other;
                      _first = null;
                      _pin = '';
                      _error = null;
                    }),
                    child: Text(_other ? tr('عيّن رمزك السري') : tr('موظف آخر له رمز')),
                  ),
                TextButton(onPressed: _logout, child: Text(tr('الخروج من الحساب'))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
