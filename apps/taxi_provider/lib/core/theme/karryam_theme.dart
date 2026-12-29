import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../motion/karryam_motion.dart';

/// Semantic production tokens for the taxi-provider app.
///
/// Charcoal and Aurora Teal, with translucent panels over the map.
@immutable
class KarryamDesignTokens extends ThemeExtension<KarryamDesignTokens> {
  const KarryamDesignTokens({
    required this.brightness,
    required this.canvas,
    required this.surface,
    required this.surfaceRaised,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.onAccent,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.accentSurface,
    required this.accentText,
    required this.danger,
    required this.dangerSurface,
    required this.warning,
    required this.warningSurface,
    required this.mapOverlay,
    required this.shadow,
    required this.glassFill,
    required this.glassFillStrong,
    required this.glassBorder,
    required this.highlight,
    required this.onHighlight,
    required this.glow,
  });

  factory KarryamDesignTokens.light() => const KarryamDesignTokens(
    brightness: Brightness.light,
    canvas: Color(0xFFF2F2EF),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFFFFFFF),
    primary: Color(0xFF00A38D),
    onPrimary: Color(0xFF0B1F44),
    accent: Color(0xFF00A38D),
    onAccent: Color(0xFF0B1F44),
    textPrimary: Color(0xFF1F1F1F),
    textSecondary: Color(0xFF6B6B6B),
    border: Color(0x14000000),
    accentSurface: Color(0x2400A38D),
    accentText: Color(0xFF006B5C),
    danger: Color(0xFFD93F3F),
    dangerSurface: Color(0x1FD93F3F),
    warning: Color(0xFF8A6A00),
    warningSurface: Color(0x40F6C731),
    mapOverlay: Color(0xFAFFFFFF),
    shadow: Color(0x1F000000),
    glassFill: Color(0xB8FFFFFF),
    glassFillStrong: Color(0xE0FFFFFF),
    glassBorder: Color(0xB3FFFFFF),
    highlight: Color(0xFFF6C731),
    onHighlight: Color(0xFF1F1F1F),
    glow: Color(0xFF00A38D),
  );

  factory KarryamDesignTokens.dark() => const KarryamDesignTokens(
    brightness: Brightness.dark,
    canvas: Color(0xFF1A1A1A),
    surface: Color(0xFF262626),
    surfaceRaised: Color(0xFF303030),
    primary: Color(0xFF00A38D),
    onPrimary: Color(0xFF0B1F44),
    accent: Color(0xFF00A38D),
    onAccent: Color(0xFF0B1F44),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFA8A8A8),
    border: Color(0x1FFFFFFF),
    accentSurface: Color(0x2900A38D),
    accentText: Color(0xFF99E7DC),
    danger: Color(0xFFFF6B6B),
    dangerSurface: Color(0x29FF6B6B),
    warning: Color(0xFFF6C731),
    warningSurface: Color(0x29F6C731),
    mapOverlay: Color(0xFA222222),
    shadow: Color(0x66000000),
    glassFill: Color(0x14FFFFFF),
    glassFillStrong: Color(0x24FFFFFF),
    glassBorder: Color(0x1FFFFFFF),
    highlight: Color(0xFFF6C731),
    onHighlight: Color(0xFF1F1F1F),
    glow: Color(0xFF00A38D),
  );

  static KarryamDesignTokens of(BuildContext context) =>
      Theme.of(context).extension<KarryamDesignTokens>() ??
      (Theme.of(context).brightness == Brightness.dark
          ? KarryamDesignTokens.dark()
          : KarryamDesignTokens.light());

  final Brightness brightness;
  final Color canvas;
  final Color surface;
  final Color surfaceRaised;
  final Color primary;
  final Color onPrimary;
  final Color accent;
  final Color onAccent;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color accentSurface;
  final Color accentText;
  final Color danger;
  final Color dangerSurface;
  final Color warning;
  final Color warningSurface;
  final Color mapOverlay;
  final Color shadow;
  final Color glassFill;
  final Color glassFillStrong;
  final Color glassBorder;
  final Color highlight;
  final Color onHighlight;
  final Color glow;

  bool get dark => brightness == Brightness.dark;

  // Eight-point rhythm with four-point support for compact controls.
  double get space4 => 4;
  double get space8 => 8;
  double get space12 => 12;
  double get space16 => 16;
  double get space20 => 20;
  double get space24 => 24;
  double get space32 => 32;

  // Soft, generous corners: tiles and cards read as pebbles on the canvas,
  // actions as wide rounded slabs, chips as small tabs.
  double get radiusChip => 8;
  double get radiusSmall => 14;
  double get radiusAction => 17;
  double get radiusCard => 20;
  double get radiusLarge => 28;
  double get radiusSheet => 28;
  double get actionHeight => 56;

  Duration get motionQuick => const Duration(milliseconds: 220);
  Duration get motionStandard => const Duration(milliseconds: 380);
  Duration get motionEmphasis => const Duration(milliseconds: 420);

  List<BoxShadow> get lowShadow => [
    BoxShadow(color: shadow.withValues(alpha: .35), blurRadius: 16),
  ];

  List<BoxShadow> get highShadow => [
    BoxShadow(
      color: shadow.withValues(alpha: .6),
      blurRadius: 30,
      offset: const Offset(0, -5),
    ),
  ];

  /// The sheen on a glass surface: a touch brighter at the top-left edge.
  LinearGradient get glassGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [glassFillStrong, glassFill],
  );

  /// [glassGradient] laid on a near-solid base, for glass over the map. A
  /// box can't have both a colour and a gradient, so the two are blended.
  LinearGradient get floatingGradient {
    final sheen = glassGradient;
    return LinearGradient(
      begin: sheen.begin,
      end: sheen.end,
      stops: sheen.stops,
      colors: [for (final c in sheen.colors) Color.alphaBlend(c, mapOverlay)],
    );
  }

  LinearGradient get brandGradient => const LinearGradient(
    colors: [Color(0xFF1F1F1F), Color(0xFF303030)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  @override
  KarryamDesignTokens copyWith({
    Brightness? brightness,
    Color? canvas,
    Color? surface,
    Color? surfaceRaised,
    Color? primary,
    Color? onPrimary,
    Color? accent,
    Color? onAccent,
    Color? textPrimary,
    Color? textSecondary,
    Color? border,
    Color? accentSurface,
    Color? accentText,
    Color? danger,
    Color? dangerSurface,
    Color? warning,
    Color? warningSurface,
    Color? mapOverlay,
    Color? shadow,
    Color? glassFill,
    Color? glassFillStrong,
    Color? glassBorder,
    Color? highlight,
    Color? onHighlight,
    Color? glow,
  }) => KarryamDesignTokens(
    brightness: brightness ?? this.brightness,
    canvas: canvas ?? this.canvas,
    surface: surface ?? this.surface,
    surfaceRaised: surfaceRaised ?? this.surfaceRaised,
    primary: primary ?? this.primary,
    onPrimary: onPrimary ?? this.onPrimary,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    border: border ?? this.border,
    accentSurface: accentSurface ?? this.accentSurface,
    accentText: accentText ?? this.accentText,
    danger: danger ?? this.danger,
    dangerSurface: dangerSurface ?? this.dangerSurface,
    warning: warning ?? this.warning,
    warningSurface: warningSurface ?? this.warningSurface,
    mapOverlay: mapOverlay ?? this.mapOverlay,
    shadow: shadow ?? this.shadow,
    glassFill: glassFill ?? this.glassFill,
    glassFillStrong: glassFillStrong ?? this.glassFillStrong,
    glassBorder: glassBorder ?? this.glassBorder,
    highlight: highlight ?? this.highlight,
    onHighlight: onHighlight ?? this.onHighlight,
    glow: glow ?? this.glow,
  );

  @override
  KarryamDesignTokens lerp(covariant KarryamDesignTokens? other, double t) {
    if (other == null) return this;
    return KarryamDesignTokens(
      brightness: t < .5 ? brightness : other.brightness,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      border: Color.lerp(border, other.border, t)!,
      accentSurface: Color.lerp(accentSurface, other.accentSurface, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSurface: Color.lerp(dangerSurface, other.dangerSurface, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSurface: Color.lerp(warningSurface, other.warningSurface, t)!,
      mapOverlay: Color.lerp(mapOverlay, other.mapOverlay, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      glassFillStrong: Color.lerp(glassFillStrong, other.glassFillStrong, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      highlight: Color.lerp(highlight, other.highlight, t)!,
      onHighlight: Color.lerp(onHighlight, other.onHighlight, t)!,
      glow: Color.lerp(glow, other.glow, t)!,
    );
  }
}

/// Compatibility facade while existing screens adopt semantic components.
class KarryamColors {
  KarryamColors.of(BuildContext context)
    : _tokens = KarryamDesignTokens.of(context),
      dark = Theme.of(context).brightness == Brightness.dark;

  final KarryamDesignTokens _tokens;
  final bool dark;

  /// Charcoal ink for type on light surfaces.
  static const ink = Color(0xFF1F1F1F);

  /// The brand teal (the original Karryam accent): go online, accept, progress.
  static const teal = Color(0xFF00A38D);

  /// Amber is reserved for time-sensitive warnings.
  static const yellow = Color(0xFFFFC21A);
  static const emergency = Color(0xFFD91F38);
  Color get primary => _tokens.primary;
  Color get onPrimary => _tokens.onPrimary;
  Color get surface => _tokens.canvas;
  Color get card => _tokens.surface;
  Color get text => _tokens.textPrimary;
  Color get textMuted => _tokens.textSecondary;
  Color get border => _tokens.border;
  Color get primaryTint => _tokens.accentSurface;
  Color get primarySoft => _tokens.accentText;
  Color get info => _tokens.accentText;
  Color get infoSoft => _tokens.accentSurface;
  Color get success => _tokens.accentText;
  Color get successSoft => _tokens.accentSurface;
  Color get danger => _tokens.danger;
  Color get dangerSoft => _tokens.dangerSurface;
  Color get warning => _tokens.warning;
  Color get warningSoft => _tokens.warningSurface;
  LinearGradient get radialBlue => _tokens.brandGradient;
}

ThemeData karryamTheme(Brightness brightness) {
  final tokens = brightness == Brightness.dark
      ? KarryamDesignTokens.dark()
      : KarryamDesignTokens.light();
  final scheme =
      ColorScheme.fromSeed(
        seedColor: KarryamColors.teal,
        brightness: brightness,
      ).copyWith(
        primary: tokens.primary,
        onPrimary: tokens.onPrimary,
        secondary: tokens.accent,
        onSecondary: tokens.onAccent,
        surface: tokens.surface,
        onSurface: tokens.textPrimary,
        error: tokens.danger,
        onError: brightness == Brightness.dark
            ? KarryamColors.ink
            : Colors.white,
        outline: tokens.border,
        outlineVariant: tokens.border,
        onSurfaceVariant: tokens.textSecondary,
        surfaceContainer: tokens.surface,
        surfaceContainerHigh: tokens.surfaceRaised,
        secondaryContainer: tokens.accent,
        onSecondaryContainer: tokens.onAccent,
      );

  const textTheme = TextTheme(
    displaySmall: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 32,
      height: 1.1,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.8,
    ),
    headlineLarge: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 30,
      height: 1.14,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.8,
    ),
    headlineMedium: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 26,
      height: 1.2,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
    ),
    headlineSmall: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 23,
      height: 1.2,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.3,
    ),
    titleLarge: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 20,
      fontWeight: FontWeight.w600,
    ),
    titleMedium: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 16,
      fontWeight: FontWeight.w600,
    ),
    bodyLarge: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 15,
      height: 1.5,
    ),
    bodyMedium: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 14,
      height: 1.45,
    ),
    bodySmall: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 12,
      height: 1.45,
    ),
    labelLarge: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 16,
      fontWeight: FontWeight.w700,
    ),
    labelMedium: TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontSize: 12,
      fontWeight: FontWeight.w600,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: 'PlusJakartaSans',
    // One page transition everywhere; iOS keeps its native one so the
    // edge-swipe back gesture still works.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: KarryamPageTransitionsBuilder(),
        TargetPlatform.fuchsia: KarryamPageTransitionsBuilder(),
        TargetPlatform.linux: KarryamPageTransitionsBuilder(),
        TargetPlatform.windows: KarryamPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    colorScheme: scheme,
    textTheme: textTheme,
    extensions: [tokens],
    scaffoldBackgroundColor: tokens.canvas,
    appBarTheme: AppBarTheme(
      backgroundColor: tokens.canvas,
      foregroundColor: tokens.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: Size(48, tokens.actionHeight),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusAction),
        ),
        textStyle: textTheme.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: Size(48, tokens.actionHeight),
        foregroundColor: tokens.textPrimary,
        side: BorderSide(color: tokens.border),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusAction),
        ),
        textStyle: textTheme.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        textStyle: textTheme.labelLarge,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.dark ? tokens.glassFillStrong : tokens.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
      labelStyle: TextStyle(color: tokens.textSecondary),
      hintStyle: TextStyle(color: tokens.textSecondary),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.radiusSmall),
        borderSide: BorderSide(color: tokens.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.radiusSmall),
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.radiusSmall),
        borderSide: BorderSide(color: tokens.accent, width: 2),
      ),
    ),
    cardTheme: CardThemeData(
      color: tokens.dark ? tokens.glassFillStrong : tokens.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        side: BorderSide(color: tokens.border),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      backgroundColor: tokens.surface,
      indicatorColor: tokens.accentSurface,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          color: states.contains(WidgetState.selected)
              ? tokens.accentText
              : tokens.textSecondary,
          fontSize: 11,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
        ),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tokens.surface,
      modalBackgroundColor: tokens.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: tokens.textSecondary,
      dragHandleSize: const Size(44, 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(tokens.radiusSheet),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusLarge),
      ),
    ),
    dividerTheme: DividerThemeData(color: tokens.border, space: 1),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: tokens.dark ? tokens.surfaceRaised : KarryamColors.ink,
      contentTextStyle: const TextStyle(color: Colors.white),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusSmall),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: tokens.accentSurface,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusChip),
      ),
      labelStyle: TextStyle(
        color: tokens.accentText,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
