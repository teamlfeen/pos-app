import 'package:flutter/material.dart';

import '../api.dart';
import '../l10n.dart';
import '../nearpay.dart';
import '../theme.dart';

/// الدفع بالبطاقة على جوال الموظف (نير باي، TAS-4030) من شاشة البيع: الخادم يفتح العملية ويعطي إعداد الجهاز،
/// ثم يقرّب العميل بطاقته من ظهر الجوال، ثم تُرسل النتيجة للخادم. يرجع معرّف العملية المقبولة لتُرسل مع البيع
/// ({method: card، terminal_transaction})، أو null إن لم تكتمل (والسبب ظاهر للكاشير ليختار طريقة أخرى).
class SoftPos {
  SoftPos(this.api, {NearPay? nearPay}) : nearPay = nearPay ?? NearPay.instance;

  final Api api;
  final NearPay nearPay;

  /// جهاز من /pos/total يقرأ البطاقة على الجوال
  static bool isPhone(Map<String, dynamic>? terminal) => terminal?['softpos'] == 'nearpay';

  /// وقت الموافقة لكل عملية: العكس متاح خلال مهلة نير باي (60 ثانية)
  final Map<String, (DateTime, int)> _approved = {};

  Future<String?> charge(BuildContext context, {required int terminalId, required int registerId, required double amount}) async {
    Map<String, dynamic> start;
    try {
      start = await api.softposStart(terminalId, registerId, amount);
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
      return null;
    }
    if (!context.mounted) return null;
    final cfg = (start['nearpay'] as Map).cast<String, dynamic>();
    final uuid = '${start['uuid']}';
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ReadCardDialog(
        nearPay: nearPay,
        cfg: cfg,
        amount: amount,
        run: () => nearPay.purchase(minor: (start['minor'] as num).toInt(), uuid: uuid, reference: '${start['reference']}'),
      ),
    );
    final data = result ?? {'status': 'cancelled', 'message': tr('ألغى العميل الدفع.')};
    try {
      final saved = await api.softposResult(uuid, data);
      if (saved['approved'] == true) {
        _approved[uuid] = (DateTime.now(), (cfg['reverse_seconds'] as num?)?.toInt() ?? 60);
        return uuid;
      }
      if (context.mounted) toast(context, '${saved['message'] ?? data['message'] ?? tr('لم تكتمل العملية على البطاقة.')}');
    } on ApiException catch (e) {
      // قُبلت البطاقة ولم تُسجَّل على الخادم: تُعكس فورًا حتى لا يُخصم من العميل بلا فاتورة
      if (data['status'] == 'approved') await nearPay.reverse(uuid);
      if (context.mounted) toast(context, e.message);
    }
    return null;
  }

  /// الفاتورة لم تصدر بعد قبول البطاقة: تُعكس في الجهاز ما دامت المهلة، ثم يُبلغ الخادم. يرجع رسالة للكاشير
  Future<String> undo(String uuid, String why) async {
    final at = _approved[uuid];
    if (at != null && DateTime.now().difference(at.$1).inSeconds < at.$2 && await nearPay.reverse(uuid)) {
      try {
        await api.softposReverse(uuid, message: why);
      } on ApiException catch (_) {}
      _approved.remove(uuid);
      return tr('أُلغيت عملية البطاقة ولم يُخصم المبلغ من العميل.');
    }
    return tr('قُبلت البطاقة ولم تصدر الفاتورة. أعد الإصدار بالعملية نفسها، أو اطلب من المدير استرداد المبلغ.');
  }
}

/// نافذة القراءة: تجهيز الجهاز (والدخول بالجوال إن لزم)، ثم «قرّب البطاقة» وحالة القارئ حتى النتيجة
class _ReadCardDialog extends StatefulWidget {
  const _ReadCardDialog({required this.nearPay, required this.cfg, required this.amount, required this.run});
  final NearPay nearPay;
  final Map<String, dynamic> cfg;
  final double amount;
  final Future<Map<String, dynamic>> Function() run;

  @override
  State<_ReadCardDialog> createState() => _ReadCardDialogState();
}

class _ReadCardDialogState extends State<_ReadCardDialog> {
  String _status = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _status = tr('جارٍ تجهيز الدفع بالجوال…');
    widget.nearPay.onEvent = (name, _) {
      final s = switch (name) {
        'waiting' || 'displayed' || 'started' => tr('قرّب البطاقة أو الجوال من ظهر الجهاز'),
        'reading' => tr('جارٍ قراءة البطاقة… لا تُبعدها'),
        'retry' || 'read_failed' => tr('لم تُقرأ البطاقة. قرّبها مرة أخرى'),
        'pin' => tr('يُدخل العميل رقمه السري'),
        'read' || 'finished' => tr('جارٍ إرسال العملية…'),
        _ => null,
      };
      if (s != null && mounted) setState(() => _status = s);
    };
    _go();
  }

  @override
  void dispose() {
    widget.nearPay.onEvent = null;
    super.dispose();
  }

  Future<void> _go() async {
    try {
      await widget.nearPay.ready(
        widget.cfg,
        otpLogin: () => showDialog<String>(
          context: context,
          builder: (_) => _OtpDialog(nearPay: widget.nearPay),
        ),
      );
      if (mounted) setState(() => _status = tr('قرّب البطاقة أو الجوال من ظهر الجهاز'));
      final r = await widget.run();
      if (mounted) Navigator.pop(context, r);
    } on NearPayException catch (e) {
      // الجهاز لا يدعم أو الدخول لم يتم: لا خصم، ويختار الكاشير طريقة أخرى
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${tr('الدفع بالبطاقة على الجوال')} · ${money(widget.amount)}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(_error == null ? Icons.contactless_rounded : Icons.error_outline_rounded, size: 64),
        const SizedBox(height: 12),
        Text(
          _error ?? _status,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        if (_error != null) ...[const SizedBox(height: 8), Text(tr('اختر طريقة دفع أخرى أو جهاز شبكة آخر.'), textAlign: TextAlign.center)],
        if (_error == null) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
      ],
    ),
    actions: [
      if (_error != null) FilledButton(onPressed: () => Navigator.pop(context, {'status': 'failed', 'message': _error, 'response_code': 'DEVICE'}), child: Text(tr('حسنًا'))),
    ],
  );
}

/// دخول الموظف إلى نير باي برمز يصل جواله (حين يكون دخول الجهاز OTP في لوحة التحكم)
class _OtpDialog extends StatefulWidget {
  const _OtpDialog({required this.nearPay});
  final NearPay nearPay;

  @override
  State<_OtpDialog> createState() => _OtpDialogState();
}

class _OtpDialogState extends State<_OtpDialog> {
  final _mobile = TextEditingController(text: '+966');
  final _code = TextEditingController();
  bool _sent = false, _busy = false;
  String? _error;

  @override
  void dispose() {
    _mobile.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_sent) {
        await widget.nearPay.sendOtp(_mobile.text.trim());
        if (mounted) setState(() => _sent = true);
      } else {
        final user = await widget.nearPay.verifyOtp(_mobile.text.trim(), _code.text.trim());
        if (mounted) Navigator.pop(context, user);
      }
    } on NearPayException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('الدخول إلى نير باي')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(tr('أدخل جوالك المسجل في نير باي لهذا الجهاز، ثم الرمز الذي يصلك.')),
        const SizedBox(height: 12),
        TextField(
          controller: _mobile,
          enabled: !_sent,
          keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: tr('الجوال')),
        ),
        if (_sent)
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: tr('رمز التحقق')),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
      ],
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(tr('إلغاء'))),
      FilledButton(onPressed: _busy ? null : _next, child: Text(_sent ? tr('دخول') : tr('إرسال الرمز'))),
    ],
  );
}
