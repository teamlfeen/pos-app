import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../adaptive.dart';
import '../l10n.dart';
import '../order_alarm.dart';
import '../state.dart';
import '../widgets.dart';
import 'attendance_card.dart';
import 'collections.dart';
import 'customers.dart';
import 'courier.dart';
import 'deliveries.dart';
import 'gift_card.dart';
import 'notifications.dart';
import 'purchase_requests.dart';
import 'transfer_requests.dart';
import 'work_orders.dart';
import 'registers.dart';
import 'sessions.dart';
import 'pos_invoices.dart';
import 'printer_settings.dart';
import 'second_screen.dart';
import 'staff_wallet_card.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final u = app.user!;
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('حسابي'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: c.primary,
                foregroundColor: c.onPrimary,
                child: Text(u.name.characters.first, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(u.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  Text(u.email, textDirection: TextDirection.ltr, style: TextStyle(color: c.onSurfaceVariant)),
                  const SizedBox(height: 4),
                  Text('${u.role} · ${u.establishment}', style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
                ]),
              ),
            ]),
          ),
        ),
        // المالك والمدير في شاشة البيع: العودة إلى لوحة التاجر (TAS-3384)
        if (app.hasDashboard) ...[
          const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.space_dashboard_outlined),
              title: Text(tr('لوحة التاجر')),
              subtitle: Text(tr('الأرقام والمبيعات والمخزون وقائمة الموقع كاملة')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => app.setSellMode(false),
            ),
          ),
        ],
        const SizedBox(height: 12),
        const AttendanceCard(),
        const SizedBox(height: 12),
        const StaffWalletCard(),
        OrderAlarmCard(alarm: app.alarm),
        if (u.can('sell') || u.can('quote') || u.can('manage-cash') || u.can('collect')) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: Text(tr('حسابات العملاء')),
              subtitle: Text(tr('الرصيد والمتأخرات والفواتير المفتوحة، وإرسال الكشف أو التذكير')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CustomersScreen())),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (u.can('purchase') || u.can('request-purchase') || u.can('manage-cash')) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.local_shipping_outlined),
              title: Text(tr('حسابات الموردين')),
              subtitle: Text(tr('المستحق لكل مورد وأعماره وفواتير المشتريات المفتوحة')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CustomersScreen(suppliers: true))),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (u.can('collect')) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.payments_outlined),
              title: Text(tr('تحصيلاتي')),
              subtitle: Text(tr('تحصيلات اليوم والنقد اللي في عهدتك وحالة كل سند')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyCollectionsScreen())),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (u.courier && (u.can('deliver') || u.can('stock'))) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.local_shipping_outlined),
              title: Text(tr('الشحنات')),
              subtitle: Text(tr('جولتي، والمسح في المحطة، وكشوف التحميل')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CourierScreen())),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (u.can('deliver')) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.delivery_dining_outlined),
              title: Text(tr('توصيلاتي')),
              subtitle: Text(tr('طلبات المتجر المعيّنة لك، التسليم والتحصيل والعهدة')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DeliveriesScreen())),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: Badge(
              isLabelVisible: context.select<AppState, int>((a) => a.unread) > 0,
              label: Text('${context.select<AppState, int>((a) => a.unread)}'),
              child: const Icon(Icons.notifications_none_rounded),
            ),
            title: Text(tr('الإشعارات')),
            subtitle: Text(tr('نتيجة طلبات الفواتير والشراء')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen())),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.card_giftcard_rounded),
            title: Text(tr('رصيد بطاقة هدية')),
            subtitle: Text(tr('امسح أو اكتب رقم البطاقة وشوف رصيدها وصلاحيتها')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => showGiftCardCheck(context),
          ),
        ),
        const SizedBox(height: 12),
        if (u.workOrders && !u.intakeOnly) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.assignment_outlined),
              title: Text(tr('استلام السيارات والأجهزة')),
              subtitle: Text(tr('الفحص والصور وتوقيع العميل، وتقرير الفحص له')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MasterDetail(master: WorkOrdersScreen(), icon: Icons.directions_car_filled_outlined, hint: 'اختر أمر شغل لعرض الفحص والصور والتوقيع.'))),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (u.can('request-purchase') || u.can('stock')) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.swap_horiz_rounded),
              title: Text(tr('طلبات تحويل المخزون')),
              subtitle: Text(tr('اطلب أصناف لفرعك من المستودع أو فرع ثاني')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TransferRequestsScreen())),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (u.can('request-purchase')) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(tr('طلبات الشراء')),
              subtitle: Text(tr('اطلب الأصناف اللي نقصت في فرعك وتابع اعتمادها')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchaseRequestsScreen())),
            ),
          ),
          const SizedBox(height: 12),
        ],
        // موظف الاستقبال يعمل بلا صندوق
        if (!u.intakeOnly || (app.printer.sunmi != null && !kIsWeb))
          Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            if (!u.intakeOnly)
              ListTile(
                leading: const Icon(Icons.point_of_sale_rounded),
                title: Text(tr('الصندوق الحالي')),
                subtitle: Text('${app.register?.name ?? '—'} · ${app.register?.branch.name ?? ''}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => pickRegister(context),
              ),
            if (app.canSell) ...[
              const Divider(),
              ListTile(
                leading: const Icon(Icons.receipt_long_rounded),
                title: Text(tr('الوردية والفواتير')),
                subtitle: Text(app.register?.isOpen ?? false ? tr('فواتير الوردية، وإعادة الطباعة، وإغلاق الوردية') : tr('الوردية مغلقة · افتحها للبيع من الجهاز')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PosInvoicesScreen())),
              ),
            ],
            if (app.printer.sunmi != null && !kIsWeb) ...[
              if (!u.intakeOnly) const Divider(),
              ListTile(
                leading: const Icon(Icons.print_rounded),
                title: Text(tr('الطابعة')),
                subtitle: Text(!app.printer.available ? tr('لم يُعثر على طابعة · افتح للفحص') : app.printer.target.isNetwork && app.printer.enabled ? trf('طابعة الشبكة «:name»', {'name': app.printer.target.name}) : app.printer.target.kind == 'bluetooth' && app.printer.enabled ? trf('طابعة البلوتوث «:name»', {'name': app.printer.target.name}) : app.printer.enabled ? (app.printer.autoPrint ? tr('مفعّلة · تطبع بعد كل بيع') : tr('مفعّلة · الطباعة يدويًا')) : tr('موقوفة')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PrinterSettingsScreen())),
              ),
            ],
            // جهاز كاشير بشاشتين (BUG-4064): شاشة العميل على الشاشة الأمامية
            if (!kIsWeb) const SecondScreenTile(divider: true),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.store_mall_directory_outlined),
              title: Text(tr('فروعي')),
              subtitle: Text(u.branches.map((b) => b.name).join(tr('، '))),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.verified_user_outlined),
              title: Text(tr('الصلاحيات')),
              subtitle: Text([
                if (u.can('request-invoice')) tr('طلب فاتورة'),
                if (u.can('discount')) tr('الخصم'),
                if (u.can('sell')) tr('البيع'),
                if (u.can('request-purchase')) tr('طلب شراء'),
              ].join(' · ').ifEmpty(tr('عرض فقط'))),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.devices_rounded),
              title: Text(tr('الأجهزة المتصلة')),
              subtitle: Text(tr('الأجهزة التي دخلت منها حسابك في التطبيق')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SessionsScreen())),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr('المظهر'), style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), label: Text(tr('فاتح'))),
                  ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), label: Text(tr('داكن'))),
                  ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_outlined), label: Text(tr('النظام'))),
                ],
                selected: {app.themeMode},
                onSelectionChanged: (s) => app.setTheme(s.first),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            ListTile(
              leading: Icon(Icons.logout_rounded, color: c.error),
              title: Text(tr('تسجيل الخروج'), style: TextStyle(color: c.error, fontWeight: FontWeight.w700)),
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(tr('تسجيل الخروج؟')),
                    content: Text(app.cart.isEmpty ? tr('سيتم إلغاء جلسة هذا الجهاز.') : trf('في السلة :n أصناف لم تُرسل وستُحذف.', {'n': app.cartCount})),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))),
                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('خروج'))),
                    ],
                  ),
                );
                if (ok == true) app.logout();
              },
            ),
          ]),
        ),
        const SizedBox(height: 18),
        const Center(child: BrandMark(size: 28)),
        const SizedBox(height: 6),
        Center(child: Text('لفين plus | LFEEN Plus $kAppVersion', style: TextStyle(color: c.onSurfaceVariant, fontSize: 12))),
      ]),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
