import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('طابور الطباعة', () {
    late DevicePrinter printer;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      printer = DevicePrinter(await SharedPreferences.getInstance());
    });

    test('الطباعة الثانية تنتظر الأولى بدل رسالة «الطابعة مشغولة»، وbusy يبقى حتى آخر مهمة', () async {
      final order = <String>[];
      final first = Completer<void>();
      printer.runner = (job) async {
        order.add('start ${job.url}');
        if (job.url == 'receipt') await first.future;
        order.add('end ${job.url}');
      };

      final a = printer.printJob(PrintJob('receipt'));
      final b = printer.printJob(PrintJob('kitchen'));
      await Future<void>.delayed(Duration.zero);
      expect(order, ['start receipt']);
      expect(printer.busy, isTrue);

      first.complete();
      await Future.wait([a, b]);
      expect(order, ['start receipt', 'end receipt', 'start kitchen', 'end kitchen']);
      expect(printer.busy, isFalse);
    });

    test('مهمة فشلت لا توقف التي بعدها', () async {
      printer.runner = (job) async {
        if (job.url == 'bad') throw PrinterException('x');
      };
      await expectLater(printer.printJob(PrintJob('bad')), throwsA(isA<PrinterException>()));
      await printer.printJob(PrintJob('good'));
      expect(printer.busy, isFalse);
    });

    test('طابعة لا ترد: رسالة واضحة بعد الحد الزمني، والطباعة التالية تعمل', () async {
      final saved = DevicePrinter.jobTimeout;
      DevicePrinter.jobTimeout = const Duration(milliseconds: 50);
      addTearDown(() => DevicePrinter.jobTimeout = saved);
      printer.runner = (job) => job.url == 'hang' ? Completer<void>().future : Future.value();

      await expectLater(printer.printJob(PrintJob('hang')), throwsA(isA<PrinterException>().having((e) => e.message, 'message', contains('لم تستجب'))));
      await printer.printJob(PrintJob('next'));
      expect(printer.busy, isFalse);
    });
  });
}
