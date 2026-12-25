import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'l10n.dart';
import 'models.dart';
import 'offline_sales.dart';
import 'order_alarm.dart';
import 'printing.dart';

/// خادم التطبيق: pos.lfeen.com، ويُغيَّر عند البناء فقط (--dart-define=LFEEN_SERVER=<الرابط>). لا يختاره المستخدم (طلب حسن 10/12)
const kDefaultServer = String.fromEnvironment('LFEEN_SERVER', defaultValue: 'https://pos.lfeen.com');

/// نسخة «شاشة العميل» من التطبيق (TAS-3445، ‏pos.lfeen.com/cs.apk): تبدأ في وضع شاشة العميل مباشرة بلا شاشة دخول
const kCsBuild = bool.fromEnvironment('LFEEN_CS');

/// شاشة عميل مربوطة: /screen/<48 حرفًا ورقمًا> (TAS-3445)
bool isCustomerScreenPath(String path) => RegExp(r'^/screen/[A-Za-z0-9]{48}$').hasMatch(path);

/// بداية شاشة العميل: الشاشة المحفوظة إن كانت على الخادم نفسه، وإلا /cs لعرض كود الربط
String customerDisplayStart(String server, String? saved) {
  final base = server.endsWith('/') ? server.substring(0, server.length - 1) : server;
  final u = saved == null ? null : Uri.tryParse(saved);
  return u != null && u.host == Uri.parse(base).host && isCustomerScreenPath(u.path) ? saved! : '$base/cs';
}

/// إصدار التطبيق الظاهر للمستخدم ويُرسل مع بيانات الجهاز (يطابق version في pubspec.yaml)
const kAppVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.7.4');

/// سطر في السلة: الصنف + الوحدة (null = الأساسية) + الكمية + الخصم
class CartLine {
  CartLine(this.product, this.unitId, this.quantity);

  Product product;
  int? unitId;
  double quantity;
  double discount = 0;

  ProductUnit get unit => product.unitById(unitId);
  double get price => unit.price;

  /// نفس حساب السيرفر (Pricing::line): الخصم من الإجمالي، والضريبة حسب «الأسعار شاملة»
  double total(bool pricesIncludeVat) {
    final net = (quantity * price - discount).clamp(0, double.infinity).toDouble();
    return pricesIncludeVat ? net : net * (1 + product.vatRate / 100);
  }
}

class AppState extends ChangeNotifier {
  AppState(this._prefs, {String? defaultServer, http.Client? client})
      : api = Api(baseUrl: defaultServer ?? kDefaultServer, token: _prefs.getString('token'), refreshToken: _prefs.getString('refresh'), client: client) {
    api.onUnauthorized = () => _clearSession(notify: true);
    api.onTokens = (access, refresh) async {
      await _prefs.setString('token', access);
      await _prefs.setString('refresh', refresh);
    };
    themeMode = ThemeMode.values.byName(_prefs.getString('theme') ?? 'light');
    final z = _prefs.getDouble('uiScale') ?? 1.0;
    uiScale = uiScales.contains(z) ? z : 1.0;
    posFullscreen = _prefs.getBool('posFullscreen') ?? false;
    _applyLocale(_prefs.getString('locale') ?? 'ar');
    sellMode = _prefs.getBool('sellMode') ?? true;
    // نسخة شاشة العميل: الوضع مفعّل من أول تشغيل، ومحفوظ فيقرؤه مستقبل التشغيل في أندرويد
    if (kCsBuild && _prefs.getBool('csMode') == null) _prefs.setBool('csMode', true);
    printer.addListener(notifyListeners); // حالة الطابعة (مشغولة، مفعّلة) تُحدّث الشاشات
  }

  final SharedPreferences _prefs;
  final Api api;

  /// طابعة الجهاز المدمجة (Sunmi)، تُكشف عند التشغيل
  /// منبّه الطلب الجديد (TAS-3945): يبدأ ويتوقف مع الإشعارات
  late final OrderAlarm alarm = OrderAlarm(api, _prefs);

  late final DevicePrinter printer = DevicePrinter(_prefs)
    ..detect()
    ..onSettings = saveDeviceSettings;

  User? user;
  List<Register> registers = [];
  Register? register;
  final List<CartLine> cart = [];
  String cartNotes = '';
  Customer? customer;
  ThemeMode themeMode = ThemeMode.light; // الفاتح افتراضيًا لا الجهاز (طلب حسن #41)
  bool booting = true;

  // ── لفين بلس (TAS-3384): لوحة التاجر لمن له التقارير، والبيع والإرسال للصندوق لكل موظف ──
  /// بيانات GET /merchant/home: المنشأة والفروع والفترات والتبويبات المتاحة
  Map<String, dynamic>? merchant;

  /// المالك والمدير في شاشة البيع بدل لوحة التاجر (يختارها من «المزيد» ويعود من «حسابي»).
  /// البيع هو الافتراضي لمن يبيع وله صندوق (TAS-3840)، ولوحة التاجر لمن لا يبيع
  bool sellMode = true;

  /// الكاشير اللوحي (TAS-3624): هل في المحل طاولات؟ يُسأل عنه أول مرة على الجهاز (null = لم يُضبط بعد)
  bool? get tabletTables => _prefs.getBool('tabletTables');

  Future<void> setTabletTables(bool on) async {
    await _prefs.setBool('tabletTables', on);
    notifyListeners();
    saveDeviceSettings();
  }

  /// قفل الكاشير اللوحي: يبقى مقفلًا بعد إعادة تشغيل التطبيق حتى يُدخل موظف رمزه
  bool get tabletLocked => _prefs.getBool('tabletLocked') ?? false;

  /// استُخدم رمز الموظف على هذا الجهاز مرة على الأقل: يُفعَّل القفل التلقائي عند ترك الجهاز
  bool get tabletPinUsed => _prefs.getBool('tabletPinUsed') ?? false;

  void lockTablet() {
    _prefs.setBool('tabletLocked', true);
    notifyListeners();
  }

  /// فتح القفل برمز الموظف: صاحب الرمز يصير المستخدم على الجهاز بالصندوق نفسه (والسلة تبقى لمن يكمل الطلب)
  Future<void> unlockTablet(String pin) async {
    final (token, refresh, u) = await api.switchUser(pin, registerId: register?.id);
    api.token = token;
    api.refreshToken = refresh;
    await _prefs.setString('token', token);
    refresh != null ? await _prefs.setString('refresh', refresh) : await _prefs.remove('refresh');
    if (u.id != user?.id) {
      user = u;
      await Future.wait([loadRegisters(), loadMerchant()]);
    }
    await _prefs.setBool('tabletLocked', false);
    await _prefs.setBool('tabletPinUsed', true);
    notifyListeners();
  }

  /// من لا رمز له يعيّنه من شاشة القفل ثم يكمل على جلسته نفسها (BUG-4670)
  Future<void> setOwnPin(String pin, String confirmation) async {
    user = await api.setPin(pin, confirmation);
    await _prefs.setBool('tabletLocked', false);
    await _prefs.setBool('tabletPinUsed', true);
    notifyListeners();
  }

  /// طابور البيع دون اتصال للكاشير اللوحي
  late final OfflineSales offlineSales = OfflineSales(_prefs, api)
    ..addListener(notifyListeners)
    ..start();

  /// نسخة محفوظة على الجهاز من رد للخادم (قائمة الكاشير اللوحي دون اتصال)
  Map<String, dynamic>? cached(String key) {
    final v = _prefs.getString('cache:$key');
    return v == null ? null : (jsonDecode(v) as Map).cast<String, dynamic>();
  }

  void cache(String key, Map<String, dynamic> value) => _prefs.setString('cache:$key', jsonEncode(value));

  bool get hasDashboard => merchant?['tabs']?['dashboard'] == true;
  bool get merchantMode => hasDashboard && !(sellMode && (user?.can('sell') ?? false) && (register != null || registers.isNotEmpty));
  bool merchantTab(String k) => merchant?['tabs']?[k] == true;

  Future<void> loadMerchant() async {
    try {
      merchant = await api.get('/merchant/home');
      setUnread((merchant?['unread_notifications'] as num?)?.toInt() ?? unread);
    } on ApiException {
      merchant = null;
    }
  }

  void setSellMode(bool on) {
    sellMode = on;
    _prefs.setBool('sellMode', on);
    notifyListeners();
    saveDeviceSettings();
  }

  // ── وضع شاشة العميل (TAS-3445): الجهاز شاشة للعميل بلا دخول موظف، ويفتح عليها في كل تشغيل ──
  bool get customerDisplay => _prefs.getBool('csMode') ?? false;

  /// الصفحة التي تفتحها الشاشة: آخر شاشة مربوطة على هذا الخادم، وإلا صفحة الربط بالكود
  String get customerDisplayUrl => customerDisplayStart(server, _prefs.getString('csUrl'));

  /// تُحفظ الشاشة المربوطة فتعود إليها مباشرة بعد إعادة التشغيل، وصفحة الربط (بعد فك الربط) تمسحها
  void rememberCustomerDisplay(String url) {
    final u = Uri.tryParse(url);
    if (u == null || Uri.parse(server).host != u.host) return;
    if (isCustomerScreenPath(u.path)) {
      _prefs.setString('csUrl', url);
    } else if (u.path == '/cs') {
      _prefs.remove('csUrl');
    }
  }

  /// أول فتح لنسخة شاشة العميل: يُطلب إعداد الفتح بعد التشغيل مرة واحدة (في نسخة التطبيق الكامل يُطلب عند اختيار الوضع)
  bool takeCustomerDisplaySetup() {
    if (!kCsBuild || (_prefs.getBool('csSetup') ?? false)) return false;
    _prefs.setBool('csSetup', true);
    return true;
  }

  Future<void> setCustomerDisplay(bool on) async {
    // مستقبل التشغيل في أندرويد (BootReceiver) يقرأ csMode من ملف التفضيلات نفسه (flutter.csMode)
    await _prefs.setBool('csMode', on);
    if (!on) await _prefs.remove('csUrl');
    notifyListeners();
  }

  // ── الإشعارات: سحب دوري (ما فيه Firebase) — incoming = إشعار جديد ما انعرض بعد ──
  int unread = 0;
  StaffNote? incoming;
  Timer? _notePoll;

  void stopNotes() {
    _notePoll?.cancel();
    alarm.stop();
  }

  void startNotes() {
    _notePoll?.cancel();
    alarm.start();
    refreshNotes();
    _notePoll = Timer.periodic(const Duration(seconds: 30), (_) => refreshNotes());
  }

  Future<void> refreshNotes() async {
    if (!signedIn) return;
    try {
      final (count, latest) = await api.notificationCount();
      final seen = _prefs.getString('lastNote');
      if (latest != null && latest.id != seen) {
        incoming = latest;
        await _prefs.setString('lastNote', latest.id);
      }
      if (count != unread || incoming != null) {
        unread = count;
        notifyListeners();
      }
    } on ApiException catch (_) {}
  }

  void setUnread(int n) {
    unread = n;
    notifyListeners();
  }

  StaffNote? takeIncoming() {
    final n = incoming;
    incoming = null;
    return n;
  }

  bool get signedIn => api.token != null && user != null;
  String get server => api.baseUrl;
  bool get pricesIncludeVat => user?.pricesIncludeVat ?? true;

  // ── الجلسة ──
  Future<void> boot() async {
    if (posFullscreen) applySystemUi();
    if (api.token != null) {
      try {
        user = await api.me();
        await Future.wait([loadRegisters(), loadMerchant()]);
        unawaited(restoreDeviceSettings());
        startNotes();
        reportDevice();
        ReceiptRenderer.warm(api.baseUrl);
      } on ApiException catch (e) {
        if (e.unauthorized) await _clearSession();
      }
    }
    booting = false;
    notifyListeners();
  }

  /// [login] بريد أو جوال. يرمي TwoFactorRequired إن طلب الخادم رمز تحقق، ثم [verifyLogin]
  Future<void> login(String server, String login, String password) async {
    api.baseUrl = server.trim();
    await _open(await api.login(login.trim(), password, _deviceName(), deviceId: await _deviceId(), platform: _platform()));
  }

  Future<void> verifyLogin(String challenge, String code) async => _open(await api.twoFactor(challenge, code.trim()));

  Future<void> _open((String, String?, User) session) async {
    final (token, refresh, u) = session;
    api.token = token;
    api.refreshToken = refresh;
    user = u;
    await _prefs.setString('token', token);
    if (refresh != null) {
      await _prefs.setString('refresh', refresh);
    } else {
      await _prefs.remove('refresh');
    }
    await Future.wait([loadRegisters(), loadMerchant()]);
    unawaited(restoreDeviceSettings());
    startNotes();
    reportDevice();
    ReceiptRenderer.warm(api.baseUrl);
    notifyListeners();
  }

  Future<void> logout() async {
    await api.logout();
    await _clearSession(notify: true);
  }

  Future<void> _clearSession({bool notify = false}) async {
    _notePoll?.cancel();
    alarm.stop();
    unread = 0;
    incoming = null;
    api.token = null;
    api.refreshToken = null;
    user = null;
    merchant = null;
    register = null;
    _prefs.remove('tabletLocked'); // الدخول التالي بكلمة المرور يفتح الكاشير مباشرة
    registers = [];
    cart.clear();
    customer = null;
    await _prefs.remove('token');
    await _prefs.remove('refresh');
    if (notify) notifyListeners();
  }

  /// بيانات الجهاز وخدمات الطباعة فيه للخادم (مرة لكل إصدار، أو بطلب من «طابعة الجهاز»): ليعرف الدعم سبب تعذّر الطباعة دون الوصول للجهاز
  Future<void> reportDevice({bool force = false}) async {
    if (kIsWeb || user == null) return;
    await printer.detect();
    const version = kAppVersion;
    // يُعاد الإرسال عند تحديث التطبيق أو محرك الويب في الجهاز (للتشخيص فقط، TAS-3482)
    final key = '$version/${printer.info['webview'] ?? ''}';
    if (!force && _prefs.getString('deviceReported') == key) return;
    try {
      // سجل اتصال البلوتوث وقت الإرسال لا وقت الفحص (BUG-4551)
      final bt = await BluetoothPrinter.state();
      await api.post('/device-info', {...printer.info, if (bt['log'] is List) 'bluetooth_log': bt['log'], 'app_version': version});
      await _prefs.setString('deviceReported', key);
    } catch (_) {}
  }

  // ── إعدادات هذا الجهاز على حساب الموظف (BUG-4671): الطابعة ووضع البيع وطاولات اللوحي تعود بعد حذف التطبيق وتثبيته ──
  static const _deviceKeys = ['printerTarget', 'labelTarget', 'devicePrinter', 'autoPrint', 'sellMode', 'tabletTables'];
  Timer? _deviceSave;
  @visibleForTesting
  static Duration deviceSaveDelay = const Duration(seconds: 2);

  /// يحفظ الإعداد الحالي بعد ثانيتين من آخر تغيير (التغييرات المتتالية طلب واحد)
  void saveDeviceSettings() {
    if (kIsWeb || user == null) return;
    _deviceSave?.cancel();
    _deviceSave = Timer(deviceSaveDelay, () async {
      await printer.detect();
      if (printer.model.trim().isEmpty || !_deviceKeys.any(_prefs.containsKey)) return;
      try {
        await api.put('/device-settings', {
          'model': printer.model,
          ...printer.settings(),
          if (_prefs.containsKey('sellMode')) 'sell_mode': sellMode,
          if (tabletTables != null) 'tables': tabletTables,
        });
      } catch (_) {}
    });
  }

  /// جهاز بلا أي إعداد (تثبيت جديد) يأخذ آخر إعداد حُفظ لهذا الطراز على الحساب، وجهاز له إعداده يحفظه
  Future<void> restoreDeviceSettings() async {
    if (kIsWeb || user == null) return;
    if (_deviceKeys.any(_prefs.containsKey)) return saveDeviceSettings();
    await printer.detect();
    if (printer.model.trim().isEmpty) return;
    try {
      final d = (await api.get('/device-settings', {'model': printer.model}))['data'];
      if (d is! Map) return;
      final m = d.cast<String, dynamic>();
      await printer.restore(m);
      if (m['sell_mode'] is bool) {
        sellMode = m['sell_mode'] as bool;
        await _prefs.setBool('sellMode', sellMode);
      }
      if (m['tables'] is bool) await _prefs.setBool('tabletTables', m['tables'] as bool);
      notifyListeners();
    } catch (_) {}
  }

  String _deviceName() => 'lfeen-staff-${kIsWeb ? 'web' : defaultTargetPlatform.name}';

  /// معرّف ثابت لهذا التثبيت: الدخول من الجهاز نفسه يغلق جلسته السابقة فقط، لا جلسات أجهزة أخرى بالمنصة نفسها
  Future<String> _deviceId() async {
    var id = _prefs.getString('deviceId');
    if (id == null) {
      final r = Random.secure();
      id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await _prefs.setString('deviceId', id);
    }
    return id;
  }

  String? _platform() => kIsWeb
      ? 'web'
      : switch (defaultTargetPlatform) {
          TargetPlatform.android => 'android',
          TargetPlatform.iOS => 'ios',
          TargetPlatform.windows => 'windows',
          TargetPlatform.macOS => 'macos',
          TargetPlatform.linux => 'linux',
          _ => null,
        };

  // ── الصندوق ──
  Future<void> loadRegisters() async {
    registers = await api.registers();
    final saved = _prefs.getInt('register');
    register = registers.where((r) => r.id == saved).firstOrNull ?? (registers.length == 1 ? registers.first : null);
    notifyListeners();
  }

  /// تغيير الصندوق يغيّر الفرع (الأسعار والرصيد)، فالسلة تفضى
  void selectRegister(Register r) {
    if (register?.id != r.id) cart.clear();
    register = r;
    _prefs.setInt('register', r.id);
    notifyListeners();
  }

  // ── السلة ──
  int get cartCount => cart.length;
  double get cartTotal => cart.fold(0, (s, l) => s + l.total(pricesIncludeVat));

  double get cartVat => cart.fold(0, (s, l) {
        final t = l.total(pricesIncludeVat);
        final rate = l.product.vatRate / 100;
        return s + (rate == 0 ? 0 : t - t / (1 + rate));
      });

  /// نفس الصنف بنفس الوحدة يزيد الكمية بدل سطر جديد
  void add(Product p, {int? unitId, double qty = 1}) {
    final existing = cart.where((l) => l.product.id == p.id && l.unitId == unitId).firstOrNull;
    if (existing != null) {
      existing.quantity += qty;
    } else {
      cart.add(CartLine(p, unitId, qty));
    }
    notifyListeners();
  }

  double qtyOf(Product p) => cart.where((l) => l.product.id == p.id).fold(0, (s, l) => s + l.quantity * l.unit.factor);

  void setQty(CartLine l, double q) {
    if (q <= 0) {
      cart.remove(l);
    } else {
      l.quantity = q;
    }
    notifyListeners();
  }

  void setUnit(CartLine l, int? unitId) {
    l.unitId = unitId;
    notifyListeners();
  }

  void setDiscount(CartLine l, double d) {
    l.discount = d < 0 ? 0 : d;
    notifyListeners();
  }

  void remove(CartLine l) {
    cart.remove(l);
    notifyListeners();
  }

  /// تغيير العميل يعيد تسعير السلة حسب قائمة أسعاره (الصندوق يطبّق نفس القائمة وشرائح الكمية عند الإصدار)
  Future<void> setCustomer(Customer? c) async {
    customer = c;
    notifyListeners();
    if (cart.isEmpty || register == null) return;
    try {
      final ids = cart.map((l) => l.product.id).toSet().toList();
      final fresh = {for (final p in (await api.products(registerId: register!.id, partyId: c?.id, ids: ids)).items) p.id: p};
      for (final l in cart) {
        l.product = fresh[l.product.id] ?? l.product;
      }
      notifyListeners();
    } catch (_) {}
  }

  void clearCart() {
    cart.clear();
    customer = null;
    cartNotes = '';
    notifyListeners();
  }

  List<Map<String, dynamic>> get _cartItems => [
        for (final l in cart)
          {'product_id': l.product.id, 'unit_id': l.unitId, 'quantity': l.quantity, if (user!.can('discount')) 'discount': l.discount},
      ];

  Future<InvoiceRequest> submit() async {
    final r = await api.submitRequest({
      'cash_register_id': register!.id,
      'party_id': customer?.id,
      'notes': cartNotes.trim().isEmpty ? null : cartNotes.trim(),
      'items': _cartItems,
    });
    clearCart();
    return r;
  }

  // ── جهاز الكاشير (TAS-3284): البيع من الصندوق مباشرة ──
  bool get canSell => (user?.can('sell') ?? false) && register != null;

  /// إجمالي السلة كما ستصدر الفاتورة (أسعار العميل والعروض)، وأجهزة الشبكة في الفرع: {total, vat, terminals:[{id,name}]}
  Future<Map<String, dynamic>> saleTotal() => api.saleTotal({'cash_register_id': register!.id, 'party_id': customer?.id, 'items': _cartItems});

  /// يصدر الفاتورة. [uuid] ثابت للمحاولة نفسها: لو ضاع الرد وأُعيد الإرسال يرجع الخادم الفاتورة نفسها لا فاتورة ثانية.
  /// مع [payLink] لا تصدر فاتورة: يُحفظ الطلب على رابط دفع ({methods, phone, via, minutes}) وتبقى السلة حتى يُدفع أو يبدأ الموظف بيعًا جديدًا
  Future<Map<String, dynamic>> sell(List<Map<String, dynamic>> payments, String uuid, {Map<String, dynamic>? payLink}) async {
    final r = await api.sell({
      'cash_register_id': register!.id,
      'client_uuid': uuid,
      'party_id': customer?.id,
      'notes': cartNotes.trim().isEmpty ? null : cartNotes.trim(),
      'items': _cartItems,
      'payments': payments,
      'pay_link': ?payLink,
    });
    if (payLink == null) clearCart();
    return r;
  }

  /// طباعة على الطابعة المختارة برابط من الخادم ([printLink]) بمقاسها، أو برابط جاهز في رد سابق (مقاس 58 لطابعة الجهاز)
  Future<void> printOnDevice(String kind, String key, {bool reprint = false, Map<String, dynamic>? link, PrinterTarget? via}) async {
    // البوليصة على طابعة البوليصات إن اختيرت (TAS-3840)، وبمقاسها
    via ??= printer.targetFor(kind);
    final size = via.size;
    final ready = link != null && '${link['size'] ?? '58'}' == size ? link : null;
    await printer.printJob(PrintJob.fromJson(ready ?? await api.printLink(kind, key, reprint: reprint, size: size)), via: via);
  }

  /// طابعات الشبكة في فروعي من إعدادات الطابعات بالموقع
  Future<List<PrinterTarget>> networkPrinters() async => [for (final p in await api.printers()) PrinterTarget.network(p)];

  static String newUuid() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  /// عرض سعر من السلة للعميل (المسجل أو بالاسم والجوال) — يُرسل مباشرة ويرجع الرابط
  Future<Quote> createQuote({String? buyerName, String? buyerPhone}) async {
    final q = await api.createQuote({
      'cash_register_id': register!.id,
      'party_id': customer?.id,
      if (customer == null) 'buyer_name': buyerName,
      if (customer == null) 'buyer_phone': buyerPhone,
      'notes': cartNotes.trim().isEmpty ? null : cartNotes.trim(),
      'items': _cartItems,
    });
    clearCart();
    return q;
  }

  // ── المظهر ──
  void setTheme(ThemeMode m) {
    themeMode = m;
    _prefs.setString('theme', m.name);
    notifyListeners();
  }

  /// حجم العرض للجهاز (TAS-3714): يكبّر الواجهة كلها مع النوافذ لكاشير لا يرى جيدًا، أو يصغّرها لتتسع الأصناف
  static const uiScales = [0.85, 1.0, 1.15, 1.3];
  double uiScale = 1.0;
  void setUiScale(double z) {
    if (!uiScales.contains(z)) return;
    uiScale = z;
    _prefs.setDouble('uiScale', z);
    notifyListeners();
  }

  /// ملء الشاشة في نقطة البيع (TAS-3714) كزر الويب: يخفي أشرطة النظام وشريط التطبيق الجانبي، ويبقى بعد إعادة الفتح
  bool posFullscreen = false;
  void setPosFullscreen(bool on) {
    posFullscreen = on;
    _prefs.setBool('posFullscreen', on);
    applySystemUi();
    notifyListeners();
  }

  void applySystemUi() => SystemChrome.setEnabledSystemUIMode(posFullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);

  // ── اللغة: العربية أو الإنجليزية، والخادم يرد بها (X-Locale) ──
  Locale locale = const Locale('ar');

  void _applyLocale(String code) {
    locale = Locale(code == 'en' ? 'en' : 'ar');
    L10n.code = locale.languageCode;
    api.locale = locale.languageCode;
  }

  Future<void> setLocale(String code) async {
    _applyLocale(code);
    await _prefs.setString('locale', locale.languageCode);
    notifyListeners();
    if (signedIn) {
      await loadMerchant();
      notifyListeners();
    }
  }
}
