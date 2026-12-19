import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'deliveries.dart';
import 'home.dart';
import 'purchase_requests.dart';
import 'requests.dart';
import 'transfer_requests.dart';
import '../l10n.dart';

/// فتح الطلب المرتبط بالإشعار (طلب فاتورة → التفاصيل، طلب شراء → القائمة)
void openNoteTarget(BuildContext context, StaffNote n) {
  // «الطلب جاهز» من المطبخ وطلبات الضيوف من رمز QR الطاولة: تبويب الطاولات (رقمه 4) بعد إغلاق ما فوقه
  if (n.refType == 'restaurant_order' || n.refType == 'table_request') {
    Navigator.of(context).popUntil((r) => r.isFirst);
    HomeShell.goTo(context, 4);
    return;
  }
  final page = switch (n.refType) {
    'invoice_request' when n.refKey != null && n.refKey!.isNotEmpty => RequestDetailScreen(requestKey: n.refKey!),
    'purchase_request' => const PurchaseRequestsScreen(),
    'transfer_request' => const TransferRequestsScreen(),
    'online_order' => const DeliveriesScreen(),
    _ => null,
  };
  if (page != null) Navigator.push(context, MaterialPageRoute(builder: (_) => page));
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<StaffNote> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    try {
      final r = await app.api.notifications();
      setState(() {
        _items = (r['data'] as List).map((j) => StaffNote.fromJson(j as Map<String, dynamic>)).toList();
        _error = null;
      });
      app.setUnread((r['unread_count'] as num?)?.toInt() ?? 0);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(StaffNote n) async {
    final app = context.read<AppState>();
    if (!n.read) {
      setState(() => n.read = true);
      try {
        app.setUnread(await app.api.readNotification(n.id));
      } on ApiException catch (_) {}
    }
    if (mounted) openNoteTarget(context, n);
  }

  Future<void> _readAll() async {
    final app = context.read<AppState>();
    try {
      await app.api.readAllNotifications();
      setState(() {
        for (final n in _items) {
          n.read = true;
        }
      });
      app.setUnread(0);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasUnread = _items.any((n) => !n.read);
    return Scaffold(
      appBar: AppBar(title: Text(tr('الإشعارات')), actions: [
        if (hasUnread) TextButton(onPressed: _readAll, child: Text(tr('تعليم الكل كمقروء'))),
        const SizedBox(width: 4),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _error != null
                  ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)])
                  : _items.isEmpty
                      ? ListView(children: [
                          EmptyState(
                            icon: Icons.notifications_none_rounded,
                            title: tr('لا توجد إشعارات'),
                            subtitle: tr('تصلك هنا نتائج طلباتك: تحصيل الفواتير، واعتماد طلبات الشراء، وصرف طلبات التحويل، والرفض وسببه، وجاهزية طلبات المطبخ.'),
                          ),
                        ])
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                          itemCount: _items.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, i) => _NoteTile(_items[i], onTap: () => _open(_items[i])),
                        ),
            ),
    );
  }
}

class _NoteTile extends StatelessWidget {
  const _NoteTile(this.n, {required this.onTap});

  final StaffNote n;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final (icon, color) = switch (n.tone) {
      'bad' => (Icons.cancel_rounded, c.error),
      'good' => (n.kind.endsWith('ordered') ? Icons.local_shipping_rounded : Icons.check_circle_rounded, c.primary),
      _ => (Icons.notifications_rounded, c.onSurfaceVariant),
    };
    return Card(
      clipBehavior: Clip.antiAlias,
      color: n.read ? null : c.surfaceContainerHigh,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(n.title, style: TextStyle(fontWeight: n.read ? FontWeight.w600 : FontWeight.w800))),
                  if (!n.read) Container(width: 8, height: 8, decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle)),
                ]),
                const SizedBox(height: 4),
                Text(n.body, style: TextStyle(color: c.onSurfaceVariant, height: 1.5)),
                const SizedBox(height: 6),
                Text(dateTime(n.createdAt), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// جرس بعدد غير المقروء — يفتح شاشة الإشعارات
class NotesBell extends StatelessWidget {
  const NotesBell({super.key});

  @override
  Widget build(BuildContext context) {
    final n = context.select<AppState, int>((a) => a.unread);
    return IconButton(
      tooltip: tr('الإشعارات'),
      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen())),
      icon: Badge(isLabelVisible: n > 0, label: Text('$n'), child: Icon(n > 0 ? Icons.notifications_active_rounded : Icons.notifications_none_rounded)),
    );
  }
}
