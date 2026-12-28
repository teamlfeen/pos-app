import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../l10n.dart';
import '../numbers.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart';

/// وردية الصندوق (TAS-3705): فتحها، وملخصها بطرق الدفع المستخدمة فعلًا وحركات الصندوق، وإغلاقها بعدّ النقد (بالفئات إن شاء التاجر أو فرضه)
/// ومطابقة أجهزة الشبكة، ثم تقرير Z برقمه وباركوده على طابعة الجهاز. يفتحها عنصر «الوردية / الإغلاق» وزر فتح الوردية.
class ShiftScreen extends StatefulWidget {
  const ShiftScreen({super.key});

  @override
  State<ShiftScreen> createState() => _ShiftScreenState();
}

class _ShiftScreenState extends State<ShiftScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await app.api.registerSession(app.register!.id);
      if (mounted) setState(() => _data = d);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open() async {
    final app = context.read<AppState>();
    final cash = await askAmount(context, tr('فتح الوردية'), tr('العهدة النقدية في الدرج'));
    if (cash == null || !mounted) return;
    try {
      await app.api.openSession(app.register!.id, cash);
      await app.loadRegisters();
      if (mounted) toast(context, tr('تم فتح الوردية.'));
      _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _close(Map<String, dynamic> session) async {
    final app = context.read<AppState>();
    final r = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => ShiftCloseScreen(
          session: session,
          denominations: ((_data?['denominations'] as List?) ?? const []).map((v) => (v as num).toDouble()).toList(),
          mustCount: _data?['count_denominations'] == true,
        ),
      ),
    );
    if (r == null || !mounted) return;
    await app.loadRegisters();
    if (!mounted) return;
    _load();
    // التقرير يُطبع والنتيجة تظهر معًا: لا ينتظر الكاشير الطابعة ليرى الرقم والفرق
    if (app.printer.ready && r['print'] is Map) {
      unawaited(printWithFeedback(context, () => app.printOnDevice('session', '${r['key']}', link: (r['print'] as Map).cast<String, dynamic>())));
    }
    await _closedDialog(r);
  }

  Future<void> _closedDialog(Map<String, dynamic> r) {
    final app = context.read<AppState>();
    final d = (r['difference'] as num?)?.toDouble() ?? 0;
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('أُغلقت الوردية')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (r['number'] != null) _Row(tr('رقم التقرير'), '${r['number']}'),
            if (r['expected_cash'] != null) _Row(tr('النقد المتوقع'), money((r['expected_cash'] as num).toDouble())),
            if (r['counted_cash'] != null) _Row(tr('النقد المعدود'), money((r['counted_cash'] as num).toDouble())),
            _Row(
              d.abs() < 0.01
                  ? tr('الصندوق مطابق')
                  : d < 0
                  ? tr('عجز')
                  : tr('زيادة'),
              d.abs() < 0.01 ? '—' : money(d.abs()),
              bold: true,
            ),
          ],
        ),
        actions: [
          if (app.printer.ready && r['print'] is Map)
            TextButton.icon(
              onPressed: () => printWithFeedback(ctx, () => app.printOnDevice('session', '${r['key']}', link: (r['print'] as Map).cast<String, dynamic>())),
              icon: const Icon(Icons.print_rounded),
              label: Text(tr('طباعة تقرير Z')),
            ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('تم'))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final session = _data?['session'] as Map<String, dynamic>?;
    final canOpen = _data?['can_open'] == true;
    return Scaffold(
      appBar: AppBar(title: Text(trf('الوردية · :name', {'name': app.register?.name ?? ''}))),
      bottomNavigationBar: session != null && canOpen
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  key: const Key('shift-close'),
                  onPressed: () => _close(session),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  icon: const Icon(Icons.lock_outline_rounded),
                  label: Text(tr('إغلاق الوردية')),
                ),
              ),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_error != null) ...[ErrorBox(_error!), const SizedBox(height: 12)],
            if (_loading && _data == null)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (session == null && _data != null)
              _ClosedCard(canOpen: canOpen, onOpen: _open)
            else if (session != null)
              _OpenSummary(session),
          ],
        ),
      ),
    );
  }
}

class _ClosedCard extends StatelessWidget {
  const _ClosedCard({required this.canOpen, required this.onOpen});

  final bool canOpen;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(Icons.lock_outline_rounded, size: 40, color: c.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(tr('الوردية مغلقة'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              tr('افتح وردية لتبدأ البيع من هذا الجهاز.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: c.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            if (canOpen)
              FilledButton.icon(key: const Key('shift-open'), onPressed: onOpen, icon: const Icon(Icons.lock_open_rounded), label: Text(tr('فتح الوردية')))
            else
              Text(
                tr('فتح الصناديق يحتاج صلاحية «فتح الصناديق وإغلاقها».'),
                textAlign: TextAlign.center,
                style: TextStyle(color: c.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

double _n(Object? v) => (v as num?)?.toDouble() ?? 0;

/// سطر ملخص: التسمية تلتف إن طالت (الجوال) والمبلغ بحجمه لا يُقص
class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: bold ? c.onSurface : c.onSurfaceVariant, fontWeight: bold ? FontWeight.w700 : null),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w600, fontSize: bold ? 17 : null),
          ),
        ],
      ),
    );
  }
}

/// ملخص الوردية المفتوحة: المبيعات، وطرق الدفع المستخدمة، وحركات الصندوق، والنقد المتوقع. عمودان على الشاشة العريضة
class _OpenSummary extends StatelessWidget {
  const _OpenSummary(this.session);

  final Map<String, dynamic> session;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final s = (session['summary'] as Map?)?.cast<String, dynamic>() ?? const {};
    final sales = (s['sales'] as Map?) ?? const {};
    final returns = (s['returns'] as Map?) ?? const {};
    final payments = ((s['payments'] as List?) ?? const []).cast<Map>();
    final movements = ((s['movements'] as List?) ?? const []).cast<Map>();
    final cashNet = _n((s['methods'] as Map?)?['cash']?['net']);

    final head = Card(
      child: ListTile(
        leading: const Icon(Icons.schedule_rounded),
        title: Text(trf('وردية مفتوحة منذ :time', {'time': '\u2066${session['opened_at'] ?? ''}\u2069'}), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: session['opened_by'] != null ? Text(trf('فتحها :name', {'name': session['opened_by']})) : null,
      ),
    );
    final salesCard = _Section(tr('المبيعات'), [
      _Row(trf('فواتير البيع (:n)', {'n': sales['count'] ?? 0}), money(_n(sales['total']))),
      _Row(trf('المرتجعات (:n)', {'n': returns['count'] ?? 0}), money(_n(returns['total']))),
      _Row(tr('صافي المبيعات'), money(_n(sales['total']) - _n(returns['total'])), bold: true),
    ]);
    final payCard = _Section(tr('حسب طريقة الدفع'), [
      if (payments.isEmpty) Text(tr('لا مدفوعات في هذه الوردية.'), style: TextStyle(color: c.onSurfaceVariant)),
      for (final p in payments) ...[
        _Row('${p['label']} (${p['count']})', money(_n(p['net'])), bold: true),
        if (_n(p['refunds']) > 0) _Row('   ${tr('بيع')} ${money(_n(p['sales']))} · ${tr('مرتجع')}', money(_n(p['refunds']))),
      ],
    ]);
    final moveCard = _Section(tr('حركات الصندوق الأخرى'), [
      if (movements.isEmpty) Text(tr('لا مصروفات ولا مشتريات ولا سحب في هذه الوردية.'), style: TextStyle(color: c.onSurfaceVariant)),
      for (final m in movements) _Row('${m['label']} (${m['count']})', money(_n(m['in']) - _n(m['out']))),
    ]);
    final cashCard = _Section(tr('النقد في الدرج'), [
      _Row(tr('العهدة الافتتاحية'), money(_n(s['opening_cash']))),
      _Row(tr('صافي النقد'), money(cashNet)),
      _Row(tr('النقد المتوقع في الدرج'), money(_n(s['expected_cash'])), bold: true),
    ]);

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 760) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, salesCard, payCard, moveCard, cashCard]);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            head,
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Column(children: [salesCard, payCard])),
                const SizedBox(width: 12),
                Expanded(child: Column(children: [cashCard, moveCard])),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.children);

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    ),
  );
}

/// قيمة الفئة كما يقرؤها الخادم: 500، 0.5، 0.25
String denomKey(double v) => v == v.truncateToDouble() ? '${v.toInt()}' : '$v';

/// إغلاق الوردية: عدّ الفئات (اختياري، أو إجباري بإعداد التاجر)، أو النقد المعدود مكتوبًا، ومطابقة أجهزة الشبكة، والملاحظة.
/// الرأس وزر الإغلاق ظاهران دائمًا والمحتوى يتمرر، وعمودان على التابلت. يرجع رد الخادم بعد الإغلاق.
class ShiftCloseScreen extends StatefulWidget {
  const ShiftCloseScreen({super.key, required this.session, required this.denominations, this.mustCount = false});

  final Map<String, dynamic> session;
  final List<double> denominations;
  final bool mustCount;

  @override
  State<ShiftCloseScreen> createState() => _ShiftCloseScreenState();
}

class _ShiftCloseScreenState extends State<ShiftCloseScreen> {
  late final Map<double, TextEditingController> _denoms = {for (final v in widget.denominations) v: TextEditingController()};
  late final Map<int, TextEditingController> _terms = {for (final t in ((widget.session['terminals'] as List?) ?? const []).cast<Map>()) (t['id'] as num).toInt(): TextEditingController()};
  final _counted = TextEditingController();
  final _notes = TextEditingController();
  late bool _byDenoms = widget.mustCount;
  bool _busy = false;
  String? _error;

  double get _expected => _n((widget.session['summary'] as Map?)?['expected_cash']);

  Map<String, int> get _counts => {
    for (final e in _denoms.entries)
      if ((int.tryParse(latinDigits(e.value.text)) ?? 0) > 0) denomKey(e.key): int.parse(latinDigits(e.value.text)),
  };

  double get _denomTotal => _denoms.entries.fold(0.0, (a, e) => a + e.key * (int.tryParse(latinDigits(e.value.text)) ?? 0));

  double? get _countedValue => _byDenoms ? _denomTotal : parseAmount(_counted.text);

  @override
  void dispose() {
    for (final c in [..._denoms.values, ..._terms.values, _counted, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final counted = _countedValue;
    if (_byDenoms && _counts.isEmpty) return setState(() => _error = tr('عُدّ النقد بالفئات قبل الإغلاق.'));
    if (counted == null || counted < 0) return setState(() => _error = tr('اكتب المبلغ بالأرقام، ولو صفرًا.'));
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final app = context.read<AppState>();
      final r = await app.api.closeSession(
        '${widget.session['key']}',
        countedCash: _byDenoms ? null : counted,
        denominations: _byDenoms ? _counts : null,
        terminals: {
          for (final e in _terms.entries)
            if (parseAmount(e.value.text) != null) '${e.key}': parseAmount(e.value.text)!,
        },
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      );
      if (mounted) Navigator.pop(context, r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final counted = _countedValue;
    final started = _byDenoms ? _counts.isNotEmpty : _counted.text.trim().isNotEmpty;
    final diff = counted == null || !started ? null : counted - _expected;
    final terminals = ((widget.session['terminals'] as List?) ?? const []).cast<Map>();

    final denomCard = _Section(tr('عدّ الفئات'), [
      if (!widget.mustCount)
        SwitchListTile(
          key: const Key('by-denoms'),
          contentPadding: EdgeInsets.zero,
          value: _byDenoms,
          onChanged: (v) => setState(() => _byDenoms = v),
          title: Text(tr('عدّ النقد بالفئات')),
          subtitle: Text(tr('أو اكتب المجموع مباشرة')),
        )
      else
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(tr('المنشأة تطلب عدّ النقد بالفئات.'), style: TextStyle(color: c.onSurfaceVariant)),
        ),
      if (_byDenoms)
        LayoutBuilder(
          builder: (context, box) => GridView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: box.maxWidth >= 640 ? 3 : 2, mainAxisExtent: 52, mainAxisSpacing: 8, crossAxisSpacing: 8),
            children: [
              for (final e in _denoms.entries)
                Container(
                  padding: const EdgeInsetsDirectional.only(start: 12, end: 6),
                  decoration: BoxDecoration(
                    border: Border.all(color: c.outlineVariant),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 44,
                        child: Text(denomKey(e.key), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      ),
                      Text('×', style: TextStyle(color: c.onSurfaceVariant)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          key: Key('denom-${denomKey(e.key)}'),
                          controller: e.value,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩۰-۹]'))],
                          textAlign: TextAlign.center,
                          onChanged: (_) => setState(() => _error = null),
                          decoration: const InputDecoration(isDense: true, hintText: '0', border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false),
                        ),
                      ),
                      if ((int.tryParse(latinDigits(e.value.text)) ?? 0) > 0) Text(money(e.key * int.parse(latinDigits(e.value.text))), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                    ],
                  ),
                ),
            ],
          ),
        ),
    ]);

    final countCard = _Section(tr('النقد المعدود'), [
      if (_byDenoms)
        _Row(tr('مجموع الفئات'), money(_denomTotal), bold: true)
      else
        TextField(
          key: const Key('counted'),
          controller: _counted,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [AmountInputFormatter()],
          onChanged: (_) => setState(() => _error = null),
          decoration: InputDecoration(labelText: tr('النقد المعدود في الدرج')),
        ),
      const SizedBox(height: 6),
      _Row(tr('النقد المتوقع في الدرج'), money(_expected)),
      if (diff != null)
        _Row(
          diff.abs() < 0.01
              ? tr('الصندوق مطابق')
              : diff < 0
              ? tr('عجز')
              : tr('زيادة'),
          diff.abs() < 0.01 ? '—' : money(diff.abs()),
          bold: true,
        ),
    ]);

    final termCard = terminals.isEmpty
        ? null
        : _Section(tr('مطابقة أجهزة الشبكة'), [
            Text(tr('اكتب إجمالي تقرير التسوية من كل جهاز.'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            for (final t in terminals)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextField(
                  controller: _terms[(t['id'] as num).toInt()],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: const [AmountInputFormatter()],
                  decoration: InputDecoration(labelText: '${t['name']}${t['tid'] != null ? ' · TID ${t['tid']}' : ''}', helperText: trf('النظام :amount', {'amount': money(_n(t['expected']))})),
                ),
              ),
          ]);

    final notesCard = _Section(tr('ملاحظات'), [
      TextField(
        controller: _notes,
        maxLength: 500,
        maxLines: 2,
        decoration: InputDecoration(hintText: tr('مثل: سُلّم النقد إلى المدير')),
      ),
    ]);

    return Scaffold(
      appBar: AppBar(title: Text(tr('إغلاق الوردية'))),
      // الزر في الجسم لا في bottomNavigationBar فيبقى فوق لوحة المفاتيح
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth >= 760;
                final side = [countCard, ?termCard, notesCard];
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: denomCard),
                          const SizedBox(width: 12),
                          Expanded(child: Column(children: side)),
                        ],
                      )
                    else ...[
                      countCard,
                      denomCard,
                      ?termCard,
                      notesCard,
                    ],
                  ],
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: ErrorBox(_error!)),
                  FilledButton.icon(
                    key: const Key('shift-close-confirm'),
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    icon: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.lock_outline_rounded),
                    label: Text(tr('إغلاق الوردية وطباعة التقرير')),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// مبلغ إجباري (العهدة أو النقد المعدود): يقبل الأرقام العربية، وحقل فارغ أو غير صحيح يعرض رسالة بدل أن يُغلق بلا شيء
Future<double?> askAmount(BuildContext context, String title, String label, {String? hint}) {
  final ctrl = TextEditingController();
  String? error;
  return showDialog<double>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void submit() {
          final v = parseAmount(ctrl.text);
          if (v == null || v < 0) return setState(() => error = tr('اكتب المبلغ بالأرقام، ولو صفرًا.'));
          Navigator.pop(ctx, v);
        }

        return AlertDialog(
          title: Text(title),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: const [AmountInputFormatter()],
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (error != null) setState(() => error = null);
            },
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(labelText: label, helperText: hint, errorText: error),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء'))),
            FilledButton(onPressed: submit, child: Text(tr('تأكيد'))),
          ],
        );
      },
    ),
  );
}
