import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../widgets.dart';

String _when(String? iso) => iso == null ? '—' : '\u2066${DateFormat('yyyy-MM-dd HH:mm', 'en').format(DateTime.parse(iso).toLocal())}\u2069';

const _platforms = {'android': 'Android', 'ios': 'iPhone', 'web': 'المتصفح', 'windows': 'Windows', 'macos': 'Mac', 'linux': 'Linux'};

/// الأجهزة المتصلة بحساب المستخدم في التطبيق (TAS-3066): إنهاء جلسة جهاز أو كل الأجهزة الأخرى
class SessionsScreen extends StatefulWidget {
  const SessionsScreen({super.key});

  @override
  State<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends State<SessionsScreen> {
  List<Map<String, dynamic>>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await context.read<AppState>().api.sessions();
      if (mounted) setState(() => (_rows = rows, _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _end(Map<String, dynamic> s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إنهاء جلسة الجهاز؟'),
        content: Text('سيُطلب من «${_platforms[s['platform']] ?? s['device_name']}» تسجيل الدخول من جديد.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إنهاء')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().api.endSession('${s['id']}');
      await _load();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: const Text('الأجهزة المتصلة')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (_error != null) ErrorBox(_error!),
          if (rows == null && _error == null) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
          if (rows != null && rows.isEmpty) const EmptyState(icon: Icons.devices_other_rounded, title: 'لا أجهزة متصلة'),
          for (final s in rows ?? <Map<String, dynamic>>[])
            Card(
              child: ListTile(
                leading: Icon(s['platform'] == 'web' ? Icons.language_rounded : Icons.smartphone_rounded),
                title: Row(children: [
                  Flexible(child: Text(_platforms[s['platform']] ?? '${s['device_name']}', overflow: TextOverflow.ellipsis)),
                  if (s['current'] == true) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
                      child: Text('هذا الجهاز', style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
                    ),
                  ],
                ]),
                subtitle: Text('آخر استخدام ${_when(s['last_used_at'])}\nتنتهي ${_when(s['expires_at'])}',
                    style: TextStyle(color: c.onSurfaceVariant, height: 1.5)),
                isThreeLine: true,
                trailing: s['current'] == true ? null : TextButton(onPressed: () => _end(s), child: const Text('إنهاء')),
              ),
            ),
          const SizedBox(height: 8),
          Text('تنتهي كل جلسة بعد مدة ثابتة من تسجيل الدخول، وتُنهى كلها عند تغيير كلمة المرور.', style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
        ]),
      ),
    );
  }
}
