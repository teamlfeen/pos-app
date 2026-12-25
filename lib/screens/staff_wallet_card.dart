import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../l10n.dart';
import '../state.dart';
import '../theme.dart';

/// بطاقة الموظف في المحفظة (TAS-3938): زر Apple Wallet على الآيفون وGoogle Wallet على أندرويد،
/// واختيار أنواع الطلبات التي تُشعره. تختفي إن لم يكن له شيء متاح (لا صلاحية، أو المحفظة غير مضبوطة).
class StaffWalletCard extends StatefulWidget {
  const StaffWalletCard({super.key});

  @override
  State<StaffWalletCard> createState() => _StaffWalletCardState();
}

class _StaffWalletCardState extends State<StaffWalletCard> {
  Map<String, dynamic>? _d;
  Set<String> _chosen = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _set(Map<String, dynamic> r) {
    final d = (r['data'] as Map).cast<String, dynamic>();
    setState(() => (_d = d, _chosen = {for (final c in (d['channels'] as List? ?? [])) '$c'}));
  }

  Future<void> _load() async {
    try {
      final r = await context.read<AppState>().api.staffPass();
      if (mounted) _set(r);
    } on ApiException {
      // خادم أقدم أو لا اتصال: لا تظهر البطاقة
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final r = await context.read<AppState>().api.saveStaffPass(_chosen.toList());
      if (!mounted) return;
      _set(r);
      toast(context, tr('حُفظ اختيارك.'));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _open(String url) async {
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && mounted) toast(context, tr('تعذّر فتح المحفظة.'));
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final available = (d?['available'] as List? ?? []).cast<Map>();
    if (d == null || available.isEmpty) return const SizedBox.shrink();
    final c = Theme.of(context).colorScheme;
    // الجهاز يحدد المحفظة: الآيفون Apple، وأندرويد Google، والويب كلاهما
    final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final apple = android ? null : d['apple_url'] as String?;
    final google = ios ? null : d['google_url'] as String?;
    final waiting = (d['waiting'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        key: const Key('staff-wallet'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Icon(Icons.wallet_rounded, size: 26),
              const SizedBox(width: 8),
              Expanded(child: Text(tr('أضف بطاقتي إلى المحفظة'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
              if (waiting > 0) Text(trf('تنتظرك :n', {'n': '$waiting'}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            ]),
            const SizedBox(height: 6),
            Text(tr('بطاقة في محفظة جوالك تعرض عدد الطلبات التي تنتظرك، ويصلك منها إشعار على شاشة القفل حين يصل طلب جديد.'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 10),
            Text(tr('تُشعرني بـ'), style: const TextStyle(fontWeight: FontWeight.w600)),
            for (final a in available)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _chosen.contains('${a['key']}'),
                title: Text('${a['name']}'),
                onChanged: _busy ? null : (v) => setState(() => v == true ? _chosen.add('${a['key']}') : _chosen.remove('${a['key']}')),
              ),
            Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton(onPressed: _busy ? null : _save, child: Text(tr('حفظ')))),
            if (apple != null || google != null) const SizedBox(height: 10),
            if (apple != null)
              FilledButton.icon(key: const Key('wallet-apple'), onPressed: () => _open(apple), icon: const Icon(Icons.apple), label: Text(tr('أضف إلى Apple Wallet'))),
            if (apple != null && google != null) const SizedBox(height: 8),
            if (google != null)
              FilledButton.icon(key: const Key('wallet-google'), onPressed: () => _open(google), icon: const Icon(Icons.account_balance_wallet_rounded), label: Text(tr('أضف إلى Google Wallet'))),
          ]),
        ),
      ),
    );
  }
}
