import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sunmi_printer_plus/sunmi_printer_plus.dart';
import 'l10n.dart';

/// رابط طباعة من الخادم (DevicePrint): صفحة الإيصال نفسها في الموقع برابط موقّع لعشر دقائق، تُرسم بعرض [dots] نقطة
class PrintJob {
  PrintJob(this.url, {this.dots = 384, this.mm = 48, this.size = '58', this.pdf = false});

  factory PrintJob.fromJson(Map<String, dynamic> j) => PrintJob('${j['url']}',
      dots: (j['dots'] as num?)?.toInt() ?? 384, mm: (j['mm'] as num?)?.toDouble() ?? 48, size: '${j['size'] ?? '58'}', pdf: j['pdf'] == true);

  final String url;
  final int dots;
  final double mm;

  /// مقاس القالب: 58 أو 80 (إيصال حراري) أو a4
  final String size;

  /// الرابط ملف PDF جاهز (بوليصة شركة الشحن، TAS-3779): تُرسم صفحاته بعرض الورق بدل رسم صفحة HTML
  final bool pdf;
}

/// الطابعة المختارة لهذا الجهاز (TAS-3385): device = طابعة الجهاز المدمجة (Sunmi أو خدمة الطباعة في أندرويد)،
/// وnetwork = طابعة إيصالات على الشبكة من إعدادات الطابعات في الموقع (ESC/POS على المنفذ 9100)،
/// وos = طباعة النظام (AirPrint في iOS ونافذة الطباعة في أندرويد) للورق A4 وأي طابعة يعرفها الجهاز،
/// وbluetooth = طابعة إيصالات بالبلوتوث في أندرويد (BUG-4551): [address] عنوانها، و[mode] الطريقة التي نجحت آخر مرة (spp/ble/auto)،
/// و[lang] لغة أوامر الطابعة (tspl أو escpos أو phomemo، وnull = حسب الورق واسم الطابعة: TSPL لملصقات 100 ملم،
/// وPhomemo للطابعات المحمولة من أسمائها، وESC/POS للإيصالات)
class PrinterTarget {
  const PrinterTarget(this.kind, {this.id, this.name = '', this.host, this.port = 9100, this.paper = 'thermal80', this.address, this.mode = 'auto', this.lang});

  factory PrinterTarget.fromJson(Map<String, dynamic> j) => PrinterTarget('${j['kind'] ?? 'network'}',
      id: (j['id'] as num?)?.toInt(), name: '${j['name'] ?? ''}', host: j['host'] as String?, port: (j['port'] as num?)?.toInt() ?? 9100, paper: '${j['paper'] ?? 'thermal80'}',
      address: j['address'] as String?, mode: '${j['mode'] ?? 'auto'}', lang: j['lang'] is String ? j['lang'] as String : null);

  /// طابعة من GET /printers
  factory PrinterTarget.network(Map<String, dynamic> p) => PrinterTarget.fromJson({...p, 'kind': 'network'});

  final String kind;
  final int? id;
  final String name;
  final String? host;
  final int port;
  final String paper;
  final String? address;
  final String mode;
  final String? lang;

  bool get isNetwork => kind == 'network';

  /// أوامر TSPL (معيار طابعات الملصقات: TSC وXprinter وGprinter وأمثالها) بدل ESC/POS، فطابعة الملصقات تتجاهل صورة ESC/POS بصمت
  /// (بلاغ حسن 23/12: «مقترن وكل شي بس ما يطبع شي»). الافتراضي لورق الملصقات TSPL، ويُبدَّل من الطباعة التجريبية إن لم تخرج الورقة
  bool get tspl => cmd == 'tspl';

  /// لغة الأوامر: escpos أو tspl أو phomemo
  String get cmd => lang ?? (paper == 'label100' ? 'tspl' : kind == 'bluetooth' && Phomemo.named(name) ? 'phomemo' : 'escpos');

  String get cmdName => switch (cmd) { 'tspl' => 'TSPL', 'phomemo' => 'Phomemo', _ => 'ESC/POS' };

  /// مقاس القالب الذي يُطلب من الخادم لهذه الطابعة
  String get size => switch (kind) { 'os' => 'a4', 'device' => '58', _ => paper == 'a4' ? 'a4' : paper == 'thermal58' ? '58' : paper == 'label100' ? '100' : '80' };

  Map<String, dynamic> toJson() => {'kind': kind, 'id': id, 'name': name, 'host': host, 'port': port, 'paper': paper, 'address': address, 'mode': mode, if (lang != null) 'lang': lang};

  PrinterTarget withMode(String m) => PrinterTarget(kind, id: id, name: name, host: host, port: port, paper: paper, address: address, mode: m, lang: lang);

  /// اللغة الأخرى (TSPL ⇄ ESC/POS)
  PrinterTarget otherLang() => PrinterTarget(kind, id: id, name: name, host: host, port: port, paper: paper, address: address, mode: mode, lang: tspl ? 'escpos' : 'tspl');

  bool same(PrinterTarget o) => kind == o.kind && id == o.id && address == o.address;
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

  /// null = لم يُفحص الجهاز بعد. true = خدمة طابعة Sunmi موجودة (جهاز Sunmi أو متوافق معه مهما كان اسمه)
  bool? sunmi;

  /// خدمة طباعة أندرويد مثبتة (إضافة الطابعة المدمجة أو غيرها): الطباعة عبر نافذة الطباعة في النظام
  bool system = false;
  String model = '';

  /// بيانات الجهاز وخدمات الطباعة فيه (تظهر في «طابعة الجهاز» وتُرسل للخادم للدعم)
  Map<String, dynamic> info = {};
  bool busy = false;

  bool get enabled => _prefs.getBool('devicePrinter') ?? true;

  /// بعد البيع تلقائيًا: افتراضيًا للطابعة المدمجة وطابعة الشبكة، لا لطباعة النظام (تفتح نافذة في كل مرة)
  bool get autoPrint => _prefs.getBool('autoPrint') ?? target.kind != 'os';

  /// iPhone وiPad وأندرويد: فيها طباعة النظام (AirPrint ونافذة الطباعة)
  static bool get osPrint => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  /// الطابعة المختارة لهذا الجهاز، وإلا المدمجة في أندرويد وطباعة النظام في iOS
  PrinterTarget get target {
    final saved = _prefs.getString('printerTarget');
    if (saved != null) {
      try {
        return PrinterTarget.fromJson(jsonDecode(saved) as Map<String, dynamic>);
      } catch (_) {}
    }
    return PrinterTarget(defaultTargetPlatform == TargetPlatform.android ? 'device' : 'os');
  }

  set target(PrinterTarget t) {
    _prefs.setString('printerTarget', jsonEncode(t.toJson()));
    notifyListeners();
    onSettings?.call();
  }

  /// طابعة البوليصات (TAS-3840): طابعة ملصقات 100 ملم بجانب طابعة الفواتير، وبلا اختيار تُطبع البوليصة على طابعة الفواتير
  PrinterTarget? get labelTarget {
    final saved = _prefs.getString('labelTarget');
    if (saved == null) return null;
    try {
      return PrinterTarget.fromJson(jsonDecode(saved) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  set labelTarget(PrinterTarget? t) {
    t == null ? _prefs.remove('labelTarget') : _prefs.setString('labelTarget', jsonEncode(t.toJson()));
    notifyListeners();
    onSettings?.call();
  }

  /// الطريقة التي نجحت أولًا مع طابعة البلوتوث تُحفظ للمرة القادمة (أسرع للطابعات المزدوجة)، على الطابعة التي طُبع عليها
  void remember(PrinterTarget t, String mode) => labelTarget?.same(t) ?? false ? labelTarget = t.withMode(mode) : target = t.withMode(mode);

  /// الطابعة التي يُطبع عليها المستند: البوليصة على طابعة البوليصات إن اختيرت، والباقي على طابعة الفواتير
  PrinterTarget targetFor(String kind) => kind == 'waybill' ? labelTarget ?? target : target;

  /// تغيّر إعداد الطابعة في هذا الجهاز: يُحفظ على حساب الموظف ليعود بعد إعادة التثبيت (BUG-4671)
  void Function()? onSettings;

  /// اختار الموظف طابعة لهذا الجهاز (أو فيه طابعة Sunmi مدمجة): صفحات الموقع داخل التطبيق تطبع عليها،
  /// وإلا بقيت على طابعة الصندوق في الموقع، ولا تذهب إلى طابعة افتراضية لم يخترها أحد (BUG-4671)
  bool get chosen => choseFor('invoice') || choseFor('waybill');

  /// اختار الموظف طابعة لهذا المستند: البوليصة بطابعة البوليصات وحدها تكفي، ولو لم تُختر طابعة فواتير (جوال بطابعة ملصقات فقط)
  bool choseFor(String kind) {
    final main = _prefs.containsKey('printerTarget') || sunmi == true;
    return enabled && (kind == 'waybill' ? main || labelTarget != null : main);
  }

  /// المستند له طابعة جاهزة على هذا الجهاز (طابعة البوليصات للبوليصة، وطابعة الفواتير لغيرها)
  bool readyFor(String kind) => enabled && availableFor(targetFor(kind));

  /// ما يُحفظ على الحساب من إعداد الطابعة
  Map<String, dynamic> settings() => {
        if (_prefs.containsKey('printerTarget')) 'printer': target.toJson(),
        // بلا طابعة بوليصات: null تمسح المحفوظة على الحساب فلا تعود بعد إعادة التثبيت
        if (_prefs.containsKey('printerTarget') || _prefs.containsKey('labelTarget')) 'label_printer': labelTarget?.toJson(),
        if (_prefs.containsKey('devicePrinter')) 'printer_on': enabled,
        if (_prefs.containsKey('autoPrint')) 'auto_print': _prefs.getBool('autoPrint'),
      };

  /// إعداد محفوظ على الحساب يعود إلى جهاز بلا إعداد (بعد حذف التطبيق وتثبيته)
  Future<void> restore(Map<String, dynamic> d) async {
    if (d['printer'] is Map) await _prefs.setString('printerTarget', jsonEncode(PrinterTarget.fromJson((d['printer'] as Map).cast<String, dynamic>()).toJson()));
    if (d['label_printer'] is Map) await _prefs.setString('labelTarget', jsonEncode(PrinterTarget.fromJson((d['label_printer'] as Map).cast<String, dynamic>()).toJson()));
    if (d['printer_on'] is bool) await _prefs.setBool('devicePrinter', d['printer_on'] as bool);
    if (d['auto_print'] is bool) await _prefs.setBool('autoPrint', d['auto_print'] as bool);
    notifyListeners();
  }

  /// الطابعة المدمجة متاحة: مباشرة (Sunmi) أو عبر خدمة الطباعة في أندرويد
  bool get builtIn => sunmi == true || system;

  /// الطابعة المختارة متاحة
  bool get available => availableFor(target);

  /// طابعة بعينها متاحة على هذا الجهاز
  bool availableFor(PrinterTarget t) => switch (t.kind) {
        'network' => !kIsWeb && t.host != null,
        'os' => osPrint,
        'bluetooth' => BluetoothPrinter.supported && t.address != null,
        _ => builtIn,
      };

  /// الطباعة متاحة ومفعّلة في الإعدادات
  bool get ready => available && enabled;

  set enabled(bool v) {
    _prefs.setBool('devicePrinter', v);
    notifyListeners();
    onSettings?.call();
  }

  set autoPrint(bool v) {
    _prefs.setBool('autoPrint', v);
    notifyListeners();
    onSettings?.call();
  }

  /// وضع جهاز الكاشير: جهاز بطابعة Sunmi مدمجة يعمل بأزرار وتنقّل أكبر، ويمكن إيقافه من «طابعة الجهاز» (TAS-3286)
  bool get counterMode => sunmi == true && (_prefs.getBool('counterMode') ?? true);

  set counterMode(bool v) {
    _prefs.setBool('counterMode', v);
    notifyListeners();
  }

  Future<void> detect({bool again = false}) async {
    if (sunmi != null && !again) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      sunmi = false;
      return;
    }
    try {
      info = Map<String, dynamic>.from(await ReceiptRenderer._channel.invokeMethod<Map>('printerInfo') ?? {});
      model = '${info['manufacturer'] ?? ''} ${info['model'] ?? ''}'.trim();
      sunmi = info['sunmi_service'] == true || '${info['manufacturer']} ${info['brand']}'.toUpperCase().contains('SUNMI');
      system = ((info['print_services'] ?? []) as List).isNotEmpty;
    } catch (_) {
      try {
        final a = await DeviceInfoPlugin().androidInfo;
        model = '${a.manufacturer} ${a.model}';
        info = {'manufacturer': a.manufacturer, 'brand': a.brand, 'model': a.model};
        sunmi = '${a.manufacturer} ${a.brand}'.toUpperCase().contains('SUNMI');
      } catch (_) {
        sunmi = false;
      }
    }
    notifyListeners();
  }

  /// سبب يمنع الطباعة الآن (نفاد الورق، الغطاء، الحرارة)، أو null إن كانت الطابعة جاهزة
  Future<String?> problem([PrinterTarget? via]) async {
    final target = via ?? this.target;
    await detect();
    if (target.kind == 'network') return target.host == null ? tr('لم يُحدَّد عنوان طابعة الشبكة.') : null;
    if (target.kind == 'os') return osPrint ? null : tr('طباعة النظام غير متاحة على هذا الجهاز.');
    if (target.kind == 'bluetooth') return target.address == null ? tr('لم تُختر طابعة البلوتوث.') : BluetoothPrinter.ensure();
    if (sunmi != true) return system ? null : tr('لا توجد طابعة مدمجة في هذا الجهاز. اختر طابعة بلوتوث أو طابعة شبكة من «حسابي» ← «الطابعة».');
    String status;
    try {
      status = (await SunmiConfig.getStatus() ?? '').toUpperCase();
    } catch (_) {
      try {
        await SunmiPrinterPlus().rebindPrinter(); // خدمة الطابعة تأخرت عند تشغيل الجهاز
        status = (await SunmiConfig.getStatus() ?? '').toUpperCase();
      } catch (_) {
        return tr('تعذّر الاتصال بطابعة الجهاز. أعد تشغيل التطبيق وحاول مرة أخرى.');
      }
    }
    return statusMessage(status);
  }

  static String? statusMessage(String status) {
    if (status.contains('PAPER_OUT')) return tr('نفد الورق من الطابعة. ضع لفة جديدة ثم أعد الطباعة.');
    if (status.contains('PAPER_JAM')) return tr('الورق عالق في الطابعة. افتح الغطاء وأخرجه.');
    if (status.contains('COVER')) return tr('غطاء الطابعة مفتوح. أغلقه ثم أعد الطباعة.');
    if (status.contains('HOT')) return tr('الطابعة ساخنة. انتظر دقيقة ثم أعد الطباعة.');
    if (status.contains('OFFLINE') || status.contains('COMM') || status.contains('ERR')) return tr('طابعة الجهاز لا تستجيب. أعد تشغيل الجهاز ثم حاول مرة أخرى.');
    return null;
  }

  /// المهام المنتظرة: كل طباعة تنتظر التي قبلها بدل رفضها (الإيصال ثم تذاكر المطبخ، أو ضغطة طباعة أثناء التلقائية)
  Future<void> _queue = Future.value();
  int _pending = 0;

  /// حد زمني لكل مهمة: طابعة لا ترد أو نافذة طباعة لم تُغلق لا تحبس ما بعدها
  static Duration jobTimeout = const Duration(seconds: 90);

  /// للاختبار: بديل عن الطباعة الفعلية
  @visibleForTesting
  Future<void> Function(PrintJob job)? runner;

  /// يرسم الإيصال ويطبعه بالترتيب. يرمي [PrinterException] برسالة للموظف
  /// [via] طابعة غير طابعة الفواتير (طابعة البوليصات)
  Future<void> printJob(PrintJob job, {PrinterTarget? via}) {
    final t = via ?? target;
    final previous = _queue;
    final done = Completer<void>();
    _queue = done.future;
    _pending++;
    busy = true;
    notifyListeners();
    return () async {
      try {
        await previous;
        // نافذة طباعة النظام ينتظر فيها الموظف ما يشاء، فلا حد لها
        final dialog = t.kind == 'os' || (job.size == 'a4' && t.kind != 'device');
        final run = runner != null ? runner!(job) : _run(job, t);
        await (dialog ? run : run.timeout(jobTimeout, onTimeout: () => throw PrinterException(tr('الطابعة لم تستجب. تأكد أنها مشغّلة ومتصلة ثم أعد الطباعة.'))));
      } finally {
        done.complete();
        if (--_pending == 0) busy = false;
        notifyListeners();
      }
    }();
  }

  Future<void> _run(PrintJob job, PrinterTarget target) async {
    try {
      final issue = await problem(target);
      if (issue != null) throw PrinterException(issue);
      if (job.pdf) return await PdfPrint.printJob(job, this, via: target);
      // طابعة شبكة بورق A4 (مكتبية لا ESC/POS) تُطبع من نافذة الطباعة كـ AirPrint
      if (target.kind == 'network' && job.size != 'a4') return await NetworkPrinter.printJob(job, target.host!, target.port, cmd: target.cmd);
      if (target.kind == 'bluetooth' && job.size != 'a4') {
        final t = target;
        final used = await BluetoothPrinter.printJob(job, t);
        // الطريقة التي نجحت أولًا في المرة القادمة (أسرع للطابعات المزدوجة)
        if (used != t.mode) remember(t, used);
        return;
      }
      if (target.kind != 'device') return await OsPrint.printJob(job);
      if (sunmi != true) {
        // بلا خدمة Sunmi: صفحة الإيصال نفسها إلى خدمة الطباعة في أندرويد (يختار الموظف الطابعة المدمجة مرة)
        await ReceiptRenderer._channel.invokeMethod('systemPrint', {'url': job.url, 'name': 'lfeen-receipt'});
        return;
      }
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
      throw PrinterException(trf('تعذّرت الطباعة: :error', {'error': e}));
    }
  }
}

/// طابعة إيصالات على الشبكة (TAS-3385): صفحة الإيصال تُحوَّل PDF بعرض المنطقة المطبوعة ثم صورة بدقة الطابعة،
/// وتُرسل نقطيًا بأوامر ESC/POS على المنفذ 9100 فتطبع العربية والشعار وQR كما في الموقع بلا خطوط في الطابعة
class NetworkPrinter {
  static Future<void> printJob(PrintJob job, String host, int port, {String cmd = 'escpos'}) async => send(host, port, await encode(job, cmd: cmd));

  /// الإيصال بأوامر ESC/POS النقطية (للشبكة والبلوتوث)
  static Future<Uint8List> escpos(PrintJob job) => encode(job);

  /// المستند صورةً نقطية بلغة الطابعة [cmd]: ESC/POS للإيصالات، أو TSPL لطابعات الملصقات، أو Phomemo للمحمولة
  static Future<Uint8List> encode(PrintJob job, {String cmd = 'escpos'}) async {
    final pages = <({Uint8List rgba, int width, int rows, int top})>[];
    if (ReceiptRenderer.supported) {
      // أندرويد (BUG-4575): الرسم بعرض [PrintJob.dots] نقطة فعلية كطابعة الجهاز. طباعة WebView إلى PDF (convertHtml)
      // تختلف نتيجتها باختلاف الجهاز: في تابلت HONOR خرج إيصال 80 بنصف عرض الورقة مقصوصًا من اليسار وقبله فراغ طويل
      pages.add(await ReceiptRenderer.bitmap(job));
    } else {
      final html = await PrintPage.fetch(job.url);
      // convertHtml: WebView النظام يرسم الصفحة كما يطبعها المتصفح (mPDF في الخادم لا يدعم CSS قوالب الإيصال)
      // ignore: deprecated_member_use
      final pdf = await Printing.convertHtml(html: html, baseUrl: job.url, format: PdfPageFormat(job.mm * PdfPageFormat.mm, 1000 * PdfPageFormat.mm, marginAll: 0));
      await for (final page in Printing.raster(pdf, dpi: job.dots / (job.mm / 25.4))) {
        final rgba = Uint8List.fromList(page.pixels);
        final rows = ReceiptRenderer.threshold(rgba, page.width, page.height);
        pages.add((rgba: rgba, width: page.width, rows: rows, top: ReceiptRenderer.top(rgba, page.width, rows)));
      }
    }
    return bytesOf(pages, cmd: cmd);
  }

  /// صفحات أبيض وأسود بأوامر الطابعة
  static Uint8List bytesOf(List<({Uint8List rgba, int width, int rows, int top})> pages, {String cmd = 'escpos'}) {
    final out = BytesBuilder();
    if (cmd == 'phomemo') {
      for (final p in pages) {
        out.add(Phomemo.page(p.rgba, p.width, p.rows, from: p.top));
      }
      return out.takeBytes();
    }
    if (cmd == 'tspl') {
      for (final p in pages) {
        out.add(Tspl.labels(p.rgba, p.width, p.rows, from: p.top));
      }
      return out.takeBytes();
    }
    out.add(EscPos.init);
    for (final p in pages) {
      out.add(EscPos.raster(p.rgba, p.width, p.rows, from: p.top));
    }
    out.add(EscPos.feedAndCut);
    return out.takeBytes();
  }

  /// يرسل [bytes] إلى الطابعة ويغلق الاتصال
  static Future<void> send(String host, int port, List<int> bytes) async {
    Socket socket;
    try {
      socket = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
    } catch (_) {
      throw PrinterException(trf('تعذّر الاتصال بالطابعة :address. تأكد أنها تعمل وأن الجهاز على الشبكة نفسها.', {'address': '$host:$port'}));
    }
    try {
      socket.add(bytes);
      await socket.flush();
    } finally {
      await socket.close();
    }
  }
}

/// طابعة إيصالات بالبلوتوث في أندرويد (BUG-4551): أي طابعة ESC/POS، بالبلوتوث الكلاسيكي (SPP) أو BLE
/// (android/…/BluetoothPrinters.kt). الإيصال نفسه الذي يُرسل لطابعة الشبكة، والصلاحيات وتشغيل البلوتوث تُطلب من نوافذ النظام عند الحاجة
class BluetoothPrinter {
  static const _channel = ReceiptRenderer._channel;

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<Map<String, dynamic>> state() async {
    if (!supported) return {'supported': false};
    try {
      return Map<String, dynamic>.from(await _channel.invokeMethod<Map>('btState') ?? {});
    } catch (_) {
      return {'supported': false};
    }
  }

  /// يطلب ما ينقص (الصلاحية ثم تشغيل البلوتوث) ويرجع سببًا يمنع الاتصال، أو null. [scan] = للبحث عن طابعات جديدة
  static Future<String?> ensure({bool scan = false}) async {
    var s = await state();
    if (s['supported'] != true) return tr('هذا الجهاز لا يدعم البلوتوث.');
    if (s[scan ? 'granted' : 'connect'] != true) {
      final ok = await _channel.invokeMethod<bool>('btPermission') ?? false;
      s = await state();
      if (!ok && s[scan ? 'granted' : 'connect'] != true) {
        return tr('اسمح للتطبيق بالوصول إلى «الأجهزة القريبة» ليتصل بطابعة البلوتوث: من نافذة الإذن، أو من إعدادات الجهاز ← التطبيقات ← لفين plus ← الأذونات.');
      }
    }
    if (s['enabled'] != true) {
      final on = await _channel.invokeMethod<bool>('btEnable') ?? false;
      if (!on && (await state())['enabled'] != true) return tr('البلوتوث مغلق في الجهاز. شغّله ثم أعد المحاولة.');
    }
    return null;
  }

  /// الأجهزة المقترنة بالجهاز (الطابعات أولًا)
  static Future<List<Map<String, dynamic>>> paired() async => _sorted(await _channel.invokeMethod<List>('btPaired'));

  /// يبحث بضع ثوانٍ عن الطابعات القريبة (الكلاسيكي وBLE) ويضيفها إلى المقترنة
  static Future<List<Map<String, dynamic>>> scan({int seconds = 8}) async => _sorted(await _channel.invokeMethod<List>('btScan', {'seconds': seconds}));

  static List<Map<String, dynamic>> _sorted(List? raw) {
    final list = [for (final d in raw ?? const []) Map<String, dynamic>.from(d as Map)];
    list.sort((a, b) {
      final p = (b['printer'] == true ? 1 : 0) - (a['printer'] == true ? 1 : 0);
      if (p != 0) return p;
      final k = (b['bonded'] == true ? 1 : 0) - (a['bonded'] == true ? 1 : 0);
      return k != 0 ? k : '${a['name']}'.compareTo('${b['name']}');
    });
    return list;
  }

  /// يطبع الإيصال ويرجع الطريقة التي نجحت (spp أو ble).
  /// TAS-3706: الاتصال بالطابعة يبدأ مع رسم الإيصال لا بعده، وزمن المرحلتين في سجل الطابعة (يصل إلى الدعم مع بيانات الجهاز)
  static Future<String> printJob(PrintJob job, PrinterTarget t) async {
    final clock = Stopwatch()..start();
    unawaited(_channel.invokeMethod('btOpen', {'address': t.address, 'mode': t.mode}).catchError((_) => null));
    final bytes = await NetworkPrinter.encode(job, cmd: t.cmd);
    final drawn = clock.elapsedMilliseconds;
    final used = await send(t, bytes);
    log('job ${clock.elapsedMilliseconds}ms: draw=$drawn send=${clock.elapsedMilliseconds - drawn} ${bytes.length}B via $used ${t.cmd}');
    return used;
  }

  /// سطر في سجل الطابعة (صامت)
  static void log(String line) {
    if (supported) unawaited(_channel.invokeMethod('btLog', line).catchError((_) => null));
  }

  /// بايت في الثانية لطابعات 58 (BUG-4901): الصغيرة منها ذاكرتها محدودة ولا تطبّق تحكم التدفق، فإن وصلها الإيصال
  /// أسرع مما تطبع ضاعت أوامر الصورة وخرج ورق طويل بلا محتوى. 16 ك.ب/ث أبطأ من طباعة أي طابعة 58 لسطور حبر كاملة
  /// (48 بايتًا للسطر، 8 أسطر للملم)، والفراغ الأبيض يُرسل مضغوطًا فلا يبطؤ. طابعات 80 بلا تمهّل كما كانت
  static const rate58 = 16000;

  static int rateFor(PrinterTarget t) => t.cmd != 'tspl' && t.size == '58' ? rate58 : 0;

  static Future<String> send(PrinterTarget t, Uint8List bytes) async {
    try {
      // حد أعلى للانتظار: طابعة لا ترد لا تُبقي «جارٍ الطباعة» بلا نهاية
      return await _channel
              .invokeMethod<String>('btSend', {'address': t.address, 'bytes': bytes, 'mode': t.mode, 'rate': rateFor(t)})
              .timeout(const Duration(seconds: 75), onTimeout: () => throw PrinterException(message('timeout', t.name))) ??
          t.mode;
    } on PlatformException catch (e) {
      throw PrinterException(message(e.code, t.name));
    }
  }

  static String message(String code, String name) => switch (code) {
        'permission' => tr('اسمح للتطبيق بالوصول إلى «الأجهزة القريبة» ليتصل بطابعة البلوتوث: من نافذة الإذن، أو من إعدادات الجهاز ← التطبيقات ← لفين plus ← الأذونات.'),
        'off' => tr('البلوتوث مغلق في الجهاز. شغّله ثم أعد المحاولة.'),
        'unsupported' => tr('هذا الجهاز لا يدعم البلوتوث.'),
        'address' => tr('عنوان طابعة البلوتوث غير صحيح. اخترها من جديد في إعداد الطابعة.'),
        // لا يُعاد الإرسال تلقائيًا حتى لا يخرج الإيصال مرتين أو ورق بلا فائدة (BUG-4901)
        'partial' => trf('انقطع الاتصال بطابعة البلوتوث «:name» أثناء الطباعة. تأكد أنها تعمل ثم أعد الطباعة.', {'name': name}),
        _ => trf('تعذّر الاتصال بطابعة البلوتوث «:name». تأكد أنها تعمل وقريبة من الجهاز، وأنها غير متصلة بجهاز آخر.', {'name': name}),
      };
}

/// أوامر TSPL لطابعات الملصقات: صورة نقطية (BITMAP) على ملصقات 100×150 ملم بدقة 8 نقاط/ملم (203 نقطة/بوصة)،
/// والمستند الأطول من ملصق يُقسم على ملصقات متتالية. في TSPL البت 1 أبيض والبت 0 يُطبع (عكس ESC/POS)
class Tspl {
  static const widthMm = 100, heightMm = 150, dotsPerMm = 8;

  /// الصورة الأضيق من الملصق (الورقة التجريبية بعرض الإيصال) تُوسَّط عليه
  static Uint8List labels(Uint8List rgba, int w, int rows, {int from = 0}) {
    final bw = (w + 7) >> 3;
    final perLabel = heightMm * dotsPerMm;
    final x0 = max(0, (widthMm * dotsPerMm - w) ~/ 2);
    final out = BytesBuilder();
    final ascii = latin1.encoder;
    var y = from;
    while (y < rows) {
      final h = min(perLabel, rows - y);
      out.add(ascii.convert('SIZE $widthMm mm,$heightMm mm\r\nGAP 2 mm,0 mm\r\nDIRECTION 1,0\r\nREFERENCE 0,0\r\nDENSITY 10\r\nCLS\r\nBITMAP $x0,0,$bw,$h,0,'));
      final data = Uint8List(bw * h)..fillRange(0, bw * h, 0xff);
      for (var r = 0; r < h; r++) {
        for (var x = 0; x < w; x++) {
          if (rgba[((y + r) * w + x) * 4] < 128) data[r * bw + (x >> 3)] &= ~(0x80 >> (x & 7)) & 0xff;
        }
      }
      out.add(data);
      out.add(ascii.convert('\r\nPRINT 1,1\r\n'));
      y += h;
    }
    return out.takeBytes();
  }
}

/// طابعات Phomemo المحمولة (M110 وM120 وM220 وأمثالها، BUG-4901): بروتوكولها ليس ESC/POS القياسي. تعمل افتراضيًا على
/// ملصقات بفواصل وتتقدم إلى الفاصل التالي بعد كل صورة، فإيصال ESC/POS بشرائحه وصور فراغه الضيقة خرج شريطًا طويلًا
/// من الملصقات الفارغة. هنا: نوع الورق لفة متصلة، ثم الإيصال كله صورة GS v 0 واحدة، ثم الخاتمة
/// (المرجع: مشغّل CUPS المفتوح phomemo-tools، ملف rastertopm110.py وphomemo-m110.drv)
class Phomemo {
  /// أسماء البلوتوث: الطراز (M110 …) أو الرقم التسلسلي الذي تعلنه M110 (مثل Q199E3A61470669)
  static final _names = RegExp(r'^(M0[24]\w*|M1[12]0|M22[01]|M421|M832|T02|D30\w*|Q\d{3}[0-9A-F]{8,})$', caseSensitive: false);

  static bool named(String name) => _names.hasMatch(name.trim());

  /// نوع الورق (الأمر 1F 11): 10 ملصقات بفواصل، و11 لفة متصلة، و38 ملصقات بعلامة سوداء
  static const continuous = 11;

  static Uint8List page(Uint8List rgba, int w, int rows, {int from = 0}) {
    final bw = (w + 7) >> 3;
    final h = max(0, rows - from);
    final out = BytesBuilder()
      ..add([0x1b, 0x4e, 0x0d, 5]) // السرعة
      ..add([0x1b, 0x4e, 0x04, 10]) // الكثافة
      ..add([0x1f, 0x11, continuous]);
    final data = Uint8List(bw * h);
    for (var r = 0; r < h; r++) {
      for (var x = 0; x < w; x++) {
        if (rgba[((from + r) * w + x) * 4] < 128) data[r * bw + (x >> 3)] |= 0x80 >> (x & 7);
      }
    }
    out
      ..add([0x1d, 0x76, 0x30, 0, bw & 0xff, bw >> 8, h & 0xff, h >> 8])
      ..add(data)
      ..add([0x1f, 0xf0, 0x05, 0x00])
      ..add([0x1f, 0xf0, 0x03, 0x00]);
    return out.takeBytes();
  }
}

/// أوامر ESC/POS للطباعة النقطية
class EscPos {
  static const init = [0x1b, 0x40];

  /// أسطر فارغة ثم قطع جزئي (الطابعات بلا قاطع تتجاهله)
  static const feedAndCut = [0x1b, 0x64, 4, 0x1d, 0x56, 0x42, 0];

  static const _band = 128;

  /// أقل فراغ أبيض (بالأسطر) يُرسل صورة ضيقة بدل نقاطه البيضاء
  static const _gap = 8;

  /// صورة أبيض وأسود ([rgba] بعد [ReceiptRenderer.threshold]) بأمر GS v 0 من السطر [from]، شرائح من 128 سطرًا (حدّ ذاكرة طابعات كثيرة).
  /// الفراغ الأبيض بين الأسطر (8 أسطر فأكثر) يُرسل صورة GS v 0 بيضاء بعرض بايت واحد (8 نقاط) بدل صف كامل من النقاط البيضاء:
  /// إيصال 80 بعرض 576 نقطة نصفه فراغ تقريبًا، فيصل إلى طابعة البلوتوث بنحو نصف البيانات ويُطبع أسرع (طلب حسن 20/12: «يتأخر في الطباعة»).
  /// لا أمر تغذية ESC J: وحدته وموضع بدئه بعد الصورة يختلفان بين المصنّعين، فتداخلت الأسطر في طابعات (BUG-4576)،
  /// أما الصورة فكل طابعة تتقدم بعدها بارتفاعها بالضبط
  static Uint8List raster(Uint8List rgba, int w, int rows, {int from = 0}) {
    final bw = (w + 7) >> 3;
    final out = BytesBuilder();
    final blank = List<bool>.generate(rows, (y) {
      for (var x = 0; x < w; x++) {
        if (rgba[(y * w + x) * 4] < 128) return false;
      }
      return true;
    });
    int run(int y) {
      var e = y;
      while (e < rows && blank[e]) {
        e++;
      }
      return e - y;
    }

    var y = from;
    while (y < rows) {
      final gap = run(y);
      if (gap >= _gap) {
        for (var n = gap; n > 0; n -= _band) {
          final h = min(_band, n);
          out.add([0x1d, 0x76, 0x30, 0, 1, 0, h & 0xff, h >> 8]);
          out.add(Uint8List(h));
        }
        y += gap;
        continue;
      }
      // شريحة حبر حتى 128 سطرًا، وتنتهي قبل أول فراغ طويل
      var end = y;
      while (end < rows && end - y < _band) {
        if (blank[end]) {
          final g = run(end);
          if (g >= _gap) break;
          end = min(end + g, y + _band);
        } else {
          end++;
        }
      }
      final h = end - y;
      out.add([0x1d, 0x76, 0x30, 0, bw & 0xff, bw >> 8, h & 0xff, h >> 8]);
      final data = Uint8List(bw * h);
      for (var r = 0; r < h; r++) {
        for (var x = 0; x < w; x++) {
          if (rgba[((y + r) * w + x) * 4] < 128) data[r * bw + (x >> 3)] |= 0x80 >> (x & 7);
        }
      }
      out.add(data);
      y = end;
    }
    return out.takeBytes();
  }
}

/// طباعة النظام (TAS-3385): AirPrint في iOS ونافذة الطباعة في أندرويد، بالقالب نفسه في الموقع (A4 أو الإيصال)
class OsPrint {
  static Future<void> printJob(PrintJob job) async {
    final html = await PrintPage.fetch(job.url);
    // صفحة A4 في النافذة، والإيصال (قوالب بلا A4: بطاقة الهدية وتذكرة المطبخ وتقرير الوردية) بعرضه أعلى الصفحة
    // ignore: deprecated_member_use
    await Printing.layoutPdf(name: 'LFEEN', format: PdfPageFormat.a4, onLayout: (f) => Printing.convertHtml(html: html, baseUrl: job.url, format: f));
  }

  /// مستند PDF جاهز من الموقع (عرض السعر، كشف حساب العميل) إلى نافذة الطباعة
  static Future<void> printPdf(String url, {String name = 'LFEEN'}) async => printBytes(await PrintPage.bytes(url), name: name);

  static Future<void> printBytes(Uint8List bytes, {String name = 'LFEEN'}) async {
    if (!DevicePrinter.osPrint) throw PrinterException(tr('طباعة النظام غير متاحة على هذا الجهاز.'));
    await Printing.layoutPdf(name: name, format: PdfPageFormat.a4, onLayout: (_) async => bytes);
  }
}

/// مستند PDF على طابعة التطبيق (TAS-3779، بوليصة شركة الشحن): كل صفحة تُرسم صورة بعرض الورق ثم تُطبع
/// على الطابعة المحفوظة (الشبكة والبلوتوث بأوامر ESC/POS، والمدمجة صورًا)، وطباعة النظام أو ورق A4 من نافذة الطباعة
class PdfPrint {
  /// دقة الرسم قبل التصغير إلى عرض الورق (تكفي لباركود البوليصة)
  static const _dpi = 200.0;

  static Future<void> printJob(PrintJob job, DevicePrinter printer, {PrinterTarget? via}) async {
    final pdf = await PrintPage.bytes(job.url);
    final t = via ?? printer.target;
    if (t.kind == 'os' || job.size == 'a4' || (t.kind == 'device' && printer.sunmi != true)) {
      return OsPrint.printBytes(pdf, name: 'LFEEN');
    }
    final pages = await raster(pdf, job.dots);
    if (t.kind == 'device') {
      for (final p in pages) {
        await SunmiPrinter.printImage(p.png, align: SunmiPrintAlign.CENTER);
      }
      await SunmiPrinter.cutPaper();
      return;
    }
    final bytes = NetworkPrinter.bytesOf([for (final p in pages) (rgba: p.rgba, width: p.width, rows: p.rows, top: p.top)], cmd: t.cmd);
    if (t.kind == 'bluetooth') {
      final used = await BluetoothPrinter.send(t, bytes);
      if (used != t.mode) printer.remember(t, used);
      return;
    }
    await NetworkPrinter.send(t.host!, t.port, bytes);
  }

  /// صفحات [pdf] أبيض وأسود بعرض [dots] نقطة
  static Future<List<({Uint8List png, Uint8List rgba, int width, int rows, int top})>> raster(Uint8List pdf, int dots) async {
    final out = <({Uint8List png, Uint8List rgba, int width, int rows, int top})>[];
    try {
      await for (final page in Printing.raster(pdf, dpi: _dpi)) {
        final codec = await ui.instantiateImageCodec(await page.toPng(), targetWidth: dots);
        final image = (await codec.getNextFrame()).image;
        final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
        final rows = ReceiptRenderer.threshold(rgba, image.width, image.height);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
        out.add((png: png, rgba: rgba, width: image.width, rows: rows, top: ReceiptRenderer.top(rgba, image.width, rows)));
      }
    } catch (_) {
      throw PrinterException(tr('تعذّر رسم ملف البوليصة.'));
    }
    if (out.isEmpty) throw PrinterException(tr('تعذّر رسم ملف البوليصة.'));
    return out;
  }
}

/// تحميل صفحة الطباعة من رابطها الموقّع
class PrintPage {
  static Future<String> fetch(String url) async => utf8.decode(await bytes(url));

  static Future<Uint8List> bytes(String url) async {
    http.Response r;
    try {
      r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
    } catch (_) {
      throw PrinterException(tr('تعذّر تحميل الإيصال. تحقق من الاتصال.'));
    }
    if (r.statusCode == 403) throw PrinterException(tr('انتهت صلاحية رابط الطباعة. أعد المحاولة.'));
    if (r.statusCode != 200) throw PrinterException(trf('تعذّر تحميل الإيصال (:error).', {'error': '${r.statusCode}'}));
    return r.bodyBytes;
  }
}

/// يرسم صفحة الإيصال صورة بعرض [PrintJob.dots] نقطة (WebView أندرويد خارج الشاشة في MainActivity/ReceiptRenderer)،
/// ثم يحوّلها أبيض وأسود مقسّمة شرائح للطابعة
class ReceiptRenderer {
  static const _stripRows = 1000;
  static const _channel = MethodChannel('lfeen/receipt');

  /// الرسم بعرض النقاط متاح في أندرويد (MainActivity)
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<List<Uint8List>> render(PrintJob job) async => strips(await _png(job), job.dots);

  /// خطوط قوالب الإيصال (نفس مسارات الخادم)
  static const _assets = ['/fonts/cairo/arabic.woff2', '/fonts/cairo/latin.woff2', '/fonts/cairo/latin-ext.woff2', '/fonts/sar/regular.woff2', '/fonts/sar/bold.woff2'];

  /// بعد الدخول (TAS-3706): يهيّئ محرك WebView ويحمّل خطوط الإيصال إلى الذاكرة المؤقتة، فلا يتأخر أول إيصال. صامتة
  static void warm(String server) {
    if (!supported) return;
    final origin = Uri.tryParse(server.trim());
    if (origin == null || !origin.hasScheme || origin.host.isEmpty) return;
    final base = origin.origin;
    unawaited(_channel.invokeMethod('warm', {'origin': base, 'assets': [for (final a in _assets) '$base$a']}).catchError((_) => null));
  }

  /// الإيصال أبيض وأسود بعرض [PrintJob.dots]: [rows] حتى آخر سطر فيه حبر، و[top] أول سطر فيه حبر (بهامش صغير)
  static Future<({Uint8List rgba, int width, int rows, int top})> bitmap(PrintJob job) async {
    final codec = await ui.instantiateImageCodec(await _png(job), targetWidth: job.dots);
    final image = (await codec.getNextFrame()).image;
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    final rows = threshold(rgba, image.width, image.height);
    return (rgba: rgba, width: image.width, rows: rows, top: top(rgba, image.width, rows));
  }

  static Future<Uint8List> _png(PrintJob job) async {
    Uint8List? png;
    try {
      png = await _channel
          .invokeMethod<Uint8List>('render', {'url': job.url, 'dots': job.dots, 'mm': job.mm})
          .timeout(const Duration(seconds: 30), onTimeout: () => throw PrinterException(tr('تأخر تحميل الإيصال. تحقق من الاتصال.')));
    } on PlatformException catch (e) {
      throw PrinterException(switch (e.code) {
        'http' when e.message == '403' => tr('انتهت صلاحية رابط الطباعة. أعد المحاولة.'),
        'http' => trf('تعذّر تحميل الإيصال (:error).', {'error': '${e.message}'}),
        'network' => tr('تعذّر تحميل الإيصال. تحقق من الاتصال.'),
        _ => tr('تعذّر رسم الإيصال.'),
      });
    }
    if (png == null) throw PrinterException(tr('تعذّر رسم الإيصال.'));
    return png;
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

  /// أول سطر فيه حبر في [rgba] بعد [threshold] (بهامش صغير)، فلا يخرج ورق فارغ قبل الإيصال
  static int top(Uint8List rgba, int w, int rows, {int margin = 12}) {
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < w; x++) {
        if (rgba[(y * w + x) * 4] == 0) return max(0, y - margin);
      }
    }
    return 0;
  }
}
