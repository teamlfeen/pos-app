import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart';
import 'pos_invoices.dart';
import 'printer_settings.dart';
import 'store_order.dart';
import '../l10n.dart';

/// «طلباتي» في وضع البيع (TAS-3840): فواتير الصندوق وطلبات المتجر الإلكتروني في مكان واحد،
/// ومنها طباعة الفاتورة وقائمة التجهيز والبوليصة على طابعات الجهاز
class SalesOrdersScreen extends StatelessWidget {
  const SalesOrdersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.select<AppState, bool>((a) => (a.user?.onlineStore ?? false) && (a.user?.can('sell') ?? false));
    if (!store) return const PosInvoicesScreen();
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('طلباتي')),
          bottom: TabBar(tabs: [Tab(text: tr('الفواتير')), Tab(text: tr('طلبات المتجر'))]),
        ),
        body: const TabBarView(children: [PosInvoicesScreen(embedded: true), StoreOrdersList()]),
      ),
    );
  }
}

/// طلبات المتجر الإلكتروني: المفتوحة (الجديد أولًا) والمكتملة والملغاة، والبحث برقم الطلب أو العميل أو الجوال
class StoreOrdersList extends StatefulWidget {
  const StoreOrdersList({super.key});

  @override
  State<StoreOrdersList> createState() => _StoreOrdersListState();
}

class _StoreOrdersListState extends State<StoreOrdersList> {
  String _tab = 'active';
  String _q = '';
  List<Map<String, dynamic>> _tabs = [];
  final List<Map<String, dynamic>> _items = [];
  bool _more = false;
  int _page = 1;
  bool _loading = true;
  String? _error;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load({bool next = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await context.read<AppState>().api.storeOrders(tab: _tab, q: _q, page: next ? _page + 1 : 1);
      if (!mounted) return;
      setState(() {
        _tabs = (r['tabs'] as List).cast<Map<String, dynamic>>();
        if (!next) _items.clear();
        _items.addAll((r['items'] as List).cast<Map<String, dynamic>>());
        _more = r['more'] == true;
        _page = (r['page'] as num).toInt();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final t in _tabs.isEmpty ? [{'key': 'active', 'label': tr('المفتوحة'), 'count': 0}] : _tabs)
            ChoiceChip(
              key: Key('store-tab-${t['key']}'),
              label: Text((t['count'] as num) > 0 && t['key'] == 'active' ? '${t['label']} (${t['count']})' : '${t['label']}'),
              selected: _tab == t['key'],
              onSelected: (_) {
                setState(() => _tab = '${t['key']}');
                _load();
              },
            ),
        ]),
        const SizedBox(height: 12),
        TextField(
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('رقم الطلب أو العميل أو الجوال'), isDense: true),
          textInputAction: TextInputAction.search,
          onChanged: (v) {
            _q = v.trim();
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 400), _load);
          },
        ),
        const SizedBox(height: 12),
        if (_error != null) ...[ErrorBox(_error!), const SizedBox(height: 12)],
        if (!_loading && _error == null && _items.isEmpty)
          EmptyState(icon: Icons.shopping_bag_outlined, title: tr('لا طلبات'), subtitle: tr('طلبات المتجر الإلكتروني في فروعك تظهر هنا.')),
        for (final o in _items) _StoreOrderCard(o, onChanged: _load),
        if (_loading) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (_more && !_loading) TextButton(onPressed: () => _load(next: true), child: Text(tr('عرض المزيد'))),
      ]),
    );
  }
}

class _StoreOrderCard extends StatelessWidget {
  const _StoreOrderCard(this.o, {required this.onChanged});

  final Map<String, dynamic> o;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final invoice = o['invoice'] as Map<String, dynamic>?;
    final busy = app.printer.busy;
    final fresh = o['status'] == 'new';
    // كل مستند على طابعته (البوليصة على طابعة البوليصات): بلا طابعة جاهزة يُعرض إعدادها بدل صفحة الويب
    void print(String kind, String key) => app.printer.readyFor(kind) ? printWithFeedback(context, () => app.printOnDevice(kind, key)) : needPrinter(context, kind);
    // الطلب شاشة أصلية في التطبيق لا صفحة متصفح (طلب حسن 23/12)
    Future<void> open() async {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => StoreOrderScreen(orderKey: '${o['key']}', number: '${o['number']}')));
      onChanged();
    }

    // الطباعة من البطاقة نفسها كالفواتير، والطلب كاملًا وإجراءاته بالضغط عليه
    return Card(
      key: Key('store-order-${o['key']}'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Flexible(child: Text('\u2066${o['number']}\u2069', style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: fresh ? c.onSurface : null,
                  border: Border.all(color: c.outlineVariant),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text('${o['status_label']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fresh ? c.surface : c.onSurfaceVariant)),
              ),
              const Spacer(),
              Text(money((o['total'] as num).toDouble()), style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(
                child: Text(
                  [o['customer'], o['fulfilment'], '\u2066${o['time']}\u2069'].whereType<String>().where((s) => s.trim().isNotEmpty).join(' · '),
                  style: TextStyle(color: c.onSurfaceVariant),
                ),
              ),
            ]),
            if (o['awb'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('${o['carrier'] ?? tr('البوليصة')} · \u2066${o['awb']}\u2069', style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
              ),
            const SizedBox(height: 4),
            Wrap(spacing: 4, children: [
              if (o['awb'] != null)
                TextButton.icon(key: Key('store-waybill-${o['key']}'), onPressed: busy ? null : () => print('waybill', '${o['key']}'), icon: const Icon(Icons.local_shipping_outlined, size: 18), label: Text(tr('البوليصة'))),
              if (invoice != null)
                TextButton.icon(onPressed: busy ? null : () => print('invoice', '${invoice['key']}'), icon: const Icon(Icons.receipt_long_outlined, size: 18), label: Text(tr('الفاتورة'))),
              TextButton.icon(onPressed: busy ? null : () => print('pick-list', '${o['key']}'), icon: const Icon(Icons.checklist_rounded, size: 18), label: Text(tr('قائمة التجهيز'))),
              TextButton.icon(onPressed: open, icon: const Icon(Icons.chevron_left_rounded, size: 18), label: Text(tr('تفاصيل الطلب'))),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// لا طابعة جاهزة لهذا المستند: إعدادها في خطوة واحدة، والطباعة بعدها من الزر نفسه
Future<void> needPrinter(BuildContext context, String kind) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.print_disabled_rounded),
        title: Text(kind == 'waybill' ? tr('اختر طابعة البوليصات') : tr('اختر طابعة الفواتير')),
        content: Text(kind == 'waybill' ? tr('البوليصة تُطبع على طابعة البوليصات في هذا الجهاز (بلوتوث أو شبكة). اخترها مرة واحدة، ثم اطبع من الزر نفسه.') : tr('اختر طابعة لهذا الجهاز مرة واحدة، ثم اطبع من الزر نفسه.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء'))),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()));
            },
            child: Text(tr('إعداد الطابعة')),
          ),
        ],
      ),
    );
