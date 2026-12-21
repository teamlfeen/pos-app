import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../adaptive.dart';
import '../api.dart';
import '../models.dart';
import '../state.dart';
import '../numbers.dart';
import '../theme.dart';
import '../widgets.dart';
import '../l10n.dart';
import 'checkout.dart';
import 'home.dart';
import 'pos_invoices.dart';
import 'quote.dart';
import 'requests.dart';

class CartScreen extends StatefulWidget {
  const CartScreen({super.key});

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  bool _sending = false;
  late final _notes = TextEditingController(text: context.read<AppState>().cartNotes);

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final app = context.read<AppState>();
    setState(() => _sending = true);
    try {
      final req = await app.submit();
      _notes.clear();
      if (!mounted) return;
      toast(context, trf('أُرسل الطلب :n للصندوق', {'n': req.number}));
      HomeShell.goTo(context, 2);
      Navigator.push(context, MaterialPageRoute(builder: (_) => RequestDetailScreen(requestKey: req.key, initial: req)));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    if (app.cart.isEmpty) {
      if (_notes.text.isNotEmpty) _notes.clear();
      return Scaffold(
        appBar: AppBar(title: Text(tr('السلة'))),
        body: EmptyState(
          icon: Icons.shopping_bag_outlined,
          title: tr('السلة فارغة'),
          subtitle: tr('أضف أصنافًا من شاشة البيع أو امسح الباركود.'),
          action: sideCart(context) ? null : FilledButton.icon(onPressed: () => HomeShell.goTo(context, 0), icon: const Icon(Icons.storefront_rounded), label: Text(tr('ابدأ البيع'))),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(trf('السلة (:n)', {'n': app.cartCount})),
        actions: [
          TextButton.icon(
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(tr('تفريغ السلة؟')),
                  content: Text(tr('سيتم حذف كل الأصناف والعميل والملاحظة.')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('تفريغ'))),
                  ],
                ),
              );
              if (ok == true) app.clearCart();
            },
            icon: const Icon(Icons.delete_sweep_outlined),
            label: Text(tr('تفريغ')),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        for (final l in app.cart) ...[_LineCard(l), const SizedBox(height: 10)],
        const SizedBox(height: 6),
        _CustomerField(),
        const SizedBox(height: 10),
        TextField(
          controller: _notes,
          onChanged: (v) => app.cartNotes = v,
          maxLength: 500,
          minLines: 1,
          maxLines: 3,
          decoration: InputDecoration(labelText: tr('ملاحظة للكاشير'), hintText: tr('مثلاً: العميل ينتظر عند الصندوق'), prefixIcon: const Icon(Icons.sticky_note_2_outlined)),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.outline))),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            InfoRow(tr('الضريبة (تقديرية)'), money(app.cartVat)),
            InfoRow(tr('الإجمالي التقديري'), money(app.cartTotal), bold: true),
            const SizedBox(height: 4),
            Text(trf('إلى :register · :branch', {'register': app.register!.name, 'branch': app.register!.branch.name}) + (app.register!.isOpen ? '' : ' (${tr('الصندوق مغلق حالياً')})'),
                style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
            const SizedBox(height: 10),
            // جهاز الكاشير (TAS-3284): من له صلاحية البيع يصدر الفاتورة من الجهاز مباشرة على وردية الصندوق
            if (app.canSell) ...[
              SizedBox(
                width: double.infinity,
                child: app.register!.isOpen
                    ? FilledButton.icon(
                        onPressed: _sending ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CheckoutScreen())),
                        icon: const Icon(Icons.point_of_sale_rounded),
                        label: Text(tr('الدفع وإصدار الفاتورة')),
                      )
                    : OutlinedButton.icon(
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PosInvoicesScreen())),
                        icon: const Icon(Icons.lock_open_rounded),
                        label: Text(tr('افتح الوردية للبيع من الجهاز')),
                      ),
              ),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              // مع البيع من الجهاز يصير طلب الفاتورة زرًا ثانويًا
              child: Builder(builder: (_) {
                final onPressed = _sending || !(app.user?.can('request-invoice') ?? false) ? null : _send;
                final icon = _sending ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2)) : const Icon(Icons.send_rounded);
                final label = Text(app.user?.can('request-invoice') ?? false ? tr('إرسال طلب الفاتورة للصندوق') : tr('ما عندك صلاحية طلب فاتورة'));
                return app.canSell
                    ? OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label)
                    : FilledButton.icon(onPressed: onPressed, icon: icon, label: label);
              }),
            ),
            if (app.user?.can('quote') ?? false) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _sending
                      ? null
                      : () async {
                          setState(() => _sending = true);
                          await startQuote(context);
                          if (mounted) setState(() => _sending = false);
                        },
                  icon: const Icon(Icons.request_quote_outlined),
                  label: Text(tr('عرض سعر للعميل (رابط وواتساب)')),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _LineCard extends StatelessWidget {
  const _LineCard(this.l);

  final CartLine l;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final c = Theme.of(context).colorScheme;
    final p = l.product;
    final canDiscount = app.user?.can('discount') ?? false;
    final baseQty = l.quantity * l.unit.factor;
    final short = p.stock != null && baseQty > p.stock!;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, height: 1.35)),
                const SizedBox(height: 2),
                Text('${money(l.price)} / ${l.unit.name}${p.vatRate > 0 ? '' : ' · ${tr('بدون ضريبة')}'}', style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
                if (short)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(trf('المتوفر في المعرض :n :unit فقط', {'n': qty(p.stock!), 'unit': p.unit}), style: TextStyle(color: c.error, fontSize: 12.5, fontWeight: FontWeight.w700)),
                  ),
              ]),
            ),
            IconButton(tooltip: tr('حذف'), onPressed: () => app.remove(l), icon: const Icon(Icons.close_rounded, size: 20), visualDensity: VisualDensity.compact),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            _Stepper(l),
            if (p.units.isNotEmpty)
              _Pill(
                icon: Icons.inventory_2_outlined,
                label: l.unit.name,
                onTap: () async {
                  final picked = await showModalBottomSheet<ProductUnit>(
                    context: context,
                    builder: (ctx) => SafeArea(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        for (final u in p.allUnits)
                          ListTile(
                            title: Text(u.name),
                            subtitle: u.factor == 1 ? null : Text('${qty(u.factor)} ${p.unit}'),
                            trailing: Text(money(u.price), style: const TextStyle(fontWeight: FontWeight.w700)),
                            selected: u.id == l.unitId,
                            onTap: () => Navigator.pop(ctx, u),
                          ),
                      ]),
                    ),
                  );
                  if (picked != null) app.setUnit(l, picked.id);
                },
              ),
            if (canDiscount)
              _Pill(
                icon: Icons.sell_outlined,
                label: l.discount > 0 ? trf('خصم :v', {'v': money(l.discount)}) : tr('خصم'),
                onTap: () async {
                  final v = await _askNumber(context, tr('خصم على السطر (:sar)').replaceAll(':sar', sar), l.discount);
                  if (v != null) app.setDiscount(l, v);
                },
              ),
            Text(money(l.total(app.pricesIncludeVat)), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
          ]),
        ]),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper(this.l);

  final CartLine l;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final c = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(border: Border.all(color: c.outline), borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
          tooltip: tr('إنقاص'),
          visualDensity: VisualDensity.compact,
          onPressed: () => app.setQty(l, l.quantity - 1),
          icon: Icon(l.quantity <= 1 ? Icons.delete_outline_rounded : Icons.remove_rounded, size: 19),
        ),
        InkWell(
          onTap: () async {
            final v = await _askNumber(context, trf('الكمية (:unit)', {'unit': l.unit.name}), l.quantity);
            if (v != null) app.setQty(l, v);
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 30),
            child: Text(qty(l.quantity), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
          ),
        ),
        IconButton(tooltip: tr('زيادة'), visualDensity: VisualDensity.compact, onPressed: () => app.setQty(l, l.quantity + 1), icon: const Icon(Icons.add_rounded, size: 19)),
      ]),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(border: Border.all(color: c.outline), borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 17),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          const Icon(Icons.expand_more_rounded, size: 17),
        ]),
      ),
    );
  }
}

Future<double?> _askNumber(BuildContext context, String title, double initial) async {
  final ctrl = TextEditingController(text: initial == 0 ? '' : qty(initial).replaceAll(',', ''));
  final v = await showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textDirection: TextDirection.ltr,
        onSubmitted: (s) => Navigator.pop(ctx, parseAmount(s) ?? 0),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, parseAmount(ctrl.text) ?? 0), child: Text(tr('حفظ'))),
      ],
    ),
  );
  ctrl.dispose();
  return v;
}

/// العميل اختياري (فاتورة باسم شركة/عميل مسجل)
class _CustomerField extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final cust = app.customer;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: CircleAvatar(backgroundColor: c.surfaceContainerHigh, foregroundColor: c.onSurface, child: const Icon(Icons.person_outline_rounded)),
        title: Text(cust?.name ?? tr('عميل نقدي'), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(cust == null
            ? tr('اضغط لاختيار عميل مسجل أو شركة')
            : [if (cust.priceList != null) trf('أسعار :list', {'list': cust.priceList!}), cust.phone, if (cust.vatNumber != null) trf('ض: :vat', {'vat': cust.vatNumber!}), if (cust.loyaltyPoints > 0) trf(':n نقطة ولاء', {'n': cust.loyaltyPoints})].whereType<String>().join(' · ')),
        trailing: cust == null ? const Icon(Icons.chevron_right_rounded) : IconButton(tooltip: tr('إزالة العميل'), onPressed: () => app.setCustomer(null), icon: const Icon(Icons.close_rounded)),
        onTap: () async {
          final picked = await showModalBottomSheet<Customer>(context: context, isScrollControlled: true, builder: (_) => const _CustomerPicker());
          if (picked != null) app.setCustomer(picked);
        },
      ),
    );
  }
}

class _CustomerPicker extends StatefulWidget {
  const _CustomerPicker();

  @override
  State<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends State<_CustomerPicker> {
  List<Customer> _list = [];
  bool _loading = true;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load(String q) async {
    setState(() => _loading = true);
    try {
      final list = await context.read<AppState>().api.customers(q);
      if (mounted) setState(() => _list = list);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .7,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              autofocus: true,
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 300), () => _load(v.trim()));
              },
              decoration: InputDecoration(hintText: tr('الاسم أو الجوال أو الرقم الضريبي'), prefixIcon: const Icon(Icons.search_rounded)),
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _list.isEmpty && !_loading
                ? EmptyState(icon: Icons.person_search_outlined, title: tr('لا يوجد عميل بهذا البحث'))
                : ListView.separated(
                    itemCount: _list.length,
                    separatorBuilder: (_, _) => const Divider(indent: 16, endIndent: 16),
                    itemBuilder: (ctx, i) {
                      final cu = _list[i];
                      return ListTile(
                        title: Text(cu.name),
                        subtitle: Text([if (cu.priceList != null) trf('قائمة :list', {'list': cu.priceList!}), cu.phone, if (cu.vatNumber != null) trf('ض: :vat', {'vat': cu.vatNumber!}), if (cu.loyaltyPoints > 0) trf(':n نقطة', {'n': cu.loyaltyPoints})].whereType<String>().join(' · ')),
                        onTap: () => Navigator.pop(context, cu),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
