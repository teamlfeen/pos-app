import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/printing.dart';

/// BUG-4901: طابعة «في اي بي» Phomemo M110 (اسمها في البلوتوث Q199E3A61470669) أخرجت شريطًا طويلًا من الملصقات الفارغة،
/// لأنها ليست ESC/POS وتتقدم إلى الفاصل التالي بعد كل صورة. بأوامرها: لفة متصلة وصورة واحدة للإيصال كله
Uint8List _page(int w, int h, {List<(int, int)> ink = const []}) {
  final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
  for (final (x, y) in ink) {
    rgba[(y * w + x) * 4] = 0;
  }
  return rgba;
}

int _count(List<int> b, List<int> cmd) {
  var n = 0;
  for (var i = 0; i + cmd.length <= b.length; i++) {
    var ok = true;
    for (var j = 0; j < cmd.length && ok; j++) {
      ok = b[i + j] == cmd[j];
    }
    if (ok) n++;
  }
  return n;
}

void main() {
  test('Phomemo printers are recognised by their Bluetooth name, and others keep ESC/POS', () {
    for (final n in ['Q199E3A61470669', 'M110', 'm120', 'M220', 'M02S', 'T02']) {
      expect(PrinterTarget('bluetooth', name: n, address: 'AA', paper: 'thermal58').cmd, 'phomemo', reason: n);
    }
    for (final n in ['TA-900UWB', 'BlueTooth Printer', 'MPT-II', 'Q1', '']) {
      expect(PrinterTarget('bluetooth', name: n, address: 'AA', paper: 'thermal58').cmd, 'escpos', reason: n);
    }
    // طابعة شبكة بالاسم نفسه، وورق الملصقات 100، واللغة المحفوظة صراحة: لا تتغير
    expect(const PrinterTarget('network', name: 'M110', host: '1.2.3.4').cmd, 'escpos');
    expect(const PrinterTarget('bluetooth', name: 'M110', address: 'AA', paper: 'label100').cmd, 'tspl');
    expect(const PrinterTarget('bluetooth', name: 'M110', address: 'AA', lang: 'escpos').cmd, 'escpos');
    expect(const PrinterTarget('bluetooth', name: 'Q199E3A61470669', address: 'AA', paper: 'thermal58').cmdName, 'Phomemo');
  });

  test('a receipt is one continuous-paper image between the Phomemo header and footer, with no ESC/POS feed or cut', () {
    // 384 نقطة (58 ملم)، وفراغ طويل في الوسط: في ESC/POS يصير صورًا كثيرة، وهنا صورة واحدة
    final rgba = _page(384, 600, ink: [(0, 0), (383, 599)]);
    final b = NetworkPrinter.bytesOf([(rgba: rgba, width: 384, rows: 600, top: 0)], cmd: 'phomemo');
    expect(b.sublist(0, 11), [0x1b, 0x4e, 0x0d, 5, 0x1b, 0x4e, 0x04, 10, 0x1f, 0x11, 11]);
    expect(b.sublist(11, 19), [0x1d, 0x76, 0x30, 0, 48, 0, 600 & 0xff, 600 >> 8]);
    expect(_count(b, [0x1d, 0x76, 0x30]), 1);
    expect(b[19], 0x80); // أول نقطة سوداء: البت الأعلى
    expect(b[19 + 48 * 600 - 1], 0x01); // آخر نقطة في آخر سطر
    expect(b.sublist(b.length - 8), [0x1f, 0xf0, 0x05, 0x00, 0x1f, 0xf0, 0x03, 0x00]);
    expect(b.length, 11 + 8 + 48 * 600 + 8);
    expect(_count(b, [0x1d, 0x56]), 0); // لا قص
    expect(_count(b, [0x1b, 0x64]), 0); // لا تغذية
  });

  test('the blank top of the receipt is skipped', () {
    final rgba = _page(384, 100, ink: [(5, 40)]);
    final b = NetworkPrinter.bytesOf([(rgba: rgba, width: 384, rows: 100, top: 40)], cmd: 'phomemo');
    expect(b.sublist(11, 19), [0x1d, 0x76, 0x30, 0, 48, 0, 60, 0]);
    expect(b[19], 0x80 >> 5);
  });
}
