import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n.dart';

/// الدفع بالبطاقة على جوال الموظف عبر نير باي Terminal SDK (TAS-4030).
///
/// أندرويد ينفذ القناة lfeen/nearpay (android/…/NearPay.kt): فحص الجهاز، والتهيئة، والدخول (JWT من الخادم أو OTP للموظف)،
/// والشراء، والاسترداد، والعكس. هنا يُوحَّد رد الـ SDK إلى حقول أجهزة الشبكة التي يقبلها الخادم
/// (status، rrn، auth_code، card_scheme، masked_pan، response_code، message، raw).
class NearPaySupport {
  const NearPaySupport({required this.sdk, required this.nfc, required this.androidOk, this.missingPermissions = const []});

  /// نسخة التطبيق فيها Terminal SDK (تُبنى برمز مستودع نير باي)
  final bool sdk;

  /// none = الجهاز بلا NFC، وoff = مطفأ، وon = جاهز
  final String nfc;

  /// Terminal SDK يتطلب أندرويد 8 فأعلى
  final bool androidOk;
  final List<String> missingPermissions;

  bool get ok => sdk && nfc == 'on' && androidOk;

  /// سبب عدم التوفر للكاشير، فيختار طريقة دفع أخرى
  String? get reason {
    if (!sdk) return tr('الدفع بالجوال غير متاح في هذه النسخة من التطبيق.');
    if (!androidOk) return tr('الدفع بالجوال يحتاج أندرويد 8 فأعلى.');
    if (nfc == 'none') return tr('هذا الجوال لا يدعم NFC، فلا يقبل الدفع بالبطاقة عليه.');
    if (nfc == 'off') return tr('شغّل NFC من إعدادات الجوال لقبول البطاقة.');
    return null;
  }

  static const unavailable = NearPaySupport(sdk: false, nfc: 'none', androidOk: false);

  factory NearPaySupport.fromMap(Map m) => NearPaySupport(
    sdk: m['sdk'] == true,
    nfc: '${m['nfc'] ?? 'none'}',
    androidOk: m['android_ok'] == true,
    missingPermissions: [for (final p in (m['missing_permissions'] as List? ?? const [])) '$p'],
  );
}

class NearPayException implements Exception {
  NearPayException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

class NearPay {
  NearPay({MethodChannel? channel, Future<SharedPreferences> Function()? prefs}) : _channel = channel ?? const MethodChannel('lfeen/nearpay'), _prefs = prefs ?? SharedPreferences.getInstance {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'event') {
        final a = (call.arguments as Map?) ?? const {};
        _readerSeen = true;
        _opEvent?.call('${a['name']}');
        onEvent?.call('${a['name']}', a['detail'] as String?);
      }
    });
  }

  static NearPay instance = NearPay();

  final MethodChannel _channel;
  final Future<SharedPreferences> Function() _prefs;

  /// أحداث القارئ: waiting، reading، pin، retry، read_failed، error…
  void Function(String name, String? detail)? onEvent;

  /// الجهاز المتصل الآن (البيئة ورقم الجهاز): لا يُعاد الدخول لكل عملية
  String? _session;

  /// BUG-5211: الـ SDK قد لا يفتح القارئ ولا يرد (بعد استرداد مثلًا)، فلا تبقى العملية معلّقة.
  /// [readerTimeout] مهلة أول حدث من القارئ، و[cancelGrace] مهلة رد الـ SDK على إلغاء الكاشير أو على إغلاق واجهة القراءة
  /// قبل قراءة البطاقة، و[maxDuration] أقصى مدة للعملية كلها
  Duration readerTimeout = const Duration(seconds: 25);
  Duration cancelGrace = const Duration(seconds: 6);
  Duration maxDuration = const Duration(seconds: 150);
  Completer<Map>? _op;
  bool _readerSeen = false;
  void Function(String name)? _opEvent;

  Future<Map> _call(String method, [Map<String, dynamic>? args]) async {
    try {
      return (await _channel.invokeMethod<Map>(method, args)) ?? const {'ok': false, 'error': 'EMPTY'};
    } on MissingPluginException {
      return const {'ok': false, 'error': 'NO_SDK'};
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.code, 'message': e.message};
    }
  }

  Future<NearPaySupport> support() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return NearPaySupport.unavailable;
    // فحص سريع: لا ينتظر البيع قناة لا ترد
    final m = await _call('support').timeout(const Duration(seconds: 5), onTimeout: () => const {});
    return m.containsKey('sdk') ? NearPaySupport.fromMap(m) : NearPaySupport.unavailable;
  }

  static String _key(Map cfg) => 'nearpay.user.${cfg['environment']}.${cfg['tid']}';

  /// موظف دخل بجواله (OTP) لهذا الجهاز من قبل: معرّفه محفوظ (الـ SDK لا يحفظه)
  Future<String?> savedUser(Map cfg) async => (await _prefs()).getString(_key(cfg));

  /// يجهّز الجهاز للدفع: الفحص، والأذونات، والتهيئة، ثم الدخول. مع OTP بلا دخول سابق يُطلب [otpLogin] ليُرجع معرّف المستخدم
  Future<void> ready(Map cfg, {Future<String?> Function()? otpLogin}) async {
    final s = await support();
    if (!s.ok) throw NearPayException('UNSUPPORTED', s.reason!);
    if (s.missingPermissions.isNotEmpty) {
      final p = await _call('permissions');
      if (p['ok'] != true) throw NearPayException('PERMISSION', tr('اسمح للتطبيق بالموقع وحالة الهاتف، فنير باي يتطلبهما للدفع بالبطاقة.'));
    }
    _check(await _call('init', {'environment': cfg['environment'], 'google_cloud_project_number': cfg['google_cloud_project_number'], 'huawei_safety_detect_key': cfg['huawei_safety_detect_key']}));
    final session = '${cfg['environment']}/${cfg['tid']}';
    if (_session == session) return;
    if (cfg['login'] == 'otp') {
      var user = await savedUser(cfg);
      var r = user == null ? null : await _call('connect', {'user_uuid': user, 'tid': cfg['tid']});
      if (r == null || r['ok'] != true) {
        user = otpLogin == null ? null : await otpLogin();
        if (user == null) throw NearPayException('LOGIN', tr('سجّل دخولك إلى نير باي لهذا الجهاز أولًا.'));
        r = _check(await _call('connect', {'user_uuid': user, 'tid': cfg['tid']}));
        await (await _prefs()).setString(_key(cfg), user);
      }
    } else {
      final jwt = cfg['jwt'];
      if (jwt is! String || jwt.isEmpty) throw NearPayException('LOGIN', tr('ربط نير باي لهذا الجهاز ناقص في لوحة التحكم.'));
      _check(await _call('jwtLogin', {'jwt': jwt}));
    }
    _session = session;
  }

  /// يرسل رمز الدخول إلى جوال الموظف ثم يتحقق منه، ويرجع معرّف المستخدم في نير باي
  Future<void> sendOtp(String mobile) async => _check(await _call('sendOtp', {'mobile': mobile}));
  Future<String> verifyOtp(String mobile, String code) async => '${_check(await _call('verifyOtp', {'mobile': mobile, 'code': code}))['user_uuid']}';

  Future<Map<String, dynamic>> purchase({required int minor, required String uuid, required String reference}) async =>
      unify(await _run('purchase', {'amount': minor, 'uuid': uuid, 'reference': reference}, uuid));

  Future<Map<String, dynamic>> refund({required int minor, required String intentUuid, required String refundUuid, required String reference}) async =>
      unify(await _run('refund', {'amount': minor, 'intent_uuid': intentUuid, 'refund_uuid': refundUuid, 'reference': reference}, refundUuid));

  /// عملية قراءة تنتهي دائمًا: برد الـ SDK، أو NO_READER إن لم يفتح القارئ في المهلة، أو CANCELLED بعد إلغاء لم يرد عليه.
  /// رد متأخر بموافقة شراء بعدها يُعكس على البطاقة، فلا يُخصم العميل بلا فاتورة
  Future<Map> _run(String method, Map<String, dynamic> args, String uuid) async {
    final op = Completer<Map>();
    _op = op;
    _readerSeen = false;
    void end(Map r) {
      if (!op.isCompleted) op.complete(r);
    }

    _call(method, args).then((r) {
      if (!op.isCompleted) return end(r);
      if (method == 'purchase' && r['ok'] == true && '${r['status'] ?? ''}'.toLowerCase() != 'declined') reverse(uuid);
    });
    final watchdog = Timer(readerTimeout, () {
      if (_readerSeen || op.isCompleted) return;
      _call('cancel');
      end(const {'ok': false, 'error': 'NO_READER'});
    });
    // واجهة القراءة أُغلقت قبل قراءة البطاقة ولم يرد الـ SDK (صورة حسن 28/12): لا تبقى نقطة البيع «بانتظار البطاقة»
    var read = false;
    Timer? closed;
    _opEvent = (name) {
      if (name == 'reading' || name == 'read' || name == 'finished' || name == 'pin') read = true;
      if (!read && (name == 'dismissed' || name == 'closed' || name == 'error')) {
        closed ??= Timer(cancelGrace, () => end(const {'ok': false, 'error': 'CLOSED'}));
      } else if (name == 'displayed' || name == 'waiting' || read) {
        closed?.cancel();
        closed = null;
      }
    };
    final cap = Timer(maxDuration, () {
      if (op.isCompleted) return;
      _call('cancel');
      end(const {'ok': false, 'error': 'TIMEOUT'});
    });
    try {
      return await op.future;
    } finally {
      watchdog.cancel();
      cap.cancel();
      closed?.cancel();
      if (identical(_op, op)) {
        _op = null;
        _opEvent = null;
      }
    }
  }

  /// يعيد الاتصال بالجهاز من جديد في العملية التالية (القارئ لم يفتح): تُغلق واجهته ويُترك الجهاز الحالي
  Future<void> reset() async {
    _session = null;
    await _call('reset');
  }

  /// عكس عملية الشراء (خلال 60 ثانية من نير باي): true إن عُكست
  Future<bool> reverse(String intentUuid) async {
    final r = await _call('reverse', {'intent_uuid': intentUuid});
    return r['ok'] == true && '${r['status'] ?? ''}'.toLowerCase() != 'declined';
  }

  /// يوقف القراءة الجارية بطلب الكاشير (BUG-5211)، فتنتهي العملية بـ «أُلغيت» ولو لم يرد الـ SDK
  Future<void> cancel() async {
    final op = _op;
    await _call('cancel');
    if (op == null) return;
    await Future.any([op.future, Future<void>.delayed(cancelGrace)]);
    if (!op.isCompleted) op.complete(const {'ok': false, 'error': 'CANCELLED'});
  }

  Future<void> logout(Map cfg) async {
    final prefs = await _prefs();
    await _call('logout', {'user_uuid': prefs.getString(_key(cfg))});
    await prefs.remove(_key(cfg));
    _session = null;
  }

  Map _check(Map r) {
    if (r['ok'] == true) return r;
    _session = null;
    throw NearPayException('${r['error'] ?? 'FAILED'}', errorMessage('${r['error'] ?? ''}', r['message'] as String?));
  }

  /// رسالة الكاشير لرمز الخطأ (رسالة الـ SDK بالإنجليزية تُلحق للدعم)
  static String errorMessage(String code, [String? detail]) {
    final known = switch (code) {
      'NO_SDK' => tr('الدفع بالجوال غير متاح في هذه النسخة من التطبيق.'),
      'NFC_OFF' => tr('شغّل NFC من إعدادات الجوال لقبول البطاقة.'),
      'INIT' => tr('تعذّر تشغيل نير باي على هذا الجوال.'),
      'LOGIN' || 'CONNECT' || 'NOT_CONNECTED' => tr('تعذّر الدخول إلى جهاز نير باي.'),
      'NO_TERMINAL' => tr('رقم الجهاز غير مرتبط بحسابك في نير باي.'),
      'OTP' => tr('رمز الدخول غير صحيح أو انتهت صلاحيته.'),
      'REVERSE' => tr('تعذّر إلغاء العملية من الجهاز.'),
      'NO_READER' => tr('لم تفتح نير باي قارئ البطاقة. أعد المحاولة.'),
      'CLOSED' => tr('أُغلقت واجهة القراءة قبل أن تُقرأ البطاقة. أعد المحاولة.'),
      'TIMEOUT' => tr('انتهت مهلة العملية على الجهاز. أعد المحاولة.'),
      _ => tr('لم تكتمل العملية على البطاقة.'),
    };
    return detail == null || detail.isEmpty ? known : '$known ($detail)';
  }

  /// مرحلة القراءة على شاشة العميل (TAS-4036) من حدث القارئ: waiting، reading، pin، processing، أو null
  static String? screenStage(String event) => switch (event) {
    'waiting' || 'displayed' || 'started' || 'retry' || 'read_failed' => 'waiting',
    'reading' => 'reading',
    'pin' => 'pin',
    'read' || 'finished' => 'processing',
    _ => null,
  };

  /// يوحّد رد الشراء أو الاسترداد إلى حقول أجهزة الشبكة على الخادم
  static Map<String, dynamic> unify(Map raw) {
    if (raw['ok'] != true) {
      if (raw['error'] == 'CANCELLED') return {'status': 'cancelled', 'message': tr('ألغى الكاشير العملية.'), 'response_code': 'CANCELLED'};
      final msg = '${raw['message'] ?? ''}';
      final cancelled = RegExp(r'cancel|dismiss', caseSensitive: false).hasMatch(msg);
      return {
        'status': cancelled ? 'cancelled' : 'failed',
        'message': cancelled ? tr('ألغى العميل الدفع.') : errorMessage('${raw['error'] ?? ''}', msg.isEmpty ? null : _clip(msg, 120)),
        'response_code': ?_clip(raw['error'] as String?, 10),
        'raw': {'error': raw['error'], 'message': _clip(msg, 200)},
      };
    }
    final resp = _json(raw['response']) ?? const {};
    final tx = (resp['transaction'] is Map ? resp['transaction'] : _last(resp['details']?['transactions'])) as Map? ?? const {};
    final receiptData = _json((resp['receipt'] as Map?)?['data']) ?? _json(_last(tx['events'])?['receipt']?['data']) ?? const {};
    final text = '${raw['receipt'] ?? ''}'; // ReceiptData.toString() احتياطًا
    String? field(String k) => RegExp('\\b$k=([^,)]+)').firstMatch(text)?.group(1)?.trim();
    // نوع البطاقة في النص كائن متداخل (BUG-5211): cardScheme=CardScheme(name=LanguageContent(arabic=مدى, english=mada), id=P1)
    String? schemeText() {
      final m = RegExp(r'\bcardScheme=(\w+\()?').firstMatch(text);
      if (m == null) return null;
      if (m.group(1) == null) return field('cardScheme');
      final rest = text.substring(m.end, (m.end + 300).clamp(0, text.length));
      return RegExp(r'english=([^,)]+)').firstMatch(rest)?.group(1)?.trim() ?? RegExp(r'\bid=([A-Za-z0-9]+)').firstMatch(rest)?.group(1);
    }

    final statusText = '${raw['status'] ?? resp['status'] ?? ''}'.toLowerCase();
    final approved = statusText == 'approved' || receiptData['isApproved'] == true || (statusText.isEmpty && field('isApproved') == 'true');
    final approval = receiptData['approvalCode'];
    final rrn = receiptData['retrievalReferenceNumber'] ?? receiptData['rrn'] ?? _last(tx['events'])?['rrn'] ?? field('retrievalReferenceNumber');
    final message = receiptData['statusMessage'];
    return {
      'status': approved ? 'approved' : 'declined',
      'rrn': ?_clip(rrn?.toString(), 20),
      'auth_code': ?_clip((approval is Map ? approval['value'] : approval ?? receiptData['authCode'] ?? field('value'))?.toString(), 12),
      'card_scheme': ?scheme(receiptData['cardScheme'] ?? receiptData['card']?['brandCode'] ?? schemeText()),
      'masked_pan': ?_clip((receiptData['pan'] ?? receiptData['card']?['pan'] ?? tx['card']?['pan'] ?? field('pan'))?.toString(), 25),
      'response_code': ?_clip((receiptData['actionCode'] ?? field('actionCode'))?.toString(), 10),
      'message': ?_clip(message is Map ? (L10n.en ? message['english'] : message['arabic'] ?? message['english'])?.toString() : message?.toString(), 255),
      'raw': {'transaction_id': tx['id'], 'intent_id': resp['details']?['intentId'] ?? resp['intentId'], 'status': statusText},
    };
  }

  /// نوع البطاقة برمز موحد (mada، visa، mastercard…) من رمز نير باي (P1، VC، MC…) أو اسمه
  static String? scheme(Object? v) {
    if (v == null) return null;
    final s = (v is Map ? (v['id'] ?? v['code'] ?? (v['name'] is Map ? v['name']['english'] : v['name'])) : v).toString().toLowerCase().trim();
    if (s.isEmpty) return null;
    const codes = {'p1': 'mada', 'vc': 'visa', 'mc': 'mastercard', 'up': 'unionpay', 'dc': 'discover', 'jc': 'jcb', 'ax': 'amex', 'gn': 'gccnet'};
    if (codes.containsKey(s)) return codes[s];
    for (final n in ['mada', 'visa', 'master', 'amex', 'american', 'union', 'discover', 'jcb', 'gcc']) {
      if (s.contains(n)) return const {'master': 'mastercard', 'american': 'amex', 'union': 'unionpay', 'gcc': 'gccnet'}[n] ?? n;
    }
    return _clip(s, 20);
  }

  static Map? _json(Object? v) {
    if (v is Map) return v;
    if (v is! String || v.isEmpty) return null;
    try {
      final d = jsonDecode(v);
      return d is Map ? d : null;
    } catch (_) {
      return null;
    }
  }

  static Map? _last(Object? list) => list is List && list.isNotEmpty && list.last is Map ? list.last as Map : null;

  static String? _clip(String? s, int n) => s == null || s.isEmpty || s == 'null' ? null : (s.length > n ? s.substring(0, n) : s);
}
