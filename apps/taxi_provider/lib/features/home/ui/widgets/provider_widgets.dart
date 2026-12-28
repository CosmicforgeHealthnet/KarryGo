import '../../../../core/theme/karryam_theme.dart';
import '../../../../core/motion/karryam_motion.dart';
import 'package:flutter/material.dart';

import '../../../../core/widgets/karryam_icons.dart';

import '../../models/provider_booking.dart';

/// The green/orange dotted route summary shared by the offer card and the
/// active-trip screen.
class RouteSummary extends StatelessWidget {
  const RouteSummary({super.key, required this.booking});

  final ProviderBooking booking;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            Icon(
              Icons.radio_button_checked,
              size: 16,
              color: KarryamColors.of(context).success,
            ),
            SizedBox(
              height: 26,
              child: CustomPaint(
                size: Size(2, 26),
                painter: _DottedLinePainter(),
              ),
            ),
            Icon(
              Icons.location_on,
              size: 16,
              color: KarryamColors.of(context).warning,
            ),
          ],
        ),
        SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _line(context, _orLabel(booking.pickup?.address, 'Pick-up')),
              SizedBox(height: 22),
              _line(context, _orLabel(booking.dropoff?.address, 'Destination')),
            ],
          ),
        ),
      ],
    );
  }

  static String _orLabel(String? address, String label) =>
      (address == null || address.trim().isEmpty) ? label : address;

  Widget _line(BuildContext context, String text) => Text(
    text,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: KarryamColors.of(context).text,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    ),
  );
}

class _DottedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = KarryamColors.teal
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    const dash = 3.0;
    const gap = 3.0;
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
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Distinguishes a package job from a passenger ride at a glance — the driver
/// needs to know before accepting, because the two are worked differently.
class JobTypeBadge extends StatelessWidget {
  const JobTypeBadge({super.key, required this.isParcel});

  final bool isParcel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isParcel
            ? KarryamColors.of(context).warningSoft
            : KarryamColors.of(context).primaryTint,
        borderRadius: BorderRadius.circular(
          KarryamDesignTokens.of(context).radiusChip,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isParcel ? Icons.inventory_2_rounded : Icons.person_rounded,
            size: 13,
            color: isParcel
                ? KarryamColors.of(context).warning
                : KarryamColors.of(context).primary,
          ),
          SizedBox(width: 4),
          Text(
            isParcel ? 'Package' : 'Passenger',
            style: TextStyle(
              color: isParcel
                  ? KarryamColors.of(context).warning
                  : KarryamColors.of(context).primary,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// A full-width action button in the app's primary style.
class PrimaryActionButton extends StatelessWidget {
  const PrimaryActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.color,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final colors = KarryamColors.of(context);
    final foreground = color == null
        ? colors.onPrimary
        : (colors.dark ? KarryamColors.ink : Colors.white);
    return KarryamPressable(
      enabled: !isLoading && onPressed != null,
      child: SizedBox(
        height: tokens.actionHeight,
        width: double.infinity,
        child: FilledButton(
          onPressed: isLoading || onPressed == null
              ? null
              : () {
                  KarryamHaptics.confirm();
                  onPressed!();
                },
          style: FilledButton.styleFrom(
            backgroundColor: color ?? colors.primary,
            disabledBackgroundColor: colors.primarySoft,
            animationDuration: KarryamMotion.standard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.radiusAction),
            ),
          ),
          // Each trip stage swaps the label; it rolls up rather than blinks.
          child: AnimatedSwitcher(
            duration: KarryamMotion.of(context, KarryamMotion.standard),
            transitionBuilder: KarryamMotion.fadeThrough,
            child: isLoading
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

/// Inline banner used for both refusals (compliance gates, expired offers)
/// and neutral notices.
class InlineBanner extends StatelessWidget {
  const InlineBanner({
    super.key,
    required this.message,
    this.isError = true,
    this.onDismiss,
  });

  final String message;
  final bool isError;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final fg = isError
        ? KarryamColors.of(context).danger
        : KarryamColors.of(context).info;
    final bg = isError
        ? KarryamColors.of(context).dangerSoft
        : KarryamColors.of(context).infoSoft;

    return Container(
      padding: EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(
          KarryamDesignTokens.of(context).radiusSmall,
        ),
      ),
      child: Row(
        children: [
          KarryamIcon(
            isError ? KarryamIcons.alertc : KarryamIcons.info,
            size: 18,
            color: fg,
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(color: fg, fontSize: 12.5)),
          ),
          if (onDismiss != null)
            InkWell(
              onTap: onDismiss,
              child: KarryamIcon(
                KarryamIcons.x,
                size: 16,
                color: fg,
                strokeWidth: 2.4,
              ),
            ),
        ],
      ),
    );
  }
}
