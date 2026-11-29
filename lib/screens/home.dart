import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state.dart';
import 'account.dart';
import 'cart.dart';
import 'catalog.dart';
import 'notifications.dart';
import 'requests.dart';
import 'tables.dart';

/// التنقل الرئيسي: البيع ← السلة ← طلباتي ← حسابي، و«الطاولات» أولًا إذا كان الصندوق بوضع المطعم (رقم التبويب 4)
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
  final _messengers = List.generate(5, (_) => GlobalKey<ScaffoldMessengerState>());
  late final AppState _app = context.read<AppState>();

  static _HomeShellState? _current;

  @override
  void initState() {
    super.initState();
    _current = this;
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
        action: SnackBarAction(label: 'عرض', onPressed: () => openNoteTarget(context, n)),
      ));
  }

  void setTab(int t) {
    setState(() => _tab = t);
    if (t == 2) _requestsKey.currentState?.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final count = context.select<AppState, int>((a) => a.cartCount);
    final unread = context.select<AppState, int>((a) => a.unread);
    final restaurant = context.select<AppState, bool>((a) => a.register?.restaurant ?? false);
    // ترتيب العرض ← رقم التبويب (الأرقام ثابتة لـ goTo)
    final order = restaurant ? const [4, 0, 1, 2, 3] : const [0, 1, 2, 3];
    if (!order.contains(_tab)) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() => _tab = 0) : null);
    return Scaffold(
      // لكل تبويب رسائله الخاصة: التنبيه يطلع فوق زر السلة العائم بدل ما يغطيه
      body: IndexedStack(index: _tab, children: [
        for (final (i, tab) in [const CatalogScreen(), const CartScreen(), RequestsScreen(key: _requestsKey), const AccountScreen(), restaurant ? const TablesScreen() : const SizedBox()].indexed) ScaffoldMessenger(key: _messengers[i], child: tab),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: order.contains(_tab) ? order.indexOf(_tab) : 0,
        onDestinationSelected: (i) => setTab(order[i]),
        destinations: [
          if (restaurant) const NavigationDestination(icon: Icon(Icons.table_restaurant_outlined), selectedIcon: Icon(Icons.table_restaurant_rounded), label: 'الطاولات'),
          const NavigationDestination(icon: Icon(Icons.storefront_outlined), selectedIcon: Icon(Icons.storefront_rounded), label: 'البيع'),
          NavigationDestination(
            icon: Badge(isLabelVisible: count > 0, label: Text('$count'), child: const Icon(Icons.shopping_bag_outlined)),
            // فوق مؤشر الحبر: الشارة بلون معكوس حتى تبان
            selectedIcon: Badge(
              isLabelVisible: count > 0,
              backgroundColor: Theme.of(context).colorScheme.onPrimary,
              textColor: Theme.of(context).colorScheme.primary,
              label: Text('$count'),
              child: const Icon(Icons.shopping_bag_rounded),
            ),
            label: 'السلة',
          ),
          const NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long_rounded), label: 'طلباتي'),
          NavigationDestination(
            icon: Badge(isLabelVisible: unread > 0, label: Text('$unread'), child: const Icon(Icons.person_outline_rounded)),
            selectedIcon: Badge(
              isLabelVisible: unread > 0,
              backgroundColor: Theme.of(context).colorScheme.onPrimary,
              textColor: Theme.of(context).colorScheme.primary,
              label: Text('$unread'),
              child: const Icon(Icons.person_rounded),
            ),
            label: 'حسابي',
          ),
        ],
      ),
    );
  }
}
