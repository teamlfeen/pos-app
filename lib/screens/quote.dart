import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../models.dart';
import '../printing.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';
import '../l10n.dart';
import 'checkout.dart' show printWithFeedback;

/// يجهّز عرض سعر من السلة: لو ما فيه عميل مسجل يطلب الاسم والجوال، ثم يفتح شاشة المشاركة
Future<void> startQuote(BuildContext context) async {
  final app = context.read<AppState>();
  String? name, phone;
  if (app.customer == null) {
    final res = await showDialog<(String, String)>(context: context, builder: (_) => const _BuyerDialog());
    if (res == null) return;
    (name, phone) = res;
  }
  try {
    final q = await app.createQuote(buyerName: name, buyerPhone: phone);
    if (!context.mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => QuoteScreen(quote: q)));
  } on ApiException catch (e) {
    if (context.mounted) toast(context, e.message);
  }
}

class _BuyerDialog extends StatefulWidget {
  const _BuyerDialog();

  @override
  State<_BuyerDialog> createState() => _BuyerDialogState();
}

class _BuyerDialogState extends State<_BuyerDialog> {
  final _name = TextEditingController(), _phone = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('عرض سعر لعميل')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: _name, autofocus: true, decoration: InputDecoration(labelText: tr('اسم العميل'), prefixIcon: Icon(Icons.person_outline_rounded))),
          const SizedBox(height: 10),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: tr('الجوال (لإرسال الرابط واتساب)'), hintText: '05xxxxxxxx', prefixIcon: Icon(Icons.phone_iphone_rounded)),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء'))),
          FilledButton(
            onPressed: () {
              if (_name.text.trim().isEmpty) return toast(context, tr('اكتب اسم العميل'));
              Navigator.pop(context, (_name.text.trim(), _phone.text.trim()));
            },
            child: Text(tr('إنشاء العرض')),
          ),
        ],
      );
}

/// العرض جاهز: باركود يمسحه العميل، واتساب، PDF، نسخ الرابط
class QuoteScreen extends StatelessWidget {
  const QuoteScreen({super.key, required this.quote});

  final Quote quote;

  String _fix(BuildContext context, String url) {
    final server = Uri.tryParse(context.read<AppState>().server);
    final u = Uri.tryParse(url);
    if (server == null || u == null || !server.hasAuthority) return url;
    return u.replace(scheme: server.scheme, host: server.host, port: server.hasPort ? server.port : null).toString();
  }

  Future<void> _open(BuildContext context, String url) async {
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) toast(context, tr('تعذّر فتح الرابط'));
  }

  String? _whatsapp(String link) {
    var p = (quote.customerPhone ?? '').replaceAll(RegExp(r'\D'), '');
    if (p.isEmpty) return null;
    if (p.startsWith('05')) p = '966${p.substring(1)}';
    final text = 'مرحباً ${quote.customerName}،\nعرض السعر ${quote.number} بمبلغ ${money(quote.total)}\n$link';
    return 'https://wa.me/$p?text=${Uri.encodeComponent(text)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final link = _fix(context, quote.publicUrl ?? '');
    final wa = _whatsapp(link);
    return Scaffold(
      appBar: AppBar(title: Text(tr('عرض السعر'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              Row(children: [
                const Icon(Icons.request_quote_outlined),
                const SizedBox(width: 8),
                Text(quote.number, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const Spacer(),
                Text(money(quote.total), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ]),
              const SizedBox(height: 6),
              InfoRow(tr('العميل'), quote.customerName),
              if (quote.validUntil != null) InfoRow(tr('صالح حتى'), '\u2066${quote.validUntil!}\u2069'),
              InfoRow(tr('الحالة'), quote.statusLabel),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.outline)),
                child: QrImageView(data: link, size: 190, backgroundColor: Colors.white, padding: EdgeInsets.zero),
              ),
              const SizedBox(height: 8),
              Text(tr('العميل يمسح الباركود ويوافق على العرض من جواله'), style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5), textAlign: TextAlign.center),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: wa == null ? null : () => _open(context, wa),
                  icon: const Icon(Icons.chat_rounded, size: 19),
                  label: Text(wa == null ? tr('ما فيه جوال للعميل') : tr('إرسال واتساب')),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: OutlinedButton.icon(onPressed: () => _open(context, _fix(context, quote.pdfUrl ?? link)), icon: const Icon(Icons.picture_as_pdf_outlined, size: 19), label: const Text('PDF'))),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: link));
                      toast(context, tr('نُسخ رابط العرض'));
                    },
                    icon: const Icon(Icons.copy_rounded, size: 19),
                    label: Text(tr('نسخ الرابط')),
                  ),
                ),
              ]),
              if (DevicePrinter.osPrint && quote.pdfUrl != null) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => printWithFeedback(context, () => OsPrint.printPdf(_fix(context, quote.pdfUrl!), name: quote.number)),
                    icon: const Icon(Icons.print_outlined, size: 19),
                    label: Text(tr('طباعة')),
                  ),
                ),
              ],
            ]),
          ),
        ),
        const SizedBox(height: 8),
        Text(tr('لما يوافق العميل يتأكد العرض أمر بيع من شاشة «عروض الأسعار» في النظام، ويتحول لفاتورة عند الاستلام.'),
            style: TextStyle(color: c.onSurfaceVariant, fontSize: 12.5), textAlign: TextAlign.center),
      ]),
    );
  }
}
