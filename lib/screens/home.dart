import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../adaptive.dart';
import '../order_alarm.dart';
import '../state.dart';
import 'account.dart';
import 'cart.dart';
import 'catalog.dart';
import 'notifications.dart';
import 'printer_settings.dart';
import 'requests.dart';
import 'sales_orders.dart';
import 'shift.dart';
import 'tables.dart';
import 'tablet_pos.dart';
import 'web_page.dart';
import 'work_orders.dart';
import '../l10n.dart';

/// التنقل الرئيسي: البيع ← السلة ← طلباتي ← حسابي، و«الطاولات» أولًا إذا كان الصندوق بوضع المطعم (رقم التبويب 4).
/// على الشاشة العريضة: السلة بجانب البيع، و«الاستلام» (أوامر الشغل، رقم 5) إذا كانت الورشة مفعّلة.
/// شريط سفلي بخمسة خيارات على كل الأجهزة (TAS-3840): من يبيع يرى في «طلباتي» الفواتير وطلبات المتجر، ثم «الطابعات» (7) و«الوردية» (6) بما يتسع،
/// و«حسابي» دائمًا أخيرًا، ولمن له لوحة التاجر يفتحها
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  // الشاشات المفتوحة على الـ Navigator الجذري (الإشعارات مثلًا) ليست تحت الغلاف، فيُرجع إلى الغلاف الحالي
  static void goTo(BuildContext context, int tab) => (context.findAncestorStateOfType<_HomeShellState>() ?? _HomeShellState._current)?.setTab(tab);

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  final _requestsKey = GlobalKey<RequestsScreenState>();
  final _messengers = List.generate(8, (_) => GlobalKey<ScaffoldMessengerState>());
  late final AppState _app = context.read<AppState>();

  /// التبويبات التي فُتحت: تُبنى عند أول فتح فقط (الوردية والطابعات لا تحمّل شيئًا قبل أن يفتحها الموظف)
  final _opened = <int>{};

  static _HomeShellState? _current;

  @override
  void initState() {
    super.initState();
    _current = this;
    if (_app.user?.intakeOnly ?? false) _tab = 5;
    _app.addListener(_onApp);
  }

  @override
  void dispose() {
    if (_current == this) _current = null;
    _app.removeListener(_onApp);
    super.dispose();
  }

  /// إشعار جديد وصل بالسحب الدوري → تنبيه داخل التبويب الحالي، وتحديث «طلباتي»
  void _onApp() {
    final n = _app.incoming;
    if (n == null || !mounted) return;
    _app.takeIncoming();
    if (n.refType == 'invoice_request') _requestsKey.currentState?.refresh(silent: true);
    _messengers[_tab].currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(n.title, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(n.body, maxLines: 2, overflow: TextOverflow.ellipsis),
        ]),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: tr('عرض'), onPressed: () => openNoteTarget(context, n)),
      ));
  }

  void setTab(int t) {
    // «حسابي» لمن له لوحة التاجر يفتحها (TAS-3840)، والعودة إلى البيع من «المزيد» فيها
    if (t == 3 && _app.hasDashboard) return _app.setSellMode(false);
    setState(() => _tab = t);
    if (t == 2) _requestsKey.currentState?.refresh();
    // فتح الطاولات يكفي لإسكات طلبات المنيو المنتظرة (TAS-3945)
    if (t == 4) _app.alarm.mute('menu');
  }

  /// «افتح الطلبات» في شريط المنبّه: طلبات المنيو في الطاولات، وطلبات المتجر في «طلباتي» لمن يبيع، وغيرها صفحتها في الموقع
  void _openOrders() {
    final a = _app.alarm;
    final ch = a.channel;
    a.mute();
    final reg = _app.register;
    if (ch == 'menu' && (reg?.restaurant ?? false) && (reg?.services.contains('dine_in') ?? true)) return setTab(4);
    if (ch == 'online' && _app.canSell && (_app.user?.onlineStore ?? false)) return setTab(2);
    if (a.url != null) openWebPage(context, tr('الطلبات'), a.url!);
  }

  @override
  Widget build(BuildContext context) {
    final count = context.select<AppState, int>((a) => a.cartCount);
    final unread = context.select<AppState, int>((a) => a.unread);
    final restaurant = context.select<AppState, bool>((a) => a.register?.restaurant ?? false);
    final workshop = context.select<AppState, bool>((a) => a.user?.workOrders ?? false);
    final intakeOnly = context.select<AppState, bool>((a) => a.user?.intakeOnly ?? false);
    final wide = isWide(context);
    // الكاشير اللوحي للمطاعم والمقاهي (TAS-3624): على الشاشة العريضة مع صندوق مطعم وصلاحية البيع، وتبويب الطاولات فقط لمحل بطاولات
    // الجهاز اللوحي بالوضعين: أقصر ضلع ≥ 600 (الآيباد رأسيًا أضيق من حد الشاشة العريضة)
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600 && restaurant && context.select<AppState, bool>((a) => a.canSell);
    // شاشة البيع نفسها على الجوال لصندوق المطعم (TAS-3695): الأصناف بالشاشة كلها والسلة من شريطها السفلي
    final posScreen = restaurant && context.select<AppState, bool>((a) => a.canSell);
    // فرع بلا «محلي» (المطبخ السحابي) لا طاولات له، واللوحي المضبوط «بدون طاولات» كذلك
    final dineIn = context.select<AppState, bool>((a) => a.register?.services.contains('dine_in') ?? true);
    final noTables = !dineIn || (tablet && context.select<AppState, bool?>((a) => a.tabletTables) == false);
    // السلة بجانب الأصناف كما في الويب: على الشاشة العريضة، وعلى أي جهاز لوحي بالوضعين (الآيباد رأسيًا أضيق من 840)
    final side = sideCart(context);
    // الجهاز المقفل لا يظهر منه شيء غير القفل (لا تنقّل إلى «حسابي» أو الطاولات بلا رمز)
    if (tablet && context.select<AppState, bool>((a) => a.tabletLocked)) return const TabletLockView();
    final c = Theme.of(context).colorScheme;
    // ترتيب العرض ← رقم التبويب (الأرقام ثابتة لـ goTo). على الشاشة العريضة السلة بجانب البيع، و«الاستلام» في الشريط.
    // موظف الاستقبال وحده (TAS-3286): الاستلام وحسابي فقط، ويبدأ بالاستلام
    final seller = context.select<AppState, bool>((a) => a.canSell);
    final order = intakeOnly
        ? [5, 3]
        : [...[if (restaurant && !noTables) 4, 0, if (!side && !posScreen) 1, 2, if (wide && workshop) 5, if (seller) ...[7, 6]].take(4), 3];
    final shown = _tab == 1 && side ? 0 : _tab;
    if (!order.contains(shown)) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() => _tab = order.first) : null);
    Widget badge(int n, IconData icon, {bool selected = false}) => Badge(
          isLabelVisible: n > 0,
          // فوق مؤشر الحبر: الشارة بلون معكوس حتى تبان
          backgroundColor: selected ? c.onPrimary : null,
          textColor: selected ? c.primary : null,
          label: Text('$n'),
          child: Icon(icon),
        );
    final items = <int, (Widget, Widget, String)>{
      4: (const Icon(Icons.table_restaurant_outlined), const Icon(Icons.table_restaurant_rounded), tr('الطاولات')),
      0: (const Icon(Icons.storefront_outlined), const Icon(Icons.storefront_rounded), tr('البيع')),
      1: (badge(count, Icons.shopping_bag_outlined), badge(count, Icons.shopping_bag_rounded, selected: true), tr('السلة')),
      2: (const Icon(Icons.receipt_long_outlined), const Icon(Icons.receipt_long_rounded), tr('طلباتي')),
      6: (const Icon(Icons.schedule_outlined), const Icon(Icons.schedule_rounded), tr('الوردية')),
      7: (const Icon(Icons.print_outlined), const Icon(Icons.print_rounded), tr('الطابعات')),
      5: (const Icon(Icons.assignment_outlined), const Icon(Icons.assignment_rounded), tr('الاستلام')),
      3: (badge(unread, Icons.person_outline_rounded), badge(unread, Icons.person_rounded, selected: true), tr('حسابي')),
    };
    final tabs = [
      // السلة برسائلها الخاصة، وإلا ظهر التنبيه في الجهتين
      intakeOnly
          ? const SizedBox()
          : posScreen
              ? const TabletPosScreen()
              : side
                  ? Row(children: [const Expanded(child: CatalogScreen()), const VerticalDivider(width: 1), SizedBox(width: wide ? 400 : 340, child: const ScaffoldMessenger(child: CartScreen()))])
              : const CatalogScreen(),
      side || intakeOnly ? const SizedBox() : const CartScreen(),
      intakeOnly
          ? const SizedBox()
          // من يبيع: فواتير الصندوق وطلبات المتجر (TAS-3840)، ومن يرسل للصندوق فقط: طلباته
          : seller
              ? const SalesOrdersScreen()
              : MasterDetail(master: RequestsScreen(key: _requestsKey), icon: Icons.receipt_long_outlined, hint: 'اختر طلبًا لعرض أصنافه وحالته.'),
      const AccountScreen(),
      restaurant ? const TablesScreen() : const SizedBox(),
      (wide || intakeOnly) && workshop
          ? const MasterDetail(master: WorkOrdersScreen(), icon: Icons.assignment_outlined, hint: 'اختر أمر شغل لعرض الفحص والصور والتوقيع.')
          : const SizedBox(),
      seller ? const ShiftScreen() : const SizedBox(),
      seller ? const PrinterSettingsScreen() : const SizedBox(),
    ];
    // لكل تبويب رسائله الخاصة: التنبيه يطلع فوق زر السلة العائم بدل ما يغطيه
    _opened.add(shown);
    // شريط منبّه الطلب الجديد فوق التبويب الحالي ما دام يرن (TAS-3945)
    final body = Column(children: [
      OrderAlarmBar(alarm: _app.alarm, onOpen: _openOrders),
      Expanded(child: IndexedStack(index: shown, children: [for (final (i, tab) in tabs.indexed) ScaffoldMessenger(key: _messengers[i], child: _opened.contains(i) ? tab : const SizedBox())])),
    ]);
    final selected = order.contains(shown) ? order.indexOf(shown) : 0;
    // ملء الشاشة في نقطة البيع (TAS-3714): شاشة البيع وحدها بلا شريط التنقل، والخروج من زرها في الرأس
    if (posScreen && shown == 0 && context.select<AppState, bool>((a) => a.posFullscreen)) return Scaffold(body: body);
    // شريط سفلي على كل الأجهزة (TAS-3840)، والكاشير اللوحي يأخذ العرض كله للقائمة والسلة
    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: (i) => setTab(order[i]),
        destinations: [for (final t in order) NavigationDestination(icon: items[t]!.$1, selectedIcon: items[t]!.$2, label: items[t]!.$3)],
      ),
    );
  }
}
