import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'l10n.dart';

/// خطأ من السيرفر برسالة جاهزة للعرض (أول خطأ تحقق أو message).
class ApiException implements Exception {
  ApiException(this.message, {this.status = 0, this.data = const {}});

  final String message;
  final int status;

  /// جسم الرد كما هو (مثل two_factor في الدخول)
  final Map<String, dynamic> data;

  /// رمز الرفض من الخادم (TWO_FACTOR_REQUIRED، TWO_FACTOR_EXPIRED…)
  String? get code => data['code'] is String ? data['code'] as String : null;

  bool get unauthorized => status == 401;

  /// لم يصل الطلب إلى الخادم (لا شبكة أو انتهت المهلة): بلا رمز حالة
  bool get offline => status == 0;

  @override
  String toString() => message;
}

/// الدخول يحتاج رمز تحقق (TAS-3101): [info] فيها challenge وmethod وdestination وmethods وresend_in
class TwoFactorRequired implements Exception {
  TwoFactorRequired(this.message, this.info);

  final String message;
  final Map<String, dynamic> info;

  String get challenge => info['challenge'] as String;
  String get method => info['method'] as String? ?? 'sms';
  List<String> get methods => (info['methods'] as List? ?? const []).cast<String>();
  int get resendIn => (info['resend_in'] as num?)?.toInt() ?? 0;
  bool get canResend => info['can_resend'] != false;
  String? get debugCode => info['debug_code'] as String?;
}

/// عميل API v1 (docs/API.md). الأكسس توكن يُضاف لكل طلب، وعند 401 يُجدَّد بالرفرش توكن مرة واحدة
/// لكل الطلبات المتوازية ثم يُعاد الطلب، وإذا رُفض التجديد يُبلَّغ [onUnauthorized] (العودة إلى الدخول).
class Api {
  Api({required this.baseUrl, this.token, this.refreshToken, http.Client? client}) : _http = client ?? http.Client();

  String baseUrl;
  String? token;
  String? refreshToken;

  /// لغة رسائل الخادم وتسمياته (X-Locale)
  String locale = 'ar';
  void Function()? onUnauthorized;

  /// يُستدعى بعد كل تجديد لحفظ التوكنين الجديدين
  Future<void> Function(String access, String refresh)? onTokens;
  final http.Client _http;
  Future<bool?>? _refreshing;

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final q = <String, String>{};
    query?.forEach((k, v) {
      if (v != null && '$v'.isNotEmpty) q[k] = '$v';
    });
    return Uri.parse('$base/api/v1$path').replace(queryParameters: q.isEmpty ? null : q);
  }

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'X-Locale': locale,
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Future<http.Response> _raw(Future<http.Response> Function() call) async {
    try {
      return await call().timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw ApiException(tr('انتهت مهلة الاتصال بالسيرفر.'));
    } catch (_) {
      throw ApiException(tr('تعذّر الاتصال بالسيرفر. تأكد من العنوان والشبكة.'));
    }
  }

  Future<Map<String, dynamic>> _send(Future<http.Response> Function() call, {bool retry = true}) async {
    final sentWith = token;
    final res = await _raw(call);
    if (res.statusCode == 401 && retry && sentWith != null && refreshToken != null) {
      final renewed = await _renew(sentWith);
      if (renewed == true) return _send(call, retry: false);
      if (renewed == null) throw ApiException(tr('تعذّر الاتصال بالسيرفر. تأكد من العنوان والشبكة.'));
    }
    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {}
    if (res.statusCode >= 200 && res.statusCode < 300) return body;

    if (res.statusCode == 401 && token != null) onUnauthorized?.call();
    String msg = switch (res.statusCode) {
      401 => tr('انتهت الجلسة، سجّل الدخول من جديد.'),
      403 => tr('ما عندك صلاحية لهذا الإجراء.'),
      404 => tr('غير موجود.'),
      429 => tr('طلبات كثيرة، انتظر دقيقة وحاول مرة ثانية.'),
      _ => trf('حدث خطأ في السيرفر (:code).', {'code': res.statusCode}),
    };
    final errors = body['errors'];
    if (errors is Map && errors.isNotEmpty) {
      final first = errors.values.first;
      msg = first is List && first.isNotEmpty ? '${first.first}' : '$first';
    } else if (body['message'] is String && (body['message'] as String).isNotEmpty && res.statusCode != 401) {
      msg = body['message'];
    }
    throw ApiException(msg, status: res.statusCode, data: body);
  }

  Future<Map<String, dynamic>> get(String path, [Map<String, dynamic>? query]) =>
      _send(() => _http.get(_uri(path, query), headers: _headers));

  Future<Map<String, dynamic>> post(String path, [Map<String, dynamic>? data]) =>
      _send(() => _http.post(_uri(path), headers: _headers, body: jsonEncode(data ?? {})));

  Future<Map<String, dynamic>> put(String path, [Map<String, dynamic>? data]) =>
      _send(() => _http.put(_uri(path), headers: _headers, body: jsonEncode(data ?? {})));

  Future<Map<String, dynamic>> delete(String path) => _send(() => _http.delete(_uri(path), headers: _headers));

  /// تجديد واحد مشترك: الطلبات التي ردّت 401 معًا تنتظر الطلب نفسه، لأن الرفرش يُستخدم مرة واحدة
  /// (إرساله مرتين يلغي الجلسة). true = جُدّد، false = رُفض، null = لا اتصال (تبقى الجلسة).
  Future<bool?> _renew(String failedToken) {
    if (token != null && token != failedToken) return Future.value(true); // جدّده طلب آخر
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<bool?> _refresh() async {
    final rt = refreshToken;
    if (rt == null) return false;
    http.Response res;
    try {
      res = await _http
          .post(_uri('/auth/refresh'), headers: {'Accept': 'application/json', 'Content-Type': 'application/json'}, body: jsonEncode({'refresh_token': rt}))
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      return null;
    }
    if (res.statusCode == 200) {
      final r = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      token = r['access_token'] as String;
      refreshToken = r['refresh_token'] as String;
      await onTokens?.call(token!, refreshToken!);
      return true;
    }
    if (res.statusCode == 401 || res.statusCode == 422) {
      refreshToken = null;
      return false;
    }
    return null; // 429 أو خطأ في السيرفر: لا يخرج المستخدم
  }

  // ── الدخول ──
  /// يرجع الأكسس توكن والرفرش توكن (null من سيرفر قديم بلا جلسات) والمستخدم. [login] بريد أو جوال، و[password] فارغة مع الجوال.
  /// إن كان على الحساب تحقق بخطوتين يرمي [TwoFactorRequired] بالتحدي، ثم [twoFactor] يكمل الدخول.
  Future<(String, String?, User)> login(String login, String password, String device, {required String deviceId, String? platform}) async {
    try {
      // الجوال بلا كلمة مرور (TAS-3199): الخادم يرسل رمزًا إلى الجوال ويرد بتحدٍّ
      final r = await post('/auth/login', {if (login.contains('@')) 'email': login else 'phone': login, if (password.isNotEmpty) 'password': password, 'device_name': device, 'device_id': deviceId, 'platform': ?platform});
      return _session(r);
    } on ApiException catch (e) {
      throw _challenge(e);
    }
  }

  /// تبديل الموظف على جهاز مشترك برمزه السريع (TAS-3624): جلسة جديدة لصاحب الرمز على الجهاز نفسه، وتُغلق الجلسة الحالية
  Future<(String, String?, User)> switchUser(String pin, {int? registerId}) async =>
      _session(await post('/auth/switch', {'pin': pin, 'cash_register_id': ?registerId}));

  /// تعيين الموظف رمزه السريع بنفسه من شاشة القفل (BUG-4670)، ويرجع ملفه بعده
  Future<User> setPin(String pin, String confirmation) async =>
      User.fromJson((await post('/auth/pin', {'pin': pin, 'pin_confirmation': confirmation}))['user']);

  /// رمز التحقق (أو رمز استرداد) لتحدي الدخول. بعد رمز الجوال قد يطلب الخادم رمز تطبيق المصادقة ([TwoFactorRequired] جديد)
  Future<(String, String?, User)> twoFactor(String challenge, String code) async {
    try {
      return _session(await post('/auth/two-factor', {'challenge': challenge, 'code': code}));
    } on ApiException catch (e) {
      throw _challenge(e);
    }
  }

  Object _challenge(ApiException e) => e.code == 'TWO_FACTOR_REQUIRED' && e.data['two_factor'] is Map
      ? TwoFactorRequired(e.message, Map<String, dynamic>.from(e.data['two_factor'] as Map))
      : e;

  /// إعادة إرسال الرمز أو التحويل إلى طريقة أخرى (sms | email | totp) ← وصف التحدي الجديد
  Future<TwoFactorRequired> twoFactorResend(String challenge, {String? method}) async {
    final r = await post('/auth/two-factor/resend', {'challenge': challenge, 'method': ?method});
    return TwoFactorRequired(r['message'] as String? ?? '', Map<String, dynamic>.from(r['two_factor'] as Map));
  }

  (String, String?, User) _session(Map<String, dynamic> r) => ((r['access_token'] ?? r['token']) as String, r['refresh_token'] as String?, User.fromJson(r['user']));

  /// الأجهزة المتصلة بحساب المستخدم في التطبيق
  Future<List<Map<String, dynamic>>> sessions() async => ((await get('/auth/sessions'))['data'] as List).cast<Map<String, dynamic>>();

  Future<void> endSession(String id) => _send(() => _http.delete(_uri('/auth/sessions/$id'), headers: _headers));

  Future<User> me() async => User.fromJson((await get('/me'))['user']);

  Future<void> logout() async {
    try {
      await post('/auth/logout');
    } catch (_) {}
  }

  // ── بيانات البيع ──
  Future<List<Register>> registers() async =>
      ((await get('/registers'))['data'] as List).map((e) => Register.fromJson(e)).toList();

  Future<List<Category>> categories() async => parseCategories(await get('/categories'));

  static List<Category> parseCategories(Map<String, dynamic> r) => (r['data'] as List).map((e) => Category.fromJson(e)).toList();

  /// partyId: الأسعار حسب قائمة أسعار العميل؛ ids: أصناف بعينها (إعادة تسعير السلة)
  Future<Paged<Product>> products({required int registerId, String? q, int? categoryId, int page = 1, int? partyId, List<int>? ids}) async {
    return parseProducts(await productsRaw(registerId: registerId, q: q, categoryId: categoryId, page: page, partyId: partyId, ids: ids));
  }

  /// رد الأصناف كما هو: الكاشير اللوحي يحفظه على الجهاز ليعرض القائمة دون اتصال (TAS-3624)
  Future<Map<String, dynamic>> productsRaw({required int registerId, String? q, int? categoryId, int page = 1, int? partyId, List<int>? ids}) =>
      get('/products', {'register_id': registerId, 'q': q, 'category_id': categoryId, 'page': page, 'per_page': ids == null ? 40 : 100, 'grouped': 1, 'party_id': partyId, if (ids != null) 'ids': ids.join(',')});

  /// أصناف رسوم تُضاف من الطلبات فقط فلا تظهر في الشبكة والبحث، كما في نقطة البيع بالويب (FEE_SKUS): التوصيل، وأجرة أمر الشغل
  static const feeSkus = {'DELIVERY', 'WO-LABOUR'};

  static Paged<Product> parseProducts(Map<String, dynamic> r) {
    final meta = r['meta'] as Map<String, dynamic>;
    return Paged((r['data'] as List).map((e) => Product.fromJson(e)).where((p) => !feeSkus.contains(p.sku)).toList(), meta['current_page'], meta['last_page'], meta['total']);
  }

  Future<VariantSet> variants(String parentKey, int registerId, {int? partyId}) async =>
      VariantSet.fromJson(await get('/products/$parentKey/variants', {'register_id': registerId, 'party_id': partyId}));

  /// باركود الكرتون يرجّع الوحدة معه
  Future<(Product, int?)> barcode(String code, int registerId, {int? partyId}) async {
    final r = await get('/products/barcode/${Uri.encodeComponent(code)}', {'register_id': registerId, 'party_id': partyId});
    return (Product.fromJson(r['data']), r['unit_id'] as int?);
  }

  Future<List<Customer>> customers(String q) async =>
      ((await get('/customers', {'q': q}))['data'] as List).map((e) => Customer.fromJson(e)).toList();

  // ── طلبات الفواتير ──
  Future<InvoiceRequest> submitRequest(Map<String, dynamic> data) async =>
      InvoiceRequest.fromJson((await post('/invoice-requests', data))['data']);

  Future<Paged<InvoiceRequest>> requests({String? status, int page = 1}) async {
    final r = await get('/invoice-requests', {'status': status, 'page': page});
    final meta = r['meta'] as Map<String, dynamic>;
    return Paged((r['data'] as List).map((e) => InvoiceRequest.fromJson(e)).toList(), meta['current_page'], meta['last_page'], meta['total']);
  }

  Future<InvoiceRequest> request(String key) async => InvoiceRequest.fromJson((await get('/invoice-requests/$key'))['data']);

  // ── الحضور ──
  Future<AttendanceStatus> attendance() async => AttendanceStatus.fromJson((await get('/attendance'))['data']);

  /// [action] = check-in | check-out
  Future<AttendanceStatus> punch(String action) async => AttendanceStatus.fromJson((await post('/attendance/$action'))['data']);

  Future<Quote> createQuote(Map<String, dynamic> data) async => Quote.fromJson((await post('/quotations', data))['data']);

  Future<InvoiceRequest> cancelRequest(String key) async =>
      InvoiceRequest.fromJson((await post('/invoice-requests/$key/cancel'))['data']);

  // طلبات الشراء الداخلية (احتياج الفرع)
  // ── طلبات تحويل المخزون ──
  Future<Map<String, dynamic>> transferRequests({int page = 1, String? box}) => get('/transfer-requests', {'page': page, 'box': ?box});

  Future<Map<String, dynamic>> transferRequestLocations() => get('/transfer-requests/locations');

  // توصيلات المندوب: طلباته، الاستلام من الفرع، التسليم والتحصيل
  Future<Map<String, dynamic>> customerAccount(String key, {bool supplier = false}) async => (await get('/${supplier ? 'suppliers' : 'customers'}/$key/account'))['data'];
  Future<List<Customer>> suppliers(String q) async => ((await get('/suppliers', {'q': q}))['data'] as List).map((e) => Customer.fromJson(e)).toList();
  Future<Map<String, dynamic>> customerStatementLink(String key, {bool renew = false}) async =>
      (await post('/customers/$key/statement-link', {if (renew) 'renew': true}))['data'];
  Future<Map<String, dynamic>> myCollections({int days = 1}) async => (await get('/collections/mine', {'days': days}))['data'];
  /// مرفق دفعة (إيصال تحويل، صورة شيك…) يُرفع قبل إرسال الدفعة، ويرجع رقمه للإرسال في attachments
  Future<Map<String, dynamic>> uploadPaymentAttachment(String kind, List<int> bytes, String name) async => (await _send(() async {
        final req = http.MultipartRequest('POST', _uri('/payment-attachments'))
          ..headers.addAll({'Accept': 'application/json', if (token != null) 'Authorization': 'Bearer $token'})
          ..fields['kind'] = kind
          ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: name));
        return http.Response.fromStream(await _http.send(req));
      }))['data'];
  // موظف المعاينة: أوامر الشغل واستلام السيارة (TAS-3285)
  /// هيدر الدخول لعرض صور الأمر (Image.network)
  Map<String, String> get authHeaders => {if (token != null) 'Authorization': 'Bearer $token'};
  Future<Map<String, dynamic>> workOrderMeta() async => (await get('/work-orders/meta'))['data'];
  Future<Map<String, dynamic>> workOrders({String status = 'open', String? q, int page = 1}) => get('/work-orders', {'status': status, 'q': ?q, 'page': page});
  Future<Map<String, dynamic>> workOrder(String key) async => (await get('/work-orders/$key'))['data'];
  Future<Map<String, dynamic>> createWorkOrder(Map<String, dynamic> data) async => (await post('/work-orders', data))['data'];
  Future<Map<String, dynamic>> updateWorkOrder(String key, Map<String, dynamic> data) async =>
      (await _send(() => _http.patch(_uri('/work-orders/$key'), headers: _headers, body: jsonEncode(data))))['data'];
  Future<Map<String, dynamic>> workOrderStatus(String key, String status) async => (await post('/work-orders/$key/status', {'status': status}))['data'];
  Future<Map<String, dynamic>> uploadWorkOrderPhoto(String key, List<int> bytes, String name, {String? caption, String stage = 'intake'}) async => (await _send(() async {
        final req = http.MultipartRequest('POST', _uri('/work-orders/$key/photos'))
          ..headers.addAll({'Accept': 'application/json', ...authHeaders})
          ..fields['stage'] = stage
          ..files.add(http.MultipartFile.fromBytes('photo', bytes, filename: name));
        if (caption != null && caption.isNotEmpty) req.fields['caption'] = caption;
        return http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 60)));
      }))['data'];
  Future<Map<String, dynamic>> deleteWorkOrderPhoto(String key, String photoKey) async =>
      (await _send(() => _http.delete(_uri('/work-orders/$key/photos/$photoKey'), headers: _headers)))['data'];
  Future<Map<String, dynamic>> signWorkOrder(String key, String name, String pngDataUrl) async => (await post('/work-orders/$key/sign', {'name': name, 'signature': pngDataUrl}))['data'];
  Future<Map<String, dynamic>> unsignWorkOrder(String key) async => (await post('/work-orders/$key/sign', {'undo': true}))['data'];
  Future<Map<String, dynamic>> shareWorkOrder(String key) async => (await post('/work-orders/$key/share'))['data'];
  Future<Map<String, dynamic>> workOrderInvoice(String key, int registerId) async => (await post('/work-orders/$key/invoice', {'cash_register_id': registerId}))['data'];

  Future<Map<String, dynamic>> collectPayment(String customerKey, Map<String, dynamic> data) async => (await post('/customers/$customerKey/payments', data))['data'];
  // شركة الشحن (TAS-3370): الجولة والمحطات والكشوف، والمسح والتسليم
  Future<Map<String, dynamic>> courier() async => (await get('/courier'))['data'];
  Future<Map<String, dynamic>> courierScan(String code, String point) async => (await post('/courier/scan', {'code': code, 'point': point}))['data'];
  Future<bool> courierPing(double lat, double lng) async => (await post('/courier/ping', {'lat': lat, 'lng': lng}))['data']['tracking'] == true;
  Future<Map<String, dynamic>> courierLookup(String code) async => (await post('/courier/lookup', {'code': code}))['data'];
  Future<Map<String, dynamic>> courierStartRun(String key) async => (await post('/courier/runs/$key/start'))['data'];
  Future<Map<String, dynamic>> courierFail(String key, String note) async => (await post('/courier/shipments/$key/fail', {'note': note}))['data'];
  Future<Map<String, dynamic>> courierManifestScan(String key, String action, String code) async => (await post('/courier/manifests/$key/$action', {'code': code}))['data'];
  Future<Map<String, dynamic>> courierDeliver(String key, Map<String, String> fields, {List<int>? photo}) async => (await _send(() async {
        final req = http.MultipartRequest('POST', _uri('/courier/shipments/$key/deliver'))
          ..headers.addAll({'Accept': 'application/json', ...authHeaders})
          ..fields.addAll(fields);
        if (photo != null) req.files.add(http.MultipartFile.fromBytes('photo', photo, filename: 'pod.jpg'));
        return http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 60)));
      }))['data'];
  Future<Map<String, dynamic>> deliveries() => get('/deliveries');

  Future<Map<String, dynamic>> pickupDelivery(String key) async => (await post('/deliveries/$key/pickup'))['data'];

  /// وصلت عند العميل: يرجع الطلب + رابط واتساب برسالة جاهزة
  Future<Map<String, dynamic>> arrivedDelivery(String key) async => post('/deliveries/$key/arrived');

  Future<Map<String, dynamic>> deliverOrder(String key, String method, {int? terminalId}) async =>
      (await post('/deliveries/$key/deliver', {'method': method, 'payment_terminal_id': ?terminalId}))['data'];

  /// رصيد بطاقة هدية (الرمز السري لو البطاقة تطلبه)
  Future<Map<String, dynamic>> giftCard(String code, {String? pin}) async => (await get('/gift-cards/lookup', {'code': code, if (pin != null && pin.isNotEmpty) 'pin': pin}))['data'];

  Future<List<Map<String, dynamic>>> transferRequestProducts(int from, int to, String q) async =>
      ((await get('/transfer-requests/products', {'from': from, 'to': to, 'q': q}))['data'] as List).cast<Map<String, dynamic>>();

  Future<Map<String, dynamic>> submitTransferRequest(Map<String, dynamic> data) async => (await post('/transfer-requests', data))['data'];

  Future<Map<String, dynamic>> cancelTransferRequest(String key) async => (await post('/transfer-requests/$key/cancel'))['data'];

  /// صرف (أمين مخزون المصدر): quantities [item_id => الكمية]
  /// serials [item_id => القطع المختارة] للأصناف المتتبَّعة (بدونها الأقدم)
  Future<Map<String, dynamic>> dispatchTransferRequest(String key, {Map<String, double>? quantities, String? note, Map<String, List<String>>? serials}) async =>
      (await post('/transfer-requests/$key/dispatch', {'quantities': ?quantities, if (note != null && note.isNotEmpty) 'review_note': note, if (serials != null && serials.isNotEmpty) 'serials': serials}))['data'];

  Future<Map<String, dynamic>> rejectTransferRequest(String key, String note) async => (await post('/transfer-requests/$key/reject', {'review_note': note}))['data'];

  /// lines [product_id => الكمية] أو [product_id => {received, rejected, reason, action, note}]
  Future<Map<String, dynamic>> receiveTransferRequest(String key, {Map<String, Object>? lines, String? notes}) async =>
      (await post('/transfer-requests/$key/receive', {'lines': ?lines, if (notes != null && notes.isNotEmpty) 'notes': notes}))['data'];

  // ── الإشعارات (نتيجة طلبات الموظف) ──
  Future<Map<String, dynamic>> notifications({int page = 1}) => get('/notifications', {'page': page});

  Future<(int, StaffNote?)> notificationCount() async {
    final r = await get('/notifications/count');
    final latest = r['latest'];
    return ((r['unread_count'] as num?)?.toInt() ?? 0, latest is Map<String, dynamic> ? StaffNote.fromJson(latest) : null);
  }

  Future<int> readNotification(String id) async => ((await post('/notifications/$id/read'))['unread_count'] as num?)?.toInt() ?? 0;

  Future<void> readAllNotifications() => post('/notifications/read-all');

  // ── وضع النادل (المطعم) ──
  Future<Map<String, dynamic>> restaurant(int registerId) async => (await get('/restaurant', {'register_id': registerId}))['data'];

  Future<Map<String, dynamic>> restaurantOrder(String key) async => (await get('/restaurant/orders/$key'))['order'];

  /// حفظ الطلب وإرسال الفرق إلى المطبخ (جديد أو تعديل بنسخته revision)
  Future<Map<String, dynamic>> saveRestaurantOrder(Map<String, dynamic> data, {String? key}) async =>
      (await post(key == null ? '/restaurant/orders' : '/restaurant/orders/$key', data))['order'];

  /// مثل [saveRestaurantOrder] بالرد كاملًا: الطلب ومفاتيح تذاكر المطبخ (ticket_keys) وأين تُطبع (kitchen_print) للكاشير اللوحي
  Future<Map<String, dynamic>> sendRestaurantOrder(Map<String, dynamic> data, {String? key}) => post(key == null ? '/restaurant/orders' : '/restaurant/orders/$key', data);

  Future<void> cancelRestaurantOrder(String key, int revision) => post('/restaurant/orders/$key/cancel', {'revision': revision});

  /// طلب الضيف من رمز QR الطاولة: التأكيد يضيفه إلى طلب الطاولة ويرسله للمطبخ (يُرجع الطلب، أو null للاستدعاء)
  Future<Map<String, dynamic>?> handleTableRequest(String key, int registerId, {required bool accept}) async =>
      (await post('/restaurant/requests/$key/${accept ? 'accept' : 'reject'}', {'register': registerId}))['order'] as Map<String, dynamic>?;

  Future<Map<String, dynamic>> purchaseRequests({int page = 1}) => get('/purchase-requests', {'page': page});

  Future<List<dynamic>> purchaseRequestLocations() async => (await get('/purchase-requests/locations'))['data'] as List;

  Future<Map<String, dynamic>> submitPurchaseRequest(Map<String, dynamic> data) async => (await post('/purchase-requests', data))['data'];

  Future<Map<String, dynamic>> cancelPurchaseRequest(String key) async => (await post('/purchase-requests/$key/cancel'))['data'];

  // ── جهاز الكاشير (TAS-3284): البيع المباشر، وفواتير الوردية، والوردية، وروابط الطباعة على طابعة الجهاز ──
  Future<Map<String, dynamic>> saleTotal(Map<String, dynamic> data) async => (await post('/pos/total', data))['data'];

  /// الفاتورة الصادرة: id وkey وnumber وtotal وchange_due، وprint لطابعة الجهاز
  Future<Map<String, dynamic>> sell(Map<String, dynamic> data) => post('/pos/sales', data);

  /// الدفع بالبطاقة على جوال الموظف (نير باي، TAS-4030): فتح العملية وإعداد الجهاز، ثم نتيجتها، وعكسها إن لم تصدر الفاتورة، والاسترداد
  Future<Map<String, dynamic>> softposStart(int terminalId, int registerId, double amount) async =>
      (await post('/softpos/terminals/$terminalId', {'cash_register_id': registerId, 'amount': amount}))['data'];

  Future<Map<String, dynamic>> softposResult(String uuid, Map<String, dynamic> result) async => (await post('/softpos/$uuid/result', result))['data'];

  Future<Map<String, dynamic>> softposReverse(String uuid, {String? message, Map<String, dynamic>? raw}) async =>
      (await post('/softpos/$uuid/reverse', {'message': ?message, 'raw': ?raw}))['data'];

  Future<Map<String, dynamic>> softposRefund(String uuid, {double? amount}) async => (await post('/softpos/$uuid/refund', {'amount': ?amount}))['data'];

  /// رابط الدفع (TAS-3306): حالته حتى يُدفع (وinvoice بعد الصدور ومعها print)، وإعادة إرساله، وإلغاؤه، وتغيير صلاحيته
  Future<Map<String, dynamic>> payLink(int id) => get('/pos/pay-links/$id');
  Future<Map<String, dynamic>> sendPayLink(int id, String via) => post('/pos/pay-links/$id/send', {'via': via});
  Future<Map<String, dynamic>> cancelPayLink(int id) => post('/pos/pay-links/$id/cancel');
  Future<Map<String, dynamic>> payLinkExpiry(int id, int minutes) => post('/pos/pay-links/$id/expiry', {'minutes': minutes});

  /// طلبات المتجر الإلكتروني (TAS-3840): tabs بعدّاداتها، وitems بمفاتيح الطباعة ورابط صفحة الطلب
  Future<Map<String, dynamic>> storeOrders({String tab = 'active', String? q, int page = 1}) => get('/pos/store-orders', {'tab': tab, 'q': q, 'page': page});

  /// بطاقة الموظف في المحفظة (TAS-3938): المتاح والمختار وعدد المنتظر ورابطا Apple/Google
  Future<Map<String, dynamic>> staffPass() => get('/wallet-pass');

  Future<Map<String, dynamic>> saveStaffPass(List<String> channels) => put('/wallet-pass', {'channels': channels});

  /// منبّه الطلب الجديد (TAS-3945): ما ينتظر الموظف وتفضيله
  Future<Map<String, dynamic>> orderAlarm() => get('/order-alarm');
  Future<Map<String, dynamic>> saveOrderAlarm({bool? on, String? tone}) => put('/order-alarm', {'on': ?on, 'tone': ?tone});

  /// طلب المتجر شاشةً أصلية (TAS-3840): التفاصيل، والإجراء التالي (accept, ready, ship, track, cancel-shipment, cancel, collect)
  Future<Map<String, dynamic>> storeOrder(String key) => get('/pos/store-orders/$key');

  Future<Map<String, dynamic>> storeOrderAction(String key, String action, [Map<String, dynamic>? body]) => post('/pos/store-orders/$key/$action', body);

  Future<Map<String, dynamic>> posInvoices(int registerId, {String scope = 'shift', String? q, int page = 1}) =>
      get('/pos/invoices', {'register': registerId, 'scope': scope, 'q': q, 'page': page});

  /// kind: invoice (copy=reprint لإعادة الطباعة) أو gift-card أو kitchen أو session أو test. size: 58 أو 80 أو a4 (قالب بلا A4 يرجع 80)
  Future<Map<String, dynamic>> printLink(String kind, String key, {bool reprint = false, String size = '58'}) async =>
      (await get('/print/$kind/$key', {if (reprint) 'copy': 'reprint', if (size != '58') 'size': size}))['data'];

  /// طابعات الشبكة (ESC/POS) في فروع المستخدم: [{id, name, host, port, paper, branch}]
  Future<List<Map<String, dynamic>>> printers() async => [for (final p in (await get('/printers'))['data'] as List) (p as Map).cast<String, dynamic>()];

  /// «الأجهزة والربط» (TAS-3715): ما يفحصه الخادم للصندوق: register وshift وterminal وkitchen وscreen، لكل منها state وtitle وproblem وfix
  Future<Map<String, dynamic>> diagnostics(int registerId) async => (await get('/pos/diagnostics', {'register': registerId}))['data'];

  /// شاشة العميل المربوطة بالصندوق: ربطها بالكود الظاهر عليها، وفك ربطها، وإرسال السلة أو «شكرًا» إليها (state.type = cart | done)
  Future<Map<String, dynamic>> claimScreen(int registerId, String code) => post('/pos/screens/claim', {'register': registerId, 'code': code});
  Future<Map<String, dynamic>> unlinkScreen(String key) => delete('/pos/screens/$key');
  Future<Map<String, dynamic>> pushScreen(int registerId, Map<String, dynamic> state) => post('/pos/screens-push', {'register': registerId, 'state': state});

  Future<Map<String, dynamic>> registerSession(int registerId) async => (await get('/registers/$registerId/session'))['data'];

  Future<Map<String, dynamic>> openSession(int registerId, double openingCash) async =>
      (await post('/registers/$registerId/session', {'opening_cash': openingCash}))['data'];

  /// الإغلاق بالنقد المعدود أو بعدّ الفئات {قيمة: عدد}، ومطابقة أجهزة الشبكة {id: إجمالي تقرير الجهاز} (TAS-3705)
  Future<Map<String, dynamic>> closeSession(String key, {double? countedCash, Map<String, int>? denominations, Map<String, double>? terminals, String? notes}) async =>
      (await post('/sessions/$key/close', {
        'counted_cash': ?countedCash,
        if (denominations != null && denominations.isNotEmpty) 'denominations': denominations,
        if (terminals != null && terminals.isNotEmpty) 'terminals': terminals,
        'notes': ?notes,
      }))['data'];
}
