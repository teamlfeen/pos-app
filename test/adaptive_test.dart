import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/adaptive.dart';

/// قائمة بسيطة: كل عنصر يفتح تفاصيله عبر MasterDetail ويُبرز المختار
class _List extends StatelessWidget {
  const _List();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: ListView(children: [
          for (final k in ['أ', 'ب'])
            ListTile(
              title: Text('عنصر $k'),
              selected: MasterDetail.selectedOf(context) == k,
              onTap: () => MasterDetail.open(context, Scaffold(body: Text('تفاصيل $k')), id: k),
            ),
        ]),
      );
}

Future<void> _pump(WidgetTester t, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(const MaterialApp(home: MasterDetail(master: _List())));
}

void main() {
  group('التشكّل حسب الجهاز', () {
    testWidgets('الجوال: التفاصيل صفحة جديدة فوق القائمة', (t) async {
      await _pump(t, const Size(400, 800));
      expect(find.text('لا يوجد عنصر مختار'), findsNothing);
      await t.tap(find.text('عنصر أ'));
      await t.pumpAndSettle();
      expect(find.text('تفاصيل أ'), findsOneWidget);
      expect(find.text('عنصر أ'), findsNothing);
    });

    testWidgets('اللوحي: التفاصيل بجانب القائمة، والاختيار يتبدّل ويُبرز', (t) async {
      await _pump(t, const Size(1200, 800));
      expect(find.text('لا يوجد عنصر مختار'), findsOneWidget);
      await t.tap(find.text('عنصر أ'));
      await t.pumpAndSettle();
      expect(find.text('تفاصيل أ'), findsOneWidget);
      expect(find.text('عنصر ب'), findsOneWidget);
      expect(t.widget<ListTile>(find.widgetWithText(ListTile, 'عنصر أ')).selected, isTrue);
      await t.tap(find.text('عنصر ب'));
      await t.pumpAndSettle();
      expect(find.text('تفاصيل ب'), findsOneWidget);
      expect(find.text('تفاصيل أ'), findsNothing);
      expect(t.widget<ListTile>(find.widgetWithText(ListTile, 'عنصر أ')).selected, isFalse);
    });
  });
}
