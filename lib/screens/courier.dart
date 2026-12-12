import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'work_orders.dart' show SignatureScreen;

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);
String _ltr(Object? v) => '\u2066$v\u2069';

/// الموقع الحالي إن سمح به المستخدم وكانت خدمة الموقع مفعّلة (وإلا null، فلا يتوقف العمل بسببه)
Future<Position?> _position() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) return null;
    return await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)));
  } catch (_) {
    return null;
  }
}

/// شركة الشحن والتوصيل (TAS-3370، المرحلة 4): جولة المندوب (الاتصال والخريطة والتسليم بالإثبات وتعذّر التسليم)،
/// والمسح في المحطة، وكشوف التحميل بين المحطات. التبويبات حسب الصلاحية: التوصيل للجولة، والمخزون أو التوصيل للمسح والكشوف
class CourierScreen extends StatefulWidget {
  const CourierScreen({super.key});

  @override
  State<CourierScreen> createState() => _CourierScreenState();
}

class _CourierScreenState extends State<CourierScreen> {
  Map<String, dynamic>? _data;
  bool _loading = true;
  String? _error;
  String? _point;
  Timer? _ping;

  Api get _api => context.read<AppState>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ping?.cancel();
    super.dispose();
  }

  /// التتبع الحي: ما دامت جولتي خارجة والشاشة مفتوحة يُرسل موقعي كل دقيقة، فيراه المستلم في صفحة التتبع
  void _track() {
    final out = (_data?['run'] as Map?)?['status'] == 'out';
    if (!out) {
      _ping?.cancel();
      _ping = null;
      return;
    }
    if (_ping != null) return;
    _sendPing();
    _ping = Timer.periodic(const Duration(minutes: 1), (_) => _sendPing());
  }

  Future<void> _sendPing() async {
    final pos = await _position();
    if (pos == null || !mounted) return;
    try {
      if (!await _api.courierPing(pos.latitude, pos.longitude)) {
        _ping?.cancel();
        _ping = null;
      }
    } on ApiException catch (_) {}
  }

  Future<void> _load() async {
    try {
      final r = await _api.courier();
      setState(() {
        _data = r;
        final points = _list(r['points']);
        if (_point == null || !points.any((p) => p['key'] == _point)) _point = points.firstOrNull?['key'];
        _error = null;
      });
      _track();
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> _list(dynamic v) => ((v ?? []) as List).cast<Map<String, dynamic>>();

  @override
  Widget build(BuildContext context) {
    final u = context.read<AppState>().user!;
    final driver = u.can('deliver');
    final floor = driver || u.can('stock');
    final tabs = [if (driver) tr('جولتي'), if (floor) tr('المسح'), if (floor) tr('الكشوف')];
    Widget wrap(Widget child) => _loading
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: _load,
            child: _error != null ? ListView(padding: const EdgeInsets.all(16), children: [ErrorBox(_error!)]) : child,
          );
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(title: Text(tr('الشحنات')), bottom: TabBar(tabs: [for (final t in tabs) Tab(text: t)])),
        body: TabBarView(children: [
          if (driver) wrap(_RunTab(run: _data?['run'], onChanged: _load)),
          if (floor) wrap(_ScanTab(points: _list(_data?['points']), point: _point, onPoint: (p) => setState(() => _point = p))),
          if (floor) wrap(_ManifestsTab(manifests: _list(_data?['manifests']), onChanged: _load)),
        ]),
      ),
    );
  }
}

// ── جولتي ──

class _RunTab extends StatelessWidget {
  const _RunTab({required this.run, required this.onChanged});

  final Map<String, dynamic>? run;
  final Future<void> Function() onChanged;

  Future<void> _start(BuildContext context) async {
    try {
      await context.read<AppState>().api.courierStartRun('${run!['key']}');
      if (context.mounted) toast(context, tr('خرجت الجولة، وأُرسل للمستلمين رمز التسليم.'));
      onChanged();
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final r = run;
    if (r == null) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        EmptyState(icon: Icons.local_shipping_outlined, title: tr('لا توجد جولة مفتوحة لك'), subtitle: tr('عندما تفتح المحطة جولة باسمك وتُسند إليها الشحنات تظهر هنا بعناوين المستلمين ومبالغ التحصيل.')),
      ]);
    }
    final shipments = ((r['shipments'] ?? []) as List).cast<Map<String, dynamic>>();
    final pending = shipments.where((s) => s['status'] == 'out_for_delivery').length;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(_ltr(r['number']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const Spacer(),
              StatusChip(r['status'] == 'out' ? 'ordered' : 'pending', '${r['status_label']}'),
            ]),
            const SizedBox(height: 6),
            Text(trf('من :point · :n شحنة', {'point': '${r['point']?['name'] ?? ''}', 'n': shipments.length}), style: TextStyle(color: c.onSurfaceVariant)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: _Figure(tr('للتحصيل'), money(_d(r['cod_expected'])))),
              Expanded(child: _Figure(tr('حصّلت نقدًا'), money(_d(r['cod_collected'])))),
              if (r['status'] == 'out') Expanded(child: _Figure(tr('المتبقي'), '$pending')),
            ]),
            if (r['status'] == 'open') ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(onPressed: shipments.isEmpty ? null : () => _start(context), icon: const Icon(Icons.play_arrow_rounded), label: Text(tr('بدء الجولة'))),
              ),
            ] else if (pending == 0) ...[
              const SizedBox(height: 10),
              Text(tr('سجّلت نتيجة كل الشحنات. سلّم المبلغ النقدي وما تعذّر تسليمه إلى المحطة لإغلاق الجولة.'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 12),
      for (final s in shipments) ...[
        _ShipmentCard(s, out: r['status'] == 'out', onChanged: onChanged),
        const SizedBox(height: 10),
      ],
    ]);
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value);

  final String label, value;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      ]);
}

String _chip(String status) => switch (status) {
      'delivered' => 'accepted',
      'out_for_delivery' => 'ordered',
      'failed' => 'rejected',
      _ => 'pending',
    };

Future<void> _open(BuildContext context, String url) async {
  if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) toast(context, tr('تعذّر فتح الرابط.'));
}

class _ShipmentCard extends StatelessWidget {
  const _ShipmentCard(this.s, {required this.out, required this.onChanged});

  final Map<String, dynamic> s;
  final bool out;
  final Future<void> Function() onChanged;

  Map<String, dynamic> get _to => (s['receiver'] as Map).cast<String, dynamic>();

  /// الخريطة بالعنوان الوطني المختصر إن وُجد، وإلا بالعنوان والحي والمدينة
  String get _mapUrl {
    final to = _to;
    final q = to['national_address'] ?? [to['address'], to['district'], to['city']].where((e) => e != null && '$e'.isNotEmpty).join('، ');
    return 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent('$q')}';
  }

  Future<void> _deliver(BuildContext context) async {
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _DeliverSheet(s));
    if (ok == true && context.mounted) {
      toast(context, trf('سُلِّمت الشحنة :n.', {'n': '${s['number']}'}));
      onChanged();
    }
  }

  Future<void> _fail(BuildContext context) async {
    final note = await showDialog<String>(context: context, builder: (_) => const _FailDialog());
    if (note == null || !context.mounted) return;
    try {
      await context.read<AppState>().api.courierFail('${s['key']}', note);
      if (context.mounted) toast(context, trf('سُجِّل تعذّر تسليم الشحنة :n.', {'n': '${s['number']}'}));
      onChanged();
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final to = _to;
    final cod = _d(s['cod_amount']);
    final open = out && s['status'] == 'out_for_delivery';
    final needs = ((s['needs'] ?? {}) as Map).cast<String, dynamic>();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(_ltr(s['number']), style: const TextStyle(fontWeight: FontWeight.w700)),
            const Spacer(),
            StatusChip(_chip('${s['status']}'), '${s['status_label']}'),
          ]),
          const SizedBox(height: 8),
          Text('${to['name']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          Text([to['district'], to['city']].where((e) => e != null && '$e'.isNotEmpty).join(tr('، ')), style: TextStyle(color: c.onSurfaceVariant)),
          if (to['address'] != null) Text('${to['address']}', maxLines: 2, overflow: TextOverflow.ellipsis),
          if (to['national_address'] != null) Text(trf('العنوان الوطني: :a', {'a': _ltr(to['national_address'])}), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (s['type'] != null) Chip(label: Text('${s['type']}'), visualDensity: VisualDensity.compact),
            Chip(label: Text(trf(':n قطعة', {'n': '${s['pieces']}'})), visualDensity: VisualDensity.compact),
            if (needs['signature'] == true) Chip(label: Text(tr('توقيع')), visualDensity: VisualDensity.compact),
            if (needs['photo'] == true) Chip(label: Text(tr('صورة')), visualDensity: VisualDensity.compact),
            if (needs['id_check'] == true) Chip(label: Text(tr('هوية')), visualDensity: VisualDensity.compact),
          ]),
          if (cod > 0) ...[
            const SizedBox(height: 6),
            Row(children: [
              Text(tr('حصّل'), style: TextStyle(color: c.onSurfaceVariant)),
              const SizedBox(width: 6),
              Text(money(cod), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ]),
          ],
          if (s['note'] != null) Text('${s['note']}', style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
          const SizedBox(height: 10),
          Row(children: [
            IconButton.outlined(tooltip: tr('اتصال'), onPressed: () => _open(context, 'tel:${to['phone']}'), icon: const Icon(Icons.call_outlined)),
            const SizedBox(width: 6),
            IconButton.outlined(tooltip: tr('الخريطة'), onPressed: () => _open(context, _mapUrl), icon: const Icon(Icons.map_outlined)),
            const Spacer(),
            if (open) ...[
              OutlinedButton(onPressed: () => _fail(context), child: Text(tr('تعذّر'))),
              const SizedBox(width: 8),
              FilledButton(onPressed: () => _deliver(context), child: Text(tr('تسليم'))),
            ],
          ]),
        ]),
      ),
    );
  }
}

class _FailDialog extends StatefulWidget {
  const _FailDialog();

  @override
  State<_FailDialog> createState() => _FailDialogState();
}

class _FailDialogState extends State<_FailDialog> {
  static List<String> get _reasons => [tr('المستلم لا يرد'), tr('المستلم غير موجود'), tr('العنوان غير صحيح'), tr('رفض المستلم الاستلام'), tr('طلب المستلم موعدًا آخر')];
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('تعذّر التسليم')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 6, runSpacing: 6, children: [for (final r in _reasons) ActionChip(label: Text(r), onPressed: () => setState(() => _note.text = r))]),
          const SizedBox(height: 12),
          TextField(controller: _note, maxLength: 250, decoration: InputDecoration(labelText: tr('السبب'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء'))),
          FilledButton(onPressed: () => _note.text.trim().isEmpty ? toast(context, tr('اكتب سبب التعذّر.')) : Navigator.pop(context, _note.text.trim()), child: Text(tr('تسجيل'))),
        ],
      );
}

/// إثبات التسليم: المستلم وصلته، ورمز التسليم، والهوية والتوقيع والصورة حسب نوع الشحن، وطريقة التحصيل
class _DeliverSheet extends StatefulWidget {
  const _DeliverSheet(this.s);

  final Map<String, dynamic> s;

  @override
  State<_DeliverSheet> createState() => _DeliverSheetState();
}

class _DeliverSheetState extends State<_DeliverSheet> {
  static Map<String, String> get _relations => {'self': tr('المستلم نفسه'), 'family': tr('أحد أفراد الأسرة'), 'colleague': tr('زميل أو موظف استقبال'), 'other': tr('آخر')};
  late final _name = TextEditingController(text: '${(widget.s['receiver'] as Map)['name']}');
  final _code = TextEditingController(), _id = TextEditingController();
  String _relation = 'self';
  String? _cod, _signature;
  List<int>? _photo;
  bool _busy = false;
  Map<String, String> _errors = {};

  Map<String, dynamic> get _needs => ((widget.s['needs'] ?? {}) as Map).cast<String, dynamic>();

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _id.dispose();
    super.dispose();
  }

  Future<void> _sign() async {
    final res = await Navigator.push<(String, String)>(context, MaterialPageRoute(builder: (_) => SignatureScreen(name: _name.text)));
    if (res == null) return;
    setState(() {
      _name.text = res.$1;
      _signature = res.$2;
    });
  }

  Future<void> _shoot() async {
    final shot = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
    if (shot != null) {
      final bytes = await shot.readAsBytes();
      setState(() => _photo = bytes);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _errors = {};
    });
    final api = context.read<AppState>().api;
    // موقع التسليم ضمن الإثبات
    final pos = await _position();
    if (!mounted) return;
    try {
      await api.courierDeliver('${widget.s['key']}', {
        'recipient_name': _name.text.trim(),
        'relation': _relation,
        if (_code.text.trim().isNotEmpty) 'code': _code.text.trim(),
        if (_id.text.trim().isNotEmpty) 'id_number': _id.text.trim(),
        'cod_method': ?_cod,
        'signature': ?_signature,
        if (pos != null) 'lat': '${pos.latitude}',
        if (pos != null) 'lng': '${pos.longitude}',
      }, photo: _photo);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      final errors = ((e.data['errors'] ?? {}) as Map).map((k, v) => MapEntry('$k', v is List && v.isNotEmpty ? '${v.first}' : '$v'));
      setState(() => _errors = errors);
      if (mounted && errors.isEmpty) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final cod = _d(widget.s['cod_amount']);
    Widget err(String k) => _errors[k] == null ? const SizedBox() : Padding(padding: const EdgeInsets.only(top: 4), child: Text(_errors[k]!, style: TextStyle(color: c.error, fontSize: 12.5)));
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(trf('تسليم الشحنة :n', {'n': _ltr(widget.s['number'])}), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          TextField(controller: _name, decoration: InputDecoration(labelText: tr('اسم المستلم'), errorText: _errors['recipient_name'])),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _relation,
            decoration: InputDecoration(labelText: tr('صلته بالمستلم')),
            items: [for (final e in _relations.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _relation = v ?? 'self'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: tr('رمز التسليم'), helperText: tr('الرمز الذي وصل المستلم في الرسالة'), errorText: _errors['code']),
          ),
          if (_needs['id_check'] == true) ...[
            const SizedBox(height: 10),
            TextField(controller: _id, keyboardType: TextInputType.number, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: tr('رقم هوية المستلم'), errorText: _errors['id_number'])),
          ],
          if (cod > 0) ...[
            const SizedBox(height: 14),
            Text(trf('حصّل :v', {'v': money(cod)}), style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              emptySelectionAllowed: true,
              segments: [ButtonSegment(value: 'cash', label: Text(tr('نقد'))), ButtonSegment(value: 'card', label: Text(tr('شبكة')))],
              selected: {?_cod},
              onSelectionChanged: (v) => setState(() => _cod = v.firstOrNull),
            ),
            err('cod_method'),
          ],
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _sign,
                icon: Icon(_signature != null ? Icons.check_circle_rounded : Icons.draw_outlined),
                label: Text(_needs['signature'] == true ? tr('التوقيع (مطلوب)') : tr('التوقيع')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _shoot,
                icon: Icon(_photo != null ? Icons.check_circle_rounded : Icons.photo_camera_outlined),
                label: Text(_needs['photo'] == true ? tr('صورة (مطلوبة)') : tr('صورة')),
              ),
            ),
          ]),
          err('signature'),
          err('photo'),
          const SizedBox(height: 16),
          FilledButton(onPressed: _busy ? null : _submit, child: _busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('تأكيد التسليم'))),
        ]),
      ),
    );
  }
}

// ── المسح في المحطة ──

class _ScanTab extends StatelessWidget {
  const _ScanTab({required this.points, required this.point, required this.onPoint});

  final List<Map<String, dynamic>> points;
  final String? point;
  final ValueChanged<String?> onPoint;

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        EmptyState(icon: Icons.warehouse_outlined, title: tr('لا توجد محطات فعّالة'), subtitle: tr('أضف الفروع ومراكز الفرز ونقاط الاستلام من «الشبكة» في لوحة التحكم.')),
      ]);
    }
    final locker = points.firstWhere((p) => p['key'] == point, orElse: () => const {})['type'] == 'locker';
    return ListView(padding: const EdgeInsets.all(16), children: [
      DropdownButtonFormField<String>(
        initialValue: point,
        decoration: InputDecoration(labelText: tr('المحطة')),
        items: [for (final p in points) DropdownMenuItem(value: '${p['key']}', child: Text('${p['name']}', overflow: TextOverflow.ellipsis))],
        onChanged: onPoint,
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: point == null
            ? null
            : () => Navigator.push(context, MaterialPageRoute(builder: (_) => CodeScanScreen(
                  title: locker ? tr('الإيداع في الخزانة') : tr('الاستلام في المحطة'),
                  onCode: (code) async => _line(await context.read<AppState>().api.courierScan(code, point!)),
                ))),
        icon: const Icon(Icons.qr_code_scanner_rounded),
        label: Text(locker ? tr('امسح الشحنة لإيداعها') : tr('امسح القطع الواصلة')),
      ),
      if (context.read<AppState>().user!.can('deliver')) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(onPressed: () => _handover(context), icon: const Icon(Icons.how_to_reg_outlined), label: Text(tr('تسليم شحنة لمستلمها'))),
      ],
      const SizedBox(height: 12),
      Text(
          locker
              ? tr('امسح رقم البوليصة أو باركود قطعة، فتُفتح أصغر خانة فارغة تتسع للشحنة ويظهر رقمها. ضع القطع فيها وأغلقها، فيصل المستلمَ رمز الفتح.')
              : tr('امسح باركود كل قطعة أو رقم البوليصة. أول قطعة تنقل الشحنة إلى مركز الفرز، أو تجعلها جاهزة للاستلام إن كانت هذه وجهتها.'),
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.6)),
    ]);
  }
}

/// نقطة الاستلام: مسح بوليصة المستلم، ثم نافذة التسليم برمز التسليم إن كانت الشحنة جاهزة للاستلام
Future<void> _handover(BuildContext context) async {
  final api = context.read<AppState>().api;
  Map<String, dynamic>? found;
  await Navigator.push(context, MaterialPageRoute(builder: (scan) => CodeScanScreen(
        title: tr('التسليم للمستلم'),
        onCode: (code) async {
          final s = await api.courierLookup(code);
          if (s['deliverable'] != true) return trf(':n · :s (ليست جاهزة للاستلام)', {'n': _ltr(s['number']), 's': '${s['status_label']}'});
          found = s;
          if (scan.mounted) Navigator.pop(scan);
          return _ltr(s['number']);
        },
      )));
  if (found == null || !context.mounted) return;
  final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _DeliverSheet(found!));
  if (ok == true && context.mounted) toast(context, trf('سُلِّمت الشحنة :n.', {'n': '${found!['number']}'}));
}

/// سطر نتيجة المسح: الرقم والحالة وعدد القطع الممسوحة
String _line(Map<String, dynamic> r) {
  final pieces = r['total'] != null ? ' · ${trf(':done/:total قطعة', {'done': '${r['scanned']}', 'total': '${r['total']}'})}' : '';
  final count = r['count'] != null ? ' · ${trf(':n في الكشف', {'n': '${r['received'] != null ? '${r['received']}/' : ''}${r['count']}'})}' : '';
  // الإيداع في خزانة: رقم الخانة التي فُتحت
  if (r['compartment'] != null) return trf(':n · الخانة :c', {'n': _ltr(r['number']), 'c': _ltr(r['compartment'])});
  return '${_ltr(r['number'])} · ${r['status']}$pieces$count';
}

/// مسح متواصل بالكاميرا أو بالكتابة: كل رمز يُرسل إلى الخادم وتظهر نتيجته في القائمة، والرمز نفسه يُتجاهل لثانيتين
class CodeScanScreen extends StatefulWidget {
  const CodeScanScreen({super.key, required this.title, required this.onCode});

  final String title;
  final Future<String> Function(String code) onCode;

  @override
  State<CodeScanScreen> createState() => _CodeScanScreenState();
}

class _CodeScanScreenState extends State<CodeScanScreen> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.all], detectionSpeed: DetectionSpeed.normal);
  final _manual = TextEditingController();
  final List<(bool, String)> _log = [];
  String? _last;
  DateTime _lastAt = DateTime(2000);
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    _manual.dispose();
    super.dispose();
  }

  Future<void> _handle(String code) async {
    code = code.trim();
    if (code.isEmpty || _busy) return;
    if (code == _last && DateTime.now().difference(_lastAt) < const Duration(seconds: 2)) return;
    _last = code;
    _lastAt = DateTime.now();
    _busy = true;
    try {
      final line = await widget.onCode(code);
      if (mounted) setState(() => _log.insert(0, (true, line)));
    } on ApiException catch (e) {
      if (mounted) setState(() => _log.insert(0, (false, e.message)));
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title, style: const TextStyle(color: Colors.white)),
        actions: [
          IconButton(tooltip: tr('الفلاش'), onPressed: _controller.toggleTorch, icon: const Icon(Icons.flash_on_rounded)),
          IconButton(tooltip: tr('تبديل الكاميرا'), onPressed: _controller.switchCamera, icon: const Icon(Icons.cameraswitch_rounded)),
        ],
      ),
      body: Column(children: [
        SizedBox(
          height: 260,
          child: Stack(children: [
            Positioned.fill(
              child: MobileScanner(
                controller: _controller,
                onDetect: (capture) {
                  final v = capture.barcodes.firstOrNull?.rawValue;
                  if (v != null) _handle(v);
                },
                errorBuilder: (context, error) => Center(
                  child: Text(tr('الكاميرا غير متاحة على هذا الجهاز.\nاكتب الرمز في الحقل أدناه.'),
                      textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withValues(alpha: .85), height: 1.7)),
                ),
              ),
            ),
            Center(
              child: Container(
                width: 240,
                height: 140,
                decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 2.4), borderRadius: BorderRadius.circular(18)),
              ),
            ),
          ]),
        ),
        Expanded(
          child: Theme(
            data: buildTheme(Brightness.dark),
            child: Material(
              color: Colors.black,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _manual,
                        textDirection: TextDirection.ltr,
                        onSubmitted: (v) {
                          _handle(v);
                          _manual.clear();
                        },
                        decoration: InputDecoration(hintText: tr('أو اكتب رقم البوليصة أو القطعة'), prefixIcon: const Icon(Icons.keyboard_rounded)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('تم'))),
                  ]),
                ),
                Expanded(
                  child: ListView(children: [
                    for (final (ok, line) in _log)
                      ListTile(
                        dense: true,
                        leading: Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded, color: ok ? Colors.white : Colors.redAccent),
                        title: Text(line, style: TextStyle(color: ok ? Colors.white : Colors.redAccent)),
                      ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

// ── كشوف التحميل ──

class _ManifestsTab extends StatelessWidget {
  const _ManifestsTab({required this.manifests, required this.onChanged});

  final List<Map<String, dynamic>> manifests;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    if (manifests.isEmpty) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        EmptyState(icon: Icons.inventory_2_outlined, title: tr('لا توجد كشوف مفتوحة'), subtitle: tr('تُفتح الكشوف من لوحة التحكم، ثم تُحمَّل وتُستلم بالمسح من هنا.')),
      ]);
    }
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      for (final m in manifests)
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            title: Text('${_ltr(m['number'])} · ${m['from']?['name']} ← ${m['to']?['name']}', maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(m['status'] == 'dispatched' ? trf('في الطريق · وصل :r من :n', {'r': '${m['received']}', 'n': '${m['count']}'}) : trf('قيد التحميل · :n شحنة', {'n': '${m['count']}'}), style: TextStyle(color: c.onSurfaceVariant)),
            trailing: FilledButton.tonal(
              onPressed: () async {
                final load = m['status'] == 'open';
                await Navigator.push(context, MaterialPageRoute(builder: (_) => CodeScanScreen(
                      title: '${load ? tr('تحميل') : tr('استلام')} ${m['number']}',
                      onCode: (code) async => _line(await context.read<AppState>().api.courierManifestScan('${m['key']}', load ? 'load' : 'receive', code)),
                    )));
                onChanged();
              },
              child: Text(m['status'] == 'open' ? tr('تحميل') : tr('استلام')),
            ),
          ),
        ),
    ]);
  }
}
