import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../adaptive.dart';
import '../api.dart';
import '../models.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import '../l10n.dart';
import 'checkout.dart';

const _filters = <String?, String>{null: 'الكل', 'pending': 'بانتظار الكاشير', 'accepted': 'صدرت', 'rejected': 'مرفوضة', 'cancelled': 'ملغاة'};

class RequestsScreen extends StatefulWidget {
  const RequestsScreen({super.key});

  @override
  State<RequestsScreen> createState() => RequestsScreenState();
}

class RequestsScreenState extends State<RequestsScreen> {
  String? _status;
  final List<InvoiceRequest> _items = [];
  int _page = 1;
  bool _hasMore = false;
  bool _loading = false;
  String? _error;
  Timer? _poll;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    refresh();
    // تحديث تلقائي طالما فيه طلبات معلّقة
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!_loading && _items.any((r) => r.isPending)) refresh(silent: true);
    });
    _scroll.addListener(() {
      if (_hasMore && !_loading && _scroll.position.extentAfter < 300) _load(more: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> refresh({bool silent = false}) => _load(silent: silent);

  Future<void> _load({bool more = false, bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    _error = null;
    try {
      final page = await context.read<AppState>().api.requests(status: _status, page: more ? _page + 1 : 1);
      if (!mounted) return;
      setState(() {
        if (!more) _items.clear();
        _items.addAll(page.items);
        _page = page.page;
        _hasMore = page.hasMore;
      });
    } on ApiException catch (e) {
      if (mounted && !silent) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('طلباتي')), actions: [IconButton(tooltip: tr('تحديث'), onPressed: refresh, icon: const Icon(Icons.refresh_rounded))]),
      body: Column(children: [
        SizedBox(
          height: 46,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
            for (final f in _filters.entries)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8, bottom: 6),
                child: ChoiceChip(
                  label: Text(tr(f.value),
                      style: TextStyle(color: _status == f.key ? Theme.of(context).colorScheme.onPrimary : null, fontWeight: _status == f.key ? FontWeight.w700 : null)),
                  selected: _status == f.key,
                  showCheckmark: false,
                  onSelected: (_) {
                    setState(() => _status = f.key);
                    refresh();
                  },
                ),
              ),
          ]),
        ),
        if (_loading && _items.isEmpty) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _error != null && _items.isEmpty
              ? EmptyState(icon: Icons.wifi_off_rounded, title: _error!, action: OutlinedButton(onPressed: refresh, child: Text(tr('إعادة المحاولة'))))
              : !_loading && _items.isEmpty
                  ? EmptyState(icon: Icons.receipt_long_outlined, title: tr('لا توجد طلبات'), subtitle: tr('جهّز السلة وأرسلها للصندوق، وتابع حالتها هنا.'))
                  : RefreshIndicator(
                      onRefresh: refresh,
                      child: ListView.separated(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) => _RequestTile(_items[i], onChanged: refresh),
                      ),
                    ),
        ),
      ]),
    );
  }
}

class _RequestTile extends StatelessWidget {
  const _RequestTile(this.r, {required this.onChanged});

  final InvoiceRequest r;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      color: MasterDetail.selectedOf(context) == r.key ? c.secondaryContainer : null,
      child: InkWell(
        onTap: () async {
          await MasterDetail.open(context, RequestDetailScreen(requestKey: r.key, initial: r), id: r.key);
          onChanged();
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(r.number, style: const TextStyle(fontWeight: FontWeight.w700))),
              const SizedBox(width: 8),
              StatusChip(r.status, r.statusLabel),
            ]),
            const SizedBox(height: 6),
            Text(trf(':n أصناف · :register', {'n': r.items.length, 'register': r.registerName}) + (r.party != null ? ' · ${r.party}' : ''), style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 8),
            Row(children: [
              Text(dateTime(r.createdAt), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
              const Spacer(),
              Text(r.invoice != null ? money(r.invoice!.total) : '≈ ${money(r.estimatedTotal)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
            ]),
            if (r.invoice != null) ...[
              const SizedBox(height: 6),
              Row(children: [
                const Icon(Icons.receipt_rounded, size: 16),
                const SizedBox(width: 4),
                Text(r.invoice!.number, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}

class RequestDetailScreen extends StatefulWidget {
  const RequestDetailScreen({super.key, required this.requestKey, this.initial});

  final String requestKey;
  final InvoiceRequest? initial;

  @override
  State<RequestDetailScreen> createState() => _RequestDetailScreenState();
}

class _RequestDetailScreenState extends State<RequestDetailScreen> {
  late InvoiceRequest? _r = widget.initial;
  Timer? _poll;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
    // الكاشير يصدر الفاتورة خلال ثواني: نتابع الحالة لحد ما تتغير
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_r?.isPending ?? true) _reload();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final r = await context.read<AppState>().api.request(widget.requestKey);
      if (!mounted) return;
      final wasPending = _r?.isPending ?? false;
      setState(() => _r = r);
      if (wasPending && r.status == 'accepted') toast(context, trf('صدرت الفاتورة :n', {'n': r.invoice?.number ?? ''}));
    } catch (_) {}
  }

  Future<void> _cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('إلغاء الطلب؟')),
        content: Text(tr('سيختفي الطلب من شاشة الكاشير.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('رجوع'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('إلغاء الطلب'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await context.read<AppState>().api.cancelRequest(widget.requestKey);
      if (mounted) setState(() => _r = r);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    final c = Theme.of(context).colorScheme;
    if (r == null) return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
    final s = statusStyle(context, r.status);
    return Scaffold(
      appBar: AppBar(title: Text(r.number, textDirection: TextDirection.ltr)),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          // الحالة
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: s.bg, borderRadius: BorderRadius.circular(18)),
            child: Row(children: [
              Icon(s.icon, color: s.fg, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.statusLabel, style: TextStyle(color: s.fg, fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    switch (r.status) {
                      'pending' => trf('الطلب ظاهر على :register، والكاشير يحصّل ويصدر الفاتورة.', {'register': r.registerName}),
                      'accepted' => trf('صدرت :time — أعطِ العميل الرابط أو خلّه يمسح الباركود.', {'time': dateTime(r.processedAt)}),
                      'rejected' => r.rejectReason == null ? tr('رفض الكاشير الطلب.') : trf('السبب: :reason', {'reason': r.rejectReason!}),
                      _ => tr('أُلغي الطلب.'),
                    },
                    style: TextStyle(color: s.fg.withValues(alpha: .85), height: 1.5),
                  ),
                ]),
              ),
              if (r.isPending) SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: s.fg)),
            ]),
          ),
          if (r.invoice != null) ...[const SizedBox(height: 12), _InvoiceCard(r.invoice!)],
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(tr('الأصناف'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 6),
                for (final it in r.items) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(it.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text('${qty(it.quantity)} ${it.unit} × ${money(it.price)}${it.discount > 0 ? ' − ${money(it.discount)}' : ''}',
                              style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
                          if (it.promotion != null && it.promotionDiscount > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text('🏷 ${it.promotion} − ${money(it.promotionDiscount)}',
                                  style: TextStyle(color: c.primary, fontSize: 12, fontWeight: FontWeight.w600)),
                            ),
                        ]),
                      ),
                      Text(money(it.lineTotal), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ]),
                  ),
                  if (it != r.items.last) const Divider(),
                ],
                const Divider(height: 20),
                if (r.invoice != null) ...[
                  InfoRow(tr('الضريبة'), money(r.invoice!.vat)),
                  InfoRow(tr('إجمالي الفاتورة'), money(r.invoice!.total), bold: true),
                ] else
                  InfoRow(tr('الإجمالي التقديري'), money(r.estimatedTotal), bold: true),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(children: [
                InfoRow(tr('الصندوق'), r.registerName),
                InfoRow(tr('الفرع'), r.branchName),
                InfoRow(tr('العميل'), r.party ?? tr('عميل نقدي')),
                InfoRow(tr('وقت الطلب'), dateTime(r.createdAt)),
                if (r.notes != null) InfoRow(tr('ملاحظة'), r.notes!),
              ]),
            ),
          ),
          if (r.isPending) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(onPressed: _busy ? null : _cancel, icon: const Icon(Icons.block_rounded), label: Text(tr('إلغاء الطلب'))),
          ],
        ]),
      ),
    );
  }
}

/// الفاتورة الصادرة: باركود للعميل + فتح الرابط + PDF + نسخ
class _InvoiceCard extends StatelessWidget {
  const _InvoiceCard(this.inv);

  final IssuedInvoice inv;

  /// الرابط يُبنى بعنوان السيرفر اللي يتصل فيه التطبيق (APP_URL ممكن يكون localhost)
  String _fix(BuildContext context, String url) {
    final server = Uri.tryParse(context.read<AppState>().server);
    final u = Uri.tryParse(url);
    if (server == null || u == null || !server.hasAuthority) return url;
    return u.replace(scheme: server.scheme, host: server.host, port: server.hasPort ? server.port : null).toString();
  }

  Future<void> _open(BuildContext context, String url) async {
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) toast(context, tr('تعذّر فتح الرابط'));
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final link = _fix(context, inv.publicUrl);
    final pdf = _fix(context, inv.pdfUrl);
    final printer = context.watch<AppState>().printer;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          Row(children: [
            const Icon(Icons.receipt_rounded),
            const SizedBox(width: 8),
            Text(inv.number, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const Spacer(),
            Text(money(inv.total), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          ]),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.outline)),
            child: QrImageView(data: link, size: 190, backgroundColor: Colors.white, padding: EdgeInsets.zero),
          ),
          const SizedBox(height: 8),
          Text(tr('العميل يمسح الباركود ويفتح فاتورته'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5)),
          const SizedBox(height: 14),
          // جهاز بطابعة مدمجة (Sunmi): الإيصال الحراري على طابعته بدل فتح نسخة A4 في المتصفح
          if (printer.ready && inv.key.isNotEmpty) ...[
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: printer.busy ? null : () => printWithFeedback(context, () => context.read<AppState>().printOnDevice('invoice', inv.key)),
                icon: printer.busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.print_rounded, size: 19),
                label: Text(printer.busy ? tr('جارٍ الطباعة…') : tr('طباعة الإيصال')),
              ),
            ),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: printer.ready
                ? OutlinedButton.icon(onPressed: () => _open(context, link), icon: const Icon(Icons.open_in_new_rounded, size: 19), label: Text(tr('فتح الفاتورة')))
                : FilledButton.icon(onPressed: () => _open(context, link), icon: const Icon(Icons.open_in_new_rounded, size: 19), label: Text(tr('فتح الفاتورة'))),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: () => _open(context, pdf), icon: const Icon(Icons.picture_as_pdf_outlined, size: 19), label: const Text('PDF'))),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: link));
                  toast(context, tr('نُسخ رابط الفاتورة'));
                },
                icon: const Icon(Icons.copy_rounded, size: 19),
                label: Text(tr('نسخ الرابط')),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
