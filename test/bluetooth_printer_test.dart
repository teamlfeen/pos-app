import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/l10n/en_general.dart';
import 'package:sabeel_staff/printing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lfeen/receipt');

  test('a Bluetooth printer keeps its address, paper and working mode', () {
    const t = PrinterTarget('bluetooth', name: 'TA-900UWB', address: '66:22:AA:01:02:03', paper: 'thermal80');
    final back = PrinterTarget.fromJson(t.toJson());
    expect(back.kind, 'bluetooth');
    expect(back.address, '66:22:AA:01:02:03');
    expect(back.mode, 'auto');
    expect(back.size, '80');
    expect(const PrinterTarget('bluetooth', address: 'x', paper: 'thermal58').size, '58');
    expect(back.same(t), isTrue);
    expect(back.same(const PrinterTarget('bluetooth', address: '11:11:11:11:11:11')), isFalse);
    expect(back.withMode('ble').mode, 'ble');
    expect(back.withMode('ble').address, t.address);
  });

  test('an old saved printer without address still loads', () {
    final t = PrinterTarget.fromJson({'kind': 'network', 'id': 3, 'host': '10.0.0.5', 'port': 9100});
    expect(t.address, isNull);
    expect(t.mode, 'auto');
    expect(t.same(PrinterTarget.network({'id': 3})), isTrue);
  });

  test('connection failures become a clear message for the employee, in Arabic and English', () {
    for (final code in ['permission', 'off', 'unsupported', 'address', 'connect']) {
      final ar = BluetoothPrinter.message(code, 'TA-900UWB');
      expect(ar, isNotEmpty);
    }
    expect(BluetoothPrinter.message('connect', 'TA-900UWB'), contains('TA-900UWB'));
    expect(kEnGeneral['تعذّر الاتصال بطابعة البلوتوث «:name». تأكد أنها تعمل وقريبة من الجهاز، وأنها غير متصلة بجهاز آخر.'], isNotNull);
    expect(kEnGeneral['البلوتوث مغلق في الجهاز. شغّله ثم أعد المحاولة.'], isNotNull);
  });

  test('sending maps a native failure to PrinterException and returns the mode that worked', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? sentMode;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'btSend') return null;
      sentMode = call.arguments['mode'] as String;
      if (call.arguments['address'] == 'bad') throw PlatformException(code: 'connect', message: 'spp/secure: IOException');
      return 'ble';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    const ok = PrinterTarget('bluetooth', name: 'P', address: 'aa', mode: 'spp');
    expect(await BluetoothPrinter.send(ok, Uint8List.fromList([0x1b, 0x40])), 'ble');
    expect(sentMode, 'spp');

    const bad = PrinterTarget('bluetooth', name: 'P', address: 'bad');
    expect(() => BluetoothPrinter.send(bad, Uint8List(1)), throwsA(isA<PrinterException>()));
  });

  test('a 58 mm receipt is sent paced and a cut connection mid-receipt is not retried (BUG-4901)', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final rates = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'btSend') return null;
      rates.add(call.arguments['rate'] as int);
      if (call.arguments['address'] == 'cut') {
        throw PlatformException(code: 'partial', message: 'partial: spp/secure 2048/9000B: Broken pipe');
      }
      return 'spp';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    const p58 = PrinterTarget('bluetooth', name: 'Q199', address: 'aa', mode: 'spp', paper: 'thermal58');
    const p80 = PrinterTarget('bluetooth', name: 'TA', address: 'aa', mode: 'spp', paper: 'thermal80');
    const label = PrinterTarget('bluetooth', name: 'L', address: 'aa', mode: 'spp', paper: 'label100');
    await BluetoothPrinter.send(p58, Uint8List(4));
    await BluetoothPrinter.send(p80, Uint8List(4));
    await BluetoothPrinter.send(label, Uint8List(4));
    expect(rates, [BluetoothPrinter.rate58, 0, 0]);

    const cut = PrinterTarget('bluetooth', name: 'Q199', address: 'cut', mode: 'spp', paper: 'thermal58');
    await expectLater(
      () => BluetoothPrinter.send(cut, Uint8List(4)),
      throwsA(isA<PrinterException>().having((e) => e.message, 'message', contains('أثناء الطباعة'))),
    );
    expect(kEnGeneral['انقطع الاتصال بطابعة البلوتوث «:name» أثناء الطباعة. تأكد أنها تعمل ثم أعد الطباعة.'], isNotNull);
  });

  group('print delay (TAS-3706)', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    Future<Uint8List> receiptPng() async {
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec)..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
      canvas.drawRect(const ui.Rect.fromLTWH(10, 10, 200, 20), ui.Paint()..color = const ui.Color(0xff000000));
      final image = await rec.endRecording().toImage(576, 60);
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    }

    test('the printer connection starts before the receipt is drawn, and each stage time goes to the printer log', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      final logs = <String>[];
      final png = await receiptPng();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'btOpen':
            expect(call.arguments, {'address': 'aa', 'mode': 'auto'});
            return null;
          case 'render':
            return png;
          case 'btSend':
            return 'spp';
          case 'btLog':
            logs.add(call.arguments as String);
            return null;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const t = PrinterTarget('bluetooth', name: 'P', address: 'aa');
      expect(await BluetoothPrinter.printJob(PrintJob('https://pos.lfeen.com/device-print/x', dots: 576, mm: 72, size: '80'), t), 'spp');
      await Future<void>.delayed(Duration.zero);
      expect(calls.take(3), ['btOpen', 'render', 'btSend']);
      expect(logs.single, matches(RegExp(r'^job \d+ms: draw=\d+ send=\d+ \d+B via spp (escpos|tspl)$')));
    });

    test('after login the receipt fonts of the same server are loaded once, and a bad server is ignored', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final warm = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'warm') warm.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      ReceiptRenderer.warm('https://pos.lfeen.com/');
      ReceiptRenderer.warm('not a url');
      await Future<void>.delayed(Duration.zero);
      expect(warm, hasLength(1));
      final args = warm.single as Map;
      expect(args['origin'], 'https://pos.lfeen.com');
      expect(args['assets'], contains('https://pos.lfeen.com/fonts/cairo/arabic.woff2'));
      expect((args['assets'] as List).every((a) => '$a'.startsWith('https://pos.lfeen.com/fonts/')), isTrue);
    });
  });
}
