import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../printing.dart';
import '../state.dart';
import '../numbers.dart';
import '../theme.dart';
import '../widgets.dart';
import '../l10n.dart';
import '../nearpay.dart';
import 'pay_link.dart';
import 'softpos.dart';

/// الدفع وإصدار الفاتورة من الجهاز (TAS-3284): الإجمالي من الخادم، ثم نقد أو شبكة أو آجل أو رابط دفع (TAS-3306)، ثم الطباعة على طابعة الجهاز
class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  double? _total;
  List<Map<String, dynamic>> _terminals = [];
  int? _terminal;
  String? _error;
  String _method = 'cash';
  bool _sending = false;
  final _received = TextEditingController();
  final _reference = TextEditingController();

  /// إعداد رابط الدفع من الخادم (الطرق والصلاحية ووسائل الإرسال)، أو null بلا دفع إلكتروني مفعّل
  Map<String, dynamic>? _link;
  final Set<String> _linkMethods = {};
  final _phone = TextEditingController();
  int? _minutes;
  String? _via;

  /// معرّف المحاولة: إعادة الإرسال بعد انقطاع لا تُصدر فاتورة ثانية
  final _uuid = AppState.newUuid();

  /// الدفع بالبطاقة على الجوال (نير باي، TAS-4030): دعم الجهاز، والعملية المقبولة تبقى لإعادة الإصدار بعد انقطاع
  NearPaySupport? _np;
  String? _charged;
  late final _softPos = SoftPos(context.read<AppState>().api);

  Map<String, dynamic>? get _selected => _terminals.where((t) => t['id'] == _terminal).firstOrNull;

  /// جهاز الجوال يظهر معطّلًا بسببه إن لم يدعمه هذا الجوال، فتبقى الأجهزة والطرق الأخرى
  bool _usable(Map<String, dynamic> t) => !SoftPos.isPhone(t) || (_np?.ok ?? false);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _received.dispose();
    _reference.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final t = await context.read<AppState>().saleTotal();
      final phones = ((t['terminals'] ?? []) as List).any((e) => SoftPos.isPhone((e as Map).cast<String, dynamic>()));
      if (phones) _np ??= await NearPay.instance.support();
      if (mounted) {
        setState(() {
          _total = (t['total'] as num).toDouble();
          _terminals = ((t['terminals'] ?? []) as List).cast<Map<String, dynamic>>();
          final usable = _terminals.where(_usable).toList();
          _terminal = usable.length == 1 ? usable.first['id'] as int : null;
          _link = (t['pay_link'] as Map?)?.cast<String, dynamic>();
          if (_link != null) {
            // الافتراضي: كل الطرق الفورية، والصلاحية من إعداد المتجر، والإرسال بالباركود على شاشة الجهاز إن كان مسموحًا
            _linkMethods
              ..clear()
              ..addAll(_list('methods').map((m) => '${m['key']}'));
            _minutes = (_link!['minutes'] as num?)?.toInt();
            final sends = _list('send').map((v) => '${v['key']}').toList();
            _via = sends.contains('qr') ? 'qr' : (sends.isEmpty ? null : sends.first);
          }
          if (_phone.text.isEmpty) _phone.text = context.read<AppState>().customer?.phone ?? '';
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// حالة الدفع بالجوال: يقرّب العميل بطاقته من ظهر الجوال، أو سبب عدم توفره فيختار الكاشير غيره
  List<Widget> _phoneNote(ColorScheme c) {
    final phones = _terminals.where(SoftPos.isPhone).toList();
    if (phones.isEmpty) return const [];
    final reason = _np?.reason;
    final text = reason ?? (SoftPos.isPhone(_selected) ? tr('عند الإصدار يقرّب العميل بطاقته أو جواله من ظهر هذا الجوال.') : null);
    if (text == null) return const [];
    return [
      Row(children: [
        Icon(reason == null ? Icons.contactless_rounded : Icons.info_outline_rounded, size: 18, color: c.onSurfaceVariant),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: TextStyle(color: c.onSurfaceVariant))),
      ]),
      const SizedBox(height: 12),
    ];
  }

  List<Map<String, dynamic>> _list(String key) => ((_link?[key] ?? []) as List).cast<Map<String, dynamic>>();

  /// «اشترِ الآن وادفع لاحقًا» (تابي، تمارا) يُختار وحده: المزود يرسل رسالته للعميل بنفسه
  bool _isLater(String key) => _list('later').any((m) => m['key'] == key);

  bool get _direct => _linkMethods.length == 1 && _isLater(_linkMethods.first);

  void _toggleLink(String key, bool on) => setState(() {
        if (!on) {
          _linkMethods.remove(key);
        } else if (_isLater(key)) {
          _linkMethods
            ..clear()
            ..add(key);
        } else {
          _linkMethods
            ..removeWhere(_isLater)
            ..add(key);
        }
      });

  double get _paid => parseAmount(_received.text) ?? _total ?? 0;
  double get _change => _method == 'cash' ? (_paid - (_total ?? 0)).clamp(0, double.infinity).toDouble() : 0;

  Future<void> _pay() async {
    final app = context.read<AppState>();
    final total = _total!;
    if (_method == 'cash' && _paid + 0.009 < total) {
      toast(context, tr('المبلغ المستلم أقل من الإجمالي.'));
      return;
    }
    if (_method == 'card' && _terminal == null) {
      toast(context, tr('اختر جهاز الشبكة.'));
      return;
    }
    if (_method == 'link') return _sendLink(app, total);
    final phone = _method == 'card' && SoftPos.isPhone(_selected);
    setState(() => _sending = true);
    try {
      // البطاقة على الجوال قبل الإصدار: الفاتورة تعتمد على العملية المقبولة
      if (phone && _charged == null) {
        _charged = await _softPos.charge(context, terminalId: _terminal!, registerId: app.register!.id, amount: total);
        if (_charged == null) return;
      }
      final r = await app.sell([
        {
          'method': _method,
          'amount': _method == 'cash' ? _paid : total,
          if (_method == 'card') 'payment_terminal_id': _terminal,
          if (phone) 'terminal_transaction': _charged,
          if (!phone && _reference.text.trim().isNotEmpty) 'reference': _reference.text.trim(),
        },
      ], _uuid);
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => SaleDoneScreen(sale: r)));
    } on ApiException catch (e) {
      // انقطع الاتصال: تبقى العملية المقبولة ويُعاد الإصدار بها. ورفض الإصدار: تُلغى البطاقة في الجهاز
      var msg = e.message;
      if (phone && _charged != null && !e.offline) {
        msg = '$msg\n${await _softPos.undo(_charged!, e.message)}';
        _charged = null;
      }
      if (mounted) toast(context, msg);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// يحفظ الطلب على رابط دفع (لا فاتورة قبل الدفع) ثم ينتقل إلى شاشة الانتظار
  Future<void> _sendLink(AppState app, double total) async {
    if (_linkMethods.isEmpty) {
      toast(context, tr('اختر طريقة دفع واحدة على الأقل.'));
      return;
    }
    final phone = _phone.text.trim();
    if (phone.isEmpty) {
      toast(context, tr('اكتب جوال العميل الذي يصله الرابط.'));
      return;
    }
    setState(() => _sending = true);
    try {
      final r = await app.sell([
        {'method': 'link', 'amount': total},
      ], _uuid, payLink: {'methods': _linkMethods.toList(), 'phone': phone, if (!_direct) 'via': ?_via, 'minutes': ?_minutes});
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => PayLinkScreen(data: r, minutesOptions: _list('minutesOptions'), quoted: total)));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final total = _total;
    final credit = app.customer != null; // الآجل لعميل فقط، وحد الائتمان يتحقق منه الخادم
    return Scaffold(
      appBar: AppBar(title: Text(tr('الدفع'))),
      body: _error != null
          ? ListView(padding: const EdgeInsets.all(16), children: [
              ErrorBox(_error!),
              const SizedBox(height: 12),
              OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: Text(tr('إعادة المحاولة'))),
            ])
          : total == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.all(16), children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(children: [
                        Text(tr('الإجمالي'), style: TextStyle(color: c.onSurfaceVariant)),
                        const SizedBox(height: 4),
                        Text(money(total), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        Text(trf(':n صنف', {'n': app.cartCount}) + (app.customer != null ? ' · ${app.customer!.name}' : ''), style: TextStyle(color: c.onSurfaceVariant)),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: 'cash', icon: const Icon(Icons.payments_outlined), label: Text(tr('نقد'))),
                      if (_terminals.isNotEmpty) ButtonSegment(value: 'card', icon: const Icon(Icons.credit_card_rounded), label: Text(tr('شبكة'))),
                      if (credit) ButtonSegment(value: 'credit', icon: const Icon(Icons.schedule_rounded), label: Text(tr('آجل'))),
                      if (_link != null) ButtonSegment(value: 'link', icon: const Icon(Icons.link_rounded), label: Text(tr('رابط'))),
                    ],
                    selected: {_method},
                    onSelectionChanged: (v) => setState(() => _method = v.first),
                  ),
                  const SizedBox(height: 16),
                  if (_method == 'cash') ...[
                    TextField(
                      controller: _received,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: const [AmountInputFormatter()],
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(labelText: tr('المبلغ المستلم'), hintText: total.toStringAsFixed(2), prefixIcon: const Icon(Icons.payments_outlined)),
                    ),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final v in _quick(total))
                        ActionChip(label: Text(v == total ? tr('المبلغ نفسه') : money(v)), onPressed: () => setState(() => _received.text = v.toStringAsFixed(2))),
                    ]),
                    const SizedBox(height: 12),
                    InfoRow(tr('الباقي للعميل'), money(_change), bold: true),
                  ] else if (_method == 'link') ...[
                    ..._linkForm(c),
                  ] else ...[
                    if (_method == 'card' && _terminals.length > 1) ...[
                      Text(tr('جهاز الشبكة'), style: TextStyle(color: c.onSurfaceVariant)),
                      const SizedBox(height: 6),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final t in _terminals)
                          ChoiceChip(
                            avatar: SoftPos.isPhone(t) ? const Icon(Icons.contactless_rounded, size: 18) : null,
                            label: Text('${t['name']}'),
                            selected: _terminal == t['id'],
                            onSelected: _usable(t) && _charged == null ? (_) => setState(() => _terminal = t['id'] as int) : null,
                          ),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    if (_method == 'card') ..._phoneNote(c),
                    if (!(_method == 'card' && SoftPos.isPhone(_selected))) TextField(
                      controller: _reference,
                      decoration: InputDecoration(
                        labelText: _method == 'card' ? tr('رقم العملية من جهاز الشبكة (اختياري)') : tr('ملاحظة الآجل (اختياري)'),
                        prefixIcon: const Icon(Icons.tag_rounded),
                      ),
                    ),
                  ],
                ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _sending || total == null ? null : _pay,
            icon: _sending ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2)) : Icon(_method == 'link' ? Icons.send_rounded : Icons.check_rounded),
            label: Text('${_method == 'link' ? tr('إرسال رابط الدفع') : tr('إصدار الفاتورة')}${total == null ? '' : ' · ${money(total)}'}'),
          ),
        ),
      ),
    );
  }

  /// نموذج رابط الدفع كما في نقطة البيع على الموقع: الطرق، وجوال العميل، والصلاحية، ووسيلة الإرسال
  List<Widget> _linkForm(ColorScheme c) {
    Widget label(String t) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(t, style: TextStyle(color: c.onSurfaceVariant)));
    Widget chips(String key) => Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in _list(key))
            FilterChip(
              label: Text('${m['label']}'),
              selected: _linkMethods.contains(m['key']),
              // المختار بخلفية داكنة: النص بلون معاكس حتى يظهر
              labelStyle: TextStyle(color: _linkMethods.contains(m['key']) ? c.onPrimary : null),
              checkmarkColor: c.onPrimary,
              onSelected: (v) => _toggleLink('${m['key']}', v),
            ),
        ]);
    return [
      label(tr('طرق الدفع في الرابط')),
      chips('methods'),
      if (_list('later').isNotEmpty) ...[
        const SizedBox(height: 12),
        label(tr('اشترِ الآن وادفع لاحقًا')),
        chips('later'),
      ],
      const SizedBox(height: 16),
      TextField(
        controller: _phone,
        keyboardType: TextInputType.phone,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: tr('جوال العميل'), hintText: '05xxxxxxxx', prefixIcon: const Icon(Icons.phone_iphone_rounded)),
      ),
      const SizedBox(height: 12),
      if (_direct)
        Text(tr('يرسل المزود رسالة الدفع إلى جوال العميل مباشرة، ولا رابط من المتجر.'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13))
      else ...[
        DropdownButtonFormField<int>(
          initialValue: _minutes,
          decoration: InputDecoration(labelText: tr('صلاحية الرابط'), prefixIcon: const Icon(Icons.timer_outlined)),
          items: [for (final o in _list('minutesOptions')) DropdownMenuItem(value: (o['m'] as num).toInt(), child: Text('${o['label']}'))],
          onChanged: (v) => setState(() => _minutes = v),
        ),
        const SizedBox(height: 12),
        label(tr('الإرسال')),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final v in _list('send'))
            ChoiceChip(
              avatar: Icon(sendIcon('${v['key']}'), size: 18),
              label: Text('${v['label']}'),
              selected: _via == v['key'],
              onSelected: (_) => setState(() => _via = '${v['key']}'),
            ),
        ]),
      ],
      const SizedBox(height: 12),
      Text(tr('لا تصدر الفاتورة إلا بعد أن يدفع العميل.'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
    ];
  }

  /// المبلغ نفسه، ثم أقرب أوراق نقدية أعلى منه
  static List<double> _quick(double total) {
    final out = <double>{total};
    for (final step in [5, 10, 50, 100, 500]) {
      final v = (total / step).ceil() * step.toDouble();
      if (v > total) out.add(v);
      if (out.length >= 5) break;
    }
    return out.toList()..sort();
  }
}

/// تمت الفاتورة: الرقم والباقي، والطباعة التلقائية على طابعة الجهاز إن كانت مفعّلة
class SaleDoneScreen extends StatefulWidget {
  const SaleDoneScreen({super.key, required this.sale});

  final Map<String, dynamic> sale;

  @override
  State<SaleDoneScreen> createState() => _SaleDoneScreenState();
}

class _SaleDoneScreenState extends State<SaleDoneScreen> {
  bool _printed = false;

  @override
  void initState() {
    super.initState();
    final printer = context.read<AppState>().printer;
    if (printer.ready && printer.autoPrint) WidgetsBinding.instance.addPostFrameCallback((_) => _print());
  }

  Future<void> _print() async {
    final app = context.read<AppState>();
    final s = widget.sale;
    // أول طباعة برابط الفاتورة نفسه، وما بعدها «نسخة — إعادة طباعة» تُسجَّل في سجل الفاتورة
    final ok = await printWithFeedback(context, () => _printed
        ? app.printOnDevice('invoice', '${s['key']}', reprint: true)
        : app.printOnDevice('invoice', '${s['key']}', link: (s['print'] as Map?)?.cast<String, dynamic>()));
    if (ok && mounted) setState(() => _printed = true);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final printer = app.printer;
    final c = Theme.of(context).colorScheme;
    final s = widget.sale;
    final change = (s['change_due'] as num?)?.toDouble() ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text(tr('تم إصدار الفاتورة')), automaticallyImplyLeading: false),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        Icon(Icons.check_circle_rounded, size: 72, color: c.primary),
        const SizedBox(height: 12),
        Text(trf('فاتورة :n', {'n': '${s['number']}'}), textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        InfoRow(tr('الإجمالي'), money((s['total'] as num).toDouble())),
        if (change > 0) InfoRow(tr('الباقي للعميل'), money(change), bold: true),
        const SizedBox(height: 20),
        if (printer.ready)
          OutlinedButton.icon(
            onPressed: printer.busy ? null : _print,
            icon: printer.busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.print_rounded),
            label: Text(printer.busy ? tr('جارٍ الطباعة…') : _printed ? tr('إعادة الطباعة (نسخة)') : tr('طباعة الإيصال')),
          ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.add_shopping_cart_rounded), label: Text(tr('بيع جديد'))),
        ),
      ),
    );
  }
}

/// يطبع ويعرض الخطأ للموظف (نفاد الورق وغيره). true = طُبع
Future<bool> printWithFeedback(BuildContext context, Future<void> Function() job) async {
  try {
    await job();
    return true;
  } on PrinterException catch (e) {
    if (context.mounted) _printError(context, e.message);
  } on ApiException catch (e) {
    if (context.mounted) _printError(context, e.message);
  }
  return false;
}

void _printError(BuildContext context, String msg) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.print_disabled_rounded),
        title: Text(tr('لم تكتمل الطباعة')),
        content: Text(msg),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('حسنًا')))],
      ),
    );

/// أيقونة وسيلة إرسال رابط الدفع
IconData sendIcon(String via) => switch (via) {
      'whatsapp' => Icons.chat_rounded,
      'sms' => Icons.sms_outlined,
      'qr' => Icons.qr_code_2_rounded,
      _ => Icons.copy_rounded,
    };
