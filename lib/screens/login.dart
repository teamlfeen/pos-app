import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../state.dart';
import '../widgets.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  late final _server = TextEditingController(text: context.read<AppState>().server);
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _hide = true;
  bool _busy = false;
  bool _showServer = !kIsWeb;
  String? _error;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<AppState>().login(_server.text, _email.text, _password.text);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Center(child: BrandMark(size: 64)),
                  const SizedBox(height: 18),
                  Text('تطبيق الموظف', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text('جهّز سلة العميل وأرسلها للصندوق، والكاشير يحصّل ويصدر الفاتورة.',
                      textAlign: TextAlign.center, style: TextStyle(color: c.onSurfaceVariant, height: 1.6)),
                  const SizedBox(height: 28),
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    textDirection: TextDirection.ltr,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'البريد الإلكتروني', prefixIcon: Icon(Icons.alternate_email_rounded)),
                    validator: (v) => (v ?? '').contains('@') ? null : 'اكتب بريد صحيح',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _password,
                    obscureText: _hide,
                    textDirection: TextDirection.ltr,
                    autofillHints: const [AutofillHints.password],
                    onFieldSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: 'كلمة المرور',
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                      suffixIcon: IconButton(
                        tooltip: _hide ? 'إظهار' : 'إخفاء',
                        icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        onPressed: () => setState(() => _hide = !_hide),
                      ),
                    ),
                    validator: (v) => (v ?? '').isEmpty ? 'اكتب كلمة المرور' : null,
                  ),
                  if (_showServer) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _server,
                      keyboardType: TextInputType.url,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(labelText: 'عنوان السيرفر', prefixIcon: Icon(Icons.dns_outlined), hintText: 'https://pos.example.com'),
                      validator: (v) => Uri.tryParse(v ?? '')?.hasScheme == true ? null : 'العنوان يبدأ بـ http:// أو https://',
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    ErrorBox(_error!),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4)) : const Text('دخول'),
                  ),
                  if (!_showServer)
                    TextButton.icon(
                      onPressed: () => setState(() => _showServer = true),
                      icon: const Icon(Icons.dns_outlined, size: 18),
                      label: const Text('تغيير السيرفر'),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
