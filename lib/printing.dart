import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sunmi_printer_plus/sunmi_printer_plus.dart';

/// رابط طباعة من الخادم (DevicePrint): صفحة الإيصال نفسها في الموقع برابط موقّع لعشر دقائق، تُرسم بعرض [dots] نقطة
class PrintJob {
  PrintJob(this.url, {this.dots = 384, this.mm = 48});

  factory PrintJob.fromJson(Map<String, dynamic> j) =>
      PrintJob('${j['url']}', dots: (j['dots'] as num?)?.toInt() ?? 384, mm: (j['mm'] as num?)?.toDouble() ?? 48);

  final String url;
  final int dots;
  final double mm;
}

class PrinterException implements Exception {
  PrinterException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// طابعة الجهاز المدمجة (TAS-3284): أجهزة Sunmi بطابعة حرارية 58 ملم (V2s وأمثاله).
/// الإيصال يُرسم من صفحة الموقع نفسها، فيطابق المطبوع من المتصفح: العربية بتشكيلها، والشعار، وQR الزكاة.
class DevicePrinter extends ChangeNotifier {
  DevicePrinter(this._prefs);

  final SharedPreferences _prefs;

  /// null = لم يُفحص الجهاز بعد
  bool? sunmi;
  String model = '';
  bool busy = false;

  bool get enabled => _prefs.getBool('devicePrinter') ?? true;
  bool get autoPrint => _prefs.getBool('autoPrint') ?? true;

  /// الطباعة متاحة: جهاز Sunmi وطابعته مفعّلة في الإعدادات
  bool get ready => sunmi == true && enabled;

  set enabled(bool v) {
    _prefs.setBool('devicePrinter', v);
    notifyListeners();
  }

  set autoPrint(bool v) {
    _prefs.setBool('autoPrint', v);
    notifyListeners();
  }

  Future<void> detect() async {
    if (sunmi != null) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      sunmi = false;
      return;
    }
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      model = info.model;
      sunmi = '${info.manufacturer} ${info.brand}'.toUpperCase().contains('SUNMI');
    } catch (_) {
      sunmi = false;
    }
    notifyListeners();
  }

  /// سبب يمنع الطباعة الآن (نفاد الورق، الغطاء، الحرارة)، أو null إن كانت الطابعة جاهزة
  Future<String?> problem() async {
    await detect();
    if (sunmi != true) return 'هذا الجهاز ليس فيه طابعة Sunmi مدمجة.';
    String status;
    try {
      status = (await SunmiConfig.getStatus() ?? '').toUpperCase();
    } catch (_) {
      try {
        await SunmiPrinterPlus().rebindPrinter(); // خدمة الطابعة تأخرت عند تشغيل الجهاز
        status = (await SunmiConfig.getStatus() ?? '').toUpperCase();
      } catch (_) {
        return 'تعذّر الاتصال بطابعة الجهاز. أعد تشغيل التطبيق وحاول مرة أخرى.';
      }
    }
    return statusMessage(status);
  }

  static String? statusMessage(String status) {
    if (status.contains('PAPER_OUT')) return 'نفد الورق من الطابعة. ضع لفة جديدة ثم أعد الطباعة.';
    if (status.contains('PAPER_JAM')) return 'الورق عالق في الطابعة. افتح الغطاء وأخرجه.';
    if (status.contains('COVER')) return 'غطاء الطابعة مفتوح. أغلقه ثم أعد الطباعة.';
    if (status.contains('HOT')) return 'الطابعة ساخنة. انتظر دقيقة ثم أعد الطباعة.';
    if (status.contains('OFFLINE') || status.contains('COMM') || status.contains('ERR')) return 'طابعة الجهاز لا تستجيب. أعد تشغيل الجهاز ثم حاول مرة أخرى.';
    return null;
  }

  /// يرسم الإيصال ويطبعه. يرمي [PrinterException] برسالة للموظف
  Future<void> printJob(PrintJob job) async {
    if (busy) throw PrinterException('الطابعة مشغولة بإيصال آخر.');
    busy = true;
    notifyListeners();
    try {
      final issue = await problem();
      if (issue != null) throw PrinterException(issue);
      final strips = await ReceiptRenderer.render(job);
      for (final png in strips) {
        await SunmiPrinter.printImage(png, align: SunmiPrintAlign.CENTER);
      }
      await SunmiPrinter.cutPaper(); // V2s بلا قاطع: يُخرج الورق إلى حافة القطع
      final after = statusMessage((await SunmiConfig.getStatus() ?? '').toUpperCase());
      if (after != null) throw PrinterException(after);
    } on PrinterException {
      rethrow;
    } catch (e) {
      throw PrinterException('تعذّرت الطباعة: $e');
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}

/// يرسم صفحة الإيصال صورة بعرض [PrintJob.dots] نقطة (WebView أندرويد خارج الشاشة في MainActivity/ReceiptRenderer)،
/// ثم يحوّلها أبيض وأسود مقسّمة شرائح للطابعة
class ReceiptRenderer {
  static const _stripRows = 1000;
  static const _channel = MethodChannel('lfeen/receipt');

  static Future<List<Uint8List>> render(PrintJob job) async {
    Uint8List? png;
    try {
      png = await _channel
          .invokeMethod<Uint8List>('render', {'url': job.url, 'dots': job.dots, 'mm': job.mm})
          .timeout(const Duration(seconds: 30), onTimeout: () => throw PrinterException('تأخر تحميل الإيصال. تحقق من الاتصال.'));
    } on PlatformException catch (e) {
      throw PrinterException(switch (e.code) {
        'http' when e.message == '403' => 'انتهت صلاحية رابط الطباعة. أعد المحاولة.',
        'http' => 'تعذّر تحميل الإيصال (${e.message}).',
        'network' => 'تعذّر تحميل الإيصال. تحقق من الاتصال.',
        _ => 'تعذّر رسم الإيصال.',
      });
    }
    if (png == null) throw PrinterException('تعذّر رسم الإيصال.');
    return strips(png, job.dots);
  }

  /// صورة الإيصال بعرض [dots]، أبيض وأسود (النص حاد بلا تنقيط)، بلا الفراغ الأبيض في آخرها، مقسّمة شرائح PNG
  static Future<List<Uint8List>> strips(Uint8List png, int dots) async {
    final codec = await ui.instantiateImageCodec(png, targetWidth: dots);
    final image = (await codec.getNextFrame()).image;
    final w = image.width;
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    final rows = threshold(rgba, w, image.height);
    final out = <Uint8List>[];
    for (var y = 0; y < rows; y += _stripRows) {
      final h = min(_stripRows, rows - y);
      final part = Uint8List.sublistView(rgba, y * w * 4, (y + h) * w * 4);
      final c = Completer<ui.Image>();
      ui.decodeImageFromPixels(Uint8List.fromList(part), w, h, ui.PixelFormat.rgba8888, c.complete);
      final strip = await c.future;
      out.add((await strip.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    }
    return out;
  }

  /// يحوّل [rgba] إلى أبيض وأسود في مكانه، ويرجع عدد الأسطر حتى آخر سطر فيه حبر (+ هامش صغير)
  static int threshold(Uint8List rgba, int w, int h, {int cut = 165}) {
    var last = -1;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final a = rgba[i + 3];
        // الشفاف أبيض، والإضاءة بأوزان العين
        final lum = a == 0 ? 255 : (rgba[i] * 299 + rgba[i + 1] * 587 + rgba[i + 2] * 114) ~/ 1000;
        final v = lum < cut ? 0 : 255;
        rgba[i] = rgba[i + 1] = rgba[i + 2] = v;
        rgba[i + 3] = 255;
        if (v == 0) last = y;
      }
    }
    return last < 0 ? min(h, 1) : min(h, last + 1 + 12);
  }
}
