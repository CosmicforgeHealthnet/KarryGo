import 'package:flutter/material.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';

ThemeData buildCosmicforgeLogisticsAppTheme() {
  final base = CosmicforgeLogisticsTheme.light();
  final interBase = ThemeData(
    fontFamily: 'Inter',
    colorScheme: base.colorScheme,
    useMaterial3: true,
  );
  return base.copyWith(
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFFEDF5F1),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      contentTextStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 16,
        height: 1.45,
        color: Color(0xFF092339),
      ),
      actionTextColor: const Color(0xFF276E5C),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: const Color(0xFFF8FAF8),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      titleTextStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 24,
        fontWeight: FontWeight.w700,
        color: Color(0xFF092339),
      ),
      contentTextStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 16,
        height: 1.5,
        color: Color(0xFF5B706C),
      ),
    ),
    scaffoldBackgroundColor: const Color(0xFFF8FAF8),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Color(0xFFF8FAF8),
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xFFF8FAF8),
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      iconTheme: IconThemeData(color: Color(0xFF092339)),
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: Color(0xFF092339),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF00BFAE),
        foregroundColor: const Color(0xFF092339),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFF092339),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
        side: const BorderSide(color: Color(0xFFCEDDD6)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xFF007D73),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    textTheme: interBase.textTheme.apply(
      bodyColor: const Color(0xFF092339),
      displayColor: const Color(0xFF092339),
    ),
    primaryTextTheme: interBase.primaryTextTheme,
    filledButtonTheme: FilledButtonThemeData(
      style: base.filledButtonTheme.style?.copyWith(
        textStyle: const WidgetStatePropertyAll(
          TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
    colorScheme: base.colorScheme.copyWith(
      primary: const Color(0xFF00BFAE),
      onPrimary: const Color(0xFF092339),
    ),
  );
}

ThemeData buildCustomerDarkTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF00BFAE),
        brightness: Brightness.dark,
      ).copyWith(
        primary: const Color(0xFF45D7C4),
        onPrimary: const Color(0xFF092339),
        surface: const Color(0xFF202124),
        onSurface: const Color(0xFFF2F2F3),
        onSurfaceVariant: const Color(0xFFBABDC3),
        surfaceContainerLowest: const Color(0xFF111214),
        surfaceContainerLow: const Color(0xFF1B1C1F),
        surfaceContainer: const Color(0xFF202124),
        surfaceContainerHigh: const Color(0xFF282A2D),
        surfaceContainerHighest: const Color(0xFF303236),
        outline: const Color(0xFF737780),
        outlineVariant: const Color(0xFF43464D),
        error: const Color(0xFFFFADB2),
        onError: const Color(0xFF490C15),
      );
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    fontFamily: 'Inter',
  );
  return base.copyWith(
    scaffoldBackgroundColor: const Color(0xFF141517),
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xFF141517),
      foregroundColor: Color(0xFFF2F2F3),
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: Color(0xFFF2F2F3),
      ),
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Color(0xFF202124),
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      titleTextStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 24,
        fontWeight: FontWeight.w700,
        color: Color(0xFFF2F2F3),
      ),
      contentTextStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 16,
        height: 1.5,
        color: Color(0xFFBABDC3),
      ),
      backgroundColor: const Color(0xFF202124),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF282A2D),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Color(0xFF303236),
      contentTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 15,
        color: Color(0xFFF2F2F3),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xFFD5D8DE),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.onSurface,
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
        side: const BorderSide(color: Color(0xFF50545D)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        minimumSize: const Size(0, 52),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}
