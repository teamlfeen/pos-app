import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/printing.dart';

/// بلاغ حسن 23/12: طابعة الملصقات مقترنة و«طُبعت» ولا يخرج شيء، لأنها تتجاهل صورة ESC/POS. ملصقات 100 ملم بأوامر TSPL
Uint8List _page(int w, int h, {List<(int, int)> ink = const []}) {
  final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
  for (final (x, y) in ink) {
    rgba[(y * w + x) * 4] = 0;
  }
  return rgba;
}

void main() {
  test('ورق الملصقات بلغة TSPL افتراضيًا، والإيصالات ESC/POS، واللغة تُحفظ وتُبدَّل', () {
    const label = PrinterTarget('bluetooth', address: '66:32:F9:27:65:47', paper: 'label100');
    expect(label.tspl, isTrue);
    expect(const PrinterTarget('bluetooth', address: 'AA', paper: 'thermal80').tspl, isFalse);
    final other = label.otherLang();
    expect(other.tspl, isFalse);
    expect(PrinterTarget.fromJson(other.toJson()).tspl, isFalse);
    expect(PrinterTarget.fromJson(label.toJson()).tspl, isTrue); // المحفوظ قبل اللغة (بلا lang) يبقى TSPL
    expect(other.withMode('spp').lang, 'escpos');
  });

  test('صورة الملصق: رأس 100×150، والبت الأسود صفر، والطويل على ملصقين، والأضيق في الوسط', () {
    final bytes = Tspl.labels(_page(800, 1300, ink: [(0, 0), (9, 0)]), 800, 1300);
    final text = latin1.decode(bytes);
    expect('SIZE 100 mm,150 mm'.allMatches(text), hasLength(2));
    expect(text, contains('BITMAP 0,0,100,1200,0,'));
    expect(text, contains('BITMAP 0,0,100,100,0,'));
    expect('PRINT 1,1'.allMatches(text), hasLength(2));
    final start = text.indexOf('BITMAP 0,0,100,1200,0,') + 'BITMAP 0,0,100,1200,0,'.length;
    expect(bytes[start], 0x7f); // النقطة 0 سوداء
    expect(bytes[start + 1], 0xbf); // النقطة 9 سوداء
    expect(bytes[start + 2], 0xff);

    final narrow = latin1.decode(Tspl.labels(_page(576, 10), 576, 10));
    expect(narrow, contains('BITMAP 112,0,72,10,0,'));
  });
}
