import 'dart:async';

import 'package:flutter/material.dart';

import 'widgets.dart';
import 'l10n.dart';

/// شاشة عريضة (جهاز لوحي أو شاشة كاشير كبيرة أو الويب): تنقل جانبي، والقائمة بجانب التفاصيل (TAS-3286)
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 840;

/// السلة بجانب الأصناف (كالويب): الشاشة العريضة، أو جهاز لوحي بأي وضع (الآيباد رأسيًا أضيق من 840)
bool sideCart(BuildContext context) => isWide(context) || MediaQuery.sizeOf(context).shortestSide >= 600;

/// قائمة وتفاصيل: على الجوال تُفتح التفاصيل صفحةً جديدة كما كانت، وعلى الشاشة العريضة تظهر بجانب القائمة
/// ولها تنقّلها الخاص (الصفحات التي تفتحها التفاصيل تبقى داخل جهتها).
class MasterDetail extends StatefulWidget {
  const MasterDetail({super.key, required this.master, this.icon = Icons.touch_app_outlined, this.hint = 'اختر عنصرًا من القائمة لعرض تفاصيله هنا.'});

  final Widget master;
  final IconData icon;
  final String hint;

  /// يفتح التفاصيل ويكتمل حين يغلقها المستخدم (الجوال) أو يختار غيرها (الشاشة العريضة)، فتُحدَّث القائمة بعدها كما في الجوال
  static Future<void> open(BuildContext context, Widget detail, {Object? id}) {
    final s = context.findAncestorStateOfType<_MasterDetailState>();
    if (s == null || !isWide(context)) return Navigator.push(context, MaterialPageRoute(builder: (_) => detail));
    return s._show(detail, id);
  }

  /// العنصر المعروض الآن بجانب القائمة (null على الجوال)
  static Object? selectedOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Selected>()?.id;

  @override
  State<MasterDetail> createState() => _MasterDetailState();
}

class _MasterDetailState extends State<MasterDetail> {
  Widget? _detail;
  Object? _id;
  int _n = 0;
  Completer<void>? _done;

  Future<void> _show(Widget detail, Object? id) {
    _done?.complete();
    final done = _done = Completer<void>();
    setState(() {
      _detail = detail;
      _id = id;
      _n++;
    });
    return done.future;
  }

  @override
  void dispose() {
    _done?.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    if (!wide) return _Selected(id: null, child: widget.master);
    final w = MediaQuery.sizeOf(context).width;
    return _Selected(
      id: _id,
      child: Row(children: [
        SizedBox(width: (w * .4).clamp(340.0, 460.0), child: widget.master),
        const VerticalDivider(width: 1),
        Expanded(
          child: _detail == null
              ? Scaffold(body: EmptyState(icon: widget.icon, title: tr('لا يوجد عنصر مختار'), subtitle: tr(widget.hint)))
              : Navigator(
                  key: ValueKey(_n),
                  onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => _detail!),
                ),
        ),
      ]),
    );
  }
}

class _Selected extends InheritedWidget {
  const _Selected({required this.id, required super.child});

  final Object? id;

  @override
  bool updateShouldNotify(_Selected old) => old.id != id;
}
