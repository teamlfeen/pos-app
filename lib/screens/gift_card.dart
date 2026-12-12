import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checkout.dart';
import '../l10n.dart';

/// فحص رصيد بطاقة هدية / قسيمة: الرقم (والرمز السري لو البطاقة تطلبه) → الرصيد والصلاحية والحالة
Future<void> showGiftCardCheck(BuildContext context) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _GiftCardSheet(),
    );

class _GiftCardSheet extends StatefulWidget {
  const _GiftCardSheet();

  @override
  State<_GiftCardSheet> createState() => _GiftCardSheetState();
}

class _GiftCardSheetState extends State<_GiftCardSheet> {
  final _code = TextEditingController();
  final _pin = TextEditingController();
  bool _needPin = false;
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _card;

  Future<void> _check() async {
    final code = _code.text.replaceAll(RegExp(r'[^0-9A-Za-z]'), '');
    if (code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _card = null;
    });
    try {
      final r = await context.read<AppState>().api.giftCard(code, pin: _pin.text.trim());
      setState(() => _card = r);
    } on ApiException catch (e) {
      setState(() {
        if (e.message.contains('الرمز السري') && !_needPin) {
          _needPin = true;
        } else {
          _error = e.message;
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final card = _card;
    final problem = card?['problem'] as String?;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('رصيد بطاقة هدية'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        TextField(
          controller: _code,
          autofocus: true,
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontSize: 18, letterSpacing: 1.5),
          decoration: InputDecoration(labelText: tr('رقم البطاقة'), hintText: '6000 0000 0000 0000'),
          onSubmitted: (_) => _check(),
        ),
        if (_needPin) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _pin,
            autofocus: true,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 8,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: tr('الرمز السري'), counterText: ''),
            onSubmitted: (_) => _check(),
          ),
        ],
        const SizedBox(height: 12),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: ErrorBox(_error!)),
        if (card != null)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(18)),
            child: DefaultTextStyle(
              style: TextStyle(color: c.onPrimary),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('${card['type_label']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(border: Border.all(color: c.onPrimary.withValues(alpha: .6)), borderRadius: BorderRadius.circular(99)),
                    child: Text('${card['status_label']}', style: const TextStyle(fontSize: 12)),
                  ),
                ]),
                const SizedBox(height: 18),
                Text(money(((card['balance'] ?? 0) as num).toDouble()), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Row(children: [
                  Text('\u2066${card['masked']}\u2069', style: TextStyle(color: c.onPrimary.withValues(alpha: .8), letterSpacing: 1.5)),
                  const Spacer(),
                  Text(card['expires_on'] != null ? trf('صالحة حتى \u2066:date\u2069', {'date': card['expires_on']}) : tr('بدون انتهاء'), style: TextStyle(color: c.onPrimary.withValues(alpha: .7), fontSize: 12.5)),
                ]),
                if (card['holder'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(trf('الحامل: :name', {'name': card['holder']}), style: TextStyle(color: c.onPrimary.withValues(alpha: .8), fontSize: 13))),
              ]),
            ),
          ),
        if (problem != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: ErrorBox(problem)),
        if (card != null && problem == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(tr('يقدر العميل يدفع بها في الصندوق — يمسحها الكاشير من «+ بطاقة هدية».'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
          ),
        // طباعة البطاقة بتصميم نشاط المتجر (TAS-3283) على طابعة الجهاز
        if (card != null && card['key'] != null && context.watch<AppState>().printer.ready)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: OutlinedButton.icon(
              onPressed: context.watch<AppState>().printer.busy
                  ? null
                  : () => printWithFeedback(context, () => context.read<AppState>().printOnDevice('gift-card', '${card['key']}')),
              icon: const Icon(Icons.print_rounded),
              label: Text(tr('طباعة البطاقة')),
            ),
          ),
        FilledButton(
          onPressed: _busy ? null : _check,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : Text(tr('فحص الرصيد')),
        ),
      ]),
    );
  }
}
