import 'package:flutter/material.dart';

abstract final class AppColors {
  static const midnight = Color(0xFF07111F);
  static const navy = Color(0xFF102A43);
  static const electric = Color(0xFF5B5FEF);
  static const cyan = Color(0xFF18D5D1);
  static const violet = Color(0xFF9B6DFF);
  static const teal = Color(0xFF0FA7A0);
  static const mint = Color(0xFFDDFBF6);
  static const amber = Color(0xFFFFB547);
  static const red = Color(0xFFFF5D73);
  static const background = Color(0xFFF4F7FF);
}

abstract final class AppTheme {
  static ThemeData get light => lightWith(AppColors.electric);
  static ThemeData get dark => darkWith(AppColors.electric);
  static ThemeData lightWith(Color seed) => _base(
      ColorScheme.fromSeed(
          seedColor: seed, brightness: Brightness.light, surface: Colors.white),
      Brightness.light,
      seed);
  static ThemeData darkWith(Color seed) => _base(
      ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
          surface: const Color(0xFF101A2C)),
      Brightness.dark,
      seed);

  static ThemeData _base(
      ColorScheme scheme, Brightness brightness, Color seed) {
    final isLight = brightness == Brightness.light;
    final surface = isLight ? Colors.white : const Color(0xFF101A2C);
    final onSurface = isLight ? AppColors.navy : const Color(0xFFEAF2FF);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme.copyWith(
          primary: seed,
          secondary: _accentFor(seed),
          tertiary: AppColors.violet),
      scaffoldBackgroundColor:
          isLight ? AppColors.background : AppColors.midnight,
      fontFamily: 'Arial',
      visualDensity: VisualDensity.adaptivePlatformDensity,
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder()
      }),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: Colors.transparent,
        foregroundColor: onSurface,
        titleTextStyle: TextStyle(
            color: onSurface, fontSize: 21, fontWeight: FontWeight.w800),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: surface,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
                color: isLight
                    ? const Color(0xFFE5EAFE)
                    : const Color(0xFF263657))),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isLight ? Colors.white : const Color(0xFF101A2C),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
                color: isLight
                    ? const Color(0xFFE2E8FA)
                    : const Color(0xFF2B3B61))),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: AppColors.cyan, width: 1.8)),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 17, vertical: 17),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
              minimumSize: const Size.fromHeight(54),
              backgroundColor: AppColors.electric,
              foregroundColor: Colors.white,
              elevation: 5,
              shadowColor: AppColors.electric.withValues(alpha: .3),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              textStyle: const TextStyle(fontWeight: FontWeight.w800))),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: AppColors.electric,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              textStyle: const TextStyle(fontWeight: FontWeight.w800))),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              foregroundColor: AppColors.electric,
              side: const BorderSide(color: AppColors.electric),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              textStyle: const TextStyle(fontWeight: FontWeight.w700))),
      navigationBarTheme: NavigationBarThemeData(
          backgroundColor: isLight
              ? Colors.white.withValues(alpha: .96)
              : const Color(0xFF101A2C).withValues(alpha: .98),
          indicatorColor: AppColors.cyan.withValues(alpha: .18),
          labelTextStyle: WidgetStateProperty.all(
              const TextStyle(fontWeight: FontWeight.w700, fontSize: 11)),
          elevation: 12,
          shadowColor: AppColors.electric.withValues(alpha: .16)),
      dividerTheme: DividerThemeData(
          color: isLight ? const Color(0xFFE8ECF8) : const Color(0xFF293959)),
      textTheme: ThemeData(brightness: brightness)
          .textTheme
          .apply(bodyColor: onSurface, displayColor: onSurface),
    );
  }

  static Color _accentFor(Color seed) {
    final hsl = HSLColor.fromColor(seed);
    return hsl.withLightness((hsl.lightness + .18).clamp(0.0, 1.0)).toColor();
  }
}
