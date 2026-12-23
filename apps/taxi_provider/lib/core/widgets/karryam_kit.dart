import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion/karryam_motion.dart';
import '../theme/karryam_theme.dart';
import 'karryam_icons.dart';

/// The Karryam V7 component kit.
///
/// Every size here comes from the V7 design boards
/// (design/assets/karryam-driver-v7), which are drawn on a 520px-wide
/// screen. [KarryamPx.kp] converts those pixels to logical pixels on the
/// 412dp reference phone, so a value can be read straight off the board
/// source and the result lines up with the drawing.
const double _boardScale = 412 / 520;

extension KarryamPx on num {
  /// Board pixels to logical pixels.
  double get kp => this * _boardScale;
}

/// Board text styles. Sizes are board pixels.
abstract final class KarryamType {
  static TextStyle size(
    num px, {
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? height,
    double letterSpacing = 0,
  }) => TextStyle(
    fontFamily: 'PlusJakartaSans',
    fontSize: px.kp,
    fontWeight: weight,
    color: color,
    // Browsers lay Plus Jakarta Sans out at 1.26 by default; Flutter's
    // default is taller, which would drift every board measurement.
    height: height ?? 1.26,
    leadingDistribution: TextLeadingDistribution.even,
    letterSpacing: letterSpacing.kp,
  );

  static TextStyle h1([Color? color]) => size(
    34,
    weight: FontWeight.w700,
    height: 1.15,
    letterSpacing: -.4,
    color: color,
  );
  static TextStyle h2([Color? color]) => size(
    28,
    weight: FontWeight.w600,
    height: 1.2,
    letterSpacing: -.2,
    color: color,
  );
  static TextStyle h3([Color? color]) =>
      size(24, weight: FontWeight.w600, color: color);
}

extension KarryamKitColors on KarryamDesignTokens {
  /// The stronger hairline used for ghost buttons and inputs.
  Color get line2 => dark ? const Color(0x3DFFFFFF) : const Color(0x29000000);

  /// Frosted glass: a faint wash over the map overlay.
  Gradient get glassGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color.alphaBlend(glassFillStrong, mapOverlay),
      Color.alphaBlend(glassFill, mapOverlay),
    ],
  );

  /// The off-state track of progress bars.
  Color get track => dark ? const Color(0x24FFFFFF) : const Color(0x14000000);

  /// The SOS red, shared with the emergency screens.
  Color get sos => const Color(0xFFD91F38);

  /// The rating star.
  Color get star => warning;
}

/// A frosted panel that floats over the map.
class KarryamGlassBox extends StatelessWidget {
  const KarryamGlassBox({
    super.key,
    this.child,
    this.radius = 24,
    this.circle = false,
    this.padding,
    this.width,
    this.height,
    this.onTap,
  });

  final Widget? child;

  /// Board pixels.
  final double radius;
  final bool circle;
  final EdgeInsetsGeometry? padding;

  /// Board pixels.
  final double? width;
  final double? height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final shape = circle
        ? const CircleBorder()
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius.kp),
          );
    Widget body = Container(
      width: width?.kp,
      height: height?.kp,
      padding: padding,
      decoration: ShapeDecoration(
        gradient: tokens.glassGradient,
        shape: circle
            ? CircleBorder(side: BorderSide(color: tokens.glassBorder))
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(radius.kp),
                side: BorderSide(color: tokens.glassBorder),
              ),
      ),
      child: child,
    );
    if (onTap != null) {
      body = KarryamPressable(
        child: Stack(
          children: [
            body,
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                shape: shape,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    KarryamHaptics.tap();
                    onTap!();
                  },
                ),
              ),
            ),
          ],
        ),
      );
    }
    return body;
  }
}

/// A raised surface card with a hairline border.
class KarryamCard extends StatelessWidget {
  const KarryamCard({
    super.key,
    required this.child,
    this.radius = 30,
    this.padding,
    this.height,
    this.onTap,
    this.color,
    this.borderColor,
  });

  final Widget child;

  /// Board pixels.
  final double radius;
  final EdgeInsetsGeometry? padding;

  /// Board pixels.
  final double? height;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius.kp),
      side: BorderSide(color: borderColor ?? tokens.border),
    );
    final content = Padding(padding: padding ?? EdgeInsets.zero, child: child);
    return SizedBox(
      height: height?.kp,
      child: Material(
        color: color ?? tokens.surface,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? content
            : InkWell(
                onTap: () {
                  KarryamHaptics.tap();
                  onTap!();
                },
                child: content,
              ),
      ),
    );
  }
}

enum KarryamChipKind { mint, solid, amber, red, neutral }

/// A small rounded status tag.
class KarryamTag extends StatelessWidget {
  const KarryamTag(
    this.label, {
    super.key,
    this.kind = KarryamChipKind.mint,
    this.leading,
    this.fontSize = 17,
    this.padding,
  });

  final String label;
  final KarryamChipKind kind;
  final Widget? leading;

  /// Board pixels.
  final double fontSize;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final (background, foreground) = switch (kind) {
      KarryamChipKind.mint => (
        tokens.accent.withValues(alpha: .16),
        tokens.accentText,
      ),
      KarryamChipKind.solid => (tokens.accent, tokens.onAccent),
      KarryamChipKind.amber => (
        tokens.warning.withValues(alpha: .16),
        tokens.warning,
      ),
      KarryamChipKind.red => (
        tokens.danger.withValues(alpha: .16),
        tokens.danger,
      ),
      KarryamChipKind.neutral => (tokens.glassFillStrong, tokens.textSecondary),
    };
    return Container(
      padding:
          padding ?? EdgeInsets.symmetric(horizontal: 14.kp, vertical: 7.kp),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(11.kp),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading!, SizedBox(width: 8.kp)],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KarryamType.size(
                fontSize,
                weight: FontWeight.w600,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A solid round status dot.
class KarryamDot extends StatelessWidget {
  const KarryamDot(this.color, {super.key, this.size = 10, this.halo});

  final Color color;

  /// Board pixels.
  final double size;

  /// Board pixels of soft ring around the dot.
  final double? halo;

  @override
  Widget build(BuildContext context) => Container(
    width: size.kp,
    height: size.kp,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      boxShadow: halo == null
          ? null
          : [
              BoxShadow(
                color: color.withValues(alpha: .22),
                spreadRadius: halo!.kp,
              ),
            ],
    ),
  );
}

enum KarryamButtonKind { primary, ghost, outline, red, soft, text }

/// The full-width action slab.
class KarryamAction extends StatelessWidget {
  const KarryamAction(
    this.label, {
    super.key,
    required this.onPressed,
    this.kind = KarryamButtonKind.primary,
    this.icon,
    this.iconColor,
    this.height = 76,
    this.busy = false,
    this.fontSize = 21,
    this.fontWeight = FontWeight.w600,
    this.borderColor,
    this.foregroundColor,
  });

  final String label;
  final VoidCallback? onPressed;
  final KarryamButtonKind kind;
  final KarryamIconData? icon;
  final Color? iconColor;

  /// Board pixels.
  final double height;
  final bool busy;

  /// Board pixels.
  final double fontSize;
  final FontWeight fontWeight;

  /// Overrides the outline of ghost and outline buttons.
  final Color? borderColor;

  /// Overrides the label colour.
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final (
      Color background,
      Color kindForeground,
      Color? kindBorder,
    ) = switch (kind) {
      KarryamButtonKind.primary => (tokens.accent, tokens.onAccent, null),
      KarryamButtonKind.ghost => (
        Colors.transparent,
        tokens.textPrimary,
        tokens.line2,
      ),
      KarryamButtonKind.outline => (
        Colors.transparent,
        tokens.textPrimary,
        tokens.accent,
      ),
      KarryamButtonKind.red => (tokens.sos, Colors.white, null),
      KarryamButtonKind.soft => (
        tokens.surfaceRaised,
        tokens.textPrimary,
        tokens.border,
      ),
      KarryamButtonKind.text => (
        Colors.transparent,
        tokens.textSecondary,
        null,
      ),
    };
    final foreground = foregroundColor ?? kindForeground;
    final border = kindBorder == null ? null : borderColor ?? kindBorder;
    final h = kind == KarryamButtonKind.text ? 44.0 : height;
    final radius = BorderRadius.circular(24.kp);
    final enabled = onPressed != null && !busy;
    final glyphColor =
        iconColor ??
        (kind == KarryamButtonKind.primary ? tokens.onAccent : foreground);
    return KarryamPressable(
      enabled: enabled,
      child: Opacity(
        opacity: onPressed == null && !busy ? .55 : 1,
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: border == null
                ? BorderSide.none
                : BorderSide(color: border, width: 1.5.kp),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled
                ? () {
                    KarryamHaptics.confirm();
                    onPressed!();
                  }
                : null,
            child: SizedBox(
              height: h.kp,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (busy)
                    SizedBox.square(
                      dimension: 22.kp,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: foreground,
                      ),
                    )
                  else if (icon != null)
                    KarryamIcon(
                      icon!,
                      size: 24.kp,
                      color: glyphColor,
                      strokeWidth: 2.2,
                    ),
                  if (busy || icon != null) SizedBox(width: 12.kp),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KarryamType.size(
                        fontSize,
                        weight: fontWeight,
                        color: foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A rounded square icon button on a raised surface.
class KarryamIconTile extends StatelessWidget {
  const KarryamIconTile({
    super.key,
    required this.child,
    this.size = 60,
    this.radius = 20,
    this.onTap,
    this.tooltip,
    this.circle = false,
    this.color,
  });

  /// Usually a [KarryamIcon].
  final Widget child;

  /// Board pixels.
  final double size;
  final double radius;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool circle;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final shape = circle
        ? CircleBorder(side: BorderSide(color: tokens.border))
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius.kp),
            side: BorderSide(color: tokens.border),
          );
    Widget tile = Material(
      color: color ?? tokens.surfaceRaised,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                KarryamHaptics.tap();
                onTap!();
              },
        child: SizedBox.square(
          dimension: size.kp,
          child: Center(child: child),
        ),
      ),
    );
    if (onTap != null) tile = KarryamPressable(child: tile);
    if (tooltip != null) tile = Tooltip(message: tooltip!, child: tile);
    return tile;
  }
}

/// A frosted round button over the map (navigation, chat, bell).
class KarryamTopCircle extends StatelessWidget {
  const KarryamTopCircle({
    super.key,
    required this.icon,
    this.onTap,
    this.tooltip,
    this.size = 60,
    this.badge = false,
    this.iconColor,
  });

  final KarryamIconData icon;
  final VoidCallback? onTap;
  final String? tooltip;

  /// Board pixels.
  final double size;

  /// Shows a red unread dot.
  final bool badge;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    Widget button = KarryamGlassBox(
      circle: true,
      width: size,
      height: size,
      onTap: onTap,
      child: Center(
        child: KarryamIcon(
          icon,
          size: 26.kp,
          color: iconColor ?? tokens.textPrimary,
          strokeWidth: 2.1,
        ),
      ),
    );
    if (badge) {
      button = Stack(
        clipBehavior: Clip.none,
        children: [
          button,
          Positioned(
            top: 12.kp,
            right: 12.kp,
            child: IgnorePointer(
              child: Container(
                width: 11.kp,
                height: 11.kp,
                decoration: BoxDecoration(
                  color: tokens.danger,
                  shape: BoxShape.circle,
                  border: Border.all(color: tokens.mapOverlay, width: 2.kp),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Semantics(
      button: onTap != null,
      label: tooltip,
      child: tooltip == null
          ? button
          : Tooltip(message: tooltip!, child: button),
    );
  }
}

/// The red SOS button used on every trip screen.
class KarryamSosButton extends StatelessWidget {
  const KarryamSosButton({super.key, required this.onTap, this.size = 64});

  final VoidCallback? onTap;

  /// Board pixels.
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Semantics(
      button: true,
      label: 'Emergency SOS',
      excludeSemantics: true,
      child: KarryamPressable(
        child: Container(
          width: size.kp,
          height: size.kp,
          decoration: BoxDecoration(
            color: tokens.sos,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: tokens.sos.withValues(alpha: .22),
                spreadRadius: 5.kp,
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap == null
                  ? null
                  : () {
                      KarryamHaptics.confirm();
                      onTap!();
                    },
              child: Center(
                child: Text(
                  'SOS',
                  style: KarryamType.size(
                    17,
                    weight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: .5,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One tile of a [KarryamTiles] row.
class KarryamTileData {
  const KarryamTileData({
    this.icon,
    required this.value,
    this.label,
    this.color,
    this.onTap,
  });

  final KarryamIconData? icon;
  final String value;
  final String? label;
  final Color? color;
  final VoidCallback? onTap;
}

/// A row of equal stat tiles: icon, value, label.
class KarryamTiles extends StatelessWidget {
  const KarryamTiles(
    this.items, {
    super.key,
    this.labelTop = false,
    this.compact = false,
    this.loading = false,
  });

  final List<KarryamTileData> items;
  final bool labelTop;

  /// Slimmer tiles for dense grids.
  final bool compact;

  /// Shows placeholders instead of values.
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) SizedBox(width: 10.kp),
            Expanded(child: _tile(tokens, items[i])),
          ],
        ],
      ),
    );
  }

  Widget _tile(KarryamDesignTokens tokens, KarryamTileData item) {
    final label = item.label == null
        ? null
        : Text(
            item.label!,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KarryamType.size(
              compact ? 14 : 15,
              color: tokens.textSecondary,
            ),
          );
    final value = loading
        ? Padding(
            padding: EdgeInsets.symmetric(vertical: 4.kp),
            child: Container(
              width: 60.kp,
              height: 20.kp,
              decoration: BoxDecoration(
                color: tokens.glassFillStrong,
                borderRadius: BorderRadius.circular(6.kp),
              ),
            ),
          )
        : FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              item.value,
              maxLines: 1,
              style: KarryamType.size(
                compact ? 20 : 22,
                weight: FontWeight.w600,
                color: item.color ?? tokens.textPrimary,
              ),
            ),
          );
    return KarryamCard(
      radius: 20,
      onTap: item.onTap,
      padding: EdgeInsets.fromLTRB(
        6.kp,
        (compact ? 12 : 16).kp,
        6.kp,
        (compact ? 11 : 14).kp,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.icon != null) ...[
            KarryamIcon(item.icon!, size: 24.kp, color: tokens.accent),
            SizedBox(height: 8.kp),
          ],
          if (labelTop && label != null) label,
          if (labelTop) SizedBox(height: 4.kp),
          value,
          if (!labelTop && label != null) ...[SizedBox(height: 4.kp), label],
        ],
      ),
    );
  }
}

/// A card of label/value rows.
class KarryamDetails extends StatelessWidget {
  const KarryamDetails(this.rows, {super.key});

  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return KarryamCard(
      padding: EdgeInsets.symmetric(horizontal: 22.kp, vertical: 12.kp),
      child: Column(
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 9.kp),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: KarryamType.size(18, color: tokens.textSecondary),
                  ),
                  SizedBox(width: 12.kp),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.right,
                      style: KarryamType.size(
                        18,
                        weight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One row of a [KarryamListRows] card.
class KarryamRowData {
  const KarryamRowData({
    required this.title,
    this.icon,
    this.iconColor,
    this.subtitle,
    this.subtitleColor,
    this.titleColor,
    this.trailing,
    this.showChevron = true,
    this.onTap,
  });

  final String title;
  final KarryamIconData? icon;
  final Color? iconColor;
  final String? subtitle;
  final Color? subtitleColor;
  final Color? titleColor;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;
}

/// A card of tappable rows separated by hairlines.
class KarryamListRows extends StatelessWidget {
  const KarryamListRows(this.rows, {super.key, this.rowPadding = 16});

  final List<KarryamRowData> rows;

  /// Board pixels above and below each row.
  final double rowPadding;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return KarryamCard(
      padding: EdgeInsets.symmetric(vertical: 4.kp),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++)
            _row(context, tokens, rows[i], divider: i > 0),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    KarryamDesignTokens tokens,
    KarryamRowData row, {
    required bool divider,
  }) {
    final content = Padding(
      padding: EdgeInsets.symmetric(horizontal: 20.kp),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: divider
              ? Border(top: BorderSide(color: tokens.border))
              : null,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: rowPadding.kp),
          child: Row(
            children: [
              if (row.icon != null) ...[
                KarryamIcon(
                  row.icon!,
                  size: 24.kp,
                  color: row.iconColor ?? tokens.textSecondary,
                ),
                SizedBox(width: 16.kp),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.title,
                      style: KarryamType.size(
                        19,
                        weight: FontWeight.w500,
                        color: row.titleColor ?? tokens.textPrimary,
                      ),
                    ),
                    if (row.subtitle != null) ...[
                      SizedBox(height: 3.kp),
                      Text(
                        row.subtitle!,
                        style: KarryamType.size(
                          15,
                          color: row.subtitleColor ?? tokens.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (row.trailing != null) ...[
                SizedBox(width: 12.kp),
                row.trailing!,
              ] else if (row.showChevron)
                KarryamIcon(
                  KarryamIcons.chevr,
                  size: 22.kp,
                  color: tokens.textSecondary,
                ),
            ],
          ),
        ),
      ),
    );
    if (row.onTap == null) return content;
    return InkWell(
      onTap: () {
        KarryamHaptics.tap();
        row.onTap!();
      },
      child: content,
    );
  }
}

/// A page title with an optional round back button.
class KarryamHeader extends StatelessWidget {
  const KarryamHeader(
    this.title, {
    super.key,
    this.subtitle,
    this.back = true,
    this.arrow = false,
    this.center = false,
    this.trailing,
    this.onBack,
    this.titleSize = 28,
  });

  final String title;
  final String? subtitle;
  final bool back;

  /// Uses the long arrow instead of the chevron.
  final bool arrow;
  final bool center;
  final Widget? trailing;
  final VoidCallback? onBack;

  /// Board pixels.
  final double titleSize;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Row(
      children: [
        if (back) ...[
          KarryamIconTile(
            size: 52,
            circle: true,
            tooltip: 'Back',
            onTap: onBack ?? () => Navigator.of(context).maybePop(),
            child: KarryamIcon(
              arrow ? KarryamIcons.back : KarryamIcons.chevl,
              size: 24.kp,
              color: tokens.textPrimary,
              strokeWidth: 2.2,
            ),
          ),
          SizedBox(width: 16.kp),
        ],
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(right: center && back ? 68.kp : 0),
            child: Column(
              crossAxisAlignment: center
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  textAlign: center ? TextAlign.center : TextAlign.start,
                  style: KarryamType.h2(
                    tokens.textPrimary,
                  ).copyWith(fontSize: titleSize.kp),
                ),
                if (subtitle != null) ...[
                  SizedBox(height: 4.kp),
                  Text(
                    subtitle!,
                    textAlign: center ? TextAlign.center : TextAlign.start,
                    style: KarryamType.size(17, color: tokens.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// A read-only labelled field box (also the frame for inputs).
class KarryamFieldBox extends StatelessWidget {
  const KarryamFieldBox({
    super.key,
    this.label,
    this.value,
    this.child,
    this.icon,
    this.trailing,
    this.chevron = false,
    this.onTap,
    this.active = false,
    this.minHeight = 76,
  });

  final String? label;
  final String? value;

  /// Board pixels.
  final double minHeight;

  /// Replaces [value], e.g. with a [TextField].
  final Widget? child;
  final KarryamIconData? icon;
  final Widget? trailing;
  final bool chevron;
  final VoidCallback? onTap;

  /// Draws the accent border used while typing.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final body = Container(
      constraints: BoxConstraints(minHeight: minHeight.kp),
      padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 14.kp),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(18.kp),
        border: Border.all(
          color: active ? tokens.accent : tokens.border,
          width: active ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            KarryamIcon(icon!, size: 24.kp, color: tokens.textSecondary),
            SizedBox(width: 14.kp),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (label != null)
                  Text(
                    label!,
                    style: KarryamType.size(15, color: tokens.textSecondary),
                  ),
                if (label != null) SizedBox(height: 3.kp),
                child ??
                    Text(
                      value ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KarryamType.size(
                        21,
                        weight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
              ],
            ),
          ),
          if (trailing != null) ...[SizedBox(width: 12.kp), trailing!],
          if (chevron)
            KarryamIcon(
              KarryamIcons.chevd,
              size: 22.kp,
              color: tokens.textSecondary,
            ),
        ],
      ),
    );
    if (onTap == null) return body;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: body,
    );
  }
}

/// A segmented switch: one filled option on a raised track.
class KarryamSegments<T> extends StatelessWidget {
  const KarryamSegments({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.icons,
  });

  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final Map<T, KarryamIconData>? icons;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final duration = KarryamMotion.of(context, KarryamMotion.quick);
    return Container(
      padding: EdgeInsets.all(5.kp),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(18.kp),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          for (final entry in options.entries)
            Expanded(
              child: Semantics(
                selected: entry.key == selected,
                button: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (entry.key != selected) KarryamHaptics.selection();
                    onChanged(entry.key);
                  },
                  child: AnimatedContainer(
                    duration: duration,
                    height: 52.kp,
                    decoration: BoxDecoration(
                      color: entry.key == selected
                          ? tokens.accent
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14.kp),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (icons?[entry.key] case final icon?) ...[
                          KarryamIcon(
                            icon,
                            size: 20.kp,
                            color: entry.key == selected
                                ? tokens.onAccent
                                : tokens.textSecondary,
                          ),
                          SizedBox(width: 8.kp),
                        ],
                        Flexible(
                          child: Text(
                            entry.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: KarryamType.size(
                              18,
                              weight: FontWeight.w600,
                              color: entry.key == selected
                                  ? tokens.onAccent
                                  : tokens.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The bottom sheet card used over maps.
class KarryamFloatingSheet extends StatelessWidget {
  const KarryamFloatingSheet({
    super.key,
    required this.child,
    this.padding,
    this.grab = true,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool grab;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      padding: padding ?? EdgeInsets.fromLTRB(24.kp, 16.kp, 24.kp, 36.kp),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(44.kp),
        border: Border.all(color: tokens.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .4),
            blurRadius: 40.kp,
            offset: Offset(0, -20.kp),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [if (grab) const KarryamGrab(), child],
      ),
    );
  }
}

/// The sheet's drag handle.
class KarryamGrab extends StatelessWidget {
  const KarryamGrab({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 56.kp,
      height: 6.kp,
      margin: EdgeInsets.only(bottom: 18.kp),
      decoration: BoxDecoration(
        color: KarryamDesignTokens.of(context).textSecondary,
        borderRadius: BorderRadius.circular(3.kp),
      ),
    ),
  );
}

/// Segmented progress: [done] of [total] bars filled.
class KarryamStepBars extends StatelessWidget {
  const KarryamStepBars({super.key, required this.done, this.total = 5});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Row(
      children: [
        for (var i = 0; i < total; i++) ...[
          if (i > 0) SizedBox(width: 8.kp),
          Expanded(
            child: Container(
              height: 6.kp,
              decoration: BoxDecoration(
                color: i < done ? tokens.accent : tokens.track,
                borderRadius: BorderRadius.circular(3.kp),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Two concentric teal rings around an illustration.
class KarryamHalo extends StatelessWidget {
  const KarryamHalo({super.key, required this.child, this.size = 170});

  final Widget child;

  /// Board pixels.
  final double size;

  @override
  Widget build(BuildContext context) {
    final accent = KarryamDesignTokens.of(context).accent;
    return Container(
      width: size.kp,
      height: size.kp,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            accent.withValues(alpha: .16),
            accent.withValues(alpha: .04),
            accent.withValues(alpha: 0),
          ],
          stops: const [0, .62, .63],
        ),
        border: Border.all(color: accent.withValues(alpha: .22), width: 1.5),
      ),
      alignment: Alignment.center,
      child: Container(
        width: (size * .66).kp,
        height: (size * .66).kp,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: accent.withValues(alpha: .07),
          border: Border.all(color: accent.withValues(alpha: .38), width: 1.5),
        ),
        alignment: Alignment.center,
        child: child,
      ),
    );
  }
}

/// The big teal success check with its soft rings.
class KarryamCheckCircle extends StatelessWidget {
  const KarryamCheckCircle({super.key, this.size = 130});

  /// Board pixels.
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      width: size.kp,
      height: size.kp,
      decoration: BoxDecoration(
        color: tokens.accent,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: tokens.accent.withValues(alpha: .05),
            spreadRadius: 40.kp,
          ),
          BoxShadow(
            color: tokens.accent.withValues(alpha: .12),
            spreadRadius: 18.kp,
          ),
        ],
      ),
      alignment: Alignment.center,
      child: KarryamIcon(
        KarryamIcons.check,
        size: (size * .5).kp,
        color: tokens.onAccent,
        strokeWidth: 3,
      ),
    );
  }
}

/// A round profile photo with an optional teal ring.
class KarryamAvatar extends StatelessWidget {
  const KarryamAvatar({
    super.key,
    this.photoUrl,
    this.initial = '',
    this.size = 58,
    this.ring = false,
  });

  final String? photoUrl;
  final String initial;

  /// Board pixels.
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final fallback = ColoredBox(
      color: tokens.accentSurface,
      child: Center(
        child: Text(
          initial,
          style: KarryamType.size(
            size * .38,
            weight: FontWeight.w700,
            color: tokens.accentText,
          ),
        ),
      ),
    );
    final url = photoUrl?.trim();
    return Container(
      width: size.kp,
      height: size.kp,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: ring
            ? [
                BoxShadow(color: tokens.accent, spreadRadius: 7.kp),
                BoxShadow(color: tokens.canvas, spreadRadius: 4.kp),
              ]
            : [BoxShadow(color: tokens.border, spreadRadius: 1)],
      ),
      child: ClipOval(
        child: url == null || url.isEmpty
            ? fallback
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

/// A person with name, subtitle and trailing actions.
class KarryamPersonRow extends StatelessWidget {
  const KarryamPersonRow({
    super.key,
    required this.name,
    this.subtitle,
    this.photoUrl,
    this.trailing,
    this.avatarSize = 58,
  });

  final String name;

  /// Plain text or rich text such as a star rating.
  final Widget? subtitle;
  final String? photoUrl;
  final Widget? trailing;

  /// Board pixels.
  final double avatarSize;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Row(
      children: [
        KarryamAvatar(
          photoUrl: photoUrl,
          initial: name.isEmpty ? '' : name.characters.first.toUpperCase(),
          size: avatarSize,
        ),
        SizedBox(width: 14.kp),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KarryamType.size(
                  20,
                  weight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              if (subtitle != null) ...[
                SizedBox(height: 3.kp),
                DefaultTextStyle.merge(
                  style: KarryamType.size(16, color: tokens.textSecondary),
                  child: subtitle!,
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// A star and rating, e.g. "★ 4.9 · Passenger".
class KarryamRatingText extends StatelessWidget {
  const KarryamRatingText(this.rest, {super.key, this.size = 16});

  /// Text after the star.
  final String rest;

  /// Board pixels.
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '★ ',
            style: TextStyle(color: tokens.star),
          ),
          TextSpan(text: rest),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: KarryamType.size(size, color: tokens.textSecondary),
    );
  }
}

/// Pickup and drop-off with the dashed connector.
class KarryamRoute extends StatelessWidget {
  const KarryamRoute({
    super.key,
    required this.from,
    required this.to,
    this.labels,
  });

  final String from;
  final String to;

  /// Small captions above each stop, e.g. ('Pickup', 'Drop-off').
  final (String, String)? labels;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final labelled = labels != null;
    Widget stop(String caption, String place) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(caption, style: KarryamType.size(15, color: tokens.textSecondary)),
        SizedBox(height: 2.kp),
        Text(
          place,
          style: KarryamType.size(
            20,
            weight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
      ],
    );
    Widget plain(String place) => Text(
      place,
      style: KarryamType.size(
        20,
        weight: FontWeight.w500,
        color: tokens.textPrimary,
      ),
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.only(top: (labelled ? 26 : 6).kp),
            child: Column(
              children: [
                const KarryamPinA(),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6.kp),
                    child: CustomPaint(
                      size: Size(2.kp, (labelled ? 42 : 22).kp),
                      painter: _DashPainter(
                        tokens.textSecondary.withValues(alpha: .5),
                      ),
                    ),
                  ),
                ),
                const KarryamPinB(),
              ],
            ),
          ),
          SizedBox(width: 16.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: labelled
                  ? [
                      stop(labels!.$1, from),
                      SizedBox(height: 12.kp),
                      stop(labels!.$2, to),
                    ]
                  : [plain(from), SizedBox(height: 14.kp), plain(to)],
            ),
          ),
        ],
      ),
    );
  }
}

/// The pickup marker: a teal ring.
class KarryamPinA extends StatelessWidget {
  const KarryamPinA({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 18.kp,
    height: 18.kp,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        color: KarryamDesignTokens.of(context).accent,
        width: 5.kp,
      ),
    ),
  );
}

/// The drop-off marker: a mint rounded square.
class KarryamPinB extends StatelessWidget {
  const KarryamPinB({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 18.kp,
    height: 18.kp,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(5.kp),
      border: Border.all(
        color: KarryamDesignTokens.of(context).accentText,
        width: 5.kp,
      ),
    ),
  );
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = size.width;
    final dash = 4.kp, gap = 3.kp;
    var y = 0.0;
    while (y < size.height) {
      canvas.drawLine(
        Offset(size.width / 2, y),
        Offset(size.width / 2, (y + dash).clamp(0, size.height)),
        paint,
      );
      y += dash + gap;
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// Digit boxes for codes and PINs.
class KarryamCodeBoxes extends StatelessWidget {
  const KarryamCodeBoxes({
    super.key,
    required this.length,
    this.digits = '',
    this.obscure = false,
    this.boxWidth = 62,
    this.boxHeight = 70,
    this.gap = 12,
    this.error = false,
  });

  final int length;

  /// What has been typed so far.
  final String digits;

  /// Shows dots instead of digits.
  final bool obscure;

  /// Board pixels.
  final double boxWidth;
  final double boxHeight;
  final double gap;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < length; i++) ...[
          if (i > 0) SizedBox(width: gap.kp),
          Container(
            width: boxWidth.kp,
            height: boxHeight.kp,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(16.kp),
              border: Border.all(
                width: 1.5.kp,
                color: error
                    ? tokens.danger
                    : i == digits.length
                    ? tokens.accent
                    : tokens.line2,
              ),
            ),
            child: i < digits.length
                ? obscure
                      ? Container(
                          width: 12.kp,
                          height: 12.kp,
                          decoration: BoxDecoration(
                            color: tokens.textPrimary,
                            shape: BoxShape.circle,
                          ),
                        )
                      : Text(
                          digits[i],
                          style: KarryamType.size(
                            30,
                            weight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        )
                : null,
          ),
        ],
      ],
    );
  }
}

/// A 3x4 number pad.
class KarryamKeypad extends StatelessWidget {
  const KarryamKeypad({
    super.key,
    required this.onDigit,
    required this.onBackspace,
    this.left,
    this.keyHeight = 66,
  });

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;

  /// Optional bottom-left key, e.g. a decimal point or nothing.
  final String? left;

  /// Board pixels.
  final double keyHeight;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    Widget key(Widget child, VoidCallback? onTap, {bool blank = false}) =>
        Expanded(
          child: Material(
            color: blank ? Colors.transparent : tokens.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16.kp),
              side: blank ? BorderSide.none : BorderSide(color: tokens.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap == null
                  ? null
                  : () {
                      KarryamHaptics.selection();
                      onTap();
                    },
              child: SizedBox(
                height: keyHeight.kp,
                child: Center(child: child),
              ),
            ),
          ),
        );
    Widget digit(String d) => key(
      Text(
        d,
        style: KarryamType.size(
          28,
          weight: FontWeight.w500,
          color: tokens.textPrimary,
        ),
      ),
      () => onDigit(d),
    );
    Widget row(List<Widget> keys) => Row(
      children: [
        for (var i = 0; i < keys.length; i++) ...[
          if (i > 0) SizedBox(width: 10.kp),
          keys[i],
        ],
      ],
    );
    return Column(
      children: [
        for (final r in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ]) ...[
          row([for (final d in r) digit(d)]),
          SizedBox(height: 10.kp),
        ],
        row([
          left == null
              ? key(const SizedBox.shrink(), null, blank: true)
              : digit(left!),
          digit('0'),
          key(
            Semantics(
              label: 'Delete',
              child: KarryamIcon(
                KarryamIcons.backspace,
                size: 28.kp,
                color: tokens.textPrimary,
              ),
            ),
            onBackspace,
          ),
        ]),
      ],
    );
  }
}

/// The amber-to-yellow toggle used on settings rows.
class KarryamToggle extends StatelessWidget {
  const KarryamToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final duration = KarryamMotion.of(context, KarryamMotion.quick);
    return Semantics(
      toggled: value,
      child: GestureDetector(
        onTap: () {
          KarryamHaptics.selection();
          onChanged(!value);
        },
        child: AnimatedContainer(
          duration: duration,
          width: 62.kp,
          height: 36.kp,
          padding: EdgeInsets.all(4.kp),
          decoration: BoxDecoration(
            color: value ? tokens.accent : tokens.surfaceRaised,
            borderRadius: BorderRadius.circular(18.kp),
          ),
          child: AnimatedAlign(
            duration: duration,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 28.kp,
              height: 28.kp,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A teal uppercase label above a title, as on the earnings page.
class KarryamEyebrow extends StatelessWidget {
  const KarryamEyebrow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: KarryamType.size(
      15,
      weight: FontWeight.w700,
      color: KarryamDesignTokens.of(context).accentText,
      letterSpacing: 2,
    ),
  );
}

/// A number plate: teal with navy letters.
class KarryamPlate extends StatelessWidget {
  const KarryamPlate(this.plate, {super.key, this.fontSize = 14});

  final String plate;

  /// Board pixels.
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 9.kp, vertical: 4.kp),
      decoration: BoxDecoration(
        color: tokens.highlight,
        borderRadius: BorderRadius.circular(7.kp),
      ),
      child: Text(
        plate.toUpperCase(),
        style: KarryamType.size(
          fontSize,
          weight: FontWeight.w600,
          color: tokens.onHighlight,
          letterSpacing: .6,
        ),
      ),
    );
  }
}

/// A tinted line for a failed action ("That code didn't match").
class KarryamNotice extends StatelessWidget {
  const KarryamNotice(this.message, {super.key, this.error = true});

  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final color = error ? tokens.danger : tokens.accentText;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 18.kp, vertical: 14.kp),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(18.kp),
        border: Border.all(color: color.withValues(alpha: .3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KarryamIcon(
            error ? KarryamIcons.alert : KarryamIcons.info,
            size: 22.kp,
            color: color,
          ),
          SizedBox(width: 12.kp),
          Expanded(
            child: Text(
              message,
              style: KarryamType.size(16, color: color).copyWith(height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled field the driver types into; the board's `field` made live.
class KarryamTextInput extends StatelessWidget {
  const KarryamTextInput({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.icon,
    this.trailing,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.inputFormatters,
    this.maxLength,
    this.obscure = false,
    this.autofocus = false,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final KarryamIconData? icon;
  final Widget? trailing;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final bool obscure;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final style = KarryamType.size(
      21,
      weight: FontWeight.w500,
      color: tokens.textPrimary,
    );
    return KarryamFieldBox(
      label: label,
      icon: icon,
      trailing: trailing,
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        textCapitalization: textCapitalization,
        inputFormatters: inputFormatters,
        maxLength: maxLength,
        obscureText: obscure,
        autofocus: autofocus,
        onSubmitted: onSubmitted,
        cursorColor: tokens.accent,
        style: style,
        decoration: InputDecoration(
          isDense: true,
          filled: false,
          counterText: '',
          contentPadding: EdgeInsets.zero,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          hintText: hint,
          hintStyle: style.copyWith(
            color: tokens.textSecondary.withValues(alpha: .6),
          ),
        ),
      ),
    );
  }
}

/// A teal disc with a tick: "this one is done".
class KarryamCheckBadge extends StatelessWidget {
  const KarryamCheckBadge({super.key, this.size = 34});

  /// Board pixels.
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      width: size.kp,
      height: size.kp,
      decoration: BoxDecoration(color: tokens.accent, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: KarryamIcon(
        KarryamIcons.check,
        size: (size * .58).kp,
        color: tokens.onAccent,
        strokeWidth: 3,
      ),
    );
  }
}

/// Lets the driver pick one of [options] from a floating sheet.
Future<T?> showKarryamChoice<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required String Function(T) label,
  T? selected,
  KarryamIconData Function(T)? icon,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    showDragHandle: false,
    barrierColor: const Color(0x59000000),
    builder: (context) {
      final tokens = KarryamDesignTokens.of(context);
      return Padding(
        padding: EdgeInsets.fromLTRB(12.kp, 0, 12.kp, 12.kp),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .7,
          ),
          child: KarryamFloatingSheet(
            padding: EdgeInsets.fromLTRB(24.kp, 16.kp, 24.kp, 24.kp),
            child: Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: 6.kp, bottom: 10.kp),
                    child: Text(
                      title,
                      style: KarryamType.h3(tokens.textPrimary),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: [
                        for (final option in options)
                          InkWell(
                            borderRadius: BorderRadius.circular(14.kp),
                            onTap: () => Navigator.of(context).pop(option),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: 15.kp,
                                horizontal: 4.kp,
                              ),
                              child: Row(
                                children: [
                                  if (icon != null) ...[
                                    KarryamIcon(
                                      icon(option),
                                      size: 24.kp,
                                      color: tokens.accent,
                                    ),
                                    SizedBox(width: 16.kp),
                                  ],
                                  Expanded(
                                    child: Text(
                                      label(option),
                                      style: KarryamType.size(
                                        19,
                                        weight: FontWeight.w500,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  if (option == selected)
                                    KarryamIcon(
                                      KarryamIcons.check,
                                      size: 22.kp,
                                      color: tokens.accent,
                                      strokeWidth: 2.6,
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
