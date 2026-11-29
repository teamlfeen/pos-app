import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// خطأ من السيرفر برسالة جاهزة للعرض (أول خطأ تحقق أو message).
class ApiException implements Exception {
  ApiException(this.message, {this.status = 0});

  final String message;
  final int status;

  bool get unauthorized => status == 401;

  @override
  String toString() => message;
}

/// عميل API v1 (docs/API.md). التوكن يُضاف لكل طلب، و401 يُبلّغ عبر [onUnauthorized].
class Api {
  Api({required this.baseUrl, this.token, http.Client? client}) : _http = client ?? http.Client();

  String baseUrl;
  String? token;
  void Function()? onUnauthorized;
  final http.Client _http;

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
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Future<Map<String, dynamic>> _send(Future<http.Response> Function() call) async {
    http.Response res;
    try {
      res = await call().timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw ApiException('انتهت مهلة الاتصال بالسيرفر.');
    } catch (_) {
      throw ApiException('تعذّر الاتصال بالسيرفر. تأكد من العنوان والشبكة.');
    }
    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {}
    if (res.statusCode >= 200 && res.statusCode < 300) return body;

    if (res.statusCode == 401 && token != null) onUnauthorized?.call();
    String msg = switch (res.statusCode) {
      401 => 'انتهت الجلسة، سجّل الدخول من جديد.',
      403 => 'ما عندك صلاحية لهذا الإجراء.',
      404 => 'غير موجود.',
      429 => 'طلبات كثيرة، انتظر دقيقة وحاول مرة ثانية.',
      _ => 'حدث خطأ في السيرفر (${res.statusCode}).',
    };
    final errors = body['errors'];
    if (errors is Map && errors.isNotEmpty) {
      final first = errors.values.first;
      msg = first is List && first.isNotEmpty ? '${first.first}' : '$first';
    } else if (body['message'] is String && (body['message'] as String).isNotEmpty && res.statusCode != 401) {
      msg = body['message'];
    }
    throw ApiException(msg, status: res.statusCode);
  }

  Future<Map<String, dynamic>> get(String path, [Map<String, dynamic>? query]) =>
      _send(() => _http.get(_uri(path, query), headers: _headers));

  Future<Map<String, dynamic>> post(String path, [Map<String, dynamic>? data]) =>
      _send(() => _http.post(_uri(path), headers: _headers, body: jsonEncode(data ?? {})));

  // ── الدخول ──
  Future<(String, User)> login(String email, String password, String device) async {
    final r = await post('/auth/login', {'email': email, 'password': password, 'device_name': device});
    return (r['token'] as String, User.fromJson(r['user']));
  }

  Future<User> me() async => User.fromJson((await get('/me'))['user']);

  Future<void> logout() async {
    try {
      await post('/auth/logout');
    } catch (_) {}
  }

  // ── بيانات البيع ──
  Future<List<Register>> registers() async =>
      ((await get('/registers'))['data'] as List).map((e) => Register.fromJson(e)).toList();

  Future<List<Category>> categories() async =>
      ((await get('/categories'))['data'] as List).map((e) => Category.fromJson(e)).toList();

  /// partyId: الأسعار حسب قائمة أسعار العميل؛ ids: أصناف بعينها (إعادة تسعير السلة)
  Future<Paged<Product>> products({required int registerId, String? q, int? categoryId, int page = 1, int? partyId, List<int>? ids}) async {
    final r = await get('/products', {'register_id': registerId, 'q': q, 'category_id': categoryId, 'page': page, 'per_page': ids == null ? 40 : 100, 'grouped': 1, 'party_id': partyId, if (ids != null) 'ids': ids.join(',')});
    final meta = r['meta'] as Map<String, dynamic>;
    return Paged((r['data'] as List).map((e) => Product.fromJson(e)).toList(), meta['current_page'], meta['last_page'], meta['total']);
  }

  Future<VariantSet> variants(int parentId, int registerId, {int? partyId}) async =>
      VariantSet.fromJson(await get('/products/$parentId/variants', {'register_id': registerId, 'party_id': partyId}));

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

  Future<InvoiceRequest> request(int id) async => InvoiceRequest.fromJson((await get('/invoice-requests/$id'))['data']);

  // ── الحضور ──
  Future<AttendanceStatus> attendance() async => AttendanceStatus.fromJson((await get('/attendance'))['data']);

  /// [action] = check-in | check-out
  Future<AttendanceStatus> punch(String action) async => AttendanceStatus.fromJson((await post('/attendance/$action'))['data']);

  Future<Quote> createQuote(Map<String, dynamic> data) async => Quote.fromJson((await post('/quotations', data))['data']);

  Future<InvoiceRequest> cancelRequest(int id) async =>
      InvoiceRequest.fromJson((await post('/invoice-requests/$id/cancel'))['data']);

  // طلبات الشراء الداخلية (احتياج الفرع)
  // ── طلبات تحويل المخزون ──
  Future<Map<String, dynamic>> transferRequests({int page = 1, String? box}) => get('/transfer-requests', {'page': page, 'box': ?box});

  Future<Map<String, dynamic>> transferRequestLocations() => get('/transfer-requests/locations');

  // توصيلات المندوب: طلباته، الاستلام من الفرع، التسليم والتحصيل
  Future<Map<String, dynamic>> customerAccount(int id, {bool supplier = false}) async => (await get('/${supplier ? 'suppliers' : 'customers'}/$id/account'))['data'];
  Future<List<Customer>> suppliers(String q) async => ((await get('/suppliers', {'q': q}))['data'] as List).map((e) => Customer.fromJson(e)).toList();
  Future<Map<String, dynamic>> customerStatementLink(int id, {bool renew = false}) async =>
      (await post('/customers/$id/statement-link', {if (renew) 'renew': true}))['data'];
  Future<Map<String, dynamic>> myCollections({int days = 1}) async => (await get('/collections/mine', {'days': days}))['data'];
  Future<Map<String, dynamic>> collectPayment(int customerId, Map<String, dynamic> data) async => (await post('/customers/$customerId/payments', data))['data'];
  Future<Map<String, dynamic>> deliveries() => get('/deliveries');

  Future<Map<String, dynamic>> pickupDelivery(int id) async => (await post('/deliveries/$id/pickup'))['data'];

  /// وصلت عند العميل: يرجع الطلب + رابط واتساب برسالة جاهزة
  Future<Map<String, dynamic>> arrivedDelivery(int id) async => post('/deliveries/$id/arrived');

  Future<Map<String, dynamic>> deliverOrder(int id, String method, {int? terminalId}) async =>
      (await post('/deliveries/$id/deliver', {'method': method, 'payment_terminal_id': ?terminalId}))['data'];

  /// رصيد بطاقة هدية (الرمز السري لو البطاقة تطلبه)
  Future<Map<String, dynamic>> giftCard(String code, {String? pin}) async => (await get('/gift-cards/lookup', {'code': code, if (pin != null && pin.isNotEmpty) 'pin': pin}))['data'];

  Future<List<Map<String, dynamic>>> transferRequestProducts(int from, int to, String q) async =>
      ((await get('/transfer-requests/products', {'from': from, 'to': to, 'q': q}))['data'] as List).cast<Map<String, dynamic>>();

  Future<Map<String, dynamic>> submitTransferRequest(Map<String, dynamic> data) async => (await post('/transfer-requests', data))['data'];

  Future<Map<String, dynamic>> cancelTransferRequest(int id) async => (await post('/transfer-requests/$id/cancel'))['data'];

  /// صرف (أمين مخزون المصدر): quantities [item_id => الكمية]
  /// serials [item_id => القطع المختارة] للأصناف المتتبَّعة (بدونها الأقدم)
  Future<Map<String, dynamic>> dispatchTransferRequest(int id, {Map<String, double>? quantities, String? note, Map<String, List<String>>? serials}) async =>
      (await post('/transfer-requests/$id/dispatch', {'quantities': ?quantities, if (note != null && note.isNotEmpty) 'review_note': note, if (serials != null && serials.isNotEmpty) 'serials': serials}))['data'];

  Future<Map<String, dynamic>> rejectTransferRequest(int id, String note) async => (await post('/transfer-requests/$id/reject', {'review_note': note}))['data'];

  /// lines [product_id => الكمية] أو [product_id => {received, rejected, reason, action, note}]
  Future<Map<String, dynamic>> receiveTransferRequest(int id, {Map<String, Object>? lines, String? notes}) async =>
      (await post('/transfer-requests/$id/receive', {'lines': ?lines, if (notes != null && notes.isNotEmpty) 'notes': notes}))['data'];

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

  Future<Map<String, dynamic>> restaurantOrder(int id) async => (await get('/restaurant/orders/$id'))['order'];

  /// حفظ الطلب وإرسال الفرق إلى المطبخ (جديد أو تعديل بنسخته revision)
  Future<Map<String, dynamic>> saveRestaurantOrder(Map<String, dynamic> data, {int? id}) async =>
      (await post(id == null ? '/restaurant/orders' : '/restaurant/orders/$id', data))['order'];

  Future<void> cancelRestaurantOrder(int id, int revision) => post('/restaurant/orders/$id/cancel', {'revision': revision});

  /// طلب الضيف من رمز QR الطاولة: التأكيد يضيفه إلى طلب الطاولة ويرسله للمطبخ (يُرجع الطلب، أو null للاستدعاء)
  Future<Map<String, dynamic>?> handleTableRequest(int id, int registerId, {required bool accept}) async =>
      (await post('/restaurant/requests/$id/${accept ? 'accept' : 'reject'}', {'register': registerId}))['order'] as Map<String, dynamic>?;

  Future<Map<String, dynamic>> purchaseRequests({int page = 1}) => get('/purchase-requests', {'page': page});

  Future<List<dynamic>> purchaseRequestLocations() async => (await get('/purchase-requests/locations'))['data'] as List;

  Future<Map<String, dynamic>> submitPurchaseRequest(Map<String, dynamic> data) async => (await post('/purchase-requests', data))['data'];

  Future<Map<String, dynamic>> cancelPurchaseRequest(int id) async => (await post('/purchase-requests/$id/cancel'))['data'];
}
