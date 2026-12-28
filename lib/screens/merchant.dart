import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'notifications.dart';
import 'web_page.dart';

/// لوحة التاجر في «لفين بلس» (TAS-3384): الرئيسية (لوحة التحكم كما في الويب)، والمبيعات، والمخزون، والإشعارات، والمزيد.
/// شريط تبويبات iOS، ولكل تبويب تنقّله الخاص فيبقى مكانه عند الرجوع إليه.
class MerchantShell extends StatefulWidget {
  const MerchantShell({super.key});

  @override
  State<MerchantShell> createState() => _MerchantShellState();
}

class _MerchantShellState extends State<MerchantShell> {
  final _filter = MerchantFilter();
  final _tabs = CupertinoTabController();

  @override
  void dispose() {
    _filter.dispose();
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final pages = <(IconData, IconData, String, Widget)>[
      (CupertinoIcons.house, CupertinoIcons.house_fill, tr('الرئيسية'), const DashboardScreen()),
      if (app.merchantTab('sales')) (CupertinoIcons.doc_text, CupertinoIcons.doc_text_fill, tr('المبيعات'), const SalesScreen()),
      if (app.merchantTab('stock')) (CupertinoIcons.cube_box, CupertinoIcons.cube_box_fill, tr('المخزون'), const StockScreen()),
      (CupertinoIcons.bell, CupertinoIcons.bell_fill, tr('الإشعارات'), const NotificationsScreen()),
      (CupertinoIcons.square_grid_2x2, CupertinoIcons.square_grid_2x2_fill, tr('المزيد'), const MoreScreen()),
    ];
    Widget icon(IconData i, int index) => index == pages.length - 2 && app.unread > 0 ? Badge(label: Text(app.unread > 99 ? '99+' : '${app.unread}'), child: Icon(i)) : Icon(i);
    return ChangeNotifierProvider.value(
      value: _filter,
      child: CupertinoTabScaffold(
        controller: _tabs,
        backgroundColor: c.surfaceContainerLowest,
        tabBar: CupertinoTabBar(
          activeColor: c.primary,
          inactiveColor: c.onSurfaceVariant,
          backgroundColor: c.surface.withValues(alpha: .94),
          border: Border(top: BorderSide(color: c.outline, width: .5)),
          items: [for (final (i, p) in pages.indexed) BottomNavigationBarItem(icon: icon(p.$1, i), activeIcon: icon(p.$2, i), label: p.$3)],
        ),
        tabBuilder: (context, i) => CupertinoTabView(builder: (_) => pages[i.clamp(0, pages.length - 1)].$4),
      ),
    );
  }
}

/// الفرع والفترة المختاران، مشتركان بين الرئيسية والمبيعات
class MerchantFilter extends ChangeNotifier {
  int? branchId;
  String range = 'today';

  Map<String, dynamic> get query => {'range': range, 'branch_id': branchId};

  void set({int? branch, String? range, bool clearBranch = false}) {
    if (clearBranch) branchId = null;
    if (branch != null) branchId = branch;
    if (range != null) this.range = range;
    notifyListeners();
  }
}

// ───────────────────────── عناصر مشتركة ─────────────────────────

/// صفحة بعنوان iOS كبير وسحب للتحديث
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.onRefresh, required this.slivers, this.trailing, this.controller});

  final String title;
  final Future<void> Function() onRefresh;
  final List<Widget> slivers;
  final Widget? trailing;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      body: CustomScrollView(
        controller: controller,
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          CupertinoSliverNavigationBar(largeTitle: Text(title), trailing: trailing, backgroundColor: c.surfaceContainerLowest.withValues(alpha: .94), border: null, transitionBetweenRoutes: false),
          CupertinoSliverRefreshControl(onRefresh: onRefresh),
          ...slivers,
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

/// زر اختيار بشكل كبسولة (الفرع، والفترة)
class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Material(
      color: c.surface,
      shape: StadiumBorder(side: BorderSide(color: c.outline)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 4),
              Icon(CupertinoIcons.chevron_down, size: 13, color: c.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

Future<T?> _sheet<T>(BuildContext context, String title, List<(T, String, bool)> options) => showCupertinoModalPopup<T>(
  context: context,
  builder: (ctx) => CupertinoActionSheet(
    title: Text(title, style: const TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback)),
    actions: [
      for (final (v, label, on) in options)
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx, v),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontWeight: on ? FontWeight.w700 : FontWeight.w400, color: Theme.of(context).colorScheme.onSurface),
              ),
              if (on) ...[const SizedBox(width: 6), Icon(CupertinoIcons.check_mark, size: 16, color: Theme.of(context).colorScheme.onSurface)],
            ],
          ),
        ),
    ],
    cancelButton: CupertinoActionSheetAction(
      onPressed: () => Navigator.pop(ctx),
      child: Text(
        tr('إلغاء'),
        style: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurface),
      ),
    ),
  ),
);

/// شريط الفرع والفترة أعلى الرئيسية والمبيعات
class _FilterBar extends StatelessWidget {
  const _FilterBar({this.note});

  final String? note;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final f = context.watch<MerchantFilter>();
    final branches = (app.merchant?['branches'] as List? ?? const []).cast<Map<String, dynamic>>();
    final periods = (app.merchant?['periods'] as List? ?? const []).cast<Map<String, dynamic>>();
    final branch = branches.where((b) => b['id'] == f.branchId).firstOrNull;
    final period = periods.where((p) => p['key'] == f.range).firstOrNull;
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (branches.length > 1)
                _Pill(
                  icon: CupertinoIcons.building_2_fill,
                  label: branch?['name']?.toString() ?? tr('كل الفروع'),
                  onTap: () async {
                    final v = await _sheet<int>(context, tr('الفرع'), [(0, tr('كل الفروع'), f.branchId == null), for (final b in branches) (b['id'] as int, '${b['name']}', b['id'] == f.branchId)]);
                    if (v != null) v == 0 ? f.set(clearBranch: true) : f.set(branch: v);
                  },
                ),
              _Pill(
                icon: CupertinoIcons.calendar,
                label: period?['label']?.toString() ?? tr('اليوم'),
                onTap: () async {
                  final v = await _sheet<String>(context, tr('الفترة'), [for (final p in periods) ('${p['key']}', '${p['label']}', p['key'] == f.range)]);
                  if (v != null) f.set(range: v);
                },
              ),
            ],
          ),
          if (note != null) ...[const SizedBox(height: 8), Text(note!, style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5))],
        ],
      ),
    );
  }
}

/// تحميل بيانات صفحة بالفلتر المشترك، وإعادة تحميلها حين يتغير
mixin _Loads<T extends StatefulWidget> on State<T> {
  Map<String, dynamic>? data;
  String? error;
  bool loading = true;
  MerchantFilter? _f;

  Future<Map<String, dynamic>> fetch(Api api, MerchantFilter f);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final f = context.read<MerchantFilter>();
    if (_f != f) {
      _f?.removeListener(load);
      _f = f..addListener(load);
      load();
    }
  }

  @override
  void dispose() {
    _f?.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    if (data == null) setState(() => loading = true);
    try {
      final d = await fetch(context.read<AppState>().api, _f!);
      if (mounted) {
        setState(() {
          data = d;
          error = null;
          loading = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          loading = false;
        });
      }
    }
  }

  List<Widget> status() => [
    if (loading && data == null) const SliverFillRemaining(hasScrollBody: false, child: Center(child: CupertinoActivityIndicator(radius: 14))),
    if (error != null && data == null)
      SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(
          icon: CupertinoIcons.wifi_exclamationmark,
          title: tr('تعذّر التحميل'),
          subtitle: error,
          action: FilledButton(onPressed: load, child: Text(tr('إعادة المحاولة'))),
        ),
      ),
  ];
}

double _n(Object? v) => (v as num?)?.toDouble() ?? 0;

/// النسبة بين الفترتين: null إذا كانت السابقة صفرًا
double? _delta(double now, double prev) => prev == 0 ? null : (now - prev) / prev.abs() * 100;

String _pct(double v) => '\u2066${v >= 0 ? '+' : ''}${v.toStringAsFixed(v.abs() >= 100 ? 0 : 1)}%\u2069';

/// تاريخ قصير معزول الاتجاه
String _day(Object? iso) {
  final d = DateTime.tryParse('$iso');
  return d == null ? '' : '\u2066${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}\u2069';
}

class _Section extends StatelessWidget {
  const _Section(this.title, {required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
            ?trailing,
          ],
        ),
        const SizedBox(height: 8),
        child,
      ],
    ),
  );
}

// ───────────────────────── الرئيسية ─────────────────────────

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> with _Loads {
  @override
  Future<Map<String, dynamic>> fetch(Api api, MerchantFilter f) => api.get('/merchant/dashboard', f.query);

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final est = app.merchant?['establishment'] as Map<String, dynamic>?;
    final d = data;
    final cur = (d?['current'] ?? <String, dynamic>{}) as Map<String, dynamic>;
    final prev = (d?['previous'] ?? <String, dynamic>{}) as Map<String, dynamic>;
    final pr = d?['previous_range'] as Map<String, dynamic>?;
    final cards = <(String, String, bool, String?)>[
      // [العنوان، المفتاح، مبلغ؟، سطر إضافي]
      (tr('صافي المبيعات'), 'net', true, null),
      (tr('عدد الفواتير'), 'count', false, null),
      (tr('متوسط الفاتورة'), 'avg', true, null),
      (tr('مجمل الربح'), 'gross', true, cur['margin'] == null ? null : trf('هامش :p', {'p': '\u2066${_n(cur['margin']).toStringAsFixed(1)}%\u2069'})),
      (tr('المرتجعات'), 'returns', true, null),
      (tr('المصروفات'), 'expenses', true, null),
      (tr('صافي الربح'), 'net_profit', true, null),
      (tr('ضريبة القيمة المضافة'), 'vat', true, null),
    ];
    return _Page(
      title: '${est?['name'] ?? tr('الرئيسية')}',
      onRefresh: () async {
        await Future.wait([load(), app.loadMerchant()]);
      },
      trailing: _Logo(url: est?['logo_url']?.toString()),
      slivers: [
        SliverToBoxAdapter(child: _FilterBar(note: pr == null ? null : trf('مقارنة بالفترة :from – :to', {'from': _day(pr['from']), 'to': _day(pr['to'])}))),
        ...status(),
        if (d != null) ...[
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 260, mainAxisSpacing: 10, crossAxisSpacing: 10, mainAxisExtent: 146),
              delegate: SliverChildListDelegate([
                for (final (label, k, isMoney, extra) in cards) _Kpi(label: label, now: _n(cur[k]), prev: _n(prev[k]), money: isMoney, extra: extra, lowerIsBetter: k == 'returns' || k == 'expenses'),
              ]),
            ),
          ),
          if (d['target'] != null) SliverToBoxAdapter(child: _Target(d['target'] as Map<String, dynamic>)),
          SliverToBoxAdapter(child: _Glance(d)),
          if ((d['methods'] as List).isNotEmpty)
            SliverToBoxAdapter(
              child: _Section(
                tr('التحصيل حسب الطريقة'),
                child: _ListCard(
                  children: [
                    for (final m in (d['methods'] as List).cast<Map<String, dynamic>>())
                      _Line(
                        title: '${m['label']}',
                        subtitle: trf(':n عملية', {'n': m['count']}),
                        value: money(_n(m['in'])),
                        share: _n(cur['sales']) > 0 ? _n(m['in']) / (d['methods'] as List).fold<double>(0, (s, x) => s + _n((x as Map)['in'])) : null,
                      ),
                  ],
                ),
              ),
            ),
          if ((d['top_products'] as List).isNotEmpty)
            SliverToBoxAdapter(
              child: _Section(
                tr('الأكثر مبيعًا'),
                child: _ListCard(
                  children: [
                    for (final (i, p) in (d['top_products'] as List).cast<Map<String, dynamic>>().indexed)
                      _Line(leading: '${i + 1}', title: '${p['name']}', subtitle: trf('الكمية :q', {'q': qty(_n(p['quantity']))}), value: money(_n(p['total']))),
                  ],
                ),
              ),
            ),
          if ((d['by_branch'] as List).length > 1)
            SliverToBoxAdapter(
              child: _Section(
                tr('المبيعات حسب الفرع'),
                child: _ListCard(
                  children: [
                    for (final b in (d['by_branch'] as List).cast<Map<String, dynamic>>()) _Line(title: '${b['name']}', subtitle: trf(':n فاتورة', {'n': b['count']}), value: money(_n(b['total']))),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo({this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    if (url == null || url!.isEmpty) return const BrandMark(size: 32);
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: Image.network(url!, width: 34, height: 34, fit: BoxFit.contain, errorBuilder: (_, _, _) => const BrandMark(size: 32)),
    );
  }
}

/// بطاقة رقم مع المقارنة بالفترة السابقة
class _Kpi extends StatelessWidget {
  const _Kpi({required this.label, required this.now, required this.prev, required this.money, this.extra, this.lowerIsBetter = false});

  final String label;
  final double now;
  final double prev;
  final bool money;
  final String? extra;
  final bool lowerIsBetter;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final d = _delta(now, prev);
    final worse = d != null && (lowerIsBetter ? d > 0 : d < 0);
    final fmt = money ? (double v) => _money(v) : (double v) => qty(v);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
            ),
            const Spacer(),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '\u2066${fmt(now)}\u2069',
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                    ),
                    if (money)
                      TextSpan(
                        text: ' $sar',
                        style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                if (d != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: worse ? c.error.withValues(alpha: .12) : c.surfaceContainerHigh, borderRadius: BorderRadius.circular(6)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(d >= 0 ? CupertinoIcons.arrow_up_right : CupertinoIcons.arrow_down_right, size: 11, color: worse ? c.error : c.onSurface),
                        const SizedBox(width: 2),
                        Text(
                          _pct(d),
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: worse ? c.error : c.onSurface),
                        ),
                      ],
                    ),
                  ),
                if (d != null && extra != null) const SizedBox(width: 6),
                if (extra != null)
                  Expanded(
                    child: Text(extra!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.onSurfaceVariant)),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            // الفترة السابقة في سطرها حتى لا تُقص بجانب النسبة
            Text(
              trf('السابق :v', {'v': '\u2066${fmt(prev)}\u2069'}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: c.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

String _money(double v) => money(v).replaceAll(' $sar', '');

class _Target extends StatelessWidget {
  const _Target(this.t);

  final Map<String, dynamic> t;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final p = _n(t['percent']);
    return _Section(
      tr('هدف الشهر'),
      trailing: Text(_pct(p).replaceAll('+', ''), style: const TextStyle(fontWeight: FontWeight.w700)),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(value: (p / 100).clamp(0, 1), minHeight: 8, backgroundColor: c.surfaceContainerHigh),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(trf('المحقق :v', {'v': money(_n(t['achieved']))}), style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  Text(trf('من :v', {'v': money(_n(t['amount']))}), style: TextStyle(color: c.onSurfaceVariant)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// نظرة سريعة: المخزون والذمم والورديات المفتوحة والطلبات
class _Glance extends StatelessWidget {
  const _Glance(this.d);

  final Map<String, dynamic> d;

  @override
  Widget build(BuildContext context) {
    final stock = d['stock'] as Map<String, dynamic>;
    return _Section(
      tr('نظرة سريعة'),
      child: _ListCard(
        children: [
          _Line(icon: CupertinoIcons.cube_box, title: tr('قيمة المخزون بالتكلفة'), subtitle: trf(':n صنف', {'n': stock['items']}), value: money(_n(stock['cost']))),
          _Line(icon: CupertinoIcons.tag, title: tr('قيمة المخزون بسعر البيع'), value: money(_n(stock['retail']))),
          _Line(icon: CupertinoIcons.arrow_down_left, title: tr('مستحق من العملاء'), value: money(_n(d['receivables']))),
          _Line(icon: CupertinoIcons.arrow_up_right, title: tr('مستحق للموردين'), value: money(_n(d['payables']))),
          _Line(icon: CupertinoIcons.clock, title: tr('الورديات المفتوحة'), value: '${d['open_sessions']}'),
          if ((d['pending_requests'] as num) > 0) _Line(icon: CupertinoIcons.tray_arrow_down, title: tr('طلبات بانتظار الصندوق'), value: '${d['pending_requests']}'),
        ],
      ),
    );
  }
}

class _ListCard extends StatelessWidget {
  const _ListCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (i, w) in children.indexed) ...[if (i > 0) const Divider(indent: 16), w],
      ],
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line({required this.title, this.subtitle, this.value, this.icon, this.leading, this.share, this.onTap, this.trailing});

  final String title;
  final String? subtitle;
  final String? value;
  final IconData? icon;
  final String? leading;
  final double? share;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            if (icon != null) ...[Icon(icon, size: 20, color: c.onSurfaceVariant), const SizedBox(width: 12)],
            if (leading != null) ...[
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(8)),
                child: Text(leading!, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (subtitle != null) Text(subtitle!, style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
                  if (share != null) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(value: share!.clamp(0, 1), minHeight: 4, backgroundColor: c.surfaceContainerHigh),
                    ),
                  ],
                ],
              ),
            ),
            if (value != null) ...[const SizedBox(width: 12), Text('\u2066$value\u2069', style: const TextStyle(fontWeight: FontWeight.w700))],
            ?trailing,
            if (onTap != null) ...[
              const SizedBox(width: 6),
              Icon(Directionality.of(context) == TextDirection.rtl ? CupertinoIcons.chevron_left : CupertinoIcons.chevron_right, size: 15, color: c.onSurfaceVariant),
            ],
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── قائمة مرقّمة (المبيعات والمخزون) ─────────────────────────

mixin _Paged<T extends StatefulWidget> on State<T> {
  final scroll = ScrollController();
  final items = <Map<String, dynamic>>[];
  Map<String, dynamic>? summary;
  int page = 1, lastPage = 1, total = 0;
  bool loading = true, more = false;
  String? error;

  Future<Map<String, dynamic>> fetchPage(Api api, int page);

  @override
  void initState() {
    super.initState();
    scroll.addListener(() {
      if (scroll.position.extentAfter < 400 && !more && !loading && page < lastPage) next();
    });
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    if (items.isEmpty) setState(() => loading = true);
    try {
      final r = await fetchPage(context.read<AppState>().api, 1);
      if (!mounted) return;
      setState(() {
        items
          ..clear()
          ..addAll((r['data'] as List).cast<Map<String, dynamic>>());
        summary = r['summary'] as Map<String, dynamic>?;
        page = 1;
        lastPage = (r['meta']?['last_page'] as num?)?.toInt() ?? 1;
        total = (r['meta']?['total'] as num?)?.toInt() ?? items.length;
        loading = false;
        error = null;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = e.message;
        });
      }
    }
  }

  Future<void> next() async {
    setState(() => more = true);
    try {
      final r = await fetchPage(context.read<AppState>().api, page + 1);
      if (!mounted) return;
      setState(() {
        items.addAll((r['data'] as List).cast<Map<String, dynamic>>());
        page++;
        more = false;
      });
    } on ApiException {
      if (mounted) setState(() => more = false);
    }
  }

  List<Widget> listStatus(IconData icon, String empty) => [
    if (loading && items.isEmpty) const SliverFillRemaining(hasScrollBody: false, child: Center(child: CupertinoActivityIndicator(radius: 14))),
    if (!loading && error != null && items.isEmpty)
      SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(
          icon: CupertinoIcons.wifi_exclamationmark,
          title: tr('تعذّر التحميل'),
          subtitle: error,
          action: FilledButton(onPressed: reload, child: Text(tr('إعادة المحاولة'))),
        ),
      ),
    if (!loading && error == null && items.isEmpty)
      SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(icon: icon, title: empty),
      ),
    if (more)
      const SliverToBoxAdapter(
        child: Padding(padding: EdgeInsets.all(16), child: CupertinoActivityIndicator()),
      ),
  ];
}

class _Search extends StatelessWidget {
  const _Search({required this.hint, required this.onChanged, required this.segments, required this.segment, required this.onSegment});

  final String hint;
  final ValueChanged<String> onChanged;
  final Map<String, String> segments;
  final String segment;
  final ValueChanged<String> onSegment;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CupertinoSearchTextField(
            placeholder: hint,
            onChanged: onChanged,
            style: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, color: c.onSurface),
            placeholderStyle: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, color: c.onSurfaceVariant),
            backgroundColor: c.surfaceContainer,
          ),
          const SizedBox(height: 10),
          CupertinoSlidingSegmentedControl<String>(
            groupValue: segment,
            backgroundColor: c.surfaceContainer,
            thumbColor: c.surface,
            onValueChanged: (v) => v == null ? null : onSegment(v),
            children: {
              for (final e in segments.entries)
                e.key: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    e.value,
                    style: TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback, color: c.onSurface, fontSize: 13.5),
                  ),
                ),
            },
          ),
        ],
      ),
    );
  }
}

/// تأخير البحث حتى يتوقف المستخدم عن الكتابة
class _Debounce {
  DateTime _at = DateTime.now();

  void call(VoidCallback f) {
    final at = _at = DateTime.now();
    Future.delayed(const Duration(milliseconds: 350), () => at == _at ? f() : null);
  }
}

// ───────────────────────── المبيعات ─────────────────────────

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> with _Paged {
  String _q = '', _kind = '';
  final _debounce = _Debounce();
  MerchantFilter? _f;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final f = context.read<MerchantFilter>();
    if (_f != f) {
      _f?.removeListener(reload);
      _f = f..addListener(reload);
      reload();
    }
  }

  @override
  void dispose() {
    _f?.removeListener(reload);
    super.dispose();
  }

  @override
  Future<Map<String, dynamic>> fetchPage(Api api, int page) => api.get('/merchant/sales', {..._f!.query, 'q': _q, 'kind': _kind, 'page': page});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final s = summary;
    return _Page(
      title: tr('المبيعات'),
      controller: scroll,
      onRefresh: reload,
      slivers: [
        const SliverToBoxAdapter(child: _FilterBar()),
        SliverToBoxAdapter(
          child: _Search(
            hint: tr('رقم الفاتورة أو اسم العميل'),
            onChanged: (v) => _debounce(() {
              _q = v.trim();
              reload();
            }),
            segments: {'': tr('الكل'), 'sale': tr('المبيعات'), 'credit_note': tr('المرتجعات')},
            segment: _kind,
            onSegment: (v) {
              setState(() => _kind = v);
              reload();
            },
          ),
        ),
        if (s != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  for (final (l, v) in [(tr('الصافي'), money(_n(s['net']))), (tr('الفواتير'), '${s['count']}'), (tr('المرتجعات'), money(_n(s['returns'])))])
                    Expanded(
                      child: Column(
                        children: [
                          Text(l, style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
                          FittedBox(
                            child: Text('\u2066$v\u2069', style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ...listStatus(CupertinoIcons.doc_text, tr('لا توجد فواتير في هذه الفترة')),
        if (items.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: _ListCard(
                children: [
                  for (final i in items)
                    _Line(
                      title: '${i['number']}',
                      subtitle: [i['customer'] ?? tr('عميل نقدي'), dateTime(DateTime.tryParse('${i['issued_at']}')?.toLocal()), if (i['branch'] != null) i['branch']].map((p) => '\u2068$p\u2069').join(' · '),
                      value: money(_n(i['total']) * (i['kind'] == 'credit_note' ? -1 : 1)),
                      trailing: i['kind'] == 'credit_note'
                          ? Padding(
                              padding: const EdgeInsetsDirectional.only(start: 6),
                              child: Icon(CupertinoIcons.arrow_uturn_left, size: 15, color: c.error),
                            )
                          : null,
                      onTap: () => Navigator.of(context).push(
                        CupertinoPageRoute(
                          builder: (_) => WebPageScreen(title: '${i['number']}', url: '${i['url']}'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ───────────────────────── المخزون ─────────────────────────

class StockScreen extends StatefulWidget {
  const StockScreen({super.key});

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> with _Paged {
  String _q = '', _filter = 'all';
  final _debounce = _Debounce();
  MerchantFilter? _f;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final f = context.read<MerchantFilter>();
    if (_f != f) {
      _f?.removeListener(reload);
      _f = f..addListener(reload);
      reload();
    }
  }

  @override
  void dispose() {
    _f?.removeListener(reload);
    super.dispose();
  }

  @override
  Future<Map<String, dynamic>> fetchPage(Api api, int page) => api.get('/merchant/stock', {'branch_id': _f!.branchId, 'q': _q, 'filter': _filter, 'page': page});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final s = summary;
    return _Page(
      title: tr('المخزون'),
      controller: scroll,
      onRefresh: reload,
      slivers: [
        if (s != null)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            sliver: SliverGrid.count(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.35,
              children: [
                _Mini(tr('الأصناف'), qty(_n(s['items']))),
                _Mini(tr('منخفض'), qty(_n(s['low'])), alert: _n(s['low']) > 0),
                _Mini(tr('نافد'), qty(_n(s['out'])), alert: _n(s['out']) > 0),
              ],
            ),
          ),
        if (s != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                trf('قيمة المخزون :cost بالتكلفة، و:retail بسعر البيع', {'cost': money(_n(s['cost'])), 'retail': money(_n(s['retail']))}),
                style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5),
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: _Search(
            hint: tr('اسم الصنف أو رمزه'),
            onChanged: (v) => _debounce(() {
              _q = v.trim();
              reload();
            }),
            segments: {'all': tr('الكل'), 'low': tr('منخفض'), 'out': tr('نافد')},
            segment: _filter,
            onSegment: (v) {
              setState(() => _filter = v);
              reload();
            },
          ),
        ),
        ...listStatus(CupertinoIcons.cube_box, tr('لا توجد أصناف')),
        if (items.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: _ListCard(
                children: [
                  for (final p in items)
                    _Line(
                      title: '${p['name']}',
                      subtitle: [if ((p['sku'] ?? '').toString().isNotEmpty) p['sku'], money(_n(p['price']))].join(' · '),
                      trailing: _QtyBadge(quantity: _n(p['quantity']), unit: p['unit']?.toString(), status: '${p['status']}'),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Mini extends StatelessWidget {
  const _Mini(this.label, this.value, {this.alert = false});

  final String label;
  final String value;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              value,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: alert ? c.error : c.onSurface),
            ),
            Text(label, style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }
}

class _QtyBadge extends StatelessWidget {
  const _QtyBadge({required this.quantity, this.unit, required this.status});

  final double quantity;
  final String? unit;
  final String status;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final (bg, fg) = switch (status) {
      'out' => (c.error.withValues(alpha: .12), c.error),
      'low' => (c.primary, c.onPrimary),
      _ => (c.surfaceContainerHigh, c.onSurface),
    };
    return Container(
      margin: const EdgeInsetsDirectional.only(start: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Text(
        '\u2066${qty(quantity)}\u2069${unit == null || unit!.isEmpty ? '' : ' $unit'}',
        style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13),
      ),
    );
  }
}

// ───────────────────────── المزيد ─────────────────────────

class MoreScreen extends StatefulWidget {
  const MoreScreen({super.key});

  @override
  State<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends State<MoreScreen> {
  Map<String, dynamic>? _menu;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final m = await context.read<AppState>().api.get('/merchant/menu');
      if (mounted) {
        setState(() {
          _menu = m;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _open(String title, String url) => openNativeSell(context, url) ? null : Navigator.of(context).push(
    CupertinoPageRoute(
      builder: (_) => WebPageScreen(title: title, url: url),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final est = app.merchant?['establishment'] as Map<String, dynamic>?;
    final groups = ((_menu?['main'] ?? const []) as List).cast<Map<String, dynamic>>();
    final settings = ((_menu?['settings'] ?? const []) as List).cast<Map<String, dynamic>>();
    return _Page(
      title: tr('المزيد'),
      onRefresh: () async {
        await Future.wait([_load(), app.loadMerchant()]);
      },
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    _Logo(url: est?['logo_url']?.toString()),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(app.user?.name ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                          Text('${est?['name'] ?? app.user?.establishment ?? ''}', style: TextStyle(color: c.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (app.merchantTab('sell'))
          SliverToBoxAdapter(
            child: _Section(
              tr('البيع'),
              child: _ListCard(
                children: [_Line(icon: CupertinoIcons.cart, title: tr('البيع والإرسال للصندوق'), subtitle: tr('الأصناف والسلة وطلبات الفاتورة وأوامر الشغل'), onTap: () => app.setSellMode(true))],
              ),
            ),
          ),
        if (_error != null && _menu == null)
          SliverToBoxAdapter(
            child: Padding(padding: const EdgeInsets.all(16), child: ErrorBox(_error!)),
          ),
        if (_menu == null && _error == null)
          const SliverToBoxAdapter(
            child: Padding(padding: EdgeInsets.all(24), child: CupertinoActivityIndicator()),
          ),
        for (final g in groups)
          SliverToBoxAdapter(
            child: _MenuGroup(group: g, onOpen: _open),
          ),
        if (settings.isNotEmpty)
          SliverToBoxAdapter(
            child: _Section(
              tr('الإعدادات'),
              child: _ListCard(
                children: [
                  _Line(
                    icon: CupertinoIcons.gear,
                    title: tr('إعدادات المنشأة'),
                    subtitle: tr('الفروع والدفع والضرائب والطباعة والإضافات'),
                    onTap: () => Navigator.of(context).push(
                      CupertinoPageRoute(
                        builder: (_) => _SettingsMenu(groups: settings, onOpen: _open),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        SliverToBoxAdapter(child: _AppSection(onOpen: _open)),
      ],
    );
  }
}

class _MenuGroup extends StatelessWidget {
  const _MenuGroup({required this.group, required this.onOpen});

  final Map<String, dynamic> group;
  final void Function(String, String) onOpen;

  @override
  Widget build(BuildContext context) {
    final items = (group['items'] as List).cast<Map<String, dynamic>>();
    final c = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    for (final i in items) {
      if (i['heading'] != null) {
        rows.add(
          Container(
            width: double.infinity,
            color: c.surfaceContainer,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(
              '${i['heading']}',
              style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        );
      } else {
        rows.add(_MenuItem(label: '${i['label']}', icon: '${i['icon'] ?? ''}', onTap: () => onOpen('${i['label']}', '${i['url']}')));
      }
    }
    final title = group['title']?.toString();
    return _Section(title == null || title.isEmpty ? tr('عام') : title, child: _ListCard(children: rows));
  }
}

/// عنصر من قائمة الموقع بأيقونته (مسار SVG بعرض 24)
class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.label, required this.icon, required this.onTap});

  final String label;
  final String icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            if (icon.isNotEmpty)
              SvgPicture.string(
                '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="$icon"/></svg>',
                width: 21,
                height: 21,
                colorFilter: ColorFilter.mode(c.onSurfaceVariant, BlendMode.srcIn),
              )
            else
              Icon(CupertinoIcons.circle, size: 20, color: c.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            Icon(Directionality.of(context) == TextDirection.rtl ? CupertinoIcons.chevron_left : CupertinoIcons.chevron_right, size: 15, color: c.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _SettingsMenu extends StatelessWidget {
  const _SettingsMenu({required this.groups, required this.onOpen});

  final List<Map<String, dynamic>> groups;
  final void Function(String, String) onOpen;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('إعدادات المنشأة')), centerTitle: true),
    body: ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      children: [for (final g in groups) _MenuGroup(group: g, onOpen: onOpen)],
    ),
  );
}

/// إعدادات التطبيق: المظهر واللغة والخروج
class _AppSection extends StatelessWidget {
  const _AppSection({required this.onOpen});

  final void Function(String, String) onOpen;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final themes = {ThemeMode.system: tr('حسب الجهاز'), ThemeMode.light: tr('فاتح'), ThemeMode.dark: tr('داكن')};
    return _Section(
      tr('التطبيق'),
      child: _ListCard(
        children: [
          _Line(
            icon: CupertinoIcons.circle_lefthalf_fill,
            title: tr('المظهر'),
            value: themes[app.themeMode],
            onTap: () async {
              final v = await _sheet<ThemeMode>(context, tr('المظهر'), [for (final e in themes.entries) (e.key, e.value, e.key == app.themeMode)]);
              if (v != null) app.setTheme(v);
            },
          ),
          _Line(
            icon: CupertinoIcons.globe,
            title: tr('اللغة'),
            value: app.locale.languageCode == 'en' ? 'English' : 'العربية',
            onTap: () async {
              final v = await _sheet<String>(context, tr('اللغة'), [('ar', 'العربية', app.locale.languageCode == 'ar'), ('en', 'English', app.locale.languageCode == 'en')]);
              if (v != null) await app.setLocale(v);
            },
          ),
          _Line(icon: CupertinoIcons.desktopcomputer, title: tr('فتح لوحة التحكم كاملة'), onTap: () => onOpen(tr('لوحة التحكم'), '${app.merchant?['web_url'] ?? '${app.server}/'}')),
          _Line(
            icon: CupertinoIcons.square_arrow_right,
            title: tr('تسجيل الخروج'),
            onTap: () async {
              final ok = await showCupertinoDialog<bool>(
                context: context,
                builder: (ctx) => CupertinoAlertDialog(
                  title: Text(tr('تسجيل الخروج'), style: const TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback)),
                  content: Text(tr('تخرج من هذا الجهاز فقط.'), style: const TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback)),
                  actions: [
                    CupertinoDialogAction(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(tr('إلغاء'), style: const TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback)),
                    ),
                    CupertinoDialogAction(
                      isDestructiveAction: true,
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(tr('خروج'), style: const TextStyle(fontFamily: 'Riyaz', fontFamilyFallback: kFontFallback)),
                    ),
                  ],
                ),
              );
              if (ok == true) await app.logout();
            },
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'لفين plus · LFEEN Plus $kAppVersion',
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
