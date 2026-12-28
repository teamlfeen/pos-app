import 'l10n.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);

class Paged<T> {
  Paged(this.items, this.page, this.lastPage, this.total);

  final List<T> items;
  final int page;
  final int lastPage;
  final int total;

  bool get hasMore => page < lastPage;
}

class Branch {
  Branch(this.id, this.code, this.name);

  factory Branch.fromJson(Map<String, dynamic> j) => Branch(j['id'], '${j['code'] ?? ''}', '${j['name'] ?? ''}');

  final int id;
  final String code;
  final String name;
}

class User {
  User({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    required this.permissions,
    required this.establishment,
    required this.pricesIncludeVat,
    required this.vatNumber,
    this.workshop = false,
    this.courier = false,
    this.onlineStore = false,
    this.logo,
    required this.branches,
    this.hasPin = true,
  });

  factory User.fromJson(Map<String, dynamic> j) {
    final est = (j['establishment'] ?? <String, dynamic>{}) as Map<String, dynamic>;
    return User(
      id: j['id'],
      name: '${j['name']}',
      email: '${j['email']}',
      role: '${j['role'] ?? ''}',
      permissions: ((j['permissions'] ?? []) as List).map((e) => '$e').toSet(),
      establishment: '${est['name'] ?? ''}',
      pricesIncludeVat: est['prices_include_vat'] == true,
      vatNumber: est['vat_number']?.toString(),
      workshop: est['workshop'] == true,
      courier: est['courier'] == true,
      onlineStore: est['online_store'] == true,
      logo: est['logo'] is String && (est['logo'] as String).isNotEmpty ? est['logo'] as String : null,
      branches: ((j['branches'] ?? []) as List).map((e) => Branch.fromJson(e)).toList(),
      hasPin: j['has_pin'] != false,
    );
  }

  final int id;
  final String name;
  final String email;
  final String role;
  final Set<String> permissions;
  final String establishment;
  final bool pricesIncludeVat;
  final String? vatNumber;

  /// شعار المنشأة في شريط نقطة البيع كما في الويب (TAS-3695)، أو null
  final String? logo;
  /// إضافة الورشة مفعّلة: يظهر «استلام السيارات» لموظف المعاينة
  final bool workshop;
  /// إضافة شركة الشحن مفعّلة: تظهر «الشحنات» للمندوب وموظف المحطة (TAS-3370)
  final bool courier;

  /// إضافة المتجر الإلكتروني: «طلبات المتجر» في «طلباتي» (TAS-3840)
  final bool onlineStore;
  final List<Branch> branches;

  /// للموظف رمز سريع يفتح به قفل الجهاز، وإلا تطلب شاشة القفل تعيينه (BUG-4670). خادم قديم بلا الحقل = له رمز
  final bool hasPin;

  bool can(String p) => permissions.contains(p);

  /// يفتح أوامر الشغل في التطبيق: البائع، أو مرسل طلبات الفاتورة، أو موظف الاستقبال (TAS-3286)
  bool get workOrders => workshop && (can('sell') || can('request-invoice') || can('intake'));

  /// موظف استقبال فقط: يبدأ التطبيق بالاستلام بلا صندوق ولا بيع
  bool get intakeOnly => workshop && can('intake') && !can('sell') && !can('request-invoice');
}

class Register {
  Register({required this.id, this.key = '', required this.code, required this.name, required this.branch, required this.location, required this.isOpen, this.restaurant = false, this.services = const ['takeaway', 'dine_in'], this.openedAt, this.catTop = false, this.noteHint, this.noteChips = const [], this.favorites = const [], this.pinned = const [], this.discLine = true, this.discCodes = true});

  factory Register.fromJson(Map<String, dynamic> j) => Register(
        id: j['id'],
        key: '${j['key'] ?? ''}',
        code: '${j['code'] ?? ''}',
        name: '${j['name']}',
        branch: Branch.fromJson(j['branch']),
        location: j['location']?['name']?.toString(),
        isOpen: j['is_open'] == true,
        restaurant: j['restaurant'] == true,
        // خادم قديم بلا services: سفري ومحلي كما كان
        services: j['services'] is List && (j['services'] as List).isNotEmpty ? [for (final s in j['services'] as List) '$s'] : const ['takeaway', 'dine_in'],
        openedAt: DateTime.tryParse('${j['opened_at'] ?? ''}')?.toLocal(),
        catTop: j['cat_layout'] == 'top',
        noteHint: j['note_hint'] is Map && '${j['note_hint']['kitchen'] ?? ''}'.isNotEmpty ? '${j['note_hint']['kitchen']}' : null,
        noteChips: j['note_hint'] is Map && j['note_hint']['chips'] is List ? [for (final c in j['note_hint']['chips'] as List) '$c'] : const [],
        favorites: j['favorites'] is Map && j['favorites']['ids'] is List ? [for (final id in j['favorites']['ids'] as List) (id as num).toInt()] : const [],
        pinned: j['favorites'] is Map && j['favorites']['pinned'] is List ? [for (final id in j['favorites']['pinned'] as List) (id as num).toInt()] : const [],
        discLine: j['discounts'] is! Map || j['discounts']['line'] != false,
        discCodes: j['discounts'] is! Map || j['discounts']['codes'] != false,
      );

  final int id;

  /// المعرّف العام (روابط الطباعة على الجهاز)
  final String key;
  final String code;
  final String name;
  final Branch branch;
  final String? location;
  final bool isOpen;
  /// وضع المطعم في فرع الصندوق: تبويب «الطاولات» (وضع النادل)
  final bool restaurant;

  /// أنواع الطلب المتاحة في الفرع كما في الويب (dine_in، takeaway، pickup، delivery)
  final List<String> services;

  /// وقت فتح الوردية (شارة الصندوق في شريط البيع)
  final DateTime? openedAt;

  /// التصنيفات صف أعلى الأصناف بدل العمود الجانبي (إعداد الصندوق في الويب)
  final bool catTop;

  /// تلميح ملاحظة المطبخ واقتراحاتها حسب نشاط الفرع كما في الويب (TAS-3700). null من خادم قديم: تلميح عام
  final String? noteHint;
  final List<String> noteChips;

  /// أصناف شريط «الأكثر استخدامًا» كما في الويب (المثبتة ثم الأكثر مبيعًا في الفرع، حتى 12)، والمثبتة منها
  final List<int> favorites;
  final List<int> pinned;

  /// أزرار الخصم الظاهرة من سياسات البيع (TAS-3702): خصم السطر وكود الخصم. خادم قديم: ظاهرة
  final bool discLine;
  final bool discCodes;
}

class Category {
  Category(this.id, this.name);

  factory Category.fromJson(Map<String, dynamic> j) => Category(j['id'], '${j['name']}');

  final int id;
  final String name;
}

class ProductUnit {
  ProductUnit({required this.id, required this.name, required this.factor, required this.price, this.barcode});

  factory ProductUnit.fromJson(Map<String, dynamic> j) =>
      ProductUnit(id: j['id'], name: '${j['name']}', factor: _d(j['factor']), price: _d(j['price']), barcode: j['barcode']?.toString());

  final int? id; // null = الوحدة الأساسية
  final String name;
  final double factor;
  final double price;
  final String? barcode;
}

class Product {
  Product({
    required this.id,
    this.key = '',
    required this.sku,
    required this.name,
    this.category,
    required this.type,
    required this.unit,
    required this.price,
    required this.vatRate,
    this.stock,
    required this.barcodes,
    required this.units,
    this.warrantyMonths,
    this.parentId,
    this.variant = const {},
    this.variantEn,
    this.group,
    this.bundle = const [],
    this.image,
    this.modifiers = const [],
  });

  factory Product.fromJson(Map<String, dynamic> j) => Product(
        id: j['id'],
        key: j['key'] as String? ?? '',
        sku: '${j['sku'] ?? ''}',
        name: '${j['name']}',
        category: j['category']?['name']?.toString(),
        type: '${j['type'] ?? 'product'}',
        unit: '${j['unit'] ?? ''}',
        price: _d(j['price']),
        vatRate: _d(j['vat_rate']),
        stock: j['stock'] == null ? null : _d(j['stock']),
        barcodes: ((j['barcodes'] ?? []) as List).map((e) => '$e').toList(),
        units: ((j['units'] ?? []) as List).map((e) => ProductUnit.fromJson(e)).toList(),
        warrantyMonths: j['warranty_months'] as int?,
        parentId: j['parent_id'] as int?,
        variant: j['variant'] is Map ? (j['variant'] as Map).map((k, v) => MapEntry('$k', '$v')) : const {},
        variantEn: (j['variant_en'] as String?)?.trim().isEmpty ?? true ? null : j['variant_en'] as String,
        group: j['group'] == null ? null : VariantGroup.fromJson(j['group']),
        bundle: ((j['bundle'] ?? []) as List).map((e) => BundlePart(name: '${e['name']}', quantity: _d(e['quantity']))).toList(),
        image: j['image']?.toString(),
        modifiers: ((j['modifiers'] ?? []) as List).map((e) => ModifierGroup.fromJson(e)).toList(),
      );

  final int id;
  /// المعرّف العشوائي في مسارات الـ API (الرقم للعلاقات وجسم الطلب)
  final String key;
  final String sku;
  final String name;
  /// رابط صورة الصنف (WebP مصغّرة) أو null
  final String? image;
  final String? category;
  final String type;
  final String unit;
  final double price;
  final double vatRate;
  final double? stock;
  final List<String> barcodes;
  final List<ProductUnit> units;
  final int? warrantyMonths;
  /// متغير من صنف أب (اللون/المقاس…)
  final int? parentId;
  final Map<String, String> variant;
  /// اسم الحجم بالإنجليزية (TAS-3404)
  final String? variantEn;
  /// في القائمة المجمّعة: الكرت يمثل كل متغيرات الأب
  final VariantGroup? group;
  /// طقم/باقة: مكوناته (المخزون = أطقم متاحة من مكونات موقع الصندوق)
  final List<BundlePart> bundle;

  /// إضافات الصنف (الحجم، الإضافات…) في وضع المطعم
  final List<ModifierGroup> modifiers;

  bool get isBundle => bundle.isNotEmpty;

  /// وسم الصنف بلا رصيد (BUG-4255): «خدمة» للخدمات فقط، والطبق المحضّر والطقم بلا وسم
  String? get noStockLabel => switch (type) { 'service' => 'خدمة', 'digital' => 'منتج رقمي', _ => null };

  String get variantLabel => variant.values.join(' / ');

  /// اسم المتغير بلغة الواجهة: الحجم بالإنجليزية إن كُتب
  String get variantShown => L10n.en && variantEn != null ? variantEn! : variantLabel;

  /// الوحدة الأساسية أولاً ثم العلب/الكراتين
  List<ProductUnit> get allUnits => [ProductUnit(id: null, name: unit, factor: 1, price: price), ...units];

  ProductUnit unitById(int? id) => allUnits.firstWhere((u) => u.id == id, orElse: () => allUnits.first);
}

class BundlePart {
  const BundlePart({required this.name, required this.quantity});

  final String name;
  final double quantity;
}

class VariantGroup {
  VariantGroup({required this.parentId, this.parentKey = '', required this.name, required this.count, required this.priceMin, required this.priceMax, required this.stock, this.image});

  factory VariantGroup.fromJson(Map<String, dynamic> j) => VariantGroup(
      parentId: j['parent_id'], parentKey: j['parent_key'] as String? ?? '', name: '${j['name']}', count: j['count'] ?? 0, priceMin: _d(j['price_min']), priceMax: _d(j['price_max']), stock: j['stock'] == null ? null : _d(j['stock']), image: j['image']?.toString());

  final int parentId;
  final String parentKey;
  final String? image;
  final String name;
  final int count;
  final double priceMin;
  final double priceMax;

  /// null = الأحجام لا تتتبع المخزون (صنف يُحضَّر عند البيع أو خدمة)
  final double? stock;
}

class VariantOption {
  VariantOption(this.name, this.values);

  factory VariantOption.fromJson(Map<String, dynamic> j) => VariantOption('${j['name']}', ((j['values'] ?? []) as List).map((e) => '$e').toList());

  final String name;
  final List<String> values;
}

/// كل متغيرات صنف أب مع خياراته
class VariantSet {
  VariantSet(this.parentId, this.parentKey, this.name, this.options, this.variants, {this.sizes = false});

  factory VariantSet.fromJson(Map<String, dynamic> j) => VariantSet(
        j['parent']['id'],
        j['parent']['key'] as String? ?? '',
        '${j['parent']['name']}',
        ((j['parent']['options'] ?? []) as List).map((e) => VariantOption.fromJson(e)).toList(),
        ((j['data'] ?? []) as List).map((e) => Product.fromJson(e)).toList(),
        sizes: j['parent']['sizes'] == true,
      );

  final int parentId;
  final String parentKey;
  final String name;
  final List<VariantOption> options;
  final List<Product> variants;
  /// أحجام الصنف (TAS-3404): خيار واحد يُختار مع الإضافات في نافذة واحدة
  final bool sizes;

  /// المتغير المطابق لكل الاختيارات
  Product? match(Map<String, String> picked) =>
      variants.where((v) => options.every((o) => v.variant[o.name] == picked[o.name])).firstOrNull;

  /// هل فيه متغير متوفر بهذه القيمة مع باقي الاختيارات الحالية؟
  bool available(String option, String value, Map<String, String> picked) => variants.any((v) =>
      v.variant[option] == value &&
      (v.stock == null || v.stock! > 0) &&
      options.every((o) => o.name == option || picked[o.name] == null || v.variant[o.name] == picked[o.name]));
}

class Customer {
  Customer(this.id, this.name, this.phone, this.vatNumber, {this.key = '', this.loyaltyPoints = 0, this.priceList, this.balance = 0});

  factory Customer.fromJson(Map<String, dynamic> j) => Customer(j['id'], '${j['name']}', j['phone']?.toString(), j['vat_number']?.toString(),
      key: j['key'] as String? ?? '', loyaltyPoints: (j['loyalty_points'] as num?)?.toInt() ?? 0, priceList: (j['price_list'] as Map?)?['name']?.toString(), balance: (j['balance'] as num?)?.toDouble() ?? 0);

  final int id;
  final String key;
  final String name;
  final String? phone;
  final String? vatNumber;
  /// رصيد نقاط الولاء (يُستبدل عند الصندوق)
  final int loyaltyPoints;
  /// الرصيد المستحق على العميل (سالب = له)
  final double balance;
  /// قائمة الأسعار (جملة/شركات) — أسعار الكتالوج والسلة تتبعها
  final String? priceList;
}

class RequestItem {
  RequestItem(this.name, this.unit, this.quantity, this.price, this.discount, this.lineTotal, {this.promotion, this.promotionDiscount = 0});

  factory RequestItem.fromJson(Map<String, dynamic> j) => RequestItem('${j['name'] ?? '—'}', '${j['unit'] ?? ''}',
      _d(j['quantity']), _d(j['price']), _d(j['discount']), _d(j['line_total']),
      promotion: j['promotion'] as String?, promotionDiscount: _d(j['promotion_discount']));

  final String name;
  final String unit;
  final double quantity;
  final double price;
  final double discount;
  final double lineTotal;
  /// العرض الترويجي اللي بيطبقه الصندوق تلقائياً
  final String? promotion;
  final double promotionDiscount;
}

class IssuedInvoice {
  IssuedInvoice(this.id, this.number, this.total, this.vat, this.publicUrl, this.pdfUrl, {this.key = ''});

  factory IssuedInvoice.fromJson(Map<String, dynamic> j) =>
      IssuedInvoice(j['id'], '${j['number']}', _d(j['total']), _d(j['vat']), '${j['public_url']}', '${j['pdf_url']}', key: '${j['key'] ?? ''}');

  /// المعرّف العام: طباعة الإيصال على طابعة الجهاز (TAS-3284)
  final String key;

  final int id;
  final String number;
  final double total;
  final double vat;
  final String publicUrl;
  final String pdfUrl;
}

class InvoiceRequest {
  InvoiceRequest({
    required this.id,
    this.key = '',
    required this.number,
    required this.status,
    required this.statusLabel,
    required this.registerName,
    required this.branchName,
    this.party,
    this.notes,
    this.rejectReason,
    required this.items,
    required this.estimatedTotal,
    this.createdAt,
    this.processedAt,
    this.invoice,
  });

  factory InvoiceRequest.fromJson(Map<String, dynamic> j) => InvoiceRequest(
        id: j['id'],
        key: j['key'] as String? ?? '',
        number: '${j['number']}',
        status: '${j['status']}',
        statusLabel: '${j['status_label']}',
        registerName: '${j['cash_register']?['name'] ?? ''}',
        branchName: '${j['cash_register']?['branch']?['name'] ?? ''}',
        party: j['party']?['name']?.toString(),
        notes: j['notes']?.toString(),
        rejectReason: j['reject_reason']?.toString(),
        items: ((j['items'] ?? []) as List).map((e) => RequestItem.fromJson(e)).toList(),
        estimatedTotal: _d(j['estimated_total']),
        createdAt: DateTime.tryParse('${j['created_at']}')?.toLocal(),
        processedAt: DateTime.tryParse('${j['processed_at']}')?.toLocal(),
        invoice: j['invoice'] == null ? null : IssuedInvoice.fromJson(j['invoice']),
      );

  final int id;
  final String key;
  final String number;
  final String status;
  final String statusLabel;
  final String registerName;
  final String branchName;
  final String? party;
  final String? notes;
  final String? rejectReason;
  final List<RequestItem> items;
  final double estimatedTotal;
  final DateTime? createdAt;
  final DateTime? processedAt;
  final IssuedInvoice? invoice;

  bool get isPending => status == 'pending';
}

/// حالة حضور الموظف اليوم + ملخص الشهر (GET /attendance)
class AttendanceStatus {
  AttendanceStatus.fromJson(Map<String, dynamic> j)
      : name = '${j['employee']['name']}',
        code = '${j['employee']['code']}',
        branch = '${j['employee']['branch']?['name'] ?? ''}',
        shift = (j['employee']['shifts'] as List?)?.map((p) => '${p['start']} – ${p['end']}').join(' · ') ??
            '${j['employee']['shift_start']} – ${j['employee']['shift_end']}',
        isOffDay = j['today']['is_off_day'] == true,
        leave = j['today']['leave']?.toString(),
        checkIn = j['today']['check_in']?.toString(),
        checkOut = j['today']['check_out']?.toString(),
        periods = [
          for (final p in (j['today']['periods'] as List? ?? const [])) (inAt: '${p['in']}', outAt: p['out']?.toString()),
        ],
        lateMinutes = (j['today']['late_minutes'] ?? 0) as int,
        workedMinutes = (j['today']['worked_minutes'] ?? 0) as int,
        canCheckIn = j['today']['can_check_in'] == true,
        canCheckOut = j['today']['can_check_out'] == true,
        presentDays = (j['month']['present_days'] ?? 0) as int,
        workDays = (j['month']['work_days'] ?? 0) as int,
        absentDays = (j['month']['absent_days'] ?? 0) as int,
        monthLate = (j['month']['late_minutes'] ?? 0) as int,
        leaveBalance = j['leave_balance'] == null ? null : _d(j['leave_balance']);

  final String name, code, branch, shift;
  final bool isOffDay, canCheckIn, canCheckOut;
  final String? leave, checkIn, checkOut;

  /// فترات اليوم (يمكن الحضور والانصراف أكثر من مرة)، وoutAt الفارغ = حاضر الآن
  final List<({String inAt, String? outAt})> periods;
  final int lateMinutes, workedMinutes, presentDays, workDays, absentDays, monthLate;

  /// null = المنشأة لا تتابع رصيد الإجازات
  final double? leaveBalance;
}

String minutesLabel(int m) => m < 60 ? trf(':m د', {'m': m}) : '${trf(':h س', {'h': m ~/ 60})}${m % 60 > 0 ? ' ${trf(':m د', {'m': m % 60})}' : ''}';

/// عرض سعر أُرسل للعميل من التطبيق
class Quote {
  Quote({required this.id, this.key = '', required this.number, required this.statusLabel, required this.total, required this.customerName, this.customerPhone, this.publicUrl, this.pdfUrl, this.validUntil});

  final int id;
  final String key;
  final String number;
  final String statusLabel;
  final double total;
  final String customerName;
  final String? customerPhone;
  final String? publicUrl;
  final String? pdfUrl;
  final String? validUntil;

  factory Quote.fromJson(Map<String, dynamic> j) => Quote(
        id: j['id'] as int,
        key: j['key'] as String? ?? '',
        number: '${j['order_number'] ?? j['number']}',
        statusLabel: '${j['status_label']}',
        total: (j['total'] as num).toDouble(),
        customerName: '${j['customer']?['name'] ?? ''}',
        customerPhone: j['customer']?['phone'] as String?,
        publicUrl: j['public_url'] as String?,
        pdfUrl: j['pdf_url'] as String?,
        validUntil: j['valid_until'] as String?,
      );
}

/// إشعار للموظف: اعتماد/رفض/طلب من المورد لطلب الشراء، أو تحصيل/رفض طلب الفاتورة
class StaffNote {
  StaffNote({required this.id, required this.kind, required this.title, required this.body, required this.tone, this.refType, this.refId, this.refKey, this.read = false, this.createdAt});

  factory StaffNote.fromJson(Map<String, dynamic> j) => StaffNote(
        id: '${j['id']}',
        kind: '${j['kind'] ?? ''}',
        title: '${j['title'] ?? ''}',
        body: '${j['body'] ?? ''}',
        tone: '${j['tone'] ?? 'info'}',
        refType: j['ref_type'] as String?,
        refId: (j['ref_id'] as num?)?.toInt(),
        refKey: j['ref_key'] as String?,
        read: j['read'] == true,
        createdAt: DateTime.tryParse('${j['created_at']}')?.toLocal(),
      );

  final String id, kind, title, body, tone;
  final String? refType;
  final int? refId;
  /// مفتاح العنصر في مسار الـ API (لفتح التفاصيل)
  final String? refKey;
  bool read;
  final DateTime? createdAt;
}

/// مجموعة إضافات: [min] الحد الأدنى للاختيار (1 = إجباري)، و[max] الحد الأعلى (null = بلا حد).
/// [allowQty]: يتكرر الخيار بعدد، والحدان على مجموع الأعداد (بكج 6 حبات: كلاسيك 2، ماربل 3…)
class ModifierGroup {
  ModifierGroup({required this.id, required this.name, required this.min, this.max, this.allowQty = false, required this.options});

  factory ModifierGroup.fromJson(Map<String, dynamic> j) => ModifierGroup(
        id: j['id'],
        name: '${j['name']}',
        min: (j['min'] as num?)?.toInt() ?? 0,
        max: (j['max'] as num?)?.toInt(),
        allowQty: j['allow_qty'] == true,
        options: ((j['options'] ?? []) as List)
            .map((o) => ModifierOption(id: o['id'], name: '${o['name']}', price: _d(o['price']), isDefault: o['default'] == true, maxQty: (o['max_qty'] as num?)?.toInt(), image: o['image'] as String?))
            .toList(),
      );

  final int id;
  final String name;
  final int min;
  final int? max;
  final bool allowQty;
  final List<ModifierOption> options;

  bool get single => max == 1 && !allowQty;
}

class ModifierOption {
  ModifierOption({required this.id, required this.name, required this.price, this.isDefault = false, this.maxQty, this.image});

  final int id;
  final String name;
  final double price;
  final bool isDefault;

  /// حد هذا الخيار في مجموعة التكرار بعدد (null = بلا حد)
  final int? maxQty;

  /// صورة الخيار (المرفوعة له أو صورة الصنف المرتبط، TAS-3647)
  final String? image;
}
