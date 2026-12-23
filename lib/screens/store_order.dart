import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart' show printWithFeedback;
import 'sales_orders.dart' show needPrinter;

/// طلب المتجر الإلكتروني شاشةً أصلية في وضع البيع (طلب حسن 23/12: «صفحة أصلية في التطبيق، لا صفحة متصفح»):
/// الحالة والعميل والأصناف والشحنة، والطباعة على طابعات الجهاز، والإجراء التالي كما في صفحة الطلب بالموقع
class StoreOrderScreen extends StatefulWidget {
  const StoreOrderScreen({super.key, required this.orderKey, required this.number});

  final String orderKey;
  final String number;

  @override
  State<StoreOrderScreen> createState() => _StoreOrderScreenState();
}

class _StoreOrderScreenState extends State<StoreOrderScreen> {
  Map<String, dynamic>? _o;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<AppState>().api.storeOrder(widget.orderKey);
      if (mounted) setState(() => (_o = (r['data'] as Map).cast<String, dynamic>(), _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _print(String kind, String key) {
    final app = context.read<AppState>();
    // فاتورة التوصيل للعميل على جهاز فيه طابعة ملصقات وحدها (جوال حسن 23/12): تُطبع عليها بدل ألا تُطبع
    final label = app.printer.labelTarget;
    if (kind == 'invoice' && !app.printer.readyFor('invoice') && label != null && app.printer.readyFor('waybill')) {
      printWithFeedback(context, () => app.printOnDevice(kind, key, via: label));
      return;
    }
    if (!app.printer.readyFor(kind)) {
      needPrinter(context, kind);
      return;
    }
    printWithFeedback(context, () => app.printOnDevice(kind, key));
  }

  Future<void> _run(Map<String, dynamic> a) async {
    final key = '${a['key']}';
    Map<String, dynamic>? body;
    switch (a['input']) {
      case 'awb':
        final awb = await _ask(tr('رقم البوليصة'), hint: tr('من موقع شركة الشحن'), ltr: true);
        if (awb == null) return;
        body = {'awb': awb};
      case 'reason':
        final reason = await _ask(tr('سبب الإلغاء'), quick: [tr('الصنف غير متوفر حاليًا'), tr('العنوان خارج نطاق التوصيل'), tr('تعذر التواصل مع العميل'), tr('طلب العميل الإلغاء')]);
        if (reason == null) return;
        body = {'reason': reason};
      case 'payment':
        body = await _payment(a);
        if (body == null) return;
    }
    if (a['confirm'] != null && mounted) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: Text('${a['confirm']}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text('${a['label']}')),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final r = await context.read<AppState>().api.storeOrderAction(widget.orderKey, key, body);
      if (!mounted) return;
      setState(() => _o = (r['data'] as Map).cast<String, dynamic>());
      toast(context, '${r['message']}');
      // الفاتورة بعد التحصيل والبوليصة فور إصدارها تُطبعان على طابعات الجهاز إن وُجدت (TAS-3834)
      final invoice = _o!['invoice'] as Map?;
      final app = context.read<AppState>();
      if (r['print'] == 'waybill' && app.printer.readyFor('waybill')) _print('waybill', widget.orderKey);
      if (r['print'] == 'invoice' && invoice != null && (app.printer.readyFor('invoice') || (app.printer.labelTarget != null && app.printer.readyFor('waybill')))) {
        _print('invoice', '${invoice['key']}');
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// نص قصير (رقم البوليصة أو سبب الإلغاء) مع اختيارات جاهزة
  Future<String?> _ask(String title, {String? hint, bool ltr = false, List<String> quick = const []}) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: c, autofocus: true, textDirection: ltr ? TextDirection.ltr : null, decoration: InputDecoration(hintText: hint)),
          if (quick.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final q in quick) ActionChip(label: Text(q), onPressed: () => c.text = q)]),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('رجوع'))),
          FilledButton(onPressed: () => c.text.trim().isEmpty ? null : Navigator.pop(ctx, c.text.trim()), child: Text(tr('متابعة'))),
        ],
      ),
    );
  }

  /// التحصيل في صندوق الفرع: الباقي على العميل نقدًا أو بالشبكة، والمدفوع في المتجر تصدر فاتورته وتُطبع بلا تحصيل
  Future<Map<String, dynamic>?> _payment(Map<String, dynamic> a) {
    final o = _o!;
    final registers = (o['registers'] as List).cast<Map>();
    final terminals = (o['terminals'] as List).cast<Map>();
    if (registers.isEmpty) {
      toast(context, tr('افتح وردية على صندوق في الفرع للتحصيل.'));
      return Future.value();
    }
    var register = registers.first['id'];
    var method = 'cash';
    var terminal = terminals.isEmpty ? null : terminals.first['id'];
    final due = (o['due'] as num).toDouble();
    return showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(due > 0 ? tr('التحصيل وإصدار الفاتورة') : '${a['label']}', style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(due > 0 ? trf('المطلوب من العميل: :amount', {'amount': money(due)}) : tr('الطلب مدفوع في المتجر، فلا تحصيل. تصدر فاتورته الآن وتُطبع للعميل.')),
              const SizedBox(height: 12),
              if (registers.length > 1)
                DropdownButtonFormField(
                  initialValue: register,
                  decoration: InputDecoration(labelText: tr('الصندوق')),
                  items: [for (final r in registers) DropdownMenuItem(value: r['id'], child: Text('${r['name']}'))],
                  onChanged: (v) => set(() => register = v),
                ),
              if (due > 0) ...[
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'cash', label: Text(tr('نقد')), icon: const Icon(Icons.payments_outlined)),
                    if (terminals.isNotEmpty) ButtonSegment(value: 'card', label: Text(tr('شبكة')), icon: const Icon(Icons.credit_card_rounded)),
                  ],
                  selected: {method},
                  onSelectionChanged: (s) => set(() => method = s.first),
                ),
                if (method == 'card' && terminals.length > 1) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField(
                    initialValue: terminal,
                    decoration: InputDecoration(labelText: tr('جهاز الشبكة')),
                    items: [for (final t in terminals) DropdownMenuItem(value: t['id'], child: Text('${t['name']}'))],
                    onChanged: (v) => set(() => terminal = v),
                  ),
                ],
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, {'cash_register_id': register, if (due > 0) 'method': method, if (due > 0 && method == 'card') 'payment_terminal_id': terminal}),
                child: Text(due > 0 ? tr('تم التسليم وإصدار الفاتورة') : '${a['label']}'),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final o = _o;
    return Scaffold(
      appBar: AppBar(title: Text('\u2066${widget.number}\u2069')),
      body: o == null
          ? (_error != null ? Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!)) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(onRefresh: _load, child: _body(o)),
    );
  }

  Widget _body(Map<String, dynamic> o) {
    final c = Theme.of(context).colorScheme;
    final app = context.watch<AppState>();
    final busy = _busy || app.printer.busy;
    final items = (o['items'] as List).cast<Map>();
    final ship = o['shipping'] as Map?;
    final invoice = o['invoice'] as Map?;
    final actions = (o['actions'] as List).cast<Map<String, dynamic>>();
    final muted = TextStyle(color: c.onSurfaceVariant);
    Widget row(String a, String b, {bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [Expanded(child: Text(a, style: bold ? null : muted)), Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w700 : null))]),
        );
    Widget card(String title, List<Widget> children) => Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w700)), const SizedBox(height: 8), ...children]),
          ),
        );

    return ListView(padding: const EdgeInsets.all(16), children: [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Chip(label: Text('${o['status_label']}'), visualDensity: VisualDensity.compact),
        Text([o['fulfilment'], o['branch'], o['created_at'] == null ? null : '\u2066${o['created_at']}\u2069'].whereType<String>().join(' · '), style: muted),
      ]),
      const SizedBox(height: 8),
      // الطباعة كالفواتير: كل مستند على طابعته
      Wrap(spacing: 4, children: [
        if (ship?['awb'] != null)
          FilledButton.tonalIcon(key: const Key('order-waybill'), onPressed: busy ? null : () => _print('waybill', widget.orderKey), icon: const Icon(Icons.local_shipping_outlined, size: 18), label: Text(tr('البوليصة'))),
        if (invoice != null)
          OutlinedButton.icon(onPressed: busy ? null : () => _print('invoice', '${invoice['key']}'), icon: const Icon(Icons.receipt_long_outlined, size: 18), label: Text(tr('الفاتورة'))),
        OutlinedButton.icon(onPressed: busy ? null : () => _print('pick-list', widget.orderKey), icon: const Icon(Icons.checklist_rounded, size: 18), label: Text(tr('قائمة التجهيز'))),
      ]),
      const SizedBox(height: 8),
      card(tr('العميل'), [
        Text('${o['customer']['name'] ?? ''}'),
        if (o['customer']['phone'] != null) Text('\u2066${o['customer']['phone']}\u2069', style: muted),
        if (o['address'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${o['address']}')),
        if (o['notes'] != null && '${o['notes']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(trf('ملاحظة العميل: :note', {'note': '${o['notes']}'}))),
      ]),
      card(tr('الأصناف'), [
        for (final i in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${num.parse('${i['quantity']}').toString().replaceAll(RegExp(r'\.0$'), '')}×', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${i['name']}'),
                  if ((i['options'] as List).isNotEmpty) Text((i['options'] as List).join('، '), style: muted),
                  if (i['note'] != null && '${i['note']}'.isNotEmpty) Text('${i['note']}', style: muted),
                ]),
              ),
              Text(money((i['total'] as num).toDouble())),
            ]),
          ),
        const Divider(),
        row(tr('المجموع'), money((o['subtotal'] as num).toDouble())),
        if ((o['delivery_fee'] as num) > 0) row(tr('التوصيل'), money((o['delivery_fee'] as num).toDouble())),
        row(tr('الإجمالي'), money((o['total'] as num).toDouble()), bold: true),
        if ((o['due'] as num) > 0 && invoice == null) row(tr('المطلوب عند التسليم'), money((o['due'] as num).toDouble()), bold: true),
        if (invoice != null) row(tr('الفاتورة'), '\u2066${invoice['number']}\u2069'),
      ]),
      if (ship != null)
        card(trf('الشحن: :name', {'name': '${ship['carrier'] ?? ''}'}), [
          if (ship['status'] != null) Text('${ship['status']}'),
          if (ship['awb'] != null) row(tr('رقم البوليصة'), '\u2066${ship['awb']}\u2069', bold: true),
          if (ship['cost'] != null) row(tr('التكلفة'), money((ship['cost'] as num).toDouble())),
          for (final e in (ship['events'] as List).cast<Map>())
            Padding(padding: const EdgeInsets.only(top: 4), child: Text('\u2066${e['at'] ?? ''}\u2069  ${e['text']}${e['city'] != null ? ' — ${e['city']}' : ''}', style: muted.copyWith(fontSize: 12))),
        ]),
      if (actions.isNotEmpty)
        card(tr('الإجراء التالي'), [
          for (final a in actions)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: switch (a['style']) {
                'primary' => FilledButton(key: Key('order-action-${a['key']}'), onPressed: _busy ? null : () => _run(a), child: Text('${a['label']}')),
                'danger' => TextButton(key: Key('order-action-${a['key']}'), onPressed: _busy ? null : () => _run(a), style: TextButton.styleFrom(foregroundColor: c.error), child: Text('${a['label']}')),
                _ => OutlinedButton(key: Key('order-action-${a['key']}'), onPressed: _busy ? null : () => _run(a), child: Text('${a['label']}')),
              },
            ),
        ]),
    ]);
  }
}
