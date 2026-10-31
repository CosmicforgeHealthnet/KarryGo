import 'package:flutter/material.dart';

enum CustomerColorRole {
  surface,
  brandSurface,
  foreground,
  border,
  button,
  shadow,
}

/// Theme-aware bridge for the existing light palette. Images are never filtered.
Color customerColor(
  BuildContext context,
  Color? light, {
  CustomerColorRole role = CustomerColorRole.surface,
}) {
  final color = light ?? const Color(0xFF092339);
  if (Theme.of(context).brightness != Brightness.dark || color.a == 0) {
    return color;
  }
  // Brand panels keep a recognisable teal fill; neutral cards remain charcoal.
  // The existing foreground mapping supplies light, readable text on this fill.
  if (role == CustomerColorRole.brandSurface) {
    return const Color(0xFF123C38).withValues(alpha: color.a);
  }
  if (role == CustomerColorRole.shadow) {
    return Colors.black.withValues(alpha: color.a * .5);
  }
  final hsl = HSLColor.fromColor(color);
  final luminance = color.computeLuminance();
  final saturated =
      hsl.saturation > .45 && hsl.lightness > .20 && hsl.lightness < .65;
  if (role == CustomerColorRole.button) {
    return luminance < .15 ? const Color(0xFF092339) : color;
  }
  if (role == CustomerColorRole.foreground) {
    if (luminance > .82) {
      return const Color(0xFFF6F6F7).withValues(alpha: color.a);
    }
    // Semantic tones must retain their meaning even when deliberately muted.
    if (hsl.saturation > .22 && hsl.lightness < .70) {
      if (hsl.hue < 25 || hsl.hue > 340) {
        return Theme.of(context).colorScheme.error.withValues(alpha: color.a);
      }
      if (hsl.hue > 115 && hsl.hue < 175) {
        return const Color(0xFF91D6B0).withValues(alpha: color.a);
      }
      if (hsl.hue >= 25 && hsl.hue < 65) {
        return const Color(0xFFF1CF8C).withValues(alpha: color.a);
      }
    }
    if (saturated) {
      return hsl.withLightness(hsl.lightness.clamp(.64, .78)).toColor();
    }
    return (luminance < .12 ? const Color(0xFFF2F2F3) : const Color(0xFFBABDC3))
        .withValues(alpha: color.a);
  }
  if (role == CustomerColorRole.border) {
    if (saturated) {
      return hsl.withLightness(hsl.lightness.clamp(.45, .65)).toColor();
    }
    return const Color(0xFF43464D).withValues(alpha: color.a);
  }
  if (const {0xFFF8FAF8, 0xFFF7FAF8, 0xFFFAFAF6}.contains(color.toARGB32())) {
    return const Color(0xFF141517);
  }
  if (hsl.hue >= 170 && hsl.hue <= 195 && hsl.saturation > .22) {
    return (hsl.lightness > .65 ? const Color(0xFF123C38) : color).withValues(
      alpha: color.a,
    );
  }
  if (saturated) return color;
  if (hsl.lightness > .70 && hsl.saturation > .22) {
    if (hsl.hue < 25 || hsl.hue > 340) {
      return const Color(0xFF3A2328).withValues(alpha: color.a);
    }
    if (hsl.hue >= 25 && hsl.hue < 65) {
      return const Color(0xFF352D1E).withValues(alpha: color.a);
    }
    if (hsl.hue > 115 && hsl.hue < 175) {
      return const Color(0xFF173B31).withValues(alpha: color.a);
    }
  }
  if (luminance > .82) {
    return const Color(0xFF202124).withValues(alpha: color.a);
  }
  if (luminance > .40) {
    return HSLColor.fromAHSL(color.a, 220, .04, .16).toColor();
  }
  if (luminance < .10) return color;
  return const Color(0xFF303236).withValues(alpha: color.a);
}

TextStyle customerTextStyle(BuildContext context, TextStyle style) =>
    style.copyWith(
      color: customerColor(
        context,
        style.color,
        role: CustomerColorRole.foreground,
      ),
    );

const customerDarkMapStyle =
    '[{"elementType":"geometry","stylers":[{"color":"#1c1e22"}]},{"elementType":"labels.text.fill","stylers":[{"color":"#b7bbc3"}]},{"elementType":"labels.text.stroke","stylers":[{"color":"#1c1e22"}]},{"featureType":"road","elementType":"geometry","stylers":[{"color":"#3b3f46"}]},{"featureType":"water","elementType":"geometry","stylers":[{"color":"#10232d"}]},{"featureType":"poi","elementType":"labels","stylers":[{"visibility":"off"}]}]';
