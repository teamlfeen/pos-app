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
}
