import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'l10n.dart';

/// منبّه الطلب الجديد (TAS-3945، طلب حسن 25/12): نغمة مميزة (البيجر أو الرسالة أو الجرس) تتكرر كل 3.5 ثانية
/// حتى يفتح الموظف الطلبات أو يسكتها أو يُقبل الطلب، كما في المتصفح. يسأل GET /order-alarm كل `poll` ثانية،
/// و`last` أعلى رقم منتظر في كل قناة (المنيو، والمتجر، والمطبخ): يرن ما دام فيه رقم أعلى مما أسكته الموظف (orderAlarmAck في الجهاز).
/// والنغمات ملفات WAV في assets/sounds مولّدة بتعريف المتصفح نفسه (tool/order_tones.py).
class OrderAlarm extends ChangeNotifier {
  OrderAlarm(this._api, this._prefs) {
    final saved = _prefs.getString('orderAlarmAck');
    if (saved != null) {
      try {
        _ack = (jsonDecode(saved) as Map).map((k, v) => MapEntry('$k', (v as num).toInt()));
      } catch (_) {}
    }
  }

  final Api _api;
  final SharedPreferences _prefs;

  static const ring = Duration(milliseconds: 3500);

  /// في الاختبارات: تُسجّل النغمات بدل تشغيلها
  @visibleForTesting
  static List<String>? played;

  bool available = false;
  bool on = true;
  String tone = 'pager';
  List<(String, String)> tones = const [];
  int count = 0;
  Map<String, int> last = {};
  List<String> lines = [];
  String? url;

  Map<String, int> _ack = {};
  Timer? _poll;
  Timer? _ring;
  AudioPlayer? _player;
  bool _loading = false;
  bool _active = false;
  int _pollSeconds = 10;

  /// قناة فيها طلب أحدث مما أسكته الموظف
  bool get ringing => available && on && last.entries.any((e) => e.value > (_ack[e.key] ?? 0));

  /// أول قناة تنتظر (لفتح شاشتها): المنيو، ثم المتجر، ثم المطبخ
  String? get channel => ['menu', 'online', 'kitchen'].firstWhere((c) => (last[c] ?? 0) > (_ack[c] ?? 0), orElse: () => last.keys.firstOrNull ?? '');

  void start() {
    stop();
    _active = true;
    refresh();
  }

  void stop() {
    _active = false;
    _poll?.cancel();
    _poll = null;
    _ringing(false);
  }

  Future<void> refresh() async {
    if (_loading) return;
    _loading = true;
    var poll = 60;
    try {
      final d = (await _api.orderAlarm())['data'];
      // خادم أقدم بلا المنبّه (404 أو رد آخر) أو لا اتصال: يعاد السؤال بعد دقيقة
      if (d is Map) {
        _set(d);
        if (available) poll = _pollSeconds;
      }
    } on ApiException catch (_) {
    } finally {
      _loading = false;
    }
    _poll?.cancel();
    if (_active) _poll = Timer(Duration(seconds: poll), refresh);
  }

  void _set(Map d) {
    available = d['available'] == true;
    on = d['on'] != false;
    tone = '${d['tone'] ?? 'pager'}';
    tones = [for (final t in (d['tones'] as List? ?? [])) ('${(t as Map)['key']}', '${t['name']}')];
    _pollSeconds = ((d['poll'] as num?)?.toInt() ?? 10).clamp(5, 60);
    count = (d['count'] as num?)?.toInt() ?? 0;
    last = ((d['last'] as Map?) ?? {}).map((k, v) => MapEntry('$k', (v as num).toInt()));
    lines = [for (final l in (d['lines'] as List? ?? [])) '$l'];
    url = d['url'] as String?;
    // طلب قُبل أو أُلغي: يُنسى إسكاته ليرن طلب جديد في القناة نفسها برقم أعلى
    _ack.removeWhere((k, _) => !last.containsKey(k));
    _ringing(ringing);
    notifyListeners();
  }

  /// إسكات ما ينتظر الآن (طلب أحدث يعيد الرنين)، أو قناة واحدة فُتحت شاشتها
  void mute([String? only]) {
    for (final e in last.entries) {
      if (only == null || e.key == only) _ack[e.key] = e.value;
    }
    _prefs.setString('orderAlarmAck', jsonEncode(_ack));
    _ringing(ringing);
    notifyListeners();
  }

  /// تفضيل الموظف نفسه في الموقع (التشغيل والنغمة)
  Future<void> save({bool? on, String? tone}) async {
    _set((await _api.saveOrderAlarm(on: on, tone: tone))['data'] as Map);
  }

  void _ringing(bool yes) {
    if (!yes) {
      _ring?.cancel();
      _ring = null;
      return;
    }
    if (_ring != null) return;
    play();
    _ring = Timer.periodic(ring, (_) => play());
  }

  /// النغمة مرة واحدة (والتجربة من «حسابي»)، مع اهتزاز على الجوال
  Future<void> play([String? name]) async {
    if (played != null) return played!.add(name ?? tone);
    try {
      final p = _player ??= AudioPlayer()..setReleaseMode(ReleaseMode.stop);
      // فوق صوت التطبيقات الأخرى بلا إيقافها، ولو كان الجهاز صامتًا (المنبّه للعمل)
      await p.setAudioContext(AudioContextConfig(focus: AudioContextConfigFocus.mixWithOthers).build());
      await p.stop();
      await p.play(AssetSource('sounds/order_${name ?? tone}.wav'));
    } catch (e) {
      debugPrint('order alarm: $e');
    }
    if (!kIsWeb) unawaited(HapticFeedback.heavyImpact());
  }

  @override
  void dispose() {
    stop();
    _player?.dispose();
    super.dispose();
  }
}

/// شريط «طلب جديد بانتظارك» أعلى الغلاف ما دام المنبّه يرن: «افتح الطلبات» و«إسكات»
class OrderAlarmBar extends StatelessWidget {
  const OrderAlarmBar({super.key, required this.alarm, required this.onOpen});

  final OrderAlarm alarm;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: alarm,
      builder: (context, _) {
        if (!alarm.ringing) return const SizedBox.shrink();
        return Material(
          key: const Key('order-alarm-bar'),
          color: c.inverseSurface,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 8, 8),
              child: Row(children: [
                Icon(Icons.notifications_active_rounded, color: c.onInverseSurface),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('طلب جديد بانتظارك'), style: TextStyle(color: c.onInverseSurface, fontWeight: FontWeight.w700)),
                    if (alarm.lines.isNotEmpty)
                      Text(alarm.lines.join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.onInverseSurface.withValues(alpha: .8), fontSize: 12)),
                  ]),
                ),
                TextButton(key: const Key('order-alarm-mute'), onPressed: alarm.mute, style: TextButton.styleFrom(foregroundColor: c.onInverseSurface), child: Text(tr('إسكات'))),
                FilledButton(
                  key: const Key('order-alarm-open'),
                  onPressed: onOpen,
                  style: FilledButton.styleFrom(backgroundColor: c.surface, foregroundColor: c.onSurface, visualDensity: VisualDensity.compact),
                  child: Text(tr('افتح الطلبات')),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// تفضيل المنبّه في «حسابي»: التشغيل والإيقاف، واختيار النغمة وتجربتها. يختفي لمن لا قناة طلبات له
class OrderAlarmCard extends StatefulWidget {
  const OrderAlarmCard({super.key, required this.alarm});

  final OrderAlarm alarm;

  @override
  State<OrderAlarmCard> createState() => _OrderAlarmCardState();
}

class _OrderAlarmCardState extends State<OrderAlarmCard> {
  bool _busy = false;

  Future<void> _save({bool? on, String? tone}) async {
    setState(() => _busy = true);
    try {
      await widget.alarm.save(on: on, tone: tone);
      if (tone != null) unawaited(widget.alarm.play(tone));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.message)));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.alarm;
    final c = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) {
        if (!a.available) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Card(
            key: const Key('order-alarm-card'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SwitchListTile(
                  key: const Key('order-alarm-on'),
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.notifications_active_outlined),
                  title: Text(tr('نغمة الطلب الجديد'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(tr('تتكرر حتى تفتح الطلبات أو تقبلها، لطلبات المنيو والمتجر الإلكتروني وتذاكر المطبخ في فروعك.'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
                  value: a.on,
                  onChanged: _busy ? null : (v) => _save(on: v),
                ),
                if (a.on)
                  Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    for (final (key, name) in a.tones)
                      ChoiceChip(key: Key('order-tone-$key'), label: Text(name), selected: a.tone == key, onSelected: _busy ? null : (_) => _save(tone: key)),
                    TextButton.icon(key: const Key('order-tone-try'), onPressed: () => a.play(), icon: const Icon(Icons.play_arrow_rounded), label: Text(tr('جرّب النغمة'))),
                  ]),
              ]),
            ),
          ),
        );
      },
    );
  }
}
