import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../l10n.dart';
import '../models.dart';
import '../printing.dart';
import '../state.dart';
import '../numbers.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart' show printWithFeedback;
import 'collections.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);
String _date(String? iso) => iso == null ? '' : '\u2066${DateFormat('yyyy-MM-dd', 'en').format(DateTime.parse(iso).toLocal())}\u2069';

Future<void> _open(BuildContext context, String url) async {
  if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) toast(context, tr('تعذّر فتح الرابط'));
}

/// حسابات العملاء (أو الموردين مع suppliers): بحث بالاسم/الجوال، والرصيد ظاهر في القائمة
class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key, this.suppliers = false});

  final bool suppliers;

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  List<Customer> _list = [];
  bool _loading = true;
  String? _error;
  Timer? _debounce;
  final _summary = GlobalKey<CollectionsSummaryCardState>();

  @override
  void initState() {
    super.initState();
    _load('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load(String q) async {
    setState(() => _loading = true);
    try {
      final api = context.read<AppState>().api;
      final list = widget.suppliers ? await api.suppliers(q) : await api.customers(q);
      if (mounted) setState(() => (_list = list, _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.suppliers ? tr('حسابات الموردين') : tr('حسابات العملاء'))),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            onChanged: (v) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 300), () => _load(v.trim()));
            },
            decoration: InputDecoration(hintText: tr('الاسم أو الجوال أو الرقم الضريبي'), prefixIcon: const Icon(Icons.search_rounded)),
          ),
        ),
        if (!widget.suppliers && context.read<AppState>().user!.can('collect')) CollectionsSummaryCard(key: _summary),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _error != null
              ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)])
              : _list.isEmpty && !_loading
                  ? EmptyState(icon: Icons.person_search_outlined, title: widget.suppliers ? tr('لا يوجد مورد بهذا البحث') : tr('لا يوجد عميل بهذا البحث'))
                  : ListView.separated(
                      itemCount: _list.length,
                      separatorBuilder: (_, _) => const Divider(indent: 16, endIndent: 16),
                      itemBuilder: (ctx, i) {
                        final cu = _list[i];
                        return ListTile(
                          title: Text(cu.name),
                          subtitle: Text([cu.phone, if (cu.vatNumber != null) trf('ض: :v', {'v': cu.vatNumber!})].whereType<String>().join(' · ')),
                          trailing: cu.balance == 0
                              ? null
                              : Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                                  Text(money(cu.balance.abs()), style: const TextStyle(fontWeight: FontWeight.w700)),
                                  Text(widget.suppliers ? (cu.balance < 0 ? tr('مستحق له') : tr('لنا عنده')) : (cu.balance > 0 ? tr('عليه') : tr('له')), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                                ]),
                          onTap: () async {
                            await Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerAccountScreen(cu.key, cu.name, supplier: widget.suppliers)));
                            _summary.currentState?.reload(); // بعد تحصيل دفعة تتحدث العهدة
                          },
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}

/// حساب عميل: الرصيد والائتمان، أعمار الرصيد، الفواتير المفتوحة، آخر الحركات، ومشاركة الكشف والتذكير بالواتساب
class CustomerAccountScreen extends StatefulWidget {
  const CustomerAccountScreen(this.partyKey, this.name, {super.key, this.supplier = false});

  /// مفتاح العميل أو المورد في مسار الـ API
  final String partyKey;
  final String name;
  final bool supplier;

  @override
  State<CustomerAccountScreen> createState() => _CustomerAccountScreenState();
}

class _CustomerAccountScreenState extends State<CustomerAccountScreen> {
  Map<String, dynamic>? _a;
  String? _error;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final a = await context.read<AppState>().api.customerAccount(widget.partyKey, supplier: widget.supplier);
      if (mounted) setState(() => (_a = a, _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _share({bool whatsapp = true}) async {
    setState(() => _sharing = true);
    try {
      final r = await context.read<AppState>().api.customerStatementLink(widget.partyKey);
      if (!mounted) return;
      setState(() => _a = {...?_a, 'statement_url': r['statement_url']});
      if (whatsapp && r['whatsapp_url'] != null) {
        await _open(context, r['whatsapp_url']);
      } else {
        await Clipboard.setData(ClipboardData(text: r['statement_url']));
        if (mounted) toast(context, tr('تم نسخ رابط الكشف'));
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _collect(Map<String, dynamic> a) async {
    final done = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CollectSheet(account: a),
    );
    if (done == null || !mounted) return;
    _load();
    final receipt = done['receipt_whatsapp_url'];
    final voucher = done['voucher_url'];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.check_circle_rounded, size: 40),
        title: Text(trf('استلمت :v', {'v': money(_d(done['amount']))})),
        content: Text(
          [
            if (done['voucher_number'] != null) trf('سند قبض \u2066:n\u2069', {'n': '${done['voucher_number']}'}),
            done['in_custody'] == true ? tr('المبلغ في عهدتك — سلّمه للكاشير.') : trf('سُجّل :m على حسابه.', {'m': '${done['method_label']}'}),
            _d(done['balance']) > 0 ? trf('المتبقي على العميل :v', {'v': money(_d(done['balance']))}) : tr('الحساب مسدد بالكامل.'),
          ].join('\n'),
          textAlign: TextAlign.center,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('تم'))),
          if (voucher != null)
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _open(context, voucher);
              },
              icon: const Icon(Icons.receipt_long_rounded, size: 18),
              label: Text(tr('السند')),
            ),
          if (receipt != null)
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _open(context, receipt);
              },
              icon: const Icon(Icons.send_rounded, size: 18),
              label: Text(tr('إيصال واتساب')),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final a = _a;
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      body: a == null && _error == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _error != null
                  ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)])
                  : _body(context, c, a!),
            ),
    );
  }

  Widget _body(BuildContext context, ColorScheme c, Map<String, dynamic> a) {
    // المورد: الرصيد السالب = مستحق له، فنقلب الإشارة للعرض (موجب = علينا)
    final supplier = widget.supplier;
    final balance = supplier ? -_d(a['balance']) : _d(a['balance']);
    final overdue = _d(a['overdue']);
    final buckets = (a['buckets'] as List).cast<Map<String, dynamic>>();
    final docs = (a['open_documents'] as List).cast<Map<String, dynamic>>();
    final moves = (a['movements'] as List).cast<Map<String, dynamic>>();
    final muted = TextStyle(color: c.onSurfaceVariant, fontSize: 12);
    final overdueText = overdue > 0 ? trf('متأخر :v', {'v': money(overdue)}) : null;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
      Card(
        color: balance > 0 ? c.primary : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(supplier ? (balance > 0 ? tr('مستحق للمورد') : balance < 0 ? tr('رصيد لنا عند المورد') : tr('الحساب مسدد')) : (balance > 0 ? tr('مستحق على العميل') : balance < 0 ? tr('رصيد للعميل') : tr('الحساب مسدد')),
                style: TextStyle(color: balance > 0 ? c.onPrimary.withValues(alpha: .8) : c.onSurfaceVariant)),
            const SizedBox(height: 4),
            Text(money(balance.abs()), style: TextStyle(color: balance > 0 ? c.onPrimary : c.onSurface, fontSize: 26, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Wrap(spacing: 16, runSpacing: 4, children: [
              for (final t in [
                ?overdueText,
                trf('السداد: :v', {'v': a['payment_terms_days'] != null ? trf(':n يوم', {'n': '${a['payment_terms_days']}'}) : tr('فوري')}),
                if (a['credit_limit'] != null) trf('المتاح من الائتمان :v', {'v': money(_d(a['available_credit']))}),
              ])
                Text(t, style: TextStyle(fontSize: 13, color: balance > 0 ? c.onPrimary : c.onSurfaceVariant, fontWeight: t == overdueText ? FontWeight.w700 : null)),
            ]),
          ]),
        ),
      ),
      if (a['collect'] != null) ...[
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: () => _collect(a),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          icon: const Icon(Icons.price_check_rounded),
          label: Text(tr('تحصيل دفعة')),
        ),
      ],
      const SizedBox(height: 8),
      if (!supplier) Row(children: [
        Expanded(
          child: (a['collect'] != null ? OutlinedButton.icon : FilledButton.icon)(
            onPressed: _sharing ? null : () => _share(whatsapp: a['phone'] != null),
            icon: const Icon(Icons.ios_share_rounded, size: 18),
            label: Text(a['phone'] != null ? tr('إرسال الكشف') : tr('نسخ رابط الكشف')),
          ),
        ),
        if (a['reminder_url'] != null) ...[
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _open(context, a['reminder_url']),
              icon: const Icon(Icons.notifications_active_outlined, size: 18),
              label: Text(tr('تذكير بالسداد')),
            ),
          ),
        ],
      ]),
      if (a['statement_url'] != null)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Wrap(spacing: 4, children: [
            TextButton.icon(onPressed: () => _open(context, a['statement_url']), icon: const Icon(Icons.open_in_new_rounded, size: 16), label: Text(tr('فتح الكشف'))),
            if (DevicePrinter.osPrint)
              TextButton.icon(
                onPressed: () => printWithFeedback(context, () => OsPrint.printPdf('${a['statement_url']}/pdf', name: tr('كشف حساب'))),
                icon: const Icon(Icons.print_outlined, size: 16),
                label: Text(tr('طباعة الكشف')),
              ),
          ]),
        ),
      if (balance > 0 && a['side'] != null) ...[
        const SizedBox(height: 12),
        Text(tr('أعمار الرصيد'), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 1.7,
          children: [
            for (final b in buckets)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: c.outlineVariant)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text('${b['label']}', style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  FittedBox(
                    child: Text(money(_d(b['amount'])),
                        style: TextStyle(fontWeight: FontWeight.w700, color: b['key'] != 'current' && _d(b['amount']) > 0 ? c.error : null)),
                  ),
                ]),
              ),
          ],
        ),
      ],
      if (docs.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text('${supplier ? tr('فواتير المشتريات المفتوحة') : tr('الفواتير المفتوحة')} (${docs.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
        Card(
          child: Column(children: [
            for (final d in docs)
              ListTile(
                dense: true,
                title: Text('\u2066${d['number']}\u2069', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(trf('تستحق \u2066:d\u2069', {'d': '${d['due']}'})),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(money(_d(d['open'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    d['days'] > 0 ? trf('متأخر :n يوم', {'n': d['days']}) : d['days'] == 0 ? tr('يستحق اليوم') : trf('باقي :n يوم', {'n': -d['days']}),
                    style: TextStyle(fontSize: 12, color: d['days'] > 0 ? c.error : c.onSurfaceVariant, fontWeight: d['days'] > 0 ? FontWeight.w700 : null),
                  ),
                ]),
              ),
          ]),
        ),
      ],
      const SizedBox(height: 16),
      Text(tr('آخر الحركات'), style: const TextStyle(fontWeight: FontWeight.w700)),
      if (moves.isEmpty)
        EmptyState(icon: Icons.receipt_long_outlined, title: tr('لا توجد حركات'))
      else
        Card(
          child: Column(children: [
            for (final m in moves)
              // inc = اللي يزيد المستحق (فاتورة البيع للعميل / فاتورة الشراء للمورد)، dec = السداد
              (() {
                final inc = _d(m[supplier ? 'credit' : 'debit']), dec = _d(m[supplier ? 'debit' : 'credit']);
                return ListTile(
                  dense: true,
                  onTap: m['url'] == null ? null : () => _open(context, m['url']),
                  // فاتورة مدفوع جزء منها: الأثر على الرصيد = الصافي، والمدفوع يظهر جنبها
                  title: Text(inc > 0 && dec > 0 && dec < inc ? '${m['description']} · ${trf('دُفع :v', {'v': money(dec)})}' : '${m['description']}'),
                  subtitle: Text([_date(m['date']), if (m['document'] != null) '\u2066${m['document']}\u2069'].join(' · ')),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(inc > 0 && inc == dec ? tr('مسددة') : inc >= dec ? '+${money(inc - dec)}' : '−${money(dec - inc)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(trf('الرصيد :v', {'v': money(supplier ? -_d(m['balance']) : _d(m['balance']))}), style: muted),
                  ]),
                );
              })(),
          ]),
        ),
    ]);
  }
}

/// تحصيل دفعة: نقد (عهدة) أو شبكة (جهاز الفرع) أو تحويل (حساب + رقم العملية)
class _CollectSheet extends StatefulWidget {
  const _CollectSheet({required this.account});

  final Map<String, dynamic> account;

  @override
  State<_CollectSheet> createState() => _CollectSheetState();
}

const _saudiBanks = ['البنك الأهلي السعودي', 'مصرف الراجحي', 'بنك الرياض', 'البنك السعودي الأول', 'البنك العربي الوطني', 'بنك البلاد', 'بنك الجزيرة', 'مصرف الإنماء', 'البنك السعودي للاستثمار', 'بنك الخليج الدولي'];

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _label(Map<String, dynamic> x) => '${x['label']}${x['required'] == true ? ' *' : ' (${tr('اختياري')})'}';

class _CollectSheetState extends State<_CollectSheet> {
  String _method = 'cash';
  int? _terminal, _bank;
  late final TextEditingController _amount, _ref = TextEditingController(), _note = TextEditingController();
  final _chqNo = TextEditingController(), _chqBank = TextEditingController();
  DateTime _due = DateTime.now();
  bool _busy = false;
  String? _error;
  // فواتير محددة يسددها التحصيل (بترتيب الاختيار)، وإلا يتوزع على الأقدم
  final List<int> _picked = [];
  // حقول الطريقة ومرفقاتها كما حددها المالك في «طرق الدفع»: القيم حسب المفتاح، والمرفقات المرفوعة {id, name}
  final Map<String, TextEditingController> _fields = {};
  final Map<String, Map<String, dynamic>> _files = {};
  String? _uploading;

  Map<String, dynamic> get _req {
    final c = widget.account['collect'] as Map;
    Map<String, dynamic>? find(List list, int? id) => list.cast<Map<String, dynamic>>().where((x) => x['id'] == id).firstOrNull;
    final r = switch (_method) {
      'cash' => c['cash'],
      'card' => find(_terminals, _terminal),
      'transfer' => find(_banks, _bank),
      'cheque' => c['cheque'],
      _ => null,
    };
    return (r as Map?)?.cast<String, dynamic>() ?? const {};
  }

  List<Map<String, dynamic>> _list(String k) => ((_req[k] as List?) ?? const []).cast<Map<String, dynamic>>();
  TextEditingController _ctl(String key) => _fields.putIfAbsent(key, TextEditingController.new);

  Future<void> _pick(Map<String, dynamic> a) async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'heic', 'pdf']);
    if (f == null || !mounted) return;
    setState(() => (_uploading = a['key'] as String, _error = null));
    try {
      final r = await context.read<AppState>().api.uploadPaymentAttachment(a['key'] as String, await f.readAsBytes(), f.name);
      if (mounted) setState(() => _files[a['key'] as String] = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _uploading = null);
    }
  }

  List<Map<String, dynamic>> get _docs => ((widget.account['open_documents'] as List?) ?? []).cast<Map<String, dynamic>>().where((d) => d['id'] != null).toList();

  void _toggle(Map<String, dynamic> d, bool on) {
    setState(() {
      on ? _picked.add(d['id'] as int) : _picked.remove(d['id']);
      if (_picked.isNotEmpty) {
        final sum = _docs.where((x) => _picked.contains(x['id'])).fold<double>(0, (t, x) => t + _d(x['open']));
        _amount.text = sum.toStringAsFixed(2);
      }
    });
  }

  /// المبلغ يتوزع على المختارة بترتيب اختيارها (الأخيرة ممكن جزئياً)
  Map<String, double> _allocations(double amount) {
    final out = <String, double>{};
    var left = amount;
    for (final id in _picked) {
      if (left <= 0.004) break;
      final open = _d(_docs.firstWhere((x) => x['id'] == id)['open']);
      final v = left < open ? left : open;
      out['$id'] = double.parse(v.toStringAsFixed(2));
      left -= v;
    }
    return out;
  }

  List<Map<String, dynamic>> get _terminals => ((widget.account['collect'] as Map)['terminals'] as List).cast<Map<String, dynamic>>();
  Map<String, dynamic>? get _custody => (widget.account['collect'] as Map)['custody'] as Map<String, dynamic>?;
  double? get _available => _custody?['available'] == null ? null : _d(_custody!['available']);
  List<Map<String, dynamic>> get _banks => ((widget.account['collect'] as Map)['accounts'] as List).cast<Map<String, dynamic>>();

  @override
  void initState() {
    super.initState();
    final a = widget.account;
    // الافتراضي: المتأخر لو فيه، وإلا الرصيد كامل
    final suggest = _d(a['overdue']) > 0 ? _d(a['overdue']) : _d(a['balance']);
    _amount = TextEditingController(text: suggest > 0 ? suggest.toStringAsFixed(2) : '');
    if (_terminals.isNotEmpty) _terminal = _terminals.first['id'] as int;
    if (_banks.isNotEmpty) _bank = _banks.first['id'] as int;
    // العهدة وصلت حدها: نبدأ بالشبكة بدل النقد
    if (_available == 0 && _terminals.isNotEmpty) _method = 'card';
  }

  @override
  void dispose() {
    _amount.dispose();
    _ref.dispose();
    _note.dispose();
    _chqNo.dispose();
    _chqBank.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final amount = parseAmount(_amount.text.replaceAll(',', ''));
    if (amount == null || amount <= 0) return setState(() => _error = tr('اكتب المبلغ المستلم.'));
    if (_method == 'cheque' && (_chqNo.text.trim().isEmpty || _chqBank.text.trim().isEmpty)) return setState(() => _error = tr('اكتب رقم الشيك والبنك.'));
    for (final f in _list('fields')) {
      if (f['required'] == true && _ctl(f['key'] as String).text.trim().isEmpty) return setState(() => _error = trf('اكتب :f.', {'f': '${f['label']}'}));
    }
    for (final a in _list('attachments')) {
      if (a['required'] == true && !_files.containsKey(a['key'])) return setState(() => _error = trf('أرفق :f.', {'f': '${a['label']}'}));
    }
    final values = {for (final f in _list('fields')) f['key'] as String: _ctl(f['key'] as String).text.trim()}..removeWhere((k, v) => v.isEmpty);
    final reference = values.remove('reference');
    final files = {for (final a in _list('attachments')) if (_files[a['key']] != null) a['key'] as String: _files[a['key']]!['id']};
    setState(() => (_busy = true, _error = null));
    try {
      final r = await context.read<AppState>().api.collectPayment(widget.account['key'] as String, {
        'method': _method,
        'amount': amount,
        if (_method == 'card') 'payment_terminal_id': _terminal,
        if (_method == 'transfer') 'financial_account_id': _bank,
        if (reference != null && _method != 'cheque') 'reference': reference,
        if (values.isNotEmpty) 'details': values,
        if (files.isNotEmpty) 'attachments': files,
        if (_method == 'cheque') ...{'cheque_number': _chqNo.text.trim(), 'cheque_bank': _chqBank.text.trim(), 'due_date': _ymd(_due)},
        if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
        if (_picked.isNotEmpty) 'allocations': _allocations(amount),
      });
      if (mounted) Navigator.pop(context, r);
    } on ApiException catch (e) {
      setState(() => (_error = e.message, _busy = false));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final a = widget.account;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('تحصيل دفعة'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          Text('${a['name']} · ${trf('عليه :v', {'v': money(_d(a['balance']))})}', style: TextStyle(color: c.onSurfaceVariant)),
          const SizedBox(height: 16),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
            decoration: InputDecoration(labelText: tr('المبلغ المستلم'), suffixText: sar),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'cash', icon: const Icon(Icons.payments_outlined), label: Text(tr('نقد'))),
              ButtonSegment(value: 'card', icon: const Icon(Icons.credit_card_rounded), label: Text(tr('شبكة')), enabled: _terminals.isNotEmpty),
              ButtonSegment(value: 'transfer', icon: const Icon(Icons.account_balance_outlined), label: Text(tr('تحويل')), enabled: _banks.isNotEmpty),
              ButtonSegment(value: 'cheque', icon: const Icon(Icons.receipt_long_outlined), label: Text(tr('شيك'))),
            ],
            showSelectedIcon: false,
            selected: {_method},
            onSelectionChanged: (v) => setState(() => _method = v.first),
          ),
          const SizedBox(height: 12),
          if (_method == 'cash')
            Text(
              _available == null
                  ? tr('المبلغ يُسجّل في عهدتك لين تسلّمه للكاشير.')
                  : _available! > 0
                      ? trf('يُسجّل في عهدتك · المتاح :v من حد :l', {'v': money(_available!), 'l': money(_d(_custody!['limit']))})
                      : trf('عهدتك وصلت الحد (:l) — سلّم النقد للكاشير أو حصّل بالشبكة/التحويل.', {'l': money(_d(_custody!['limit']))}),
              textAlign: TextAlign.center,
              style: TextStyle(color: _available == 0 ? c.error : c.onSurfaceVariant, fontWeight: _available == 0 ? FontWeight.w600 : null),
            ),
          if (_method == 'card')
            DropdownButtonFormField<int>(
              initialValue: _terminal,
              decoration: InputDecoration(labelText: tr('جهاز الشبكة')),
              items: [for (final t in _terminals) DropdownMenuItem(value: t['id'] as int, child: Text('${t['name']} · ${t['terminal_id']}'))],
              onChanged: (v) => setState(() => _terminal = v),
            ),
          if (_method == 'transfer') ...[
            DropdownButtonFormField<int>(
              initialValue: _bank,
              decoration: InputDecoration(labelText: tr('الحساب المحوَّل إليه')),
              items: [for (final b in _banks) DropdownMenuItem(value: b['id'] as int, child: Text('${b['name']}'))],
              onChanged: (v) => setState(() => _bank = v),
            ),
          ],
          if (_method == 'cheque') ...[
            Row(children: [
              Expanded(child: TextField(controller: _chqNo, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('رقم الشيك')))),
              const SizedBox(width: 12),
              Expanded(
                child: InkWell(
                  onTap: () async {
                    final d = await showDatePicker(context: context, initialDate: _due, firstDate: DateTime.now().subtract(const Duration(days: 180)), lastDate: DateTime.now().add(const Duration(days: 730)));
                    if (d != null) setState(() => _due = d);
                  },
                  child: InputDecorator(decoration: InputDecoration(labelText: tr('الاستحقاق')), child: Text(_ymd(_due))),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Autocomplete<String>(
              optionsBuilder: (v) => _saudiBanks.where((b) => v.text.isEmpty || b.contains(v.text)),
              onSelected: (b) => _chqBank.text = b,
              fieldViewBuilder: (context, ctrl, focus, onSubmit) =>
                  TextField(controller: ctrl, focusNode: focus, onChanged: (v) => _chqBank.text = v, decoration: InputDecoration(labelText: tr('البنك المسحوب عليه'))),
            ),
            const SizedBox(height: 8),
            Text(tr('الشيك يدخل «تحت التحصيل» ويتابعه المكتب لين يتحصّل في البنك — سلّم الورقة للكاشير.'), textAlign: TextAlign.center, style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
          ],
          for (final f in _list('fields'))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: f['input'] == 'date'
                  ? InkWell(
                      onTap: () async {
                        final d = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime(2000), lastDate: DateTime.now());
                        if (d != null) setState(() => _ctl(f['key'] as String).text = _ymd(d));
                      },
                      child: InputDecorator(decoration: InputDecoration(labelText: _label(f)), child: Text(_ctl(f['key'] as String).text)),
                    )
                  : TextField(
                      controller: _ctl(f['key'] as String),
                      keyboardType: switch (f['input']) { 'phone' => TextInputType.phone, 'last4' || 'id' => TextInputType.number, _ => TextInputType.text },
                      maxLength: switch (f['input']) { 'last4' => 4, 'id' => 10, _ => null },
                      decoration: InputDecoration(labelText: _label(f), counterText: ''),
                    ),
            ),
          for (final a in _list('attachments'))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: OutlinedButton.icon(
                onPressed: _uploading != null ? null : () => _pick(a),
                icon: _uploading == a['key'] ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(_files[a['key']] != null ? Icons.check_circle : Icons.attach_file),
                label: Text(_files[a['key']] != null ? '${a['label']}: ${_files[a['key']]!['name']}' : _label(a), overflow: TextOverflow.ellipsis),
              ),
            ),
          if (_docs.isNotEmpty) ...[
            const SizedBox(height: 8),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                title: Text(_picked.isEmpty ? tr('تسديد فواتير محددة') : trf('تسديد :n فاتورة', {'n': _picked.length}), style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(_picked.isEmpty ? tr('وإلا يتوزع المبلغ على الأقدم') : tr('الباقي من المبلغ على الأقدم'), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                children: [
                  for (final d in _docs)
                    CheckboxListTile(
                      dense: true,
                      value: _picked.contains(d['id']),
                      onChanged: (v) => _toggle(d, v ?? false),
                      title: Text('\u2066${d['number']}\u2069'),
                      subtitle: Text(_d(d['days']) > 0 ? trf('متأخرة :n يوم', {'n': '${d['days']}'}) : trf('تستحق \u2066:d\u2069', {'d': '${d['due']}'}),
                          style: TextStyle(color: _d(d['days']) > 0 ? c.error : c.onSurfaceVariant, fontWeight: _d(d['days']) > 0 ? FontWeight.w600 : null)),
                      secondary: Text(money(_d(d['open'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(controller: _note, decoration: InputDecoration(labelText: tr('ملاحظة (اختياري)'))),
          if (_error != null) ...[const SizedBox(height: 12), ErrorBox(_error!)],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : Text(tr('تأكيد الاستلام')),
          ),
        ]),
      ),
    );
  }
}
