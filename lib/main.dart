import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:firebase_core/firebase_core.dart';

import 'core/advanced/advanced_store.dart';
import 'core/ledger/ledger_store.dart';
import 'core/store/app_store.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/session_pages.dart';
import 'core/widgets/global_quick_access_overlay.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MarketAccountingApp(store: AppStore.instance));
}

class MarketAccountingApp extends StatefulWidget {
  const MarketAccountingApp({super.key, required this.store});
  final AppStore store;

  @override
  State<MarketAccountingApp> createState() => _MarketAccountingAppState();
}

class _MarketAccountingAppState extends State<MarketAccountingApp> {
  ThemeMode _themeMode = ThemeMode.light;
  bool _loading = true;
  bool _firebaseReady = true;
  String _startupMessage = 'تهيئة التطبيق...';
  Object? _startupError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    try {
      if (mounted) setState(() => _startupMessage = 'تهيئة الخدمات...');
      try {
        await Firebase.initializeApp().timeout(const Duration(seconds: 12));
      } on FirebaseException {
        _firebaseReady = false;
      } catch (_) {
        _firebaseReady = false;
      }

      if (mounted) setState(() => _startupMessage = 'تحميل قاعدة البيانات...');
      await widget.store.load();
      if (mounted)
        setState(() => _startupMessage = 'تحميل المصروفات والضرائب...');
      await AdvancedStore.instance.load();
      // AppStore.load() يستدعي LedgerStore.load() ويحميه بعلم loaded.
      await LedgerStore.instance.load();

      if (mounted) {
        setState(() {
          _loading = false;
          _startupError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _startupError = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final seed = Color(widget.store.accentColorValue);
    final lightTheme = AppTheme.lightWith(seed);
    final darkTheme = AppTheme.darkWith(seed);
    return MaterialApp(
      navigatorKey: GlobalQuickAccessOverlay.navigatorKey,
      title: 'Market Accounting',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: _themeMode,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: GlobalQuickAccessOverlay(
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      home: AppStoreScope(
        store: widget.store,
        child: _loading
            ? StartupLoadingPage(
                message: _startupMessage,
                error: _startupError,
                onRetry: _bootstrap,
              )
            : AuthGate(
                firebaseReady: _firebaseReady,
                onToggleTheme: () => setState(() => _themeMode =
                    _themeMode == ThemeMode.light
                        ? ThemeMode.dark
                        : ThemeMode.light),
              ),
      ),
    );
  }
}

class StartupLoadingPage extends StatelessWidget {
  const StartupLoadingPage({
    super.key,
    required this.message,
    required this.error,
    required this.onRetry,
  });

  final String message;
  final Object? error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final failed = error != null;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      failed ? Icons.error_outline : Icons.account_balance,
                      size: 54,
                      color: failed ? Colors.red : null,
                    ),
                    const SizedBox(height: 18),
                    Text(
                      failed
                          ? 'تعذر تحميل بيانات التطبيق'
                          : 'Market Accounting',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      failed ? '$error' : message,
                      textAlign: TextAlign.center,
                    ),
                    if (!failed) ...[
                      const SizedBox(height: 20),
                      const LinearProgressIndicator(),
                    ],
                    if (failed) ...[
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh),
                        label: const Text('إعادة المحاولة'),
                      ),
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
