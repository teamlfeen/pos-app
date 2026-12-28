import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../state.dart';
import '../theme.dart';
import 'catalog.dart';
import '../l10n.dart';

/// مسح متواصل: كل باركود يضاف للسلة، ونفس الكود يتجاهل لثانيتين (حتى ما يتكرر من نفس اللقطة)
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.all], detectionSpeed: DetectionSpeed.normal);
  final _manual = TextEditingController();
  String? _last;
  DateTime _lastAt = DateTime(2000);
  int _added = 0;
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
    if (await addByBarcode(context, code)) setState(() => _added++);
    _busy = false;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(tr('مسح الباركود'), style: TextStyle(color: Colors.white)),
        actions: [
          IconButton(tooltip: tr('الفلاش'), onPressed: _controller.toggleTorch, icon: const Icon(Icons.flash_on_rounded)),
          IconButton(tooltip: tr('تبديل الكاميرا'), onPressed: _controller.switchCamera, icon: const Icon(Icons.cameraswitch_rounded)),
        ],
      ),
      body: Stack(children: [
        Positioned.fill(
          child: MobileScanner(
            controller: _controller,
            onDetect: (capture) {
              final v = capture.barcodes.firstOrNull?.rawValue;
              if (v != null) _handle(v);
            },
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(tr('الكاميرا غير متاحة على هذا الجهاز.\nاكتب الباركود يدوياً تحت.'),
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withValues(alpha: .85), height: 1.7)),
              ),
            ),
          ),
        ),
        // إطار التصويب
        Center(
          child: Container(
            width: 260,
            height: 160,
            decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 2.4), borderRadius: BorderRadius.circular(18)),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 16,
          child: SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999)),
                child: Text(trf('أُضيف :added · السلة :n أصناف · :total', {'added': _added, 'n': app.cartCount, 'total': money(app.cartTotal)}),
                    style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 12),
              Theme(
                data: buildTheme(Brightness.dark),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _manual,
                      textDirection: TextDirection.ltr,
                      onSubmitted: (v) {
                        _handle(v);
                        _manual.clear();
                      },
                      decoration: InputDecoration(hintText: tr('أو اكتب الباركود'), prefixIcon: Icon(Icons.keyboard_rounded)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('تم'))),
                ]),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
