import 'package:flutter/material.dart';
import 'screens/home_shell.dart';

class ProgressPlusApp extends StatelessWidget {
  const ProgressPlusApp({super.key});

  static const String fontFamilyName = 'Cambria';
  static const List<String> fontFallbacks = ['Cambria', 'Georgia', 'serif'];

  @override
  Widget build(BuildContext context) {
    // Standardized typography with balanced, compact sizes using Cambria serif font
    final baseTextTheme = Typography.material2021().englishLike.apply(
          fontFamily: fontFamilyName,
          fontFamilyFallback: fontFallbacks,
        );

    final balancedLightTextTheme = baseTextTheme.copyWith(
      displayLarge: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: Color(0xFF0F172A), letterSpacing: -0.3),
      displayMedium: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
      headlineMedium: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
      titleLarge: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
      titleMedium: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
      titleSmall: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
      bodyLarge: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400, height: 1.35, color: Color(0xFF1E293B)),
      bodyMedium: const TextStyle(fontSize: 13, fontWeight: FontWeight.w400, height: 1.35, color: Color(0xFF334155)),
      bodySmall: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: Color(0xFF64748B)),
      labelLarge: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
      labelMedium: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: Color(0xFF334155)),
      labelSmall: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, letterSpacing: 0.2, color: Color(0xFF64748B)),
    );

    const tealPrimary = Color(0xFF0D9488); // Crisp modern Teal
    const tealDark = Color(0xFF0F766E);
    const tealLight = Color(0xFFCCFBF1);

    return MaterialApp(
      title: 'Progress View - Personal Stock Tracker',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.light, // Default clean light white theme as requested!
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: fontFamilyName,
        fontFamilyFallback: fontFallbacks,
        textTheme: balancedLightTextTheme,
        scaffoldBackgroundColor: const Color(0xFFF8FAFC), // Crisp Soft Off-White
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.all(Colors.white),
          trackColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? tealPrimary
                : const Color(0xFFCBD5E1);
          }),
          trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        ),
        colorScheme: const ColorScheme.light(
          primary: tealPrimary,
          onPrimary: Colors.white,
          primaryContainer: tealLight,
          onPrimaryContainer: tealDark,
          secondary: Color(0xFF0284C7), // Sky Blue accent
          surface: Colors.white,
          onSurface: Color(0xFF0F172A),
          surfaceContainer: Color(0xFFF1F5F9),
          outline: Color(0xFFE2E8F0),
          outlineVariant: Color(0xFFCBD5E1),
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
          ),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: Color(0xFF0F172A),
          elevation: 0.5,
          centerTitle: false,
          titleTextStyle: TextStyle(
            fontFamily: fontFamilyName,
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Color(0xFF0F172A),
          ),
          iconTheme: IconThemeData(color: Color(0xFF0F172A), size: 22),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          titleTextStyle: const TextStyle(
            fontFamily: fontFamilyName,
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Color(0xFF0F172A),
          ),
          contentTextStyle: const TextStyle(
            fontFamily: fontFamilyName,
            fontSize: 14,
            color: Color(0xFF334155),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: tealPrimary,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            textStyle: const TextStyle(fontFamily: fontFamilyName, fontWeight: FontWeight.bold, fontSize: 13.5),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: tealPrimary,
            side: const BorderSide(color: tealPrimary, width: 1.2),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            textStyle: const TextStyle(fontFamily: fontFamilyName, fontWeight: FontWeight.bold, fontSize: 13),
          ),
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: tealPrimary,
          foregroundColor: Colors.white,
          elevation: 2,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: Colors.white,
          indicatorColor: tealLight,
          elevation: 3,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final isSelected = states.contains(WidgetState.selected);
            return TextStyle(
              fontFamily: fontFamilyName,
              fontSize: 10.5,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
              color: isSelected ? tealDark : const Color(0xFF64748B),
            );
          }),
        ),
        dividerTheme: const DividerThemeData(
          color: Color(0xFFE2E8F0),
          thickness: 1,
          space: 14,
        ),
      ),
      home: const HomeShell(),
    );
  }
}
