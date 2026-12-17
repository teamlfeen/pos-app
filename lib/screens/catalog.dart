import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../adaptive.dart';
import '../api.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import '../l10n.dart';
import 'home.dart';
import 'registers.dart';
import 'notifications.dart';
import 'scanner.dart';

final _codePattern = RegExp(r'^[A-Za-z0-9_-]{4,64}$');

class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  List<Category> _categories = [];
  int? _category;
  final List<Product> _items = [];
  int _page = 1;
  bool _hasMore = false;
  bool _loading = false;
  String? _error;
  int? _registerId;
  int? _partyId;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_hasMore && !_loading && _scroll.position.extentAfter < 400) _load(more: true);
    });
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  // الماسح المدمج (أجهزة Sunmi وأمثالها، TAS-3284) يكتب الرمز كلوحة مفاتيح ثم Enter: يُضاف الصنف ولو لم يكن حقل البحث في التركيز.
  // أحرف متتابعة بسرعة الماسح فقط (أقل من 60 ملي ثانية بينها)، فلا تُلتقط كتابة الموظف
  final _wedge = StringBuffer();
  DateTime _wedgeAt = DateTime(0);

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    if (FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null) return false;
    final now = DateTime.now();
    if (now.difference(_wedgeAt).inMilliseconds > 60) _wedge.clear();
    _wedgeAt = now;
    if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) {
      final code = _wedge.toString().trim();
      _wedge.clear();
      if (code.length >= 4 && context.read<AppState>().register != null) addByBarcode(context, code);
      return code.length >= 4;
    }
    final ch = e.character;
    if (ch != null && ch.length == 1 && RegExp(r'[0-9A-Za-z_-]').hasMatch(ch)) _wedge.write(ch);
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // تغيير الصندوق = أسعار ورصيد مختلف
    // وتغيير العميل = أسعار قائمته (جملة/شركات)
    final app = context.watch<AppState>();
    final id = app.register?.id, party = app.customer?.id;
    if (id != null && (id != _registerId || party != _partyId)) {
      _registerId = id;
      _partyId = party;
      _load();
      if (_categories.isEmpty) _loadCategories();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadCategories() async {
    try {
      final list = await context.read<AppState>().api.categories();
      if (mounted) setState(() => _categories = list);
    } catch (_) {}
  }

  Future<void> _load({bool more = false}) async {
    final app = context.read<AppState>();
    if (app.register == null) return;
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await app.api.products(registerId: app.register!.id, q: _search.text.trim(), categoryId: _category, page: more ? _page + 1 : 1, partyId: app.customer?.id);
      if (seq != _seq || !mounted) return;
      setState(() {
        if (!more) _items.clear();
        _items.addAll(page.items);
        _page = page.page;
        _hasMore = page.hasMore;
      });
    } on ApiException catch (e) {
      if (seq == _seq && mounted) setState(() => _error = e.message);
    } finally {
      if (seq == _seq && mounted) setState(() => _loading = false);
    }
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  /// Enter في البحث: لو شكله باركود (أو قارئ باركود خارجي) يضيف مباشرة
  Future<void> _onSubmit(String v) async {
    final code = v.trim();
    if (_codePattern.hasMatch(code) && await addByBarcode(context, code, quietMiss: true)) {
      _search.clear();
      _load();
    }
  }

  Future<void> _scan() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ScannerScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => pickRegister(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const BrandMark(size: 34),
              const SizedBox(width: 10),
              Flexible(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(app.register!.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  Text(app.register!.branch.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                ]),
              ),
              const Icon(Icons.expand_more_rounded, size: 20),
            ]),
          ),
        ),
        actions: [
          const NotesBell(),
          IconButton.filledTonal(tooltip: tr('مسح باركود'), onPressed: _scan, icon: const Icon(Icons.qr_code_scanner_rounded)),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            controller: _search,
            onChanged: _onSearch,
            onSubmitted: _onSubmit,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: tr('ابحث بالاسم أو الرمز أو الباركود'),
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: tr('مسح'),
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _search.clear();
                        _load();
                      }),
            ),
          ),
        ),
        if (_categories.isNotEmpty)
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _CategoryChip(tr('الكل'), _category == null, () => _pickCategory(null)),
                for (final cat in _categories) _CategoryChip(cat.name, _category == cat.id, () => _pickCategory(cat.id)),
              ],
            ),
          ),
        if (_loading && _items.isEmpty) const LinearProgressIndicator(minHeight: 2),
        Expanded(child: _body(c)),
      ]),
      // على الشاشة العريضة السلة ظاهرة بجانب الأصناف
      floatingActionButton: app.cartCount == 0 || isWide(context)
          ? null
          : FloatingActionButton.extended(
              onPressed: () => HomeShell.goTo(context, 1),
              icon: const Icon(Icons.shopping_bag_rounded),
              label: Text('${app.cartCount} · ${money(app.cartTotal)}'),
            ),
    );
  }

  void _pickCategory(int? id) {
    setState(() => _category = id);
    _load();
  }

  Widget _body(ColorScheme c) {
    if (_error != null && _items.isEmpty) {
      return EmptyState(icon: Icons.wifi_off_rounded, title: _error!, action: OutlinedButton(onPressed: _load, child: Text(tr('إعادة المحاولة'))));
    }
    if (!_loading && _items.isEmpty) {
      return EmptyState(
        icon: Icons.inventory_2_outlined,
        title: tr('لا توجد أصناف'),
        subtitle: _search.text.isEmpty ? null : tr('جرّب كلمة أخرى أو امسح الباركود.'),
      );
    }
    // الشاشة العريضة: عمود لكل 300 نقطة تقريبًا، وكل صف بارتفاع أطول بطاقة فيه
    return LayoutBuilder(builder: (context, box) {
      final cols = ((box.maxWidth - 32) / 300).floor().clamp(1, 4);
      final rows = (_items.length / cols).ceil();
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(16, 4, 16, isWide(context) ? 24 : 96),
          itemCount: rows + (_hasMore ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, r) {
            if (r == rows) return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)));
            if (cols == 1) return ProductTile(_items[r]);
            return IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var k = 0; k < cols; k++) ...[
                  if (k > 0) const SizedBox(width: 10),
                  Expanded(child: r * cols + k < _items.length ? ProductTile(_items[r * cols + k]) : const SizedBox()),
                ],
              ]),
            );
          },
        ),
      );
    });
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip(this.label, this.selected, this.onTap);

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8, bottom: 6),
      child: ChoiceChip(
        label: Text(label, style: TextStyle(color: selected ? c.onPrimary : c.onSurface, fontWeight: selected ? FontWeight.w700 : null)),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => onTap(),
      ),
    );
  }
}

class ProductTile extends StatelessWidget {
  const ProductTile(this.p, {super.key});

  final Product p;

  @override
  Widget build(BuildContext context) {
    if (p.group != null) return _GroupTile(p.group!);
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final inCart = app.qtyOf(p);
    final out = p.stock != null && p.stock! <= 0;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _add(context),
        onLongPress: p.units.isEmpty ? null : () => _chooseUnit(context),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            ProductThumb(
              image: p.image,
              child: p.isBundle
                  ? Icon(Icons.inventory_2_outlined, color: c.onSurfaceVariant)
                  : Text(p.name.characters.first, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, height: 1.35)),
                if (p.isBundle)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(trf('طقم: :items', {'items': p.bundle.map((b) => '${qty(b.quantity)} × ${b.name}').join(' + ')}),
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.35, color: c.onSurfaceVariant)),
                  ),
                const SizedBox(height: 4),
                Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(p.sku, style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                  if (p.stock != null)
                    Text(out ? (p.isBundle ? tr('المكونات غير متوفرة') : tr('نفد من المعرض')) : trf('متوفر :n :unit', {'n': qty(p.stock!), 'unit': p.isBundle ? tr('طقم') : p.unit}),
                        style: TextStyle(fontSize: 12, color: out ? c.error : c.onSurfaceVariant, fontWeight: out ? FontWeight.w700 : null)),
                  if (p.stock == null && p.noStockLabel != null) Text(tr(p.noStockLabel!), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                  if (p.units.isNotEmpty)
                    Text('+ ${p.units.map((u) => u.name).join('، ')}', style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                ]),
              ]),
            ),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(money(p.price), style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              inCart > 0
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(999)),
                      child: Text('× ${qty(inCart)}', style: TextStyle(color: c.onPrimary, fontWeight: FontWeight.w700, fontSize: 12.5)),
                    )
                  : Icon(Icons.add_circle_outline_rounded, color: c.onSurfaceVariant),
            ]),
          ]),
        ),
      ),
    );
  }

  void _add(BuildContext context) {
    if (p.units.isNotEmpty) return _chooseUnit(context);
    context.read<AppState>().add(p);
    toast(context, trf('أُضيف :name', {'name': p.name}));
  }

  void _chooseUnit(BuildContext context) {
    final app = context.read<AppState>();
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(p.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(tr('اختر الوحدة'), style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 12),
            for (final u in p.allUnits)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton(
                  onPressed: () {
                    app.add(p, unitId: u.id);
                    Navigator.pop(ctx);
                    toast(context, trf('أُضيف :name (:unit)', {'name': p.name, 'unit': u.name}));
                  },
                  child: Row(children: [
                    Text(u.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (u.factor != 1) Text('  ·  ${qty(u.factor)} ${p.unit}', style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
                    const Spacer(),
                    Text(money(u.price), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// كرت صنف بمتغيرات: الاسم، عدد المتغيرات، مدى السعر والمخزون، والضغط يفتح اختيار المتغير
class _GroupTile extends StatelessWidget {
  const _GroupTile(this.g);

  final VariantGroup g;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final inCart = app.cart.where((l) => l.product.parentId == g.parentId).fold<double>(0, (s, l) => s + l.quantity * l.unit.factor);
    final out = g.stock != null && g.stock! <= 0;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showVariantPicker(context, g.parentKey),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            ProductThumb(image: g.image, child: Icon(Icons.style_outlined, color: c.onSurface)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(g.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, height: 1.35)),
                const SizedBox(height: 4),
                Wrap(spacing: 8, runSpacing: 2, children: [
                  Text(g.count == 2 ? tr('متغيران') : trf(g.count >= 3 && g.count <= 10 ? ':n متغيرات' : ':n متغير', {'n': g.count}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                  if (g.stock != null)
                    Text(out ? tr('نفد من المعرض') : trf('متوفر :n', {'n': qty(g.stock!)}),
                        style: TextStyle(fontSize: 12, color: out ? c.error : c.onSurfaceVariant, fontWeight: out ? FontWeight.w700 : null)),
                ]),
              ]),
            ),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(g.priceMin == g.priceMax ? money(g.priceMin) : trf('من :v', {'v': money(g.priceMin)}), style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              inCart > 0
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(999)),
                      child: Text('× ${qty(inCart)}', style: TextStyle(color: c.onPrimary, fontWeight: FontWeight.w700, fontSize: 12.5)),
                    )
                  : Icon(Icons.tune_rounded, color: c.onSurfaceVariant),
            ]),
          ]),
        ),
      ),
    );
  }
}

Future<void> showVariantPicker(BuildContext context, String parentKey) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => _VariantSheet(parentKey),
    );

class _VariantSheet extends StatefulWidget {
  const _VariantSheet(this.parentKey);

  final String parentKey;

  @override
  State<_VariantSheet> createState() => _VariantSheetState();
}

class _VariantSheetState extends State<_VariantSheet> {
  VariantSet? _set;
  String? _error;
  final Map<String, String> _picked = {};
  int _qty = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    try {
      final set = await app.api.variants(widget.parentKey, app.register!.id, partyId: app.customer?.id);
      if (!mounted) return;
      setState(() {
        _set = set;
        // لو كل خيار له قيمة وحدة، نختارها مباشرة
        for (final o in set.options) {
          if (o.values.length == 1) _picked[o.name] = o.values.first;
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final set = _set;
    final v = set?.match(_picked);
    final out = v != null && v.stock != null && v.stock! < _qty;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: set == null
            ? SizedBox(height: 160, child: Center(child: _error != null ? Text(_error!) : const CircularProgressIndicator(strokeWidth: 2.4)))
            : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(set.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(trf('اختر :options', {'options': set.options.map((o) => o.name).join(tr(' و'))}), style: TextStyle(color: c.onSurfaceVariant)),
                for (final o in set.options) ...[
                  const SizedBox(height: 14),
                  Text(o.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final val in o.values)
                      _ValueChip(
                        // الأحجام (TAS-3404): اسم الحجم بلغة الواجهة وسعره على الشريحة
                        label: set.sizes ? _sizeLabel(set, o.name, val) : val,
                        selected: _picked[o.name] == val,
                        available: set.available(o.name, val, _picked),
                        onTap: () => setState(() => _picked[o.name] == val ? _picked.remove(o.name) : _picked[o.name] = val),
                      ),
                  ]),
                ],
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
                  child: v == null
                      ? Text(trf('اختر :options لعرض السعر والرصيد', {'options': set.options.where((o) => _picked[o.name] == null).map((o) => o.name).join(tr(' و'))}),
                          style: TextStyle(color: c.onSurfaceVariant))
                      : Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(v.variantLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 2),
                              Text('${v.sku}${v.stock == null ? (v.noStockLabel == null ? '' : '  ·  ${tr(v.noStockLabel!)}') : '  ·  ${v.stock! <= 0 ? tr('نفد من المعرض') : trf('متوفر :n :unit', {'n': qty(v.stock!), 'unit': v.unit})}'}',
                                  style: TextStyle(fontSize: 12, color: v.stock != null && v.stock! <= 0 ? c.error : c.onSurfaceVariant)),
                            ]),
                          ),
                          Text(money(v.price), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                        ]),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  IconButton.outlined(tooltip: tr('إنقاص'), onPressed: _qty > 1 ? () => setState(() => _qty--) : null, icon: const Icon(Icons.remove_rounded)),
                  SizedBox(width: 44, child: Text('$_qty', textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                  IconButton.outlined(tooltip: tr('زيادة'), onPressed: () => setState(() => _qty++), icon: const Icon(Icons.add_rounded)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: v == null
                          ? null
                          : () {
                              context.read<AppState>().add(v, qty: _qty.toDouble());
                              Navigator.pop(context);
                              toast(context, trf('أُضيف :name', {'name': v.name}) + (out ? tr(' — الرصيد أقل من الكمية') : ''));
                            },
                      icon: const Icon(Icons.add_shopping_cart_rounded),
                      label: Text(v == null ? tr('أضف للسلة') : trf('أضف · :v', {'v': money(v.price * _qty)})),
                    ),
                  ),
                ]),
              ]),
      ),
    );
  }
}

String _sizeLabel(VariantSet set, String option, String value) {
  final v = set.variants.where((v) => v.variant[option] == value).firstOrNull;
  return v == null ? value : '${v.variantShown}  ${money(v.price)}';
}

class _ValueChip extends StatelessWidget {
  const _ValueChip({required this.label, required this.selected, required this.available, required this.onTap});

  final String label;
  final bool selected;
  final bool available;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label,
          style: TextStyle(
            color: selected ? c.onPrimary : (available ? c.onSurface : c.onSurfaceVariant),
            fontWeight: selected ? FontWeight.w700 : null,
            decoration: available || selected ? null : TextDecoration.lineThrough,
          )),
      tooltip: available ? null : tr('غير متوفر مع الاختيار الحالي'),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onTap(),
    );
  }
}

/// يضيف صنف بالباركود (باركود الكرتون = كرتون). يرجّع true لو أُضيف.
Future<bool> addByBarcode(BuildContext context, String code, {bool quietMiss = false}) async {
  final app = context.read<AppState>();
  try {
    final (p, unitId) = await app.api.barcode(code, app.register!.id, partyId: app.customer?.id);
    app.add(p, unitId: unitId);
    if (context.mounted) toast(context, unitId != null ? trf('أُضيف :name (:unit)', {'name': p.name, 'unit': p.unitById(unitId).name}) : trf('أُضيف :name', {'name': p.name}));
    return true;
  } on ApiException catch (e) {
    if (context.mounted && !(quietMiss && e.status == 404)) toast(context, e.status == 404 ? trf('الباركود :code غير معروف', {'code': code}) : e.message);
    return false;
  }
}
