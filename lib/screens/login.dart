import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../widgets.dart';
import '../l10n.dart';
import 'customer_display.dart' show kKiosk;
import 'second_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  // بريد مع كلمة المرور، أو جوال وحده يُرسل إليه رمز الدخول (TAS-3199)
  final _email = TextEditingController();
  bool _byEmail = false;
  final _password = TextEditingController();
  bool _hide = true;
  bool _busy = false;
  String? _error;

  // التحقق بخطوتين (TAS-3101): بعد كلمة المرور يطلب الخادم رمزًا
  TwoFactorRequired? _tf;
  final _code = TextEditingController();
  int _wait = 0;
  Timer? _timer;

  static const _methodLabels = {'sms': 'رمز على الجوال', 'email': 'رمز على البريد', 'totp': 'تطبيق المصادقة'};

  @override
  void initState() {
    super.initState();
    _email.addListener(() {
      if (_byEmail != _email.text.contains('@')) setState(() => _byEmail = !_byEmail);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    await _run(() async {
      if (_tf == null) {
        await context.read<AppState>().login(context.read<AppState>().server, _email.text, _byEmail ? _password.text : '');
      } else {
        await context.read<AppState>().verifyLogin(_tf!.challenge, _code.text);
      }
    });
  }

  Future<void> _resend([String? method]) => _run(() async {
    _showTf(await context.read<AppState>().api.twoFactorResend(_tf!.challenge, method: method));
    _code.clear();
  });

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on TwoFactorRequired catch (t) {
      _showTf(t);
    } on ApiException catch (e) {
      setState(() {
        _error = e.message;
        if (e.code == 'TWO_FACTOR_EXPIRED') _back(); // انتهى التحدي: العودة إلى كلمة المرور
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showTf(TwoFactorRequired t) {
    _timer?.cancel();
    setState(() {
      _tf = t;
      _wait = t.resendIn;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _wait <= 0) return timer.cancel();
      setState(() => _wait--);
    });
  }

  void _back() {
    _timer?.cancel();
    _tf = null;
    _code.clear();
  }

  List<Widget> _codeStep(ColorScheme c) {
    final t = _tf!;
    return [
      Text(
        t.message,
        textAlign: TextAlign.center,
        style: TextStyle(color: c.onSurfaceVariant, height: 1.6),
      ),
      if (t.debugCode != null) ...[
        const SizedBox(height: 8),
        Text(
          trf('بيئة التجربة — الرمز: :code', {'code': '${t.debugCode}'}),
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ],
      const SizedBox(height: 16),
      TextFormField(
        controller: _code,
        autofocus: true,
        keyboardType: TextInputType.visiblePassword,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        autofillHints: const [AutofillHints.oneTimeCode],
        style: const TextStyle(fontSize: 22, letterSpacing: 6),
        onFieldSubmitted: (_) => _submit(),
        decoration: InputDecoration(labelText: tr('رمز التحقق'), helperText: tr('أو اكتب أحد رموز الاسترداد.')),
        validator: (v) => (v ?? '').trim().length < 6 ? tr('اكتب الرمز') : null,
      ),
      if (_error != null) ...[const SizedBox(height: 14), ErrorBox(_error!)],
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _busy ? null : _submit,
        child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4)) : Text(tr('تحقق ودخول')),
      ),
      if (t.method != 'totp' && t.canResend)
        TextButton(onPressed: _busy || _wait > 0 ? null : () => _resend(), child: Text(_wait > 0 ? trf('إعادة الإرسال (:n)', {'n': _wait}) : tr('إعادة الإرسال'))),
      if (t.methods.length > 1)
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final m in t.methods)
              if (m != t.method) ActionChip(label: Text(tr(_methodLabels[m] ?? m)), onPressed: _busy ? null : () => _resend(m)),
          ],
        ),
      TextButton(onPressed: _busy ? null : () => setState(_back), child: Text(tr('العودة إلى الدخول'))),
    ];
  }

  Future<void> _customerDisplay() async {
    final app = context.read<AppState>();
    // جهاز كاشير بشاشتين (BUG-4064): شاشة العميل على الشاشة الأمامية، وتبقى هذه الشاشة للكاشير
    final second = await SecondScreen.info();
    if (!mounted) return;
    if (second?.display ?? false) {
      final on = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('شاشة العميل على الشاشة الأمامية')),
          content: Text(tr('في هذا الجهاز شاشة ثانية مواجهة للعميل. تعرض كود الربط، فتربطها من نقطة البيع ← شاشة العميل، ثم تعرض سلة العميل وإجماليها. وتعود وحدها بعد كل تشغيل، وتبقى هذه الشاشة للكاشير.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('إلغاء'))),
            FilledButton(key: const Key('secondScreenOk'), onPressed: () => Navigator.pop(c, true), child: Text(tr('تشغيلها على الشاشة الأمامية'))),
          ],
        ),
      );
      if (on != true || !mounted) return;
      final r = await SecondScreen.set(true, app.server);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(SecondScreen.message(r))));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('شاشة العميل على هذا الجهاز')),
        content: Text(tr('يعرض الجهاز كود الربط، فتربطه من نقطة البيع ← شاشة العميل، ثم يعرض سلة العميل وإجماليها بملء الشاشة. ويفتح عليها في كل تشغيل، وتبقى الشاشة مضاءة. للخروج اضغط مطوّلًا على الزاوية العلوية.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('إلغاء'))),
          FilledButton(key: const Key('csModeOk'), onPressed: () => Navigator.pop(c, true), child: Text(tr('متابعة'))),
        ],
      ),
    );
    if (ok != true) return;
    // أندرويد: يصير التطبيق خيارًا للشاشة الرئيسية، فيفتح بعد تشغيل الجهاز ولا يُخرج منه بزر الرئيسية
    try {
      await kKiosk.invokeMethod('home', true);
    } on MissingPluginException {
      // الآيباد ونسخة الويب: وضع التطبيق الواحد من Apple Configurator (الدليل في /cs)
    } on PlatformException {
      // جهاز لا يدعمها
    }
    await app.setCustomerDisplay(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: BrandMark(size: 64)),
                    const SizedBox(height: 18),
                    Text(
                      'لفين plus',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'LFEEN Plus',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.onSurfaceVariant, fontWeight: FontWeight.w600, letterSpacing: .5),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      tr('البيع والطلبات واستلام السيارات والأجهزة من جهاز واحد.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.onSurfaceVariant, height: 1.6),
                    ),
                    const SizedBox(height: 28),
                    if (_tf != null)
                      ..._codeStep(c)
                    else ...[
                      TextFormField(
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        textDirection: TextDirection.ltr,
                        autofillHints: const [AutofillHints.username],
                        onFieldSubmitted: (_) => _byEmail ? null : _submit(),
                        decoration: InputDecoration(
                          labelText: tr('رقم الجوال أو البريد الإلكتروني'),
                          helperText: tr('بالجوال يصلك رمز دخول، وبالبريد تكتب كلمة المرور.'),
                          prefixIcon: Icon(Icons.person_outline_rounded),
                        ),
                        validator: (v) {
                          final t = (v ?? '').trim();
                          return t.contains('@') || RegExp(r'^\+?[0-9٠-٩ ]{9,15}$').hasMatch(t) ? null : tr('اكتب بريدًا صحيحًا أو رقم جوال');
                        },
                      ),
                      if (_byEmail) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _password,
                          obscureText: _hide,
                          textDirection: TextDirection.ltr,
                          autofillHints: const [AutofillHints.password],
                          onFieldSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: tr('كلمة المرور'),
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              tooltip: _hide ? tr('إظهار') : tr('إخفاء'),
                              icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                              onPressed: () => setState(() => _hide = !_hide),
                            ),
                          ),
                          validator: (v) => (v ?? '').isEmpty ? tr('اكتب كلمة المرور') : null,
                        ),
                      ],
                      if (_error != null) ...[const SizedBox(height: 14), ErrorBox(_error!)],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4)) : Text(_byEmail ? tr('دخول') : tr('إرسال رمز الدخول')),
                      ),
                      // جهاز ثابت أمام العميل (TAS-3445): يصير شاشة عميل بلا دخول، ويفتح عليها في كل تشغيل.
                      // ليس في نسخة الويب: شاشة العميل في المتصفح هي /cs نفسها
                      if (!kIsWeb) ...[
                        const SizedBox(height: 28),
                        OutlinedButton.icon(
                          key: const Key('csMode'),
                          onPressed: _busy ? null : _customerDisplay,
                          icon: const Icon(Icons.tv_rounded),
                          label: Text(tr('استخدام هذا الجهاز شاشةً للعميل')),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
