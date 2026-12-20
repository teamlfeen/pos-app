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
    // أمر GS v 0 واحد بارتفاع 25 سطرًا (من 288 إلى 313) وعرض بايتين
    expect(bytes.sublist(0, 8), [0x1d, 0x76, 0x30, 0, 2, 0, 25, 0]);
    expect(bytes.length, 8 + 2 * 25);
  });

  test('a page with no ink starts at its first line', () {
    final rgba = _page(8, 10, 0)..fillRange(0, 8 * 10 * 4, 255);
    expect(ReceiptRenderer.top(rgba, 8, ReceiptRenderer.threshold(rgba, 8, 10)), 0);
  });
}
