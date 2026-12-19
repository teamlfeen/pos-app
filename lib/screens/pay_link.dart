import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import '../l10n.dart';
import 'checkout.dart';

/// انتظار الدفع برابط (TAS-3306) كنافذة الانتظار في نقطة البيع على الموقع: الباركود والرابط وإعادة الإرسال والإلغاء،
/// ومتابعة الحالة حتى يدفع العميل، ثم الفاتورة وطباعتها على الجهاز. لا فاتورة قبل الدفع، والسلة تبقى حتى يُدفع أو يبدأ الموظف بيعًا جديدًا.
class PayLinkScreen extends StatefulWidget {
  const PayLinkScreen({super.key, required this.data, this.minutesOptions = const [], this.quoted});

  /// رد البيع بالرابط: pending وpay_request_id وreference وtotal وpay_link{…} وsent
  final Map<String, dynamic> data;
  final List<Map<String, dynamic>> minutesOptions;

  /// الإجمالي الذي عُرض في شاشة الدفع: يختلف عن مبلغ الرابط إن كان الجوال لعميل مسجّل له أسعاره
  final double? quoted;

  @override
  State<PayLinkScreen> createState() => _PayLinkScreenState();
}

class _PayLinkScreenState extends State<PayLinkScreen> {
  late Map<String, dynamic> _d = widget.data;
  Timer? _poll;
  Timer? _tick;
  bool _busy = false;

  /// فرق ساعة الجهاز عن الخادم، ليبقى العدّاد صحيحًا ولو اختلفت ساعة الجهاز
  int _skew = 0;

  int get _id => (_d['pay_request_id'] as num).toInt();
  Map<String, dynamic> get _link => (_d['pay_link'] as Map).cast<String, dynamic>();
  String get _state => '${_link['state']}';
  bool get _open => _state == 'open';
  bool get _paying => _link['paying'] == true;
  bool get _direct => _link['direct'] != null;

  @override
  void initState() {
    super.initState();
    _sync();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => _refresh());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted && _open ? setState(() {}) : null);
    WidgetsBinding.instance.addPostFrameCallback((_) => _afterSend((_d['sent'] as Map?)?.cast<String, dynamic>()));
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  void _sync() {
    final now = (_link['now_ts'] as num?)?.toInt();
    if (now != null) _skew = now - DateTime.now().millisecondsSinceEpoch ~/ 1000;
  }

  Future<void> _refresh() async {
    try {
      final r = await context.read<AppState>().api.payLink(_id);
      if (mounted) _apply(r);
    } on ApiException catch (_) {
      // انقطاع مؤقت: تُعاد المحاولة في الدورة التالية
    }
  }

  void _apply(Map<String, dynamic> r) {
    setState(() {
      _d = {..._d, ...r};
      _sync();
    });
    final invoice = (r['invoice'] as Map?)?.cast<String, dynamic>();
    if (invoice != null && _state == 'paid') {
      _poll?.cancel();
      context.read<AppState>().clearCart();
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => SaleDoneScreen(sale: invoice)));
    } else if (!_open) {
      _poll?.cancel();
    }
  }

  /// بعد الإرسال: واتساب والرسالة النصية (إن لم ترسلها المنصة) تُفتح على الجهاز، والنسخ إلى الحافظة
  Future<void> _afterSend(Map<String, dynamic>? sent) async {
    if (sent == null || !mounted) return;
    final via = '${sent['via']}';
    if (sent['ok'] == false) {
      toast(context, tr('تعذّر إرسال الرسالة النصية، فأرسل الرابط بطريقة أخرى.'));
    } else if (via == 'whatsapp') {
      await _launch('${_link['whatsapp']}');
    } else if (via == 'sms' && sent['auto'] != true) {
      await _launch('${_link['sms']}');
    } else if (via == 'sms') {
      toast(context, tr('أُرسل الرابط برسالة نصية إلى العميل.'));
    } else if (via == 'copy') {
      await Clipboard.setData(ClipboardData(text: '${_link['text']}'));
      if (mounted) toast(context, tr('نُسخ الرابط مع رسالته.'));
    }
  }

  Future<void> _launch(String url) async {
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && mounted) toast(context, tr('تعذّر فتح الرابط'));
  }

  Future<void> _run(Future<Map<String, dynamic>> Function(Api api) job, {bool sent = false}) async {
    setState(() => _busy = true);
    try {
      final r = await job(context.read<AppState>().api);
      if (!mounted) return;
      _apply(r);
      if (sent) await _afterSend((r['sent'] as Map?)?.cast<String, dynamic>());
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
      _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('إلغاء رابط الدفع؟')),
        content: Text(tr('لن يستطيع العميل الدفع منه، وتبقى السلة كما هي لتدفعها بطريقة أخرى.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('تراجع'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('إلغاء الرابط'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run((api) => api.cancelPayLink(_id));
    if (mounted && _state == 'cancelled') Navigator.pop(context); // رجوع إلى السلة لدفعها بطريقة أخرى
  }

  /// يترك الرابط بانتظار الدفع ويبدأ بيعًا جديدًا: تصدر الفاتورة وحدها عند الدفع وتظهر في فواتير الصندوق
  void _newSale() {
    context.read<AppState>().clearCart();
    Navigator.pop(context);
  }

  String _remaining() {
    final left = (_link['expires_ts'] as num).toInt() - (DateTime.now().millisecondsSinceEpoch ~/ 1000 + _skew);
    if (left <= 0) return '00:00';
    final h = left ~/ 3600, m = (left % 3600) ~/ 60, s = left % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final url = '${_link['url']}';
    final total = (_d['total'] as num).toDouble();
    return PopScope(
      canPop: !_open, // الرابط المفتوح يُلغى أو يُترك ببيع جديد، حتى لا تُدفع السلة نفسها مرتين
      onPopInvokedWithResult: (didPop, _) => didPop ? null : toast(context, tr('ألغِ الرابط أولًا، أو ابدأ بيعًا جديدًا ويبقى الرابط بانتظار الدفع.')),
      child: Scaffold(
        appBar: AppBar(title: Text(tr('بانتظار الدفع')), automaticallyImplyLeading: !_open),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(money(total), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                    if (widget.quoted != null && (widget.quoted! - total).abs() > 0.009)
                      Text(
                        _d['customer'] != null
                            ? trf('بأسعار العميل المسجّل بهذا الجوال (:name) بدل :v', {'name': '${_d['customer']}', 'v': money(widget.quoted!)})
                            : trf('بأسعار العميل المسجّل بهذا الجوال بدل :v', {'v': money(widget.quoted!)}),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      '${_d['reference'] ?? ''}',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(color: c.onSurfaceVariant),
                    ),
                    const SizedBox(height: 10),
                    Chip(
                      avatar: Icon(
                        _paying
                            ? Icons.hourglass_top_rounded
                            : _open
                            ? Icons.schedule_rounded
                            : Icons.block_rounded,
                        size: 18,
                      ),
                      label: Text(_paying ? tr('العميل يدفع الآن، وننتظر تأكيد البوابة') : '${_link['state_label'] ?? ''}'),
                    ),
                    if (_open && !_direct) ...[
                      const SizedBox(height: 4),
                      Text(trf('ينتهي بعد :t', {'t': '\u2066${_remaining()}\u2069'}), style: TextStyle(color: c.onSurfaceVariant)),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            InfoRow(tr('جوال العميل'), '\u2066${_link['phone'] ?? ''}\u2069'),
            if (_direct)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(tr('أرسل المزود رسالة الدفع إلى جوال العميل. تصدر الفاتورة هنا فور إتمام الدفع.'), style: TextStyle(color: c.onSurfaceVariant)),
              )
            else if (_open) ...[
              const SizedBox(height: 12),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: c.outline),
                  ),
                  child: QrImageView(data: url, size: 200, backgroundColor: Colors.white, padding: EdgeInsets.zero),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr('العميل يمسح الباركود بجواله ويدفع، وتصدر الفاتورة هنا تلقائيًا'),
                textAlign: TextAlign.center,
                style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5),
              ),
              const SizedBox(height: 14),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final via in ['whatsapp', 'sms', 'copy'])
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _run((api) => api.sendPayLink(_id, via), sent: true),
                      icon: Icon(sendIcon(via), size: 18),
                      label: Text(switch (via) {
                        'whatsapp' => tr('واتساب'),
                        'sms' => tr('رسالة نصية'),
                        _ => tr('نسخ الرابط'),
                      }),
                    ),
                  if (widget.minutesOptions.isNotEmpty && !_paying)
                    PopupMenuButton<int>(
                      enabled: !_busy,
                      tooltip: tr('تغيير الصلاحية'),
                      onSelected: (m) => _run((api) => api.payLinkExpiry(_id, m)),
                      itemBuilder: (_) => [for (final o in widget.minutesOptions) PopupMenuItem(value: (o['m'] as num).toInt(), child: Text('${o['label']}'))],
                      child: Chip(avatar: const Icon(Icons.timer_outlined, size: 18), label: Text(tr('تغيير الصلاحية'))),
                    ),
                ],
              ),
            ],
            if (!_open) ...[
              const SizedBox(height: 16),
              Text(
                tr('لم تصدر فاتورة. السلة كما هي، فارجع إليها وادفعها بطريقة أخرى.'),
                textAlign: TextAlign.center,
                style: TextStyle(color: c.onSurfaceVariant),
              ),
            ],
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: _open
                ? Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy || _paying ? null : _cancel,
                          icon: const Icon(Icons.link_off_rounded),
                          label: Text(tr('إلغاء الرابط')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _newSale,
                          icon: const Icon(Icons.add_shopping_cart_rounded),
                          label: Text(tr('بيع جديد')),
                        ),
                      ),
                    ],
                  )
                : FilledButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.shopping_cart_outlined),
                    label: Text(tr('رجوع إلى السلة')),
                  ),
          ),
        ),
      ),
    );
  }
}
