import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../api.dart';
import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'tables.dart' show OrderLine;

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);

/// فاتورة مفتوحة في نقطة البيع (TAS-3695): تبويب مستقل بأصنافه ونوعه وعميله وعنوانه، كتبويبات الفواتير في الويب.
/// غير المحفوظة على الخادم تُحفظ على الجهاز (التبويبات والمعلقة) فلا تضيع بإغلاق التطبيق.
class PosTicket {
  PosTicket(this.service);

  final List<OrderLine> lines = [];
  String service;
  Map<String, dynamic>? table, order;
  int? guests;
  Customer? customer;

  /// بيانات الاستلام والتوصيل: الجوال والاسم والعنوان والعلامة المميزة ووقت الاستلام، والموقع من الخريطة أو من عنوان العميل
  String phone = '', name = '', address = '', landmark = '', time = '', note = '';
  double? lat, lng;
  String? zone, addressId;
  DateTime parkedAt = DateTime.now();

  double get total => lines.fold(0.0, (s, l) => s + l.total);
  double get count => lines.fold(0.0, (s, l) => s + l.quantity);
  bool get isBlank => lines.isEmpty && order == null && table == null && customer == null;

  Map<String, dynamic> toJson() => {
    'service': service,
    'guests': guests,
    if (customer != null) 'customer': {'id': customer!.id, 'name': customer!.name, 'phone': customer!.phone, 'vat_number': customer!.vatNumber, 'key': customer!.key},
    'phone': phone,
    'name': name,
    'address': address,
    'landmark': landmark,
    'time': time,
    'note': note,
    'lat': lat,
    'lng': lng,
    'zone': zone,
    'address_id': addressId,
    'parked_at': parkedAt.toIso8601String(),
    'lines': [
      for (final l in lines)
        {
          'product_id': l.productId,
          'name': l.name,
          'price': l.unitPrice,
          'quantity': l.quantity,
          'note': l.note,
          'mods': [
            for (final m in l.mods) {'id': m.id, 'name': m.name, 'price': m.price},
          ],
          if (l.discountValue > 0) 'discount': l.discountValue,
          if (l.discountValue > 0) 'discount_pct': l.discountPct,
        },
    ],
  };

  static PosTicket fromJson(Map<String, dynamic> j) {
    final t = PosTicket('${j['service'] ?? 'takeaway'}')
      ..guests = (j['guests'] as num?)?.toInt()
      ..phone = '${j['phone'] ?? ''}'
      ..name = '${j['name'] ?? ''}'
      ..address = '${j['address'] ?? ''}'
      ..landmark = '${j['landmark'] ?? ''}'
      ..time = '${j['time'] ?? ''}'
      ..note = '${j['note'] ?? ''}'
      ..lat = (j['lat'] as num?)?.toDouble()
      ..lng = (j['lng'] as num?)?.toDouble()
      ..zone = j['zone'] as String?
      ..addressId = j['address_id'] as String?
      ..parkedAt = DateTime.tryParse('${j['parked_at']}') ?? DateTime.now();
    if (j['customer'] is Map) t.customer = Customer.fromJson((j['customer'] as Map).cast<String, dynamic>());
    for (final l in (j['lines'] as List? ?? const [])) {
      t.lines.add(
        OrderLine(
            productId: l['product_id'] as int,
            name: '${l['name']}',
            unitPrice: _d(l['price']),
            quantity: _d(l['quantity']),
            note: '${l['note'] ?? ''}',
            mods: [for (final m in (l['mods'] as List? ?? const [])) (id: m['id'] as int, name: '${m['name']}', price: _d(m['price']))],
          )
          ..discountValue = _d(l['discount'])
          ..discountPct = l['discount_pct'] == true,
      );
    }
    return t;
  }
}

/// عنوان توصيل محفوظ للعميل كما يرجعه الخادم
typedef SavedAddress = Map<String, dynamic>;

/// نص العنوان المحفوظ في طلب التوصيل: التسمية ثم السطر (كما يكمله الخادم من ملف العميل)
String addressText(SavedAddress a) => [a['label'], a['line']].where((v) => v != null && '$v'.trim().isNotEmpty).join(' — ');

/// اختيار العميل في نقطة البيع كما في التجزئة: بحث بالاسم أو الجوال، أو إضافة عميل جديد بالاسم والجوال
Future<Customer?> pickCustomer(BuildContext context, {String initialPhone = ''}) => showDialog<Customer>(
  context: context,
  builder: (_) => _CustomerDialog(initialPhone: initialPhone),
);

class _CustomerDialog extends StatefulWidget {
  const _CustomerDialog({this.initialPhone = ''});

  final String initialPhone;

  @override
  State<_CustomerDialog> createState() => _CustomerDialogState();
}

class _CustomerDialogState extends State<_CustomerDialog> {
  final _q = TextEditingController();
  final _name = TextEditingController(), _phone = TextEditingController();
  List<Customer> _list = [];
  bool _loading = false, _adding = false, _saving = false;
  String? _error;
  Customer? _existing;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _q.text = widget.initialPhone;
    _phone.text = widget.initialPhone;
    _search(widget.initialPhone);
  }

  @override
  void dispose() {
    _q.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    final seq = ++_seq;
    setState(() => _loading = true);
    try {
      final list = await context.read<AppState>().api.customers(q.trim());
      if (mounted && seq == _seq) setState(() => _list = list);
    } on ApiException catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e.message);
    } finally {
      if (mounted && seq == _seq) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return setState(() => _error = tr('اكتب اسم العميل.'));
    setState(() {
      _saving = true;
      _error = null;
      _existing = null;
    });
    try {
      final r = await context.read<AppState>().api.post('/customers', {'name': _name.text.trim(), if (_phone.text.trim().isNotEmpty) 'phone': _phone.text.trim()});
      if (mounted) Navigator.pop(context, Customer.fromJson((r['party'] as Map).cast<String, dynamic>()));
    } on ApiException catch (e) {
      if (!mounted) return;
      // الجوال مسجل لعميل آخر: يُعرض ليُختار بدل تكرار الملف
      final ex = e.data['existing'];
      setState(() {
        _error = e.message;
        _existing = ex is Map ? Customer.fromJson(ex.cast<String, dynamic>()) : null;
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// نموذج العميل الجديد يبدأ بما كُتب في البحث، كما في التجزئة: الأرقام للجوال، وغيرها للاسم
  void _startAdd() => setState(() {
    _adding = true;
    _error = null;
    final q = _q.text.trim();
    final digits = q.replaceAll(RegExp(r'[^\d٠-٩+]'), '');
    if (q.isNotEmpty && digits.length >= 7 && digits.length >= q.replaceAll(RegExp(r'\s'), '').length - 1) {
      _phone.text = digits;
    } else if (q.isNotEmpty) {
      _name.text = q;
    }
  });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final q = _q.text.trim();
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(_adding ? tr('عميل جديد') : tr('اختيار العميل'))),
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
        ],
      ),
      content: SizedBox(
        width: 520,
        height: _adding ? null : 420,
        child: _adding
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _name,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(labelText: tr('اسم العميل'), prefixIcon: const Icon(Icons.person_outline_rounded)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(labelText: tr('الجوال'), hintText: '05xxxxxxxx', prefixIcon: const Icon(Icons.phone_outlined)),
                    onSubmitted: (_) => _save(),
                  ),
                  if (_error != null) ...[const SizedBox(height: 12), ErrorBox(_error!)],
                  if (_existing != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.person_rounded),
                      title: Text(_existing!.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('\u200E${_existing!.phone ?? ''}'),
                      trailing: FilledButton.tonal(onPressed: () => Navigator.pop(context, _existing), child: Text(tr('اختياره'))),
                    ),
                ],
              )
            : Column(
                children: [
                  // البحث وبداخله «+ إضافة» كما في الويب: زر كبسولة بهامش متساوٍ داخل الحقل، وEnter بلا نتائج يضيف ما كُتب (كما في التجزئة)
                  TextField(
                    controller: _q,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    textAlignVertical: TextAlignVertical.center,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: tr('ابحث بالاسم أو الجوال'),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                      suffixIcon: Padding(
                        padding: const EdgeInsetsDirectional.only(end: 7),
                        child: Align(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: FilledButton(
                            onPressed: _startAdd,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 38),
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              shape: const StadiumBorder(),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text('+ ${tr('إضافة')}', style: const TextStyle(fontSize: 14)),
                          ),
                        ),
                      ),
                    ),
                    onChanged: (v) {
                      setState(() {});
                      _search(v);
                    },
                    onSubmitted: (_) {
                      if (_list.isEmpty && q.isNotEmpty && !_loading) _startAdd();
                    },
                  ),
                  const SizedBox(height: 8),
                  if (_error != null) ErrorBox(_error!),
                  Expanded(
                    child: _loading && _list.isEmpty
                        ? const Center(child: CircularProgressIndicator())
                        : _list.isEmpty
                        // يمرَّر مع لوحة المفاتيح فلا يُقص شيء على شاشة أفقية
                        ? LayoutBuilder(
                            builder: (_, box) => SingleChildScrollView(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(minHeight: box.maxHeight),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    EmptyState(icon: Icons.person_search_outlined, title: q.isEmpty ? tr('لا يوجد عميل بهذا البحث') : trf('لا توجد نتائج لـ «:q».', {'q': q})),
                                    if (q.isNotEmpty) ...[
                                      const SizedBox(height: 12),
                                      FilledButton.icon(
                                        onPressed: _startAdd,
                                        icon: const Icon(Icons.person_add_alt_1_outlined),
                                        label: Text(trf('إضافة «:q» كعميل جديد', {'q': q.length > 24 ? '${q.substring(0, 24)}…' : q})),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _list.length,
                            separatorBuilder: (_, _) => const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final p = _list[i];
                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: c.surfaceContainerHighest,
                                  foregroundColor: c.onSurface,
                                  child: Text(p.name.isEmpty ? '?' : p.name.characters.first, style: const TextStyle(fontWeight: FontWeight.w800)),
                                ),
                                title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: p.phone == null ? null : Text('\u200E${p.phone!}'),
                                onTap: () => Navigator.pop(context, p),
                              );
                            },
                          ),
                  ),
                ],
              ),
      ),
      actions: _adding
          ? [TextButton(onPressed: () => setState(() => _adding = false), child: Text(tr('رجوع'))), FilledButton(onPressed: _saving ? null : _save, child: Text(tr('حفظ واختيار')))]
          : null,
    );
  }
}

/// عنوان جديد للعميل (بحقول ملفه): التسمية والحي والشارع والتفاصيل، والموقع من الخريطة. يرجع العنوان المحفوظ
Future<SavedAddress?> addCustomerAddress(BuildContext context, {required Customer customer, required int registerId, String phone = ''}) => showDialog<SavedAddress>(
  context: context,
  builder: (_) => _AddressDialog(customer: customer, registerId: registerId, phone: phone),
);

class _AddressDialog extends StatefulWidget {
  const _AddressDialog({required this.customer, required this.registerId, this.phone = ''});

  final Customer customer;
  final int registerId;
  final String phone;

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  late final _label = TextEditingController(text: tr('المنزل'));
  final _district = TextEditingController(), _street = TextEditingController(), _details = TextEditingController();
  MapPick? _pin;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_label, _district, _street, _details]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _map() async {
    final p = await pickOnMap(context, registerId: widget.registerId, lat: _pin?.lat, lng: _pin?.lng);
    if (p == null || !mounted) return;
    setState(() {
      _pin = p;
      if (_details.text.trim().isEmpty && (p.address ?? '').isNotEmpty) _details.text = p.address!;
    });
  }

  Future<void> _save() async {
    if (_label.text.trim().isEmpty) return setState(() => _error = tr('اكتب تسمية العنوان، مثل: المنزل أو العمل.'));
    if (_district.text.trim().isEmpty && _street.text.trim().isEmpty && _details.text.trim().isEmpty && _pin == null) {
      return setState(() => _error = tr('اكتب الحي أو الشارع، أو حدد الموقع على الخريطة.'));
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final r = await context.read<AppState>().api.post('/customers/${widget.customer.id}/addresses', {
        'label': _label.text.trim(),
        if (_district.text.trim().isNotEmpty) 'district': _district.text.trim(),
        if (_street.text.trim().isNotEmpty) 'street': _street.text.trim(),
        if (_details.text.trim().isNotEmpty) 'details': _details.text.trim(),
        if (RegExp(r'^(\+?966|0)?5\d{8}$').hasMatch(widget.phone.trim())) 'phone': widget.phone.trim(),
        if (_pin != null) ...{'lat': _pin!.lat, 'lng': _pin!.lng},
      });
      if (mounted) Navigator.pop(context, (r['address'] as Map).cast<String, dynamic>());
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(trf('عنوان جديد لـ :n', {'n': widget.customer.name})),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // على الشاشة الأفقية حقلان في كل صف، فلا تطول النافذة
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _label,
                      decoration: InputDecoration(labelText: tr('تسمية العنوان')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _district,
                      decoration: InputDecoration(labelText: tr('الحي')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _street,
                      decoration: InputDecoration(labelText: tr('الشارع')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _details,
                      decoration: InputDecoration(labelText: tr('تفاصيل (المبنى، الشقة)')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: _map,
                icon: Icon(_pin == null ? Icons.add_location_alt_outlined : Icons.location_on_rounded),
                label: Text(_pin == null ? tr('تحديد الموقع على الخريطة') : (_pin!.zone != null ? trf('حُدد الموقع · منطقة :z', {'z': _pin!.zone!}) : tr('حُدد الموقع على الخريطة'))),
              ),
              if (_error != null) ...[const SizedBox(height: 12), ErrorBox(_error!)],
              const SizedBox(height: 4),
              Text(tr('يُحفظ في ملف العميل، ويصير الافتراضي إن كان أول عنوان له.'), style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء'))),
        FilledButton(onPressed: _saving ? null : _save, child: Text(tr('حفظ العنوان'))),
      ],
    );
  }
}

/// نتيجة الخريطة: الموقع والعنوان المجلوب منه ومنطقة التوصيل
class MapPick {
  MapPick(this.lat, this.lng, this.address, this.zone);

  final double lat, lng;
  final String? address, zone;
}

/// موقع التوصيل من الخريطة: صفحة الخريطة نفسها في نقطة البيع بالويب (مناطق توصيل الفرع والبحث والعنوان)، داخل التطبيق
Future<MapPick?> pickOnMap(BuildContext context, {required int registerId, double? lat, double? lng}) {
  final q = 'register=$registerId${lat != null && lng != null ? '&lat=$lat&lng=$lng' : ''}';
  return Navigator.of(context).push<MapPick>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => _MapPickScreen(path: '/pos/map-pick?$q')));
}

class _MapPickScreen extends StatefulWidget {
  const _MapPickScreen({required this.path});

  final String path;

  @override
  State<_MapPickScreen> createState() => _MapPickScreenState();
}

class _MapPickScreenState extends State<_MapPickScreen> {
  late final WebViewController _web;
  double _progress = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('LfeenMap', onMessageReceived: (m) => _message(m.message))
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) => mounted ? setState(() => _progress = p / 100) : null,
          onWebResourceError: (e) {
            if ((e.isForMainFrame ?? true) && mounted) setState(() => _error = tr('تعذّر فتح الخريطة. تأكد من الاتصال ثم أعد المحاولة.'));
          },
        ),
      );
    _open();
  }

  Future<void> _open() async {
    setState(() => _error = null);
    try {
      final r = await context.read<AppState>().api.post('/merchant/web-session', {'url': widget.path});
      await _web.loadRequest(Uri.parse('${r['url']}'));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _message(String raw) async {
    final m = jsonDecode(raw);
    if (m is! Map) return;
    if (m['me'] == true) {
      // موقع الجهاز بإذن التطبيق (الصفحة داخل التطبيق لا تملك إذن الموقع)
      final p = await _here();
      if (!mounted) return;
      if (p == null) return toast(context, tr('لم يُسمح بتحديد موقع الجهاز، أو خدمة الموقع متوقفة.'));
      await _web.runJavaScript('window.mapGo(${p.latitude}, ${p.longitude})');
      return;
    }
    if (m['lat'] is num && m['lng'] is num && mounted) {
      Navigator.pop(context, MapPick((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble(), m['address'] as String?, m['zone'] as String?));
    }
  }

  static Future<Position?> _here() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
      if (p == LocationPermission.denied || p == LocationPermission.deniedForever) return null;
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(tr('موقع التوصيل')),
      bottom: _progress < 1 && _error == null
          ? PreferredSize(
              preferredSize: const Size.fromHeight(2),
              child: LinearProgressIndicator(value: _progress, minHeight: 2),
            )
          : null,
    ),
    body: _error != null
        ? Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                ErrorBox(_error!),
                const SizedBox(height: 12),
                OutlinedButton.icon(onPressed: _open, icon: const Icon(Icons.refresh_rounded), label: Text(tr('إعادة المحاولة'))),
              ],
            ),
          )
        : WebViewWidget(controller: _web),
  );
}

/// مسح باركود بالكاميرا: يرجع أول رمز يُقرأ
Future<String?> scanCode(BuildContext context) {
  if (kIsWeb) return Future.value(null);
  return showDialog<String>(context: context, builder: (_) => const _ScanDialog());
}

class _ScanDialog extends StatefulWidget {
  const _ScanDialog();

  @override
  State<_ScanDialog> createState() => _ScanDialogState();
}

class _ScanDialogState extends State<_ScanDialog> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.all]);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      width: 520,
      height: 420,
      child: Stack(
        children: [
          Positioned.fill(
            child: MobileScanner(
              controller: _controller,
              onDetect: (capture) {
                final v = capture.barcodes.firstOrNull?.rawValue;
                if (v == null || _done) return;
                _done = true;
                Navigator.pop(context, v);
              },
              errorBuilder: (context, error) => Center(
                child: Text(tr('الكاميرا غير متاحة على هذا الجهاز.'), style: const TextStyle(color: Colors.white)),
              ),
            ),
          ),
          PositionedDirectional(
            top: 8,
            end: 8,
            child: IconButton.filledTonal(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
          ),
        ],
      ),
    ),
  );
}
