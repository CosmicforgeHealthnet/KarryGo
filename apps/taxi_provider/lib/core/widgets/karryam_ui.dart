import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'dart:math' as math;

import 'package:flutter/physics.dart';

import 'package:flutter/material.dart';

import '../motion/karryam_motion.dart';
import '../theme/karryam_theme.dart';
import 'nav_art.dart';
import 'nav_glass.dart';

/// Glass: a softly lit surface with a hairline edge.
///
/// [floating] is for glass over the map. It gets a near-solid base so text
/// stays readable, rather than a live blur of the map behind: blurring under
/// every card re-rendered the map several times a frame and made the home
/// screen stutter.
class KarryamGlass extends StatelessWidget {
  const KarryamGlass({
    super.key,
    required this.child,
    this.radius,
    this.padding,
    this.floating = false,
    this.onTap,
    this.shape = BoxShape.rectangle,
  });

  final Widget child;
  final BorderRadius? radius;
  final EdgeInsetsGeometry? padding;
  final bool floating;
  final VoidCallback? onTap;
  final BoxShape shape;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final circle = shape == BoxShape.circle;
    final r = circle
        ? null
        : (radius ?? BorderRadius.circular(tokens.radiusCard));
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        shape: shape,
        borderRadius: r,
        gradient: floating ? tokens.floatingGradient : tokens.glassGradient,
        border: Border.all(color: tokens.glassBorder),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: circle
              ? const CircleBorder()
              : RoundedRectangleBorder(borderRadius: r!),
          child: padding == null
              ? child
              : Padding(padding: padding!, child: child),
        ),
      ),
    );
    final clipped = circle
        ? ClipOval(child: surface)
        : ClipRRect(borderRadius: r!, child: surface);
    return onTap == null ? clipped : KarryamPressable(child: clipped);
  }
}

/// The canvas behind glass screens: charcoal with a faint green and yellow
/// glow, so frosted surfaces have something to catch.
class KarryamBackdrop extends StatelessWidget {
  const KarryamBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: tokens.canvas),
      child: Stack(
        children: [
          Positioned(
            top: -140,
            left: -120,
            child: _Glow(
              color: tokens.glow,
              size: 360,
              alpha: tokens.dark ? .16 : .14,
            ),
          ),
          Positioned(
            bottom: -160,
            right: -140,
            child: _Glow(
              color: tokens.highlight,
              size: 380,
              alpha: tokens.dark ? .08 : .16,
            ),
          ),
          Positioned.fill(child: child),
        ],
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size, required this.alpha});

  final Color color;
  final double size;
  final double alpha;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0),
          ],
        ),
      ),
    ),
  );
}

/// A pushed screen: back button, title and an optional line under it.
class KarryamPage extends StatelessWidget {
  const KarryamPage({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.actions,
    this.bottom,
  });

  final String title;
  final String? subtitle;
  final Widget body;
  final List<Widget>? actions;

  /// Pinned under the body (e.g. a primary button), above the gesture area.
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return KarryamBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
                ),
            ],
          ),
          actions: actions,
        ),
        body: SafeArea(top: false, child: body),
        bottomNavigationBar: bottom == null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: bottom,
                ),
              ),
      ),
    );
  }
}

/// White (or dark-card) rounded panel.
class KarryamPanel extends StatelessWidget {
  const KarryamPanel({
    super.key,
    required this.child,
    this.padding,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final radius = BorderRadius.circular(tokens.radiusCard);
    // Light glass needs a whisper of shadow to lift off the pale canvas; the
    // shadow sits behind the surface so it never greys the card itself.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: tokens.dark ? null : tokens.lowShadow,
      ),
      child: KarryamGlass(
        radius: radius,
        onTap: onTap,
        padding: padding ?? EdgeInsets.all(tokens.space16),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
  }
}

class KarryamSectionTitle extends StatelessWidget {
  const KarryamSectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Padding(
      padding: EdgeInsets.only(top: tokens.space24, bottom: tokens.space12),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
  }
}

/// The app's primary action button, with a spinner while [busy].
class KarryamButton extends StatelessWidget {
  const KarryamButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.danger = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final background = danger ? tokens.danger : tokens.primary;
    final foreground = danger
        ? (tokens.dark ? KarryamColors.ink : Colors.white)
        : tokens.onPrimary;
    return KarryamPressable(
      enabled: onPressed != null && !busy,
      child: SizedBox(
        height: tokens.actionHeight,
        width: double.infinity,
        child: FilledButton(
          onPressed: busy || onPressed == null
              ? null
              : () {
                  KarryamHaptics.tap();
                  onPressed!();
                },
          style: FilledButton.styleFrom(
            backgroundColor: background,
            disabledBackgroundColor: tokens.accentSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.radiusAction),
            ),
          ),
          child: AnimatedSwitcher(
            duration: KarryamMotion.of(context, KarryamMotion.standard),
            transitionBuilder: KarryamMotion.fadeThrough,
            child: busy
                ? SizedBox(
                    key: const ValueKey('busy'),
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: foreground,
                    ),
                  )
                : Text(
                    label,
                    key: ValueKey(label),
                    style: TextStyle(
                      color: foreground,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Text field in the app's style.
class KarryamField extends StatelessWidget {
  const KarryamField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.keyboardType,
    this.maxLines = 1,
    this.readOnly = false,
    this.onTap,
    this.suffix,
    this.textCapitalization = TextCapitalization.none,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final TextInputType? keyboardType;
  final int maxLines;
  final bool readOnly;
  final VoidCallback? onTap;
  final Widget? suffix;
  final TextCapitalization textCapitalization;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(tokens.radiusSmall),
      borderSide: BorderSide(color: tokens.border),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        maxLines: maxLines,
        readOnly: readOnly,
        onTap: onTap,
        textCapitalization: textCapitalization,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          filled: true,
          fillColor: tokens.surface,
          suffixIcon: suffix,
          border: border,
          enabledBorder: border,
        ),
      ),
    );
  }
}

/// Loading, error-with-retry or empty placeholder for a list screen.
class KarryamPlaceholder extends StatelessWidget {
  const KarryamPlaceholder.loading({super.key})
    : icon = null,
      message = null,
      onRetry = null,
      loading = true;
  const KarryamPlaceholder.empty({
    super.key,
    required IconData this.icon,
    required String this.message,
  }) : onRetry = null,
       loading = false;
  const KarryamPlaceholder.error({
    super.key,
    required String this.message,
    required this.onRetry,
  }) : icon = Icons.cloud_off_rounded,
       loading = false;

  final IconData? icon;
  final String? message;
  final VoidCallback? onRetry;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    if (loading) {
      return const SingleChildScrollView(
        physics: NeverScrollableScrollPhysics(),
        child: KarryamSkeletonList(),
      );
    }
    return KarryamReveal(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: .6, end: 1),
                duration: KarryamMotion.of(context, KarryamMotion.emphasis),
                curve: KarryamMotion.pop,
                builder: (context, scale, child) =>
                    Transform.scale(scale: scale, child: child),
                child: Container(
                  width: 72,
                  height: 72,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tokens.accentSurface,
                    borderRadius: BorderRadius.circular(tokens.radiusLarge),
                  ),
                  child: Icon(icon, size: 32, color: tokens.accentText),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(color: tokens.textSecondary),
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 12),
                TextButton(onPressed: onRetry, child: const Text('Try again')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Small rounded status label.
class KarryamChip extends StatelessWidget {
  const KarryamChip(this.label, {super.key, this.tone = KarryamTone.neutral});
  final String label;
  final KarryamTone tone;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final (bg, fg) = switch (tone) {
      KarryamTone.good => (tokens.accentSurface, tokens.accentText),
      KarryamTone.warning => (tokens.warningSurface, tokens.warning),
      KarryamTone.bad => (tokens.dangerSurface, tokens.danger),
      KarryamTone.neutral => (tokens.glassFillStrong, tokens.textSecondary),
    };
    final duration = KarryamMotion.of(context, KarryamMotion.standard);
    return AnimatedContainer(
      duration: duration,
      curve: KarryamMotion.enter,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(tokens.radiusChip),
      ),
      child: AnimatedSize(
        duration: duration,
        curve: KarryamMotion.enter,
        child: AnimatedSwitcher(
          duration: duration,
          transitionBuilder: KarryamMotion.fadeThrough,
          child: Text(
            label,
            key: ValueKey(label),
            style: TextStyle(
              color: fg,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

enum KarryamTone { good, warning, bad, neutral }

/// Large, consistent heading used by top-level tabs and long-form screens.
class KarryamScreenHeader extends StatelessWidget {
  const KarryamScreenHeader({
    super.key,
    required this.title,
    this.eyebrow,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? eyebrow;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (eyebrow != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  eyebrow!.toUpperCase(),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: tokens.textSecondary,
                    letterSpacing: 1.7,
                    fontSize: 10,
                  ),
                ),
              ),
              ?trailing,
            ],
          )
        else if (trailing != null)
          Align(alignment: Alignment.centerRight, child: trailing),
        if (eyebrow != null) SizedBox(height: tokens.space12),
        Text(title, style: Theme.of(context).textTheme.headlineLarge),
        if (subtitle != null) ...[
          SizedBox(height: tokens.space8),
          Text(
            subtitle!,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
          ),
        ],
      ],
    );
  }
}

/// Circular map/header action with a guaranteed accessible tap target.
class KarryamIconButton extends StatelessWidget {
  const KarryamIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.badge,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        KarryamGlass(
          shape: BoxShape.circle,
          floating: true,
          child: IconButton(
            tooltip: tooltip,
            onPressed: onPressed,
            icon: Icon(icon, color: tokens.textPrimary),
          ),
        ),
        if (badge != null) Positioned(right: -2, top: -2, child: badge!),
      ],
    );
  }
}

/// Compact, single-selection control used for date ranges and modes.
class KarryamSegmentedControl<T> extends StatelessWidget {
  const KarryamSegmentedControl({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final selected = options.indexWhere((o) => o.$1 == value);
    final duration = KarryamMotion.of(context, KarryamMotion.standard);
    return KarryamGlass(
      radius: BorderRadius.circular(tokens.radiusSmall),
      padding: EdgeInsets.all(tokens.space4),
      child: Stack(
        children: [
          // The thumb glides to the chosen option instead of blinking there.
          if (selected >= 0)
            Positioned.fill(
              child: AnimatedAlign(
                duration: duration,
                curve: KarryamMotion.enter,
                alignment: Alignment(
                  options.length == 1
                      ? 0
                      : -1 + 2 * selected / (options.length - 1),
                  0,
                ),
                child: FractionallySizedBox(
                  widthFactor: 1 / options.length,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.primary,
                      borderRadius: BorderRadius.circular(9),
                      boxShadow: [
                        BoxShadow(
                          color: tokens.primary.withValues(alpha: .35),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              for (final option in options)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: option.$1 == value,
                    child: InkWell(
                      onTap: () {
                        if (option.$1 != value) KarryamHaptics.selection();
                        onChanged(option.$1);
                      },
                      borderRadius: BorderRadius.circular(9),
                      child: Container(
                        alignment: Alignment.center,
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: AnimatedDefaultTextStyle(
                          duration: duration,
                          style:
                              (Theme.of(context).textTheme.labelMedium ??
                                      const TextStyle())
                                  .copyWith(
                                    color: option.$1 == value
                                        ? tokens.onPrimary
                                        : tokens.textSecondary,
                                  ),
                          child: Text(option.$2, textAlign: TextAlign.center),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class KarryamMetricTile extends StatelessWidget {
  const KarryamMetricTile({
    super.key,
    required this.label,
    required this.value,
    this.icon,
  });

  final String label;
  final String value;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return KarryamPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Container(
              padding: EdgeInsets.all(tokens.space8),
              decoration: BoxDecoration(
                color: tokens.accentSurface,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: tokens.accentText),
            ),
            SizedBox(height: tokens.space12),
          ],
          Text(value, style: Theme.of(context).textTheme.titleLarge),
          SizedBox(height: tokens.space4),
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
          ),
        ],
      ),
    );
  }
}

class KarryamSheetHandle extends StatelessWidget {
  const KarryamSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Center(
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: tokens.border,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
  }
}

/// Shows an API failure as a snackbar.
void showApiError(BuildContext context, Object error) {
  final message = error is ApiException
      ? error.message
      : 'Something went wrong. Please try again.';
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// "18 Oct 2026, 3:05 PM".
String formatDateTime(DateTime? time) {
  if (time == null) return '';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
  final minute = time.minute.toString().padLeft(2, '0');
  final period = time.hour < 12 ? 'AM' : 'PM';
  return '${time.day} ${months[time.month - 1]} ${time.year}, $hour:$minute $period';
}

/// "pending_review" -> "Pending review".
String humanize(String value) {
  if (value.isEmpty) return 'Not started';
  final words = value.replaceAll('_', ' ').trim();
  return words[0].toUpperCase() + words.substring(1);
}

/// Square-ish action tile: an icon above a short label. Used in threes for
/// the driver's most frequent shortcuts.
class KarryamQuickAction extends StatelessWidget {
  const KarryamQuickAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: KarryamGlass(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 96),
          padding: EdgeInsets.symmetric(
            horizontal: tokens.space8,
            vertical: tokens.space16,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 24, color: iconColor ?? tokens.accent),
              SizedBox(height: tokens.space12),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small muted label over a larger value: "Tariff / Comfort".
class KarryamStat extends StatelessWidget {
  const KarryamStat({
    super.key,
    required this.label,
    required this.value,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final String label;
  final String value;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Column(
      crossAxisAlignment: crossAxisAlignment,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
        ),
        SizedBox(height: tokens.space4),
        // Shrinks rather than truncating: "12 min · 3.4 km" must stay whole.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: crossAxisAlignment == CrossAxisAlignment.end
              ? Alignment.centerRight
              : Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  }
}

/// Label on the left, value on the right: one line of an order summary.
class KarryamDetailRow extends StatelessWidget {
  const KarryamDetailRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.space4 + 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
          ),
          SizedBox(width: tokens.space16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Licence-plate style badge, in the theme's highlight (warning) colours.
class KarryamPlateBadge extends StatelessWidget {
  const KarryamPlateBadge(this.plate, {super.key});

  final String plate;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tokens.highlight,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        plate.toUpperCase(),
        style: TextStyle(
          color: tokens.onHighlight,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: .4,
        ),
      ),
    );
  }
}

/// Progress along the current leg: a filled track ending in an arrow head.
class KarryamRouteProgress extends StatelessWidget {
  const KarryamRouteProgress({super.key, required this.value});

  /// 0 to 1.
  final double value;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final v = value.clamp(0.0, 1.0);
    return SizedBox(
      height: 22,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          const head = 22.0;
          final x = (width - head) * v;
          return Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: 4,
                decoration: BoxDecoration(
                  color: tokens.border,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : tokens.motionStandard,
                curve: Curves.easeOutCubic,
                width: x + head / 2,
                height: 4,
                decoration: BoxDecoration(
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              AnimatedPositioned(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : tokens.motionStandard,
                curve: Curves.easeOutCubic,
                left: x,
                // The navigation glyph points up; the track runs right.
                child: RotatedBox(
                  quarterTurns: 1,
                  child: Icon(
                    Icons.navigation_rounded,
                    size: head,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// "Slide to confirm": the deliberate gesture for committing to a job.
///
/// Screen readers get a plain button with the same label, so the action is
/// never locked behind a drag.
class KarryamSlideToConfirm extends StatefulWidget {
  const KarryamSlideToConfirm({
    super.key,
    required this.label,
    required this.onConfirmed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onConfirmed;
  final bool busy;

  @override
  State<KarryamSlideToConfirm> createState() => _KarryamSlideToConfirmState();
}

class _KarryamSlideToConfirmState extends State<KarryamSlideToConfirm>
    with TickerProviderStateMixin {
  double _drag = 0;
  double _max = 0;
  bool _armed = false;

  /// Carries the knob home (or to the end) when the finger lifts, instead
  /// of teleporting it.
  late final AnimationController _settle =
      AnimationController.unbounded(vsync: this)
        ..addListener(() => setState(() => _drag = _settle.value))
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) _syncHint();
        });

  /// Idle hint: the knob nudges right and the label shimmers, so a new
  /// driver reads "slide" before they ever touch it.
  late final AnimationController _hint = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  bool get _enabled => widget.onConfirmed != null && !widget.busy;

  void _syncHint() {
    final run = _enabled && _drag < 1 && KarryamMotion.ambient(context);
    if (run && !_hint.isAnimating) {
      _hint.repeat();
    } else if (!run && _hint.isAnimating) {
      _hint
        ..stop()
        ..value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncHint();
  }

  @override
  void dispose() {
    _settle.dispose();
    _hint.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    if (KarryamMotion.reduced(context)) {
      setState(() => _drag = target);
      return;
    }
    _settle
      ..value = _drag
      ..animateWith(
        SpringSimulation(
          const SpringDescription(mass: 1, stiffness: 420, damping: 26),
          _drag,
          target,
          0,
        ),
      );
  }

  void _onUpdate(DragUpdateDetails d) {
    _settle.stop();
    _hint.stop();
    setState(() => _drag = (_drag + d.delta.dx).clamp(0.0, _max));
    final armed = _max > 0 && _drag / _max > .85;
    if (armed != _armed) {
      _armed = armed;
      if (armed) KarryamHaptics.selection();
    }
  }

  void _onEnd(DragEndDetails d) {
    // Read live state, not the value captured at the last build: a fast
    // fling can end before the next frame. A hard fling counts too.
    final flung = d.primaryVelocity != null && d.primaryVelocity! > 1400;
    final done = _max > 0 && (_drag / _max > .85 || flung);
    _armed = false;
    if (done) {
      KarryamHaptics.confirm();
      _animateTo(_max);
      widget.onConfirmed?.call();
    } else {
      _animateTo(0);
      _syncHint();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final height = tokens.actionHeight + 8;
    const inset = 4.0;
    final knob = height - inset * 2;
    // A bright slab in the dark theme, a dark one in daylight: always the
    // highest-contrast object on the sheet.
    final track = tokens.dark ? Colors.white : KarryamColors.ink;
    final trackText = tokens.dark ? KarryamColors.ink : Colors.white;
    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.label,
      excludeSemantics: true,
      onTap: _enabled ? widget.onConfirmed : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _max = math.max(0, constraints.maxWidth - knob - inset * 2);
          final position = widget.busy ? _max : _drag.clamp(0.0, _max);
          final progress = _max <= 0 ? 0.0 : position / _max;
          return GestureDetector(
            onHorizontalDragUpdate: _enabled ? _onUpdate : null,
            onHorizontalDragEnd: _enabled ? _onEnd : null,
            child: AnimatedOpacity(
              duration: tokens.motionQuick,
              opacity: _enabled || widget.busy ? 1 : .5,
              child: Container(
                height: height,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: track,
                  borderRadius: BorderRadius.circular(tokens.radiusAction),
                ),
                child: AnimatedBuilder(
                  animation: _hint,
                  builder: (context, _) {
                    // Two quick nudges, then a rest.
                    final h = _hint.value;
                    final nudge = h < .3
                        ? math.sin(h / .3 * math.pi * 2).abs() * 10
                        : 0.0;
                    final knobLeft = inset + position + nudge;
                    return Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        // The trail fills with colour behind the knob.
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: knobLeft + knob,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: tokens.accent.withValues(
                                alpha: .18 + .5 * progress,
                              ),
                              borderRadius: BorderRadius.circular(
                                tokens.radiusAction,
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: Padding(
                            padding: EdgeInsets.only(left: knob),
                            child: Center(
                              child: Opacity(
                                opacity: (1 - progress * 1.4).clamp(0.0, 1.0),
                                child: ShaderMask(
                                  blendMode: BlendMode.srcATop,
                                  shaderCallback: (rect) {
                                    final x = -1.6 + h * 3.2;
                                    return LinearGradient(
                                      begin: Alignment(x - .6, 0),
                                      end: Alignment(x + .6, 0),
                                      colors: [
                                        trackText,
                                        tokens.accent,
                                        trackText,
                                      ],
                                    ).createShader(rect);
                                  },
                                  child: Text(
                                    widget.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: trackText,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: knobLeft,
                          child: Container(
                            width: knob,
                            height: knob,
                            decoration: BoxDecoration(
                              color: tokens.accent,
                              borderRadius: BorderRadius.circular(
                                tokens.radiusAction - inset,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: tokens.accent.withValues(alpha: .45),
                                  blurRadius: 14,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: AnimatedSwitcher(
                              duration: KarryamMotion.of(
                                context,
                                KarryamMotion.quick,
                              ),
                              transitionBuilder: (child, a) =>
                                  ScaleTransition(scale: a, child: child),
                              child: widget.busy
                                  ? Center(
                                      key: const ValueKey('busy'),
                                      child: SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: tokens.onAccent,
                                        ),
                                      ),
                                    )
                                  : Icon(
                                      progress > .85
                                          ? Icons.check_rounded
                                          : Icons
                                                .keyboard_double_arrow_right_rounded,
                                      key: ValueKey(progress > .85),
                                      color: tokens.onAccent,
                                    ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  void didUpdateWidget(covariant KarryamSlideToConfirm oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A refused accept (expired offer, compliance gate) springs the knob
    // back to the start.
    if (oldWidget.busy && !widget.busy) {
      _animateTo(0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncHint();
    });
  }
}

/// One destination in [KarryamNavBar].
class KarryamNavItem {
  const KarryamNavItem({required this.art, required this.label});

  final KarryamNavArt art;
  final String label;
}

/// Navigation that floats with no bar behind it. One glass pill marks the
/// current tab: it glides to the tab that is tapped and widens to show its
/// name, while the others make room and stay as icons.
class KarryamNavBar extends StatefulWidget {
  const KarryamNavBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.items,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<KarryamNavItem> items;

  static const _height = 54.0;

  /// The current tab's share of the width; the others take 1 each.
  static const _selectedShare = 1.9;

  @override
  State<KarryamNavBar> createState() => _KarryamNavBarState();
}

class _KarryamNavBarState extends State<KarryamNavBar>
    with SingleTickerProviderStateMixin {
  static const _height = KarryamNavBar._height;
  static const _selectedShare = KarryamNavBar._selectedShare;

  // One animation moves the pill, the widths and the names together, and a
  // new tap carries on from wherever it had got to. So the tabs always fill
  // the dock exactly and a name never shows outside the pill.
  late final AnimationController _move;
  late List<double> _fromOpen = _target();
  late double _fromPill = widget.selectedIndex.toDouble();

  /// How open each tab is, 0 to 1. Always adds up to 1.
  List<double> _target() => [
    for (var i = 0; i < widget.items.length; i++)
      i == widget.selectedIndex ? 1.0 : 0.0,
  ];

  double get _t => KarryamMotion.enter.transform(_move.value);

  List<double> _open() {
    final to = _target();
    final t = _t;
    return [
      for (var i = 0; i < to.length; i++)
        _fromOpen[i] + (to[i] - _fromOpen[i]) * t,
    ];
  }

  double _pill() => _fromPill + (widget.selectedIndex - _fromPill) * _t;

  @override
  void initState() {
    super.initState();
    _move = AnimationController(
      vsync: this,
      duration: KarryamMotion.emphasis,
      value: 1,
    );
  }

  @override
  void didUpdateWidget(KarryamNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length) {
      _fromOpen = _target();
      _fromPill = widget.selectedIndex.toDouble();
      _move.value = 1;
    } else if (oldWidget.selectedIndex != widget.selectedIndex) {
      final t = _t;
      _fromOpen = [
        for (var i = 0; i < _fromOpen.length; i++)
          _fromOpen[i] +
              ((i == oldWidget.selectedIndex ? 1 : 0) - _fromOpen[i]) * t,
      ];
      _fromPill += (oldWidget.selectedIndex - _fromPill) * t;
      if (KarryamMotion.reduced(context)) {
        _move.value = 1;
      } else {
        _move.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final items = widget.items;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          tokens.space16,
          tokens.space8,
          tokens.space16,
          tokens.space12,
        ),
        child: SizedBox(
          height: _height,
          child: LayoutBuilder(
            builder: (context, box) {
              final slot = box.maxWidth / (items.length - 1 + _selectedShare);
              return AnimatedBuilder(
                animation: _move,
                builder: (context, _) {
                  final open = _open();
                  return Stack(
                    children: [
                      PositionedDirectional(
                        start: slot * _pill(),
                        top: 0,
                        bottom: 0,
                        width: slot * _selectedShare,
                        child: const KarryamNavGlass(),
                      ),
                      Row(
                        children: [
                          for (final (i, item) in items.indexed)
                            SizedBox(
                              width:
                                  slot * (1 + (_selectedShare - 1) * open[i]),
                              child: _NavTab(
                                item: item,
                                selected: i == widget.selectedIndex,
                                open: open[i],
                                onTap: () {
                                  if (i != widget.selectedIndex) {
                                    KarryamHaptics.selection();
                                  }
                                  widget.onSelected(i);
                                },
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NavTab extends StatelessWidget {
  const _NavTab({
    required this.item,
    required this.selected,
    required this.open,
    required this.onTap,
  });

  final KarryamNavItem item;
  final bool selected;

  /// How far this tab is open, 0 (icon only) to 1 (icon and name).
  final double open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    // The name waits until the pill is underneath it.
    final name = ((open - .82) / .18).clamp(0.0, 1.0);
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: item.label,
        child: KarryamPressable(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: SizedBox.expand(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Set back a little until chosen, when it steps forward.
                  Opacity(
                    opacity: .82 + .18 * open,
                    child: Transform.scale(
                      scale: .92 + .14 * open,
                      child: KarryamNavArtIcon(item.art),
                    ),
                  ),
                  if (name > 0)
                    Flexible(
                      child: Opacity(
                        opacity: name,
                        // Widening with the fade eases the icon aside.
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          widthFactor: name,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 8,
                              end: 4,
                            ),
                            // Large text shrinks to fit rather than being cut
                            // off: the row can't grow.
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                item.label,
                                maxLines: 1,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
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
