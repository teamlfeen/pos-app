import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// البيع دون اتصال في الكاشير اللوحي (TAS-3624): البيع الذي لم يصل الخادم يُحفظ على الجهاز بوقته الفعلي (offline_at)
/// ويُرسل عند عودة الاتصال بالترتيب. client_uuid نفسه يمنع فاتورة ثانية لو وصل الطلب الأول وضاع رده.
/// الخادم يقبل البيع المؤجل حتى 72 ساعة، ورقم الفاتورة يتسلسل عند المزامنة وتاريخها وقت البيع.
class OfflineSales extends ChangeNotifier {
  OfflineSales(this._prefs, this._api);

  final SharedPreferences _prefs;
  final Api _api;
  Timer? _timer;
  bool _syncing = false;

  static const _key = 'offlineSales';

  /// كل عنصر: {sale: جسم POST /pos/sales، total، error?}
  List<Map<String, dynamic>> get pending => [for (final e in (jsonDecode(_prefs.getString(_key) ?? '[]') as List)) (e as Map).cast<String, dynamic>()];

  int get count => pending.length;

  /// ما رفضه الخادم عند المزامنة (يحتاج مراجعة المدير)، والباقي ينتظر الاتصال
  int get failed => pending.where((e) => e['error'] != null).length;

  Future<void> _save(List<Map<String, dynamic>> list) async {
    await _prefs.setString(_key, jsonEncode(list));
    notifyListeners();
  }

  Future<void> add(Map<String, dynamic> sale, double total) async {
    final list = pending;
    if (list.any((e) => e['sale']['client_uuid'] == sale['client_uuid'])) return;
    await _save([
      ...list,
      {'sale': sale, 'total': total},
    ]);
    start();
  }

  /// محاولة كل نصف دقيقة ما دام في الطابور شيء
  void start() {
    if (_timer != null || count == 0) return;
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => sync());
  }

  /// يرسل الطابور بالترتيب ويتوقف عند أول انقطاع. المرفوض من الخادم يبقى بسببه ولا يوقف ما بعده. يرجع عدد ما زُومن
  Future<int> sync() async {
    if (_syncing) return 0;
    _syncing = true;
    var done = 0;
    try {
      for (final item in pending) {
        if (item['error'] != null) continue;
        final uuid = item['sale']['client_uuid'];
        try {
          await _api.sell((item['sale'] as Map).cast<String, dynamic>());
          await _save(pending.where((e) => e['sale']['client_uuid'] != uuid).toList());
          done++;
        } on ApiException catch (e) {
          if (e.offline || e.status == 401 || e.status >= 500 || e.status == 429) break;
          await _save([
            for (final x in pending) x['sale']['client_uuid'] == uuid ? {...x, 'error': e.message} : x,
          ]);
        }
      }
    } finally {
      _syncing = false;
      if (count == 0 || pending.every((e) => e['error'] != null)) {
        _timer?.cancel();
        _timer = null;
      }
    }
    return done;
  }

  /// إعادة محاولة المرفوض (بعد فتح الوردية مثلًا) أو حذفه بعد تسجيله يدويًا
  Future<void> retry(String uuid) async {
    await _save([for (final x in pending) x['sale']['client_uuid'] == uuid ? (Map.of(x)..remove('error')) : x]);
    await sync();
  }

  Future<void> discard(String uuid) => _save(pending.where((e) => e['sale']['client_uuid'] != uuid).toList());

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
