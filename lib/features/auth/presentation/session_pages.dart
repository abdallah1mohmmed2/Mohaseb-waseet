import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../dashboard/presentation/dashboard_page.dart';
import '../data/local_auth_session.dart';
import 'login_page.dart';
import 'tenant_gate.dart';

class AuthGate extends StatefulWidget {
  const AuthGate(
      {super.key, required this.firebaseReady, required this.onToggleTheme});
  final bool firebaseReady;
  final VoidCallback onToggleTheme;
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  @override
  Widget build(BuildContext context) {
    if (!widget.firebaseReady) {
      return LoginPage(
          firebaseReady: false, onToggleTheme: widget.onToggleTheme);
    }
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
              body: Center(child: CircularProgressIndicator()));
        }
        if (snapshot.data == null) {
          return LoginPage(
              firebaseReady: true, onToggleTheme: widget.onToggleTheme);
        }
        return const TenantGate();
      },
    );
  }
}

class LoginPageProxy extends StatelessWidget {
  const LoginPageProxy(
      {super.key, required this.firebaseReady, required this.onToggleTheme});
  final bool firebaseReady;
  final VoidCallback onToggleTheme;
  @override
  Widget build(BuildContext context) =>
      LoginPage(firebaseReady: firebaseReady, onToggleTheme: onToggleTheme);
}

class PinUnlockPage extends StatefulWidget {
  const PinUnlockPage(
      {super.key,
      required this.onUnlocked,
      required this.onLogout,
      this.biometricEnabled = false});
  final VoidCallback onUnlocked;
  final bool biometricEnabled;
  final Future<void> Function() onLogout;
  @override
  State<PinUnlockPage> createState() => _PinUnlockPageState();
}

class _PinUnlockPageState extends State<PinUnlockPage> {
  final _pin = TextEditingController();
  final _session = LocalAuthSession();
  bool _loading = false;
  String? _error;
  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _biometricUnlock() async {
    final valid = await _session.authenticate();
    if (!mounted) return;
    if (valid) {
      widget.onUnlocked();
    } else {
      setState(() => _error = 'تعذر التحقق بالبصمة أو الوجه');
    }
  }

  Future<void> _unlock() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final valid = await _session.verifyPin(_pin.text);
    if (!mounted) return;
    if (valid) {
      widget.onUnlocked();
    } else {
      setState(() => _error = 'رمز PIN غير صحيح');
    }
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      body: Center(
          child: Card(
              margin: const EdgeInsets.all(24),
              child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.lock_outline, size: 54),
                        const SizedBox(height: 16),
                        const Text('فتح التطبيق',
                            style: TextStyle(
                                fontSize: 22, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        const Text(
                            'استخدم البصمة أو الوجه، أو أدخل PIN للمتابعة'),
                        const SizedBox(height: 18),
                        TextField(
                            controller: _pin,
                            autofocus: true,
                            obscureText: true,
                            keyboardType: TextInputType.number,
                            maxLength: 6,
                            decoration: InputDecoration(
                                labelText: 'رمز PIN', errorText: _error)),
                        const SizedBox(height: 8),
                        if (widget.biometricEnabled)
                          SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                  onPressed: _loading ? null : _biometricUnlock,
                                  icon: const Icon(Icons.fingerprint),
                                  label: const Text('فتح بالبصمة أو الوجه'))),
                        const SizedBox(height: 8),
                        SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                                onPressed: _loading ? null : _unlock,
                                icon: const Icon(Icons.lock_open),
                                label: Text(_loading
                                    ? 'جارٍ التحقق...'
                                    : 'استخدام PIN'))),
                        TextButton(
                            onPressed: widget.onLogout,
                            child:
                                const Text('تسجيل الخروج بالبريد الإلكتروني'))
                      ]))))));
}

class PinSetupPage extends StatefulWidget {
  const PinSetupPage({super.key});
  @override
  State<PinSetupPage> createState() => _PinSetupPageState();
}

class _PinSetupPageState extends State<PinSetupPage> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  final _session = LocalAuthSession();
  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_pin.text != _confirm.text) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('رمزا PIN غير متطابقين')));
      return;
    }
    try {
      await _session.savePin(_pin.text);
      if (mounted)
        Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const DashboardPage()));
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('حماية اختيارية')),
      body: Center(
          child: Card(
              margin: const EdgeInsets.all(24),
              child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.password, size: 48),
                        const SizedBox(height: 12),
                        const Text('هل تريد إنشاء رمز PIN؟',
                            style: TextStyle(
                                fontSize: 21, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        const Text(
                            'يمكنك تخطي هذه الخطوة والدخول مباشرة إلى التطبيق.'),
                        const SizedBox(height: 18),
                        TextField(
                            controller: _pin,
                            obscureText: true,
                            keyboardType: TextInputType.number,
                            maxLength: 6,
                            decoration: const InputDecoration(
                                labelText: 'PIN من 4 إلى 6 أرقام')),
                        TextField(
                            controller: _confirm,
                            obscureText: true,
                            keyboardType: TextInputType.number,
                            maxLength: 6,
                            decoration:
                                const InputDecoration(labelText: 'تأكيد PIN')),
                        const SizedBox(height: 8),
                        SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                                onPressed: _save,
                                child: const Text('حفظ PIN والدخول'))),
                        TextButton(
                            onPressed: () => Navigator.of(context)
                                .pushReplacement(MaterialPageRoute(
                                    builder: (_) => const DashboardPage())),
                            child: const Text('تخطي والمتابعة دون PIN'))
                      ]))))));
}
