import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:karryam_chat/karryam_chat.dart';

import '../theme/karryam_theme.dart';
import 'karryam_icons.dart';
import 'karryam_kit.dart';

/// Chat and calls in the driver app's own look (board 14): the theme's
/// charcoal surfaces, Plus Jakarta Sans, the Karryam icon set and photo
/// avatars. Only this app supplies a skin; the others keep the standard
/// chat look.
ChatSkin taxiChatSkin(BuildContext context) {
  final tokens = KarryamDesignTokens.of(context);
  return ChatSkin(
    canvas: tokens.canvas,
    surface: tokens.surface,
    raised: tokens.surfaceRaised,
    border: tokens.border,
    ink: tokens.textPrimary,
    muted: tokens.textSecondary,
    accent: tokens.accent,
    onAccent: tokens.onAccent,
    danger: tokens.sos,
    unit: 1.kp,
    fontFamily: 'PlusJakartaSans',
    callRole: 'Passenger',
    icon: _glyph,
    avatar: (context, name, size, ring) {
      final trimmed = name.trim();
      return KarryamAvatar(
        initial: trimmed.isEmpty ? '?' : trimmed[0].toUpperCase(),
        // The avatar takes board pixels; the skin hands over logical ones.
        size: size / 1.kp,
        ring: ring,
      );
    },
  );
}

Widget _glyph(ChatGlyph glyph, double size, Color color) {
  KarryamIcon icon(
    KarryamIconData data, {
    double stroke = 2,
    double rotate = 0,
  }) => KarryamIcon(
    data,
    size: size,
    color: color,
    strokeWidth: stroke,
    rotate: rotate,
  );
  return switch (glyph) {
    ChatGlyph.back => icon(KarryamIcons.back, stroke: 2.2),
    ChatGlyph.chevronBack => icon(KarryamIcons.chevl, stroke: 2.2),
    ChatGlyph.call => icon(KarryamIcons.phone),
    ChatGlyph.hangUp => icon(KarryamIcons.phone, rotate: math.pi * .75),
    ChatGlyph.plus => icon(KarryamIcons.plus),
    ChatGlyph.camera => icon(KarryamIcons.camera),
    ChatGlyph.send => icon(KarryamIcons.send, stroke: 2.2),
    ChatGlyph.mic => icon(KarryamIcons.mic),
    ChatGlyph.micOff => Stack(
      alignment: Alignment.center,
      children: [
        icon(KarryamIcons.mic),
        Transform.rotate(
          angle: -math.pi / 4,
          child: Container(width: size * 1.1, height: 2, color: color),
        ),
      ],
    ),
    ChatGlyph.speaker => icon(KarryamIcons.speaker),
    ChatGlyph.check => icon(KarryamIcons.check, stroke: 2.4),
  };
}
