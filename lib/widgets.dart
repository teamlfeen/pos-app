import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'l10n.dart';

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(size * .28)),
      // علامة لفين (TAS-3096) بلون النص فوق الخلفية، فتنقلب مع الوضع الداكن
      child: Image.asset('assets/brand/mark.png', width: size * .6, height: size * .6, color: c.onPrimary, semanticLabel: 'لفين'),
    );
  }
}

/// شعار المتجر في شاشات العمل (TAS-3700): كما في نقطة البيع بالويب، بلا علامة لفين. بلا شعار (أو تعذّر تحميله) لا يظهر شيء
class StoreLogo extends StatelessWidget {
  const StoreLogo(this.url, {super.key, this.size = 44});

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (url == null || url!.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: size,
        height: size,
        color: Colors.white,
        padding: const EdgeInsets.all(3),
        child: Image.network(url!, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink()),
      ),
    );
  }
}

class ErrorBox extends StatelessWidget {
  const ErrorBox(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.error.withValues(alpha: .08), borderRadius: BorderRadius.circular(12), border: Border.all(color: c.error.withValues(alpha: .35))),
      child: Row(children: [
        Icon(Icons.error_outline_rounded, color: c.error, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: TextStyle(color: c.error, height: 1.5))),
      ]),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.subtitle, this.action});

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: c.surfaceContainerHigh, shape: BoxShape.circle),
            child: Icon(icon, size: 34, color: c.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle!, textAlign: TextAlign.center, style: TextStyle(color: c.onSurfaceVariant, height: 1.6)),
          ],
          if (action != null) ...[const SizedBox(height: 18), action!],
        ]),
      ),
    );
  }
}

/// صف «عنوان : قيمة» في الملخصات
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Text(label, style: TextStyle(color: bold ? c.onSurface : c.onSurfaceVariant, fontWeight: bold ? FontWeight.w700 : null)),
        // القيمة تأخذ كل ما بقي من السطر (Spacer مع Flexible كانا يقسمانه نصفين فيلتف IMEI والأسماء الطويلة)
        const SizedBox(width: 16),
        Expanded(
          child: Text(value, textAlign: TextAlign.end, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w600, fontSize: bold ? 17 : null)),
        ),
      ]),
    );
  }
}

/// صورة الصنف 48×48 (أو [child] لو ما له صورة أو فشل التحميل)
class ProductThumb extends StatelessWidget {
  const ProductThumb({super.key, this.image, required this.child, this.size = 48});

  final String? image;
  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final box = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
      child: child,
    );
    if (image == null) return box;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: size,
        height: size,
        color: Colors.white,
        child: Image.network(image!, fit: BoxFit.contain, errorBuilder: (_, _, _) => box),
      ),
    );
  }
}


/// رمز العنوان الوطني (الدبوس فقط) بجوار عنوان العميل، بتدرّج الشعار الرسمي، ولونه الأوسط يفتح في الوضع الداكن (TAS-3807، مثل components/na-pin في الموقع).
class NaPin extends StatelessWidget {
  const NaPin({super.key, this.size = 15});
  final double size;

  static String svg(bool dark) =>
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke-linecap="round"><defs><linearGradient id="na" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#16a6c9"/><stop offset=".55" stop-color="${dark ? '#a197f2' : '#5a4fa8'}"/><stop offset="1" stop-color="#e3263b"/></linearGradient></defs><g stroke="url(#na)"><path d="M12 20.2 7.1 12.6a5.6 5.6 0 1 1 9.8 0Z" stroke-width="1.9" stroke-linejoin="round"/><path d="M9.2 2.3a8.6 8.6 0 0 1 6.1.4" stroke-width="1.4" stroke-dasharray="2.2 1.1"/><path d="M5.6 4.9A8.4 8.4 0 0 0 4.1 12.4M18.4 4.9a8.4 8.4 0 0 1 1.5 7.5" stroke-width="1.5" stroke-dasharray="2.6 1.2"/><path d="M5.4 15.2 9.6 21.4M18.6 15.2 14.4 21.4" stroke-width="1.4" stroke-dasharray="2.4 1.1"/></g></svg>';

  @override
  Widget build(BuildContext context) => Semantics(
        label: tr('العنوان الوطني'),
        child: SvgPicture.string(svg(Theme.of(context).brightness == Brightness.dark), width: size, height: size),
      );
}

/// سطر عنوان العميل يسبقه رمز العنوان الوطني
class NaAddress extends StatelessWidget {
  const NaAddress(this.text, {super.key, this.maxLines = 2, this.style});
  final String text;
  final int maxLines;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsetsDirectional.only(top: 2, end: 4), child: NaPin(size: (style?.fontSize ?? 14) + 1)),
        Expanded(child: Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style)),
      ]);
}
