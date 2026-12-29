import 'package:flutter/material.dart';

import '../models/driver_models.dart';

/// The look of Karryam Driver's own screens (sign-in and the mode picker).
/// Each mode keeps its own look once opened.
abstract final class ShellColors {
  static const navy = Color(0xFF05124D);
  static const navyDeep = Color(0xFF020B2E);
  static const navyBright = Color(0xFF2761A7);
  static const canvas = Color(0xFFF4F6FB);
  static const card = Color(0xFFFFFFFF);
  static const text = Color(0xFF0E1530);
  static const muted = Color(0xFF5E6478);
  static const border = Color(0xFFE3E6EF);
  static const success = Color(0xFF1F9D55);
  static const successSoft = Color(0xFFE7F5EC);
  static const warning = Color(0xFFB98900);
  static const warningSoft = Color(0xFFFCF3D9);
  static const danger = Color(0xFFA81717);
}

ThemeData shellTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: ShellColors.navy,
    primary: ShellColors.navy,
    surface: ShellColors.canvas,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: ShellColors.canvas,
    fontFamily: 'PlusJakartaSans',
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ShellColors.navy,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(
          fontFamily: 'PlusJakartaSans',
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ShellColors.card,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ShellColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ShellColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ShellColors.navy, width: 1.6),
      ),
    ),
  );
}

/// How each mode is shown on the picker.
class ModeLook {
  const ModeLook(this.icon, this.tint, this.description);

  final IconData icon;
  final Color tint;
  final String description;

  static ModeLook of(DriverLine line) => switch (line) {
    DriverLine.taxi => const ModeLook(
      Icons.local_taxi_rounded,
      Color(0xFFE8A317),
      'Carry passengers and parcels by car',
    ),
    DriverLine.dispatch => const ModeLook(
      Icons.delivery_dining_rounded,
      Color(0xFF3FA34D),
      'Deliver packages by motorbike',
    ),
    DriverLine.hauling => const ModeLook(
      Icons.local_shipping_rounded,
      Color(0xFF0F8F8C),
      'Move cargo with your truck',
    ),
  };
}

/// Naira from kobo, with thousands separators: 1234567 -> "₦12,345.67".
String formatNaira(int kobo) {
  final negative = kobo < 0;
  final abs = kobo.abs();
  final whole = (abs ~/ 100).toString();
  final buffer = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) buffer.write(',');
    buffer.write(whole[i]);
  }
  final cents = (abs % 100).toString().padLeft(2, '0');
  return '${negative ? '-' : ''}\u20A6$buffer.$cents';
}

/// The Karryam logo on the navy brand background.
class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key, this.tagline, this.compact = false});

  final String? tagline;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [ShellColors.navyBright, ShellColors.navy, ShellColors.navyDeep],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, compact ? 20 : 40, 24, compact ? 28 : 48),
          child: Column(
            children: [
              Image.asset(
                'assets/brand/karryam-logo.png',
                width: compact ? 130 : 170,
                semanticLabel: 'Karryam',
              ),
              const SizedBox(height: 14),
              const Text(
                'Karryam Driver',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (tagline != null) ...[
                const SizedBox(height: 6),
                Text(
                  tagline!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFFC9D3EE), fontSize: 14),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
