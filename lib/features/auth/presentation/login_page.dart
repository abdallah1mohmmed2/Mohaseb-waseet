import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/firebase_auth_service.dart';
import '../../../core/sync/firebase_usage_meter.dart';
import 'tenant_gate.dart';

class LoginPage extends StatefulWidget {
  const LoginPage(
      {super.key, required this.onToggleTheme, required this.firebaseReady});

  final VoidCallback onToggleTheme;
  final bool firebaseReady;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;
  bool _loading = false;
  final _authService = FirebaseAuthService();

  @override
  void initState() {
    super.initState();
    unawaited(FirebaseUsageMeter.instance.recordScenario(
      'تشغيل دون تسجيل دخول',
      reason: 'ظهور شاشة تسجيل الدخول',
    ));
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (!widget.firebaseReady) {
      _showError(
          'لم يتم إعداد Firebase لهذا التطبيق بعد. أضف ملفات Firebase ثم أعد التشغيل.');
      return;
    }
    unawaited(FirebaseUsageMeter.instance.recordScenario(
      'تسجيل الدخول',
      reason: 'بدء Firebase Authentication؛ لا يحتسب قراءة Firestore',
    ));
    setState(() => _loading = true);
    try {
      await _authService.signIn(email: _email.text, password: _password.text);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const TenantGate()));
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      _showError(_friendlyAuthError(error.code));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resetPassword() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      _showError('أدخل البريد الإلكتروني أولًا ثم اضغط نسيت كلمة المرور');
      return;
    }
    if (!widget.firebaseReady) {
      _showError('خدمة Firebase غير مهيأة');
      return;
    }
    try {
      await _authService.sendPasswordReset(email);
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تم إرسال رابط إعادة تعيين كلمة المرور إلى بريدك')));
    } on FirebaseAuthException catch (error) {
      if (mounted) _showError(_friendlyAuthError(error.code));
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _friendlyAuthError(String code) => switch (code) {
        'user-not-found' ||
        'invalid-credential' =>
          'البريد الإلكتروني أو كلمة المرور غير صحيحة.',
        'user-disabled' => 'تم إيقاف هذا الحساب. تواصل مع المدير.',
        'too-many-requests' => 'محاولات كثيرة. انتظر قليلًا ثم حاول مرة أخرى.',
        _ => 'تعذر تسجيل الدخول. تحقق من البيانات وحاول مرة أخرى.',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: AlignmentDirectional.topStart,
                          child: IconButton(
                            tooltip: 'تبديل المظهر',
                            onPressed: widget.onToggleTheme,
                            icon: const Icon(Icons.brightness_6_outlined),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: Icon(Icons.account_balance_wallet_outlined,
                              size: 36, color: theme.colorScheme.primary),
                        ),
                        const SizedBox(height: 22),
                        Text('مرحبًا بك في Market Accounting',
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            )),
                        const SizedBox(height: 8),
                        Text('أدر تجارتك وحساباتك من مكان واحد',
                            style: theme.textTheme.bodyMedium),
                        const SizedBox(height: 28),
                        TextFormField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            labelText: 'البريد الإلكتروني',
                            prefixIcon: Icon(Icons.email_outlined),
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'يرجى إدخال البريد الإلكتروني';
                            }
                            if (!value.contains('@'))
                              return 'أدخل بريدًا إلكترونيًا صحيحًا';
                            return null;
                          },
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _password,
                          obscureText: _obscure,
                          decoration: InputDecoration(
                            labelText: 'كلمة المرور',
                            prefixIcon: const Icon(Icons.lock_outline),
                            suffixIcon: IconButton(
                              onPressed: () =>
                                  setState(() => _obscure = !_obscure),
                              icon: Icon(_obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined),
                            ),
                          ),
                          validator: (value) =>
                              value == null || value.length < 6
                                  ? 'يجب ألا تقل كلمة المرور عن 6 أحرف'
                                  : null,
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            onPressed: _loading ? null : _resetPassword,
                            child: const Text('هل نسيت كلمة المرور؟'),
                          ),
                        ),
                        const SizedBox(height: 10),
                        ElevatedButton.icon(
                          onPressed: _loading ? null : _submit,
                          icon: _loading
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.login_rounded),
                          label: Text(
                              _loading ? 'جارٍ الدخول...' : 'تسجيل الدخول'),
                        ),
                        const SizedBox(height: 18),
                        Text(
                            'يجب تسجيل الدخول عبر Firebase ثم التحقق من عضوية المؤسسة لمزامنة البيانات بأمان.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
