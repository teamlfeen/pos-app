import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../adaptive.dart';
import '../api.dart';
import '../l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

/// موظف الاستقبال (TAS-3285، TAS-3286): يستقبل السيارة أو الجهاز في المركز ويفتح أمر الشغل من الجوال،
/// ويعبّئ الفحص حسب النوع (العداد والوقود للسيارة، والرقم التسلسلي/IMEI ورمز القفل للجهاز، وقائمة الفحص والأضرار على الرسمة)،
/// ويصوّر كل جهة، ويأخذ توقيع العميل، ويرسل له تقرير الفحص. موظف الاستقبال وحده (صلاحية intake) لا يرى الأسعار ولا الحالة ولا الفاتورة.

/// بيانات النموذج من الخادم (بنود الفحص والمناظر والوقود…) تُحمَّل مرة واحدة
Map<String, dynamic>? _metaCache;

Future<Map<String, dynamic>> _meta(BuildContext context) async => _metaCache ??= await context.read<AppState>().api.workOrderMeta();

List<Map<String, dynamic>> _list(dynamic v) => ((v ?? []) as List).cast<Map<String, dynamic>>();

/// نوع الاستلام الافتراضي للمنشأة: الجهاز لمراكز الأجهزة، والسيارة لغيرها
String _defaultKind(Map<String, dynamic> m) => m['default_kind'] == 'device' ? 'device' : 'vehicle';

/// نموذج الاستلام لنوع (قائمة الفحص والمناظر والملحقات والتسميات) من meta.by_kind، فوق بيانات meta العامة.
/// خادم أقدم بلا by_kind: قائمة السيارة في الجذر
Map<String, dynamic> kindMeta(Map<String, dynamic> m, String? kind) {
  final k = kind == 'device' ? 'device' : 'vehicle';
  final byKind = m['by_kind'];
  final own = byKind is Map && byKind[k] is Map
      ? (byKind[k] as Map).cast<String, dynamic>()
      : <String, dynamic>{
          'checks': k == 'vehicle' ? m['checks'] : <dynamic>[],
          'views': k == 'vehicle' ? m['views'] : <dynamic>[],
          'accessories': m['accessories']?[k] ?? <dynamic>[],
          'item_label': k == 'vehicle' ? tr('المركبة') : tr('الجهاز'),
          'identifier_label': k == 'vehicle' ? tr('رقم اللوحة') : tr('الرقم التسلسلي / IMEI'),
          'odometer': k == 'vehicle',
          'fuel': k == 'vehicle',
          'passcode': k == 'device',
        };
  return {...m, ...own, 'kind': k};
}

/// أيقونة ما استُلم
IconData kindIcon(String? kind) => kind == 'device' ? Icons.smartphone_outlined : Icons.directions_car_filled_outlined;

/// جهات التصوير حسب النوع
const _sidesByKind = {
  'vehicle': ['الأمام', 'الخلف', 'الجهة اليمنى', 'الجهة اليسرى', 'المقصورة', 'لوحة العدادات', 'المحرك', 'أخرى'],
  'device': ['الشاشة', 'الخلف', 'الأطراف', 'منفذ الشحن', 'الكاميرا', 'الملحقات', 'أخرى'],
};

/// قائمة أوامر الشغل: المفتوحة والجاهزة والمسلّمة، والبحث باللوحة أو الاسم أو الجوال
class WorkOrdersScreen extends StatefulWidget {
  const WorkOrdersScreen({super.key});

  @override
  State<WorkOrdersScreen> createState() => _WorkOrdersScreenState();
}

class _WorkOrdersScreenState extends State<WorkOrdersScreen> {
  String _status = 'open';
  final _q = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  /// نوع المركز من الخادم: vehicle أو device، وغيرهما (عام) يستقبل النوعين
  String? _kind;

  @override
  void initState() {
    super.initState();
    _load();
    _meta(context).then((m) {
      if (mounted) setState(() => _kind = '${m['default_kind'] ?? ''}');
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = _items.isEmpty);
    try {
      final r = await context.read<AppState>().api.workOrders(status: _status, q: _q.text.trim());
      setState(() {
        _items = _list(r['data']);
        _error = null;
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _new() async {
    final created = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(builder: (_) => const IntakeScreen()));
    if (created == null || !mounted) return;
    toast(context, trf('فُتح أمر الشغل :n', {'n': '${created['number']}'}));
    _load();
    await MasterDetail.open(context, WorkOrderScreen(created['key']), id: created['key']);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final device = _kind == 'device';
    final vehicle = _kind == 'vehicle';
    final newLabel = device ? tr('استلام جهاز') : (vehicle ? tr('استلام سيارة') : tr('استلام جديد'));
    return Scaffold(
      appBar: AppBar(title: Text(device ? tr('استلام الأجهزة') : (vehicle ? tr('استلام السيارات') : tr('الاستلام')))),
      floatingActionButton: FloatingActionButton.extended(onPressed: _new, icon: const Icon(Icons.add_rounded), label: Text(newLabel)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _q,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _load(),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: device ? tr('رقم الأمر أو الرقم التسلسلي أو اسم العميل أو جواله') : (vehicle ? tr('رقم الأمر أو اللوحة أو اسم العميل أو جواله') : tr('رقم الأمر أو اللوحة أو الرقم التسلسلي أو العميل')),
                suffixIcon: _q.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          setState(_q.clear);
                          _load();
                        },
                      ),
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'open', label: Text(tr('المفتوحة'))),
                ButtonSegment(value: 'ready', label: Text(tr('جاهزة للتسليم'))),
                ButtonSegment(value: 'delivered', label: Text(tr('المسلّمة'))),
              ],
              selected: {_status},
              showSelectedIcon: false,
              onSelectionChanged: (s) {
                setState(() => _status = s.first);
                _load();
              },
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: _error != null
                        ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)])
                        : _items.isEmpty
                        ? ListView(
                            children: [
                              EmptyState(
                                icon: _kind == 'device' || _kind == 'vehicle' ? kindIcon(_kind) : Icons.assignment_outlined,
                                title: tr('لا توجد أوامر هنا'),
                                subtitle: device
                                    ? tr('استلم الجهاز: بياناته ورقمه التسلسلي وقائمة الفحص والأضرار والصور، ثم توقيع العميل.')
                                    : vehicle
                                    ? tr('استلم السيارة: بياناتها وقائمة الفحص والأضرار والصور، ثم توقيع العميل.')
                                    : tr('استلم السيارة أو الجهاز: بياناته وقائمة الفحص والأضرار والصور، ثم توقيع العميل.'),
                                action: FilledButton.icon(onPressed: _new, icon: const Icon(Icons.add_rounded), label: Text(newLabel)),
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                            itemCount: _items.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final o = _items[i];
                              return Card(
                                clipBehavior: Clip.antiAlias,
                                child: ListTile(
                                  selected: MasterDetail.selectedOf(context) == o['key'],
                                  selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
                                  leading: Icon(kindIcon(o['kind'])),
                                  title: Text('${o['item']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                                  subtitle: Text(
                                    [o['number'], if ((o['identifier'] ?? '').toString().isNotEmpty) o['identifier'], o['customer']?['name']].whereType<Object>().join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: _StatusChip(o['status_label'] ?? ''),
                                  onTap: () async {
                                    await MasterDetail.open(context, WorkOrderScreen(o['key']), id: o['key']);
                                    if (mounted) _load();
                                  },
                                ),
                              );
                            },
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outline),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
  );
}

/// صفحة الأمر: الحالة، وملخص الاستلام، والصور لكل جهة، والتوقيع، والإرسال للعميل، وطلب الفاتورة
class WorkOrderScreen extends StatefulWidget {
  const WorkOrderScreen(this.orderKey, {super.key});
  final String orderKey;

  @override
  State<WorkOrderScreen> createState() => _WorkOrderScreenState();
}

class _WorkOrderScreenState extends State<WorkOrderScreen> {
  Map<String, dynamic>? _o;
  Map<String, dynamic>? _m;
  String? _error;
  bool _busy = false;

  Api get _api => context.read<AppState>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final m = await _meta(context);
      final o = await _api.workOrder(widget.orderKey);
      setState(() {
        _m = m;
        _o = o;
        _error = null;
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _run(Future<Map<String, dynamic>> Function() f, [String? done]) async {
    setState(() => _busy = true);
    try {
      final o = await f();
      if (!mounted) return;
      if (o.containsKey('key')) setState(() => _o = {...?_o, ...o});
      if (done != null) toast(context, done);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _photo() async {
    final side = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ListTile(
              title: Text(tr('صوّر أي جهة؟'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            for (final s in _sidesByKind[_o?['kind'] == 'device' ? 'device' : 'vehicle']!)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 16),
                child: ActionChip(label: Text(tr(s)), onPressed: () => Navigator.pop(c, s)),
              ),
            const SizedBox(height: 72, width: double.infinity),
          ],
        ),
      ),
    );
    if (side == null || !mounted) return;
    final shot = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
    if (shot == null || !mounted) return;
    final bytes = await shot.readAsBytes();
    await _run(() async {
      await _api.uploadWorkOrderPhoto(widget.orderKey, bytes, shot.name, caption: side);
      return _api.workOrder(widget.orderKey);
    }, trf('أُضيفت صورة :side', {'side': tr(side)}));
  }

  Future<void> _sign() async {
    final res = await Navigator.push<(String, String)>(context, MaterialPageRoute(builder: (_) => SignatureScreen(name: '${_o?['customer']?['name'] ?? ''}')));
    if (res == null) return;
    await _run(() => _api.signWorkOrder(widget.orderKey, res.$1, res.$2), tr('سُجّل توقيع العميل'));
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      final s = await _api.shareWorkOrder(widget.orderKey);
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.chat_outlined),
                title: Text(tr('إرسال عبر واتساب')),
                subtitle: Text('${_o?['customer']?['phone'] ?? tr('اختر الرقم في واتساب')}'),
                onTap: () => launchUrl(Uri.parse('${s['whatsapp_url']}'), mode: LaunchMode.externalApplication),
              ),
              ListTile(
                leading: const Icon(Icons.picture_as_pdf_outlined),
                title: Text(tr('فتح التقرير PDF')),
                onTap: () => launchUrl(Uri.parse('${s['pdf_url']}'), mode: LaunchMode.externalApplication),
              ),
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: Text(tr('نسخ الرابط')),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: '${s['url']}'));
                  Navigator.pop(c);
                  toast(context, tr('نُسخ رابط التقرير'));
                },
              ),
            ],
          ),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _invoice() async {
    final regs = _list(_o?['registers']);
    if (regs.isEmpty) return toast(context, tr('لا يوجد صندوق فعّال في فرع الأمر.'));
    final reg = regs.length == 1
        ? regs.first
        : await showModalBottomSheet<Map<String, dynamic>>(
            context: context,
            showDragHandle: true,
            builder: (c) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    title: Text(tr('أرسل الفاتورة إلى أي صندوق؟'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  for (final r in regs) ListTile(leading: const Icon(Icons.point_of_sale_rounded), title: Text('${r['name']}'), onTap: () => Navigator.pop(c, r)),
                ],
              ),
            ),
          );
    if (reg == null) return;
    await _run(() => _api.workOrderInvoice(widget.orderKey, reg['id']), trf('أُرسل طلب الفاتورة إلى :name', {'name': '${reg['name']}'}));
  }

  Future<void> _edit() async {
    final o = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(builder: (_) => IntakeScreen(order: _o)));
    if (o != null && mounted) setState(() => _o = o);
  }

  @override
  Widget build(BuildContext context) {
    final o = _o;
    final m = _m;
    if (o == null || m == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _error != null ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)]) : const Center(child: CircularProgressIndicator()),
      );
    }
    final intake = (o['intake'] ?? <String, dynamic>{}) as Map<String, dynamic>;
    final km = kindMeta(m, o['kind']);
    final device = km['kind'] == 'device';
    final photos = _list(o['photos']);
    final statuses = {for (final s in _list(m['statuses'])) s['key']: s['label']};
    final next = ((o['next'] ?? []) as List).cast<String>().where((s) => s != 'cancelled').toList();
    final open = !['delivered', 'cancelled'].contains(o['status']);
    final req = o['invoice_request'];
    return Scaffold(
      appBar: AppBar(
        title: Text('${o['number']}'),
        actions: [if (open) IconButton(tooltip: tr('تعديل بيانات الاستلام'), onPressed: _busy ? null : _edit, icon: const Icon(Icons.edit_outlined))],
        bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('${o['item']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        ),
                        _StatusChip('${o['status_label']}'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if ((o['identifier'] ?? '').toString().isNotEmpty) InfoRow('${km['identifier_label']}', '${o['identifier']}'),
                    InfoRow(tr('العميل'), [o['customer']?['name'], o['customer']?['phone']].whereType<Object>().join(' · ')),
                    if (intake['odometer'] != null) InfoRow(tr('العداد'), trf(':v كم', {'v': NumberFormat.decimalPattern().format(intake['odometer'])})),
                    if (intake['fuel'] != null) InfoRow(tr('الوقود'), '${(m['fuel'] as List)[intake['fuel']]}'),
                    if ((intake['passcode'] ?? '').toString().isNotEmpty) InfoRow(tr('رمز القفل'), '${intake['passcode']}'),
                    InfoRow(tr('المطلوب'), '${o['problem']}'),
                    if (open && next.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final s in next)
                            OutlinedButton(onPressed: _busy ? null : () => _run(() => _api.workOrderStatus(widget.orderKey, s), trf('صار الأمر «:status»', {'status': '${statuses[s]}'})), child: Text('${statuses[s]}')),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _Section(
              title: tr('قائمة الفحص'),
              action: open ? TextButton(onPressed: _edit, child: Text(tr('تعديل'))) : null,
              child: _ChecksSummary(meta: km, checks: (intake['checks'] ?? <String, dynamic>{}) as Map<String, dynamic>),
            ),
            if (((intake['damage'] ?? []) as List).isNotEmpty) ...[
              const SizedBox(height: 12),
              _Section(
                title: tr('الخدوش والأضرار'),
                child: CarDiagram(meta: km, damage: _list(intake['damage'])),
              ),
            ],
            const SizedBox(height: 12),
            _Section(
              title: trf('صور الاستلام (:n/:max)', {'n': photos.length, 'max': '${m['max_photos']}'}),
              action: open ? FilledButton.tonalIcon(onPressed: _busy ? null : _photo, icon: const Icon(Icons.photo_camera_outlined), label: Text(tr('تصوير'))) : null,
              child: photos.isEmpty
                  ? Text(device ? tr('صوّر الجهاز من كل جهة: الشاشة والخلف والأطراف ومنفذ الشحن والملحقات.') : tr('صوّر السيارة من كل جهة: الأمام والخلف والجانبين والمقصورة والعداد.'))
                  : GridView.count(
                      crossAxisCount: 3,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6,
                      children: [
                        for (final p in photos)
                          GestureDetector(
                            onLongPress: !open
                                ? null
                                : () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (c) => AlertDialog(
                                        content: Text(trf('حذف صورة «:caption»؟', {'caption': tr('${p['caption'] ?? ''}')})),
                                        actions: [
                                          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('إلغاء'))),
                                          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('حذف'))),
                                        ],
                                      ),
                                    );
                                    if (ok == true) await _run(() => _api.deleteWorkOrderPhoto(widget.orderKey, p['key']), tr('حُذفت الصورة'));
                                  },
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.network(
                                    '${p['url']}',
                                    headers: _api.authHeaders,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black12),
                                  ),
                                  if ((p['caption'] ?? '').toString().isNotEmpty)
                                    Align(
                                      alignment: Alignment.bottomCenter,
                                      child: Container(
                                        width: double.infinity,
                                        color: Colors.black54,
                                        padding: const EdgeInsets.symmetric(vertical: 2),
                                        child: Text(
                                          tr('${p['caption']}'),
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(color: Colors.white, fontSize: 11),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 12),
            _Section(
              title: tr('توقيع العميل'),
              action: o['approved'] == true && open
                  ? TextButton(onPressed: _busy ? null : () => _run(() => _api.unsignWorkOrder(widget.orderKey), tr('أُلغي التوقيع')), child: Text(tr('إلغاء التوقيع')))
                  : null,
              child: o['approved'] == true
                  ? Row(
                      children: [
                        const Icon(Icons.verified_outlined),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            trf('وقّع :name على حالة الاستلام', {'name': '${o['approved_name']}'}) +
                                (o['approved_at'] != null ? trf(' في :time', {'time': DateFormat('yyyy-MM-dd HH:mm').format(DateTime.parse(o['approved_at']).toLocal())}) : ''),
                          ),
                        ),
                      ],
                    )
                  : FilledButton.icon(onPressed: _busy ? null : _sign, icon: const Icon(Icons.draw_outlined), label: Text(tr('توقيع العميل على حالة الاستلام'))),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: _busy ? null : _share, icon: const Icon(Icons.send_outlined), label: Text(tr('إرسال تقرير الفحص للعميل'))),
            const SizedBox(height: 12),
            if (req != null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: Text(trf('طلب الفاتورة :n', {'n': '${req['number']}'})),
                  subtitle: Text(req['status'] == 'accepted' ? tr('صدرت الفاتورة') : tr('بانتظار التحصيل في الصندوق')),
                ),
              )
            else if (open && o['can']?['invoice'] != false && ((o['total'] ?? 0) as num) > 0)
              OutlinedButton.icon(
                onPressed: _busy ? null : _invoice,
                icon: const Icon(Icons.point_of_sale_rounded),
                label: Text(trf('إرسال الفاتورة للصندوق (:v ر.س)', {'v': NumberFormat('#,##0.00').format(o['total'])})),
              ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.action});
  final String title;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              ?action,
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    ),
  );
}

class _ChecksSummary extends StatelessWidget {
  const _ChecksSummary({required this.meta, required this.checks});
  final Map<String, dynamic> meta;
  final Map<String, dynamic> checks;

  @override
  Widget build(BuildContext context) {
    if (checks.isEmpty) return Text(tr('لم تُعبّأ قائمة الفحص بعد.'));
    final states = {for (final s in _list(meta['check_states'])) s['key']: s['label']};
    return Column(
      children: [
        for (final c in _list(meta['checks']))
          if (checks[c['key']] case final Map v)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(switch (v['s']) {
                    'ok' => Icons.check_circle_outline,
                    'attention' => Icons.error_outline,
                    _ => Icons.cancel_outlined,
                  }, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${c['label']}${(v['note'] ?? '').toString().isNotEmpty ? ' — ${v['note']}' : ''}')),
                  const SizedBox(width: 12),
                  Text('${states[v['s']]}', style: TextStyle(fontWeight: v['s'] == 'ok' ? FontWeight.w400 : FontWeight.w700)),
                ],
              ),
            ),
      ],
    );
  }
}

/// رسمة السيارة أو الجهاز بمناظرها من الخادم (meta من kindMeta) (مسارات SVG)، ونقاط الضرر مرقّمة عليها. onTap يضيف نقطة (x وy نسبة مئوية من المنظر)
class CarDiagram extends StatelessWidget {
  const CarDiagram({super.key, required this.meta, required this.damage, this.onTap});
  final Map<String, dynamic> meta;
  final List<Map<String, dynamic>> damage;
  final void Function(String view, double x, double y)? onTap;

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    final hex = '#${(ink.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 2,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [
        for (final v in _list(meta['views']))
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${v['label']}', style: const TextStyle(fontSize: 11)),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="${v['view_box']}"><g fill="none" stroke="$hex" stroke-width="1.6" stroke-linejoin="round">${v['svg']}</g></svg>';
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: onTap == null ? null : (d) => onTap!(v['key'], (d.localPosition.dx / box.maxWidth * 100).clamp(0, 100), (d.localPosition.dy / box.maxHeight * 100).clamp(0, 100)),
                        child: Stack(
                          children: [
                            Positioned.fill(child: SvgPicture.string(svg, fit: BoxFit.fill)),
                            for (final (i, d) in damage.indexed)
                              if (d['v'] == v['key'])
                                Positioned(
                                  left: (d['x'] as num) / 100 * box.maxWidth - 10,
                                  top: (d['y'] as num) / 100 * box.maxHeight - 10,
                                  child: CircleAvatar(
                                    radius: 10,
                                    backgroundColor: ink,
                                    child: Text(
                                      '${i + 1}',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.surface),
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// نموذج الاستلام والفحص: جديد (order = null) أو تعديل
class IntakeScreen extends StatefulWidget {
  const IntakeScreen({super.key, this.order});
  final Map<String, dynamic>? order;

  @override
  State<IntakeScreen> createState() => _IntakeScreenState();
}

class _IntakeScreenState extends State<IntakeScreen> {
  Map<String, dynamic>? _m;
  String? _error;
  bool _saving = false;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _item = TextEditingController();
  final _plate = TextEditingController();
  final _problem = TextEditingController();
  final _odo = TextEditingController();
  final _condition = TextEditingController();
  final _passcode = TextEditingController();
  String? _kind;
  double? _fuel;
  int? _branch;
  final Set<String> _acc = {};
  final Map<String, String> _checks = {};
  final Map<String, TextEditingController> _notes = {};
  List<Map<String, dynamic>> _damage = [];

  bool get _editing => widget.order != null;

  @override
  void initState() {
    super.initState();
    final o = widget.order;
    if (o != null) {
      final i = (o['intake'] ?? <String, dynamic>{}) as Map<String, dynamic>;
      _kind = o['kind'] == 'device' ? 'device' : 'vehicle';
      _item.text = '${o['item'] ?? ''}';
      _plate.text = '${o['identifier'] ?? ''}';
      _problem.text = '${o['problem'] ?? ''}';
      _odo.text = i['odometer']?.toString() ?? '';
      _fuel = (i['fuel'] as num?)?.toDouble();
      _condition.text = '${i['condition'] ?? ''}';
      _passcode.text = '${i['passcode'] ?? ''}';
      _acc.addAll(((i['accessories'] ?? []) as List).map((e) => '$e'));
      ((i['checks'] ?? {}) as Map).forEach((k, v) {
        _checks['$k'] = '${v['s']}';
        _notes['$k'] = TextEditingController(text: '${v['note'] ?? ''}');
      });
      _damage = _list(i['damage']).map((d) => {...d}).toList();
    }
    _load();
  }

  Future<void> _load() async {
    try {
      final m = await _meta(context);
      if (!mounted) return;
      final app = context.read<AppState>();
      setState(() {
        _m = m;
        _kind ??= _defaultKind(m);
        _branch ??= app.register?.branch.id ?? (_list(m['branches']).firstOrNull?['id'] as int?);
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _item, _plate, _problem, _odo, _condition, _passcode, ..._notes.values]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _device => _kind == 'device';

  Map<String, dynamic> get _intake => {
    if (!_device) 'odometer': int.tryParse(_odo.text.trim()),
    if (!_device) 'fuel': _fuel?.round(),
    if (_device) 'passcode': _passcode.text.trim(),
    'accessories': _acc.toList(),
    'condition': _condition.text.trim(),
    'damage': _damage,
    'checks': {
      for (final e in _checks.entries) e.key: {'s': e.value, 'note': _notes[e.key]?.text.trim() ?? ''},
    },
  };

  Future<void> _save() async {
    if (_item.text.trim().isEmpty || _problem.text.trim().isEmpty || (!_editing && _name.text.trim().isEmpty)) {
      return toast(
        context,
        _editing
            ? (_device ? tr('اكتب الجهاز والمطلوب.') : tr('اكتب السيارة والمطلوب.'))
            : (_device ? tr('اكتب اسم العميل والجهاز والمطلوب.') : tr('اكتب اسم العميل والسيارة والمطلوب.')),
      );
    }
    setState(() => _saving = true);
    final api = context.read<AppState>().api;
    try {
      final body = {'item': _item.text.trim(), 'identifier': _plate.text.trim(), 'problem': _problem.text.trim(), 'intake': _intake};
      final o = _editing
          ? await api.updateWorkOrder(widget.order!['key'], body)
          : await api.createWorkOrder({...body, 'branch_id': _branch, 'kind': _kind, 'customer_name': _name.text.trim(), 'customer_phone': _phone.text.trim()});
      if (mounted) Navigator.pop(context, o);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _damageNote(int i) async {
    final c = TextEditingController(text: '${_damage[i]['note'] ?? ''}');
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(trf('النقطة :n', {'n': i + 1})),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 120,
          decoration: InputDecoration(hintText: _device ? tr('شرخ، كسر، انبعاج، أثر سوائل…') : tr('خدش، صدمة، كسر…')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, '\u0000'), child: Text(tr('حذف النقطة'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('حفظ'))),
        ],
      ),
    );
    if (note == null) return;
    setState(() => note == '\u0000' ? _damage.removeAt(i) : _damage[i]['note'] = note);
  }

  @override
  Widget build(BuildContext context) {
    final m = _m;
    if (m == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _error != null ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)]) : const Center(child: CircularProgressIndicator()),
      );
    }
    final km = kindMeta(m, _kind);
    final device = _device;
    final fuel = (m['fuel'] as List).cast<String>();
    final branches = _list(m['branches']);
    final states = _list(m['check_states']);
    final views = {for (final v in _list(km['views'])) v['key']: v['label']};
    return Scaffold(
      appBar: AppBar(title: Text(_editing ? tr('تعديل الاستلام') : (device ? tr('استلام جهاز') : tr('استلام سيارة')))),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded),
            label: Text(_editing ? tr('حفظ') : tr('فتح أمر الشغل')),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (!_editing) ...[
            // نوع ما يُستلم: يغيّر الحقول وقائمة الفحص والرسمة (المركز الذي يستقبل النوعين يختار هنا)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4),
              child: SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'vehicle', icon: Icon(kindIcon('vehicle')), label: Text(tr('سيارة'))),
                  ButtonSegment(value: 'device', icon: Icon(kindIcon('device')), label: Text(tr('جهاز'))),
                ],
                selected: {_kind ?? 'vehicle'},
                showSelectedIcon: false,
                onSelectionChanged: (sel) => setState(() {
                  _kind = sel.first;
                  // ما يخص النوع الآخر لا يُرسل
                  _checks.clear();
                  _damage = [];
                  _acc.clear();
                }),
              ),
            ),
            _Heading(tr('العميل')),
            if (branches.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<int>(
                  initialValue: _branch,
                  decoration: InputDecoration(labelText: tr('الفرع')),
                  items: [for (final b in branches) DropdownMenuItem(value: b['id'] as int, child: Text('${b['name']}'))],
                  onChanged: (v) => setState(() => _branch = v),
                ),
              ),
            TextField(
              controller: _name,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: tr('اسم العميل')),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              textDirection: ui.TextDirection.ltr,
              decoration: InputDecoration(labelText: tr('الجوال'), hintText: '05xxxxxxxx'),
            ),
          ],
          _Heading(device ? tr('الجهاز') : tr('السيارة')),
          TextField(
            controller: _item,
            decoration: InputDecoration(labelText: device ? tr('النوع والطراز') : tr('الشركة والطراز والسنة'), hintText: device ? tr('آيفون 13 برو، لابتوب ديل، غسالة سامسونج') : tr('تويوتا كامري 2020')),
          ),
          const SizedBox(height: 12),
          if (device) ...[
            TextField(
              controller: _plate,
              textDirection: ui.TextDirection.ltr,
              maxLength: 60,
              decoration: InputDecoration(labelText: '${km['identifier_label']}', hintText: '35xxxxxxxxxxxxx', counterText: ''),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passcode,
              textDirection: ui.TextDirection.ltr,
              maxLength: 40,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(labelText: tr('رمز القفل (اختياري)'), helperText: tr('يُستخدم للفحص فقط، ولا يُطبع في الإيصال.'), counterText: ''),
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _plate,
                    decoration: InputDecoration(labelText: '${km['identifier_label']}'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _odo,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(labelText: tr('العداد (كم)')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(trf('مستوى الوقود: :v', {'v': _fuel == null ? '—' : fuel[_fuel!.round()]})),
            Slider(value: _fuel ?? 4, min: 0, max: 8, divisions: 8, label: fuel[(_fuel ?? 4).round()], onChanged: (v) => setState(() => _fuel = v)),
          ],
          const SizedBox(height: 4),
          TextField(
            controller: _problem,
            maxLines: 2,
            decoration: InputDecoration(labelText: tr('المطلوب'), hintText: device ? tr('الشاشة مكسورة، لا يشحن، لا يعمل…') : tr('صوت في الفرامل، صيانة دورية…')),
          ),
          _Heading(tr('الملحقات المستلمة')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in ((km['accessories'] ?? []) as List).cast<String>())
                FilterChip(
                  label: Text(a),
                  selected: _acc.contains(a),
                  // المختار بخلفية داكنة: النص بلون معاكس حتى يظهر
                  labelStyle: TextStyle(color: _acc.contains(a) ? Theme.of(context).colorScheme.onPrimary : null),
                  checkmarkColor: Theme.of(context).colorScheme.onPrimary,
                  onSelected: (on) => setState(() => on ? _acc.add(a) : _acc.remove(a)),
                ),
            ],
          ),
          _Heading(tr('قائمة الفحص')),
          for (final c in _list(km['checks'])) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${c['label']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 4),
            SegmentedButton<String>(
              segments: [
                for (final s in states)
                  ButtonSegment(
                    value: s['key'] as String,
                    label: Text('${s['label']}', style: const TextStyle(fontSize: 12)),
                  ),
              ],
              selected: {?_checks[c['key']]},
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              onSelectionChanged: (sel) => setState(() {
                if (sel.isEmpty) {
                  _checks.remove(c['key']);
                } else {
                  _checks[c['key']] = sel.first;
                  _notes.putIfAbsent(c['key'], TextEditingController.new);
                }
              }),
            ),
            if (_checks[c['key']] != null && _checks[c['key']] != 'ok')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: TextField(
                  controller: _notes[c['key']],
                  maxLength: 120,
                  decoration: InputDecoration(isDense: true, hintText: tr('ما الملاحظة؟'), counterText: ''),
                ),
              ),
          ],
          _Heading(tr('الخدوش والأضرار')),
          Text(tr('اضغط على مكان الخدش أو الضرر في الرسمة لتضيف نقطة مرقّمة، ثم اكتب وصفها.'), style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          CarDiagram(
            meta: km,
            damage: _damage,
            onTap: (v, x, y) async {
              if (_damage.length >= 40) return;
              setState(() => _damage.add({'v': v, 'x': double.parse(x.toStringAsFixed(1)), 'y': double.parse(y.toStringAsFixed(1)), 'note': ''}));
              await _damageNote(_damage.length - 1);
            },
          ),
          for (final (i, d) in _damage.indexed)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(radius: 12, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
              title: Text((d['note'] ?? '').toString().isEmpty ? tr('بلا وصف') : '${d['note']}'),
              subtitle: Text('${views[d['v']]}'),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () => _damageNote(i),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _condition,
            maxLines: 3,
            maxLength: 1000,
            decoration: InputDecoration(labelText: tr('ملاحظات الحالة عند الاستلام')),
          ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 10),
    child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
  );
}

/// توقيع العميل على حالة الاستلام: يكتب اسمه ويوقّع بإصبعه، ويُرسل التوقيع PNG بخلفية بيضاء
class SignatureScreen extends StatefulWidget {
  const SignatureScreen({super.key, this.name = ''});
  final String name;

  @override
  State<SignatureScreen> createState() => _SignatureScreenState();
}

class _SignatureScreenState extends State<SignatureScreen> {
  final List<List<Offset>> _strokes = [];
  late final _name = TextEditingController(text: widget.name);
  Size _size = Size.zero;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    if (_name.text.trim().isEmpty) return toast(context, tr('اكتب اسم من وقّع.'));
    if (_strokes.every((s) => s.length < 2)) return toast(context, tr('اطلب من العميل التوقيع.'));
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.drawRect(Offset.zero & _size, Paint()..color = Colors.white);
    _SignaturePainter(_strokes, Colors.black).paint(canvas, _size);
    final img = await rec.endRecording().toImage(_size.width.round(), _size.height.round());
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    if (png == null || !mounted) return;
    Navigator.pop(context, (_name.text.trim(), 'data:image/png;base64,${base64Encode(png.buffer.asUint8List())}'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('توقيع العميل')),
        actions: [TextButton(onPressed: () => setState(_strokes.clear), child: Text(tr('مسح')))],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(onPressed: _done, icon: const Icon(Icons.check_rounded), label: Text(tr('اعتماد التوقيع'))),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('أقرّ بحالة السيارة الموضحة في قائمة الفحص والرسمة والصور عند تسليمها للمركز.')),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: tr('اسم من وقّع')),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Theme.of(context).colorScheme.outline),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      _size = Size(box.maxWidth, box.maxHeight);
                      return GestureDetector(
                        onPanStart: (d) => setState(() => _strokes.add([d.localPosition])),
                        onPanUpdate: (d) => setState(() => _strokes.last.add(d.localPosition)),
                        child: CustomPaint(painter: _SignaturePainter(_strokes, Colors.black), size: Size.infinite),
                      );
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(tr('وقّع داخل المربع'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _SignaturePainter extends CustomPainter {
  _SignaturePainter(this.strokes, this.color);
  final List<List<Offset>> strokes;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.length == 1) {
        canvas.drawCircle(s.first, 1.5, p..style = PaintingStyle.fill);
        p.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (final o in s.skip(1)) {
        path.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
