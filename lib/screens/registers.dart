import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

/// أول شاشة بعد الدخول: الطلب يروح لصندوق محدد (فرعه = الأسعار، ومعرضه = الرصيد)
class RegistersScreen extends StatelessWidget {
  const RegistersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('اختر الصندوق'),
        // المالك والمدير جاءا من لوحة التاجر: رجوع إليها (TAS-3384)
        leading: app.hasDashboard ? BackButton(onPressed: () => app.setSellMode(false)) : null,
        actions: [IconButton(tooltip: 'تسجيل الخروج', onPressed: app.logout, icon: const Icon(Icons.logout_rounded))],
      ),
      body: RegisterList(onPick: app.selectRegister),
    );
  }
}

/// تفتح من شريط البيع لتغيير الصندوق
Future<void> pickRegister(BuildContext context) async {
  final app = context.read<AppState>();
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .6,
      maxChildSize: .9,
      builder: (ctx, scroll) => RegisterList(
        scroll: scroll,
        header: true,
        onPick: (r) {
          if (app.cart.isNotEmpty && app.register?.id != r.id) toast(context, 'تغيّر الصندوق، فتم تفريغ السلة.');
          app.selectRegister(r);
          Navigator.pop(ctx);
        },
      ),
    ),
  );
}

class RegisterList extends StatefulWidget {
  const RegisterList({super.key, required this.onPick, this.scroll, this.header = false});

  final void Function(Register) onPick;
  final ScrollController? scroll;
  final bool header;

  @override
  State<RegisterList> createState() => _RegisterListState();
}

class _RegisterListState extends State<RegisterList> {
  String? _error;
  bool _loading = false;

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await context.read<AppState>().loadRegisters();
    } on ApiException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = Theme.of(context).colorScheme;
    final byBranch = <String, List<Register>>{};
    for (final r in app.registers) {
      byBranch.putIfAbsent('${r.branch.code} · ${r.branch.name}', () => []).add(r);
    }

    if (app.registers.isEmpty) {
      return EmptyState(
        icon: Icons.point_of_sale_rounded,
        title: _error ?? 'لا يوجد صندوق متاح لك',
        subtitle: 'اطلب من المدير ربطك بفرع فيه صندوق نشط.',
        action: OutlinedButton.icon(onPressed: _loading ? null : _reload, icon: const Icon(Icons.refresh_rounded), label: const Text('تحديث')),
      );
    }

    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        controller: widget.scroll,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          if (widget.header)
            const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('تغيير الصندوق', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
          Text('${app.user?.establishment ?? ''} — الأسعار والرصيد حسب فرع الصندوق ومعرضه.', style: TextStyle(color: c.onSurfaceVariant, height: 1.6)),
          for (final entry in byBranch.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 18, bottom: 8),
              child: Text(entry.key, style: TextStyle(fontWeight: FontWeight.w700, color: c.onSurfaceVariant)),
            ),
            for (final r in entry.value)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _RegisterTile(r, selected: app.register?.id == r.id, onTap: () => widget.onPick(r)),
              ),
          ],
        ],
      ),
    );
  }
}

class _RegisterTile extends StatelessWidget {
  const _RegisterTile(this.r, {required this.selected, required this.onTap});

  final Register r;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: selected ? c.primary : c.outline, width: selected ? 1.6 : 1)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(color: selected ? c.primary : c.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
              child: Icon(Icons.point_of_sale_rounded, color: selected ? c.onPrimary : c.onSurface),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text([r.code, if (r.location != null) r.location].join(' · '), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
              ]),
            ),
            _OpenBadge(r.isOpen),
          ]),
        ),
      ),
    );
  }
}

class _OpenBadge extends StatelessWidget {
  const _OpenBadge(this.open);

  final bool open;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: open ? c.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: open ? c.primary : c.outline),
      ),
      child: Text(open ? 'مفتوح' : 'مغلق', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: open ? c.onPrimary : c.onSurfaceVariant)),
    );
  }
}
