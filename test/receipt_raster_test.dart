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

/// مجموع ارتفاعات أوامر GS v 0 في [bytes]، ويفشل عند أي أمر آخر (ESC J مثلًا)
int _imageRows(Uint8List bytes) {
  var i = 0, rows = 0;
  while (i < bytes.length) {
    expect(bytes.sublist(i, i + 4), [0x1d, 0x76, 0x30, 0], reason: 'only GS v 0 at byte $i');
    final bw = bytes[i + 4] | bytes[i + 5] << 8, h = bytes[i + 6] | bytes[i + 7] << 8;
    rows += h;
    i += 8 + bw * h;
  }
  return rows;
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
    // من 288: هامش 12 سطرًا صورةً بيضاء ضيقة، ثم سطر الحبر صورةً (بايتان)، ثم 12 سطرًا بيضاء قبل القطع
    expect(bytes, [
      0x1d, 0x76, 0x30, 0, 1, 0, 12, 0, ...List.filled(12, 0), //
      0x1d, 0x76, 0x30, 0, 2, 0, 1, 0, 0xff, 0xff, //
      0x1d, 0x76, 0x30, 0, 1, 0, 12, 0, ...List.filled(12, 0),
    ]);
  });

  // «يتأخر في الطباعة» (طلب حسن 20/12): الفراغ بين الأسطر لا يُرسل نقاطًا بيضاء
  // BUG-4576: الفراغ صورة بيضاء ضيقة لا أمر تغذية ESC J (تختلف وحدته بين المصنّعين فتتداخل الأسطر)
  test('blank gaps between lines are narrow white images, not white pixels nor ESC J feeds, and short gaps stay inside the image', () {
    const w = 8, h = 700;
    final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
    void ink(int y) => rgba.fillRange(y * w * 4, y * w * 4 + 3, 0);
    ink(0);
    ink(5); // فراغ 4 أسطر: داخل الصورة
    ink(600); // فراغ 594 سطرًا: صور بيضاء بعرض بايت واحد 128 ×4 ثم 82
    final bytes = EscPos.raster(rgba, w, 601);
    expect(bytes, [
      0x1d, 0x76, 0x30, 0, 1, 0, 6, 0, 0x80, 0, 0, 0, 0, 0x80, //
      for (final h in [128, 128, 128, 128, 82]) ...[0x1d, 0x76, 0x30, 0, 1, 0, h, 0, ...List.filled(h, 0)],
      0x1d, 0x76, 0x30, 0, 1, 0, 1, 0, 0x80,
    ]);
    // إيصال حقيقي تقريبًا: 2000 سطر نصفها فراغ يصل بنحو نصف بيانات الصورة الكاملة
    final full = Uint8List(576 * 2000 * 4)..fillRange(0, 576 * 2000 * 4, 255);
    for (var y = 0; y < 2000; y++) {
      if ((y ~/ 24).isEven) full.fillRange(y * 576 * 4, y * 576 * 4 + 3, 0);
    }
    final data = EscPos.raster(full, 576, 2000);
    expect(data.length, lessThan(72 * 2000 * 0.6));
    expect(_imageRows(data), 2000, reason: 'the paper moves exactly the receipt height');
  });

  // BUG-4576: إيصال طويل بأسطر وفراغات مختلفة: كل البيانات أوامر صور فقط، ومجموع ارتفاعاتها = طول الإيصال، فلا يتداخل سطر مع غيره
  test('a long receipt is only raster images whose heights add up to the receipt length', () {
    const w = 576, h = 5000;
    final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
    var y = 0, i = 0;
    while (y < h - 40) {
      final line = 10 + (i * 7) % 30, gap = (i * 13) % 50;
      for (var r = y; r < y + line; r++) {
        rgba.fillRange((r * w + i % 400) * 4, (r * w + i % 400 + 100) * 4, 0);
      }
      y += line + gap;
      i++;
    }
    expect(_imageRows(EscPos.raster(rgba, w, h)), h);
  });

  test('a page with no ink starts at its first line', () {
    final rgba = _page(8, 10, 0)..fillRange(0, 8 * 10 * 4, 255);
    expect(ReceiptRenderer.top(rgba, 8, ReceiptRenderer.threshold(rgba, 8, 10)), 0);
  });
}
