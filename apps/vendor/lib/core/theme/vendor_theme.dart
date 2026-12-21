import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The same palette as the customer app, so every Karryam app looks like
/// one product: soft off-white canvas, deep navy ink, one teal, and a
/// neutral (not blue-tinted) dark mode.
abstract final class KarryamColors {
  static const canvas = Color(0xFFF8FAF8);
  static const navy = Color(0xFF092339);
  static const teal = Color(0xFF00BFAE);
  static const indigo = Color(0xFF586B76);
  static const gray = Color(0xFF7A8798);
  static const mint = Color(0xFFE4F3EE);
  static const border = Color(0xFFE3E4E8);
  static const tealInk = Color(0xFF007D73);
  static const error = Color(0xFFB42318);
  static const darkCanvas = Color(0xFF141517);
  static const darkSurface = Color(0xFF202124);
  static const darkRaised = Color(0xFF282A2D);
  static const darkBorder = Color(0xFF43464D);
  static const darkText = Color(0xFFF2F2F3);
  static const darkMuted = Color(0xFFBABDC3);
}

// Colours older screens still write out by value; they keep their dark-mode
// mapping alongside the current palette.
const _canvases = {0xF8FAF8, 0xF5F7F3};
const _teals = {0x00BFAE, 0x00C2A8};
const _inks = {0x092339, 0x0B1F44};
const _mutedInks = {0x586B76, 0x7A8798, 0x5B706C, 0x8A9A96, 0x2D3A5B, 0xA7B0BB};
const _tealInks = {0x007D73, 0x007D6D};

extension VendorAdaptiveColor on Color {
  double _darkness(BuildContext context) =>
      ((KarryamColors.canvas.r - Theme.of(context).scaffoldBackgroundColor.r) /
              (KarryamColors.canvas.r - KarryamColors.darkCanvas.r))
          .clamp(0.0, 1.0);

  Color forSurface(BuildContext context) =>
      Color.lerp(this, _darkSurface(), _darkness(context))!;

  Color _darkSurface() {
    final rgb = toARGB32() & 0xFFFFFF;
    if (_canvases.contains(rgb)) {
      return KarryamColors.darkCanvas.withValues(alpha: a);
    }
    if (rgb == 0xFFFFFF) return KarryamColors.darkSurface.withValues(alpha: a);
    if (_teals.contains(rgb)) return this;
    final hsl = HSLColor.fromColor(withValues(alpha: 1));
    if (hsl.lightness > .65) {
      return KarryamColors.darkRaised.withValues(alpha: a);
    }
    if (a < .25 && hsl.saturation > .25) return withValues(alpha: .14);
    return this;
  }

  Color forInk(BuildContext context) =>
      Color.lerp(this, _darkInk(), _darkness(context))!;

  Color _darkInk() {
    final rgb = toARGB32() & 0xFFFFFF;
    if (rgb == 0xFFFFFF || _teals.contains(rgb)) return this;
    if (_inks.contains(rgb)) return KarryamColors.darkText.withValues(alpha: a);
    if (_mutedInks.contains(rgb)) {
      return KarryamColors.darkMuted.withValues(alpha: a);
    }
    if (_tealInks.contains(rgb)) {
      return const Color(0xFF45D7C4).withValues(alpha: a);
    }
    if (rgb == 0xB42318) return const Color(0xFFFF8A80).withValues(alpha: a);
    final hsl = HSLColor.fromColor(this);
    if (hsl.lightness < .68) return hsl.withLightness(.72).toColor();
    return this;
  }

  Color forOutline(BuildContext context) =>
      Color.lerp(this, _darkOutline(), _darkness(context))!;

  Color _darkOutline() {
    final hsl = HSLColor.fromColor(this);
    if (hsl.lightness > .6 && hsl.saturation < .25) {
      return KarryamColors.darkBorder.withValues(alpha: a);
    }
    return _darkInk();
  }
}

ThemeData vendorTheme({Brightness brightness = Brightness.light}) {
  final dark = brightness == Brightness.dark;
  final surface = dark ? KarryamColors.darkSurface : Colors.white;
  final ink = dark ? KarryamColors.darkText : KarryamColors.navy;
  final muted = dark ? KarryamColors.darkMuted : KarryamColors.indigo;
  final outline = dark ? KarryamColors.darkBorder : KarryamColors.border;
  final accentInk = dark ? const Color(0xFF45D7C4) : KarryamColors.tealInk;
  final error = dark ? const Color(0xFFFF8A80) : KarryamColors.error;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: KarryamColors.teal,
        brightness: brightness,
      ).copyWith(
        primary: KarryamColors.teal,
        onPrimary: KarryamColors.navy,
        secondary: KarryamColors.teal,
        onSecondary: KarryamColors.navy,
        surface: surface,
        onSurface: ink,
        onSurfaceVariant: muted,
        surfaceContainerLowest: dark
            ? KarryamColors.darkCanvas
            : KarryamColors.canvas,
        surfaceContainerLow: surface,
        surfaceContainer: dark
            ? KarryamColors.darkRaised
            : const Color(0xFFEFF3EF),
        surfaceContainerHigh: dark
            ? const Color(0xFF273744)
            : const Color(0xFFE8EFEC),
        surfaceContainerHighest: dark
            ? const Color(0xFF30414F)
            : const Color(0xFFE2EAE6),
        outline: outline,
        outlineVariant: dark
            ? const Color(0xFF2A3945)
            : const Color(0xFFE3E4E8),
        error: error,
        onError: dark ? const Color(0xFF4B1713) : Colors.white,
      );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'Inter',
    colorScheme: scheme,
    scaffoldBackgroundColor: dark
        ? KarryamColors.darkCanvas
        : KarryamColors.canvas,
    canvasColor: surface,
    dividerColor: scheme.outlineVariant,
    textTheme: TextTheme(
      headlineLarge: TextStyle(
        fontSize: 30,
        height: 1.15,
        letterSpacing: -.8,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      // Default text. Light mode's "muted" indigo is nearly as dark as the
      // ink, so headings that never set a colour still read strongly. Dark
      // mode's muted grey made those same headings look faded, so dark mode
      // uses a near-white here; text that is meant to be muted sets it.
      bodyLarge: TextStyle(
        fontSize: 15,
        height: 1.6,
        color: dark ? const Color(0xFFDCE6EB) : muted,
      ),
      bodyMedium: TextStyle(
        fontSize: 13,
        height: 1.5,
        color: dark ? const Color(0xFFDCE6EB) : muted,
      ),
      labelLarge: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? KarryamColors.darkCanvas : KarryamColors.canvas,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? surface : KarryamColors.canvas,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: muted.withValues(alpha: .4),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? surface : KarryamColors.canvas,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      contentTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 15,
        height: 1.5,
        color: muted,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: surface,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: surface,
      contentTextStyle: TextStyle(color: ink, fontFamily: 'Inter'),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: outline),
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    iconTheme: IconThemeData(color: muted),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      labelStyle: TextStyle(color: muted),
      hintStyle: TextStyle(color: muted.withValues(alpha: .7)),
      prefixIconColor: muted,
      suffixIconColor: muted,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(color: outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(color: outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(color: accentInk, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: dark ? const Color(0xFF45D7C4) : KarryamColors.teal,
        foregroundColor: KarryamColors.navy,
        minimumSize: const Size.fromHeight(52),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accentInk,
        minimumSize: const Size(44, 44),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: KarryamColors.teal,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: dark ? KarryamColors.darkRaised : KarryamColors.mint,
      side: BorderSide(color: outline),
      labelStyle: TextStyle(color: ink),
      checkmarkColor: accentInk,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(ink),
        side: WidgetStatePropertyAll(BorderSide(color: outline)),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? (dark ? KarryamColors.darkRaised : KarryamColors.mint)
              : surface,
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? KarryamColors.teal : null,
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: accentInk,
      selectionColor: KarryamColors.teal.withValues(alpha: .25),
      selectionHandleColor: accentInk,
    ),
  );
}
