import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';

/// بطاقة الحضور: حالة اليوم وزر تسجيل الحضور/الانصراف وملخص الشهر.
/// تختفي لو الحساب مو مربوط بملف موظف (404).
class AttendanceCard extends StatefulWidget {
  const AttendanceCard({super.key});

  @override
  State<AttendanceCard> createState() => _AttendanceCardState();
}

class _AttendanceCardState extends State<AttendanceCard> {
  AttendanceStatus? _s;
  bool _loading = true;
  bool _busy = false;
  bool _notLinked = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await context.read<AppState>().api.attendance();
      if (mounted) setState(() => _s = s);
    } on ApiException catch (e) {
      if (mounted) setState(() => _notLinked = e.status == 404);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _punch(String action) async {
    setState(() => _busy = true);
    try {
      final s = await context.read<AppState>().api.punch(action);
      if (!mounted) return;
      setState(() => _s = s);
      final last = s.periods.isEmpty ? null : s.periods.last;
      toast(context, action == 'check-in' ? 'تم تسجيل حضورك الساعة ${last?.inAt ?? s.checkIn}' : 'تم تسجيل انصرافك الساعة ${last?.outAt ?? s.checkOut}');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    if (_loading) return const Card(child: SizedBox(height: 96, child: Center(child: CircularProgressIndicator(strokeWidth: 2.4))));
    if (_notLinked || _s == null) return const SizedBox.shrink();
    final s = _s!;
    final open = s.canCheckOut && s.periods.isNotEmpty ? s.periods.last.inAt : null;
    final late = s.lateMinutes > 0 ? ' · تأخير ${minutesLabel(s.lateMinutes)}' : '';
    final state = s.leave != null
        ? 'في إجازة ${s.leave}'
        : open != null
            ? 'حاضر منذ $open$late'
            : s.checkOut != null
                ? 'انصرفت الساعة ${s.checkOut} · ${minutesLabel(s.workedMinutes)}$late'
                : s.isOffDay
                    ? 'اليوم إجازتك الأسبوعية'
                    : 'لم تسجّل حضورك بعد';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.fingerprint_rounded, size: 26),
            const SizedBox(width: 8),
            const Text('الحضور والانصراف', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const Spacer(),
            Text('الدوام \u2066${s.shift}\u2069', style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
          ]),
          const SizedBox(height: 10),
          Text(state, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (s.periods.length > 1 || (s.periods.length == 1 && open == null && s.canCheckIn)) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final (i, p) in s.periods.indexed)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('الفترة ${i + 1}: \u2066${p.inAt} – ${p.outAt ?? '…'}\u2069', style: const TextStyle(fontSize: 12.5)),
                ),
            ]),
          ],
          const SizedBox(height: 12),
          if (s.canCheckIn || s.canCheckOut)
            FilledButton.icon(
              onPressed: _busy ? null : () => _punch(s.canCheckIn ? 'check-in' : 'check-out'),
              icon: _busy
                  ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2))
                  : Icon(s.canCheckIn ? Icons.login_rounded : Icons.logout_rounded),
              label: Text(s.canCheckIn ? (s.periods.isEmpty ? 'تسجيل الحضور' : 'حضور فترة جديدة') : 'تسجيل الانصراف'),
            ),
          const SizedBox(height: 12),
          Row(children: [
            _Mini('حضور الشهر', '${s.presentDays}/${s.workDays}'),
            _Mini('غياب', '${s.absentDays}'),
            _Mini('تأخير', minutesLabel(s.monthLate)),
            if (s.leaveBalance != null) _Mini('رصيد الإجازة', '${qty(s.leaveBalance!)} يوم'),
          ]),
        ]),
      ),
    );
  }
}

class _Mini extends StatelessWidget {
  const _Mini(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(color: c.surfaceContainer, borderRadius: BorderRadius.circular(12)),
        child: Column(children: [
          Text(label, style: TextStyle(color: c.onSurfaceVariant, fontSize: 11.5)),
          const SizedBox(height: 2),
          FittedBox(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
      ),
    );
  }
}
