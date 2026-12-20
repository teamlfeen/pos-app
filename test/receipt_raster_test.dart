import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/printing.dart';

/// صورة [w]×[h] بيضاء فيها سطر حبر واحد في [ink]
Uint8List _page(int w, int h, int ink) {
  final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
  for (var x = 0; x < w; x++) {
    final i = (ink * w + x) * 4;
    rgba[i] = rgba[i + 1] = rgba[i + 2] = 0;
  }
  return rgba;
}

void main() {
  // BUG-4575: لا يخرج ورق فارغ قبل الإيصال ولا بعده
  test('the blank paper before and after the receipt is not sent to the printer', () {
    const w = 16, h = 400;
    final rgba = _page(w, h, 300);
    final rows = ReceiptRenderer.threshold(rgba, w, h);
    final top = ReceiptRenderer.top(rgba, w, rows);
    expect(rows, 313);
    expect(top, 288);

    final bytes = EscPos.raster(rgba, w, rows, from: top);
    // من 288: هامش 12 سطرًا تغذيةً، ثم سطر الحبر صورةً (بايتان)، ثم 12 سطرًا تغذيةً قبل القطع
    expect(bytes, [0x1b, 0x4a, 12, 0x1d, 0x76, 0x30, 0, 2, 0, 1, 0, 0xff, 0xff, 0x1b, 0x4a, 12]);
  });

  // «يتأخر في الطباعة» (طلب حسن 20/12): الفراغ بين الأسطر لا يُرسل نقاطًا بيضاء
  test('blank gaps between lines are paper feeds, not white pixels, and short gaps stay inside the image', () {
    const w = 8, h = 700;
    final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
    void ink(int y) => rgba.fillRange(y * w * 4, y * w * 4 + 3, 0);
    ink(0);
    ink(5); // فراغ 4 أسطر: داخل الصورة
    ink(600); // فراغ 594 سطرًا: تغذية 255 ثم 255 ثم 84
    final bytes = EscPos.raster(rgba, w, 601);
    expect(bytes, [
      0x1d, 0x76, 0x30, 0, 1, 0, 6, 0, 0x80, 0, 0, 0, 0, 0x80, //
      0x1b, 0x4a, 255, 0x1b, 0x4a, 255, 0x1b, 0x4a, 84, //
      0x1d, 0x76, 0x30, 0, 1, 0, 1, 0, 0x80,
    ]);
    // إيصال حقيقي تقريبًا: 2000 سطر نصفها فراغ يصل بنحو نصف بيانات الصورة الكاملة
    final full = Uint8List(576 * 2000 * 4)..fillRange(0, 576 * 2000 * 4, 255);
    for (var y = 0; y < 2000; y++) {
      if ((y ~/ 24).isEven) full.fillRange(y * 576 * 4, y * 576 * 4 + 3, 0);
    }
    expect(EscPos.raster(full, 576, 2000).length, lessThan(72 * 2000 * 0.6));
  });

  test('a page with no ink starts at its first line', () {
    final rgba = _page(8, 10, 0)..fillRange(0, 8 * 10 * 4, 255);
    expect(ReceiptRenderer.top(rgba, 8, ReceiptRenderer.threshold(rgba, 8, 10)), 0);
  });
}
