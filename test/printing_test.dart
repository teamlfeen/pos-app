import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/printing.dart';

void main() {
  group('طابعة الجهاز', () {
    test('الصورة أبيض وأسود صافٍ، ويُقص الفراغ الأبيض بعد آخر سطر فيه حبر', () {
      const w = 4, h = 40;
      final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
      void px(int x, int y, int v) => rgba.setRange((y * w + x) * 4, (y * w + x) * 4 + 3, [v, v, v]);
      px(1, 2, 20); // نص
      px(2, 5, 120); // حافة رمادية داكنة → أسود
      px(3, 6, 210); // رمادي فاتح → أبيض

      final rows = ReceiptRenderer.threshold(rgba, w, h);
      expect(rows, 5 + 1 + 12); // آخر حبر في السطر 5 وبعده هامش صغير
      expect(rgba.sublist((5 * w + 2) * 4, (5 * w + 2) * 4 + 4), [0, 0, 0, 255]);
      expect(rgba.sublist((6 * w + 3) * 4, (6 * w + 3) * 4 + 4), [255, 255, 255, 255]);
      expect(rgba.where((v) => v != 0 && v != 255), isEmpty);
    });

    test('ورقة بيضاء بالكامل لا تُطبع فراغًا طويلًا', () {
      final rgba = Uint8List(8 * 30 * 4)..fillRange(0, 8 * 30 * 4, 255);
      expect(ReceiptRenderer.threshold(rgba, 8, 30), 1);
    });

    test('حالة الطابعة برسالة واضحة للموظف', () {
      expect(DevicePrinter.statusMessage('READY'), isNull);
      expect(DevicePrinter.statusMessage('WARN_THERMAL_PAPER'), isNull);
      expect(DevicePrinter.statusMessage('ERR_PAPER_OUT'), contains('نفد الورق'));
      expect(DevicePrinter.statusMessage('ERR_COVER'), contains('غطاء'));
      expect(DevicePrinter.statusMessage('ERR_PRINTER_HOT'), contains('ساخنة'));
      expect(DevicePrinter.statusMessage('OFFLINE'), isNotNull);
    });

    test('رابط الطباعة من الخادم بمقاسه', () {
      final j = PrintJob.fromJson({'url': 'https://pos.lfeen.com/device-print/invoice/x?signature=y', 'dots': 384, 'mm': 48});
      expect(j.dots, 384);
      expect(j.mm, 48);
      expect(PrintJob.fromJson({'url': 'u'}).dots, 384);
    });
  });
}
