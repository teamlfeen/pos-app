import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/printing.dart';

void main() {
  test('EscPos.raster packs black pixels MSB-first in 128-row GS v 0 bands', () {
    const w = 10, h = 130;
    final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
    void black(int x, int y) => rgba.setRange((y * w + x) * 4, (y * w + x) * 4 + 3, [0, 0, 0]);
    black(0, 0);
    black(9, 0);
    black(1, 129);

    final out = EscPos.raster(rgba, w, h);
    // شريحتان: 128 سطرًا ثم سطران، وكل سطر بايتان (10 نقاط)
    expect(out.sublist(0, 8), [0x1d, 0x76, 0x30, 0, 2, 0, 128, 0]);
    expect(out[8], 0x80);
    expect(out[9], 0x40);
    final second = 8 + 2 * 128;
    expect(out.sublist(second, second + 8), [0x1d, 0x76, 0x30, 0, 2, 0, 2, 0]);
    expect(out.sublist(second + 8 + 2, second + 8 + 4), [0x40, 0]);
    expect(out.length, second + 8 + 4);
  });

  test('PrinterTarget asks the server for the template size of its paper', () {
    expect(PrinterTarget.network({'id': 1, 'name': 'Bar', 'host': '192.168.1.50', 'port': 9100, 'paper': 'thermal80'}).size, '80');
    expect(PrinterTarget.network({'id': 2, 'host': '10.0.0.9', 'paper': 'thermal58'}).size, '58');
    expect(PrinterTarget.network({'id': 3, 'host': '10.0.0.9', 'paper': 'a4'}).size, 'a4');
    expect(const PrinterTarget('os').size, 'a4');
    expect(const PrinterTarget('device').size, '58');
    final t = PrinterTarget.fromJson(PrinterTarget.network({'id': 4, 'name': 'Kitchen', 'host': '10.0.0.7', 'port': 9101, 'paper': 'thermal80'}).toJson());
    expect((t.kind, t.host, t.port, t.name), ('network', '10.0.0.7', 9101, 'Kitchen'));
  });

  test('PrintJob reads the size the server rendered', () {
    final j = PrintJob.fromJson({'url': 'https://x/device-print/invoice/abc', 'dots': 576, 'mm': 72, 'size': '80'});
    expect((j.dots, j.mm, j.size), (576, 72.0, '80'));
    expect(PrintJob.fromJson({'url': 'u'}).size, '58');
  });
}
