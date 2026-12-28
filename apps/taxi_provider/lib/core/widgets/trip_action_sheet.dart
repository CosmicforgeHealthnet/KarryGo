import 'package:flutter/material.dart';

import '../motion/karryam_motion.dart';
import '../theme/karryam_theme.dart';
import 'karryam_icons.dart';
import 'karryam_kit.dart';

/// Keeps the live map visible, dimmed, behind the driver's confirmation and
/// SOS options.
Future<T?> showTripActionSheet<T>(BuildContext context, WidgetBuilder builder) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    showDragHandle: false,
    barrierColor: const Color(0x59000000),
    sheetAnimationStyle: KarryamMotion.reduced(context)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: KarryamMotion.standard,
            reverseDuration: KarryamMotion.quick,
          ),
    builder: builder,
  );
}

/// A floating confirmation: a haloed icon, a question, a red action and a
/// soft way out.
class TripActionSheet extends StatelessWidget {
  const TripActionSheet({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.description,
    required this.action,
    this.actionIcon,
    required this.onAction,
    required this.secondary,
    this.showClose = false,
    this.iconSize = 38,
    this.haloSize = 96,
  });

  final KarryamIconData icon;
  final Color iconColor;
  final String title;
  final String? description;
  final String action;
  final KarryamIconData? actionIcon;
  final VoidCallback onAction;

  /// Usually a soft [KarryamAction]; anything may stand in its place.
  final Widget secondary;
  final bool showClose;

  /// Board pixels.
  final double iconSize;
  final double haloSize;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.all(12.kp),
        child: KarryamFloatingSheet(
          padding: EdgeInsets.fromLTRB(
            24.kp,
            16.kp,
            24.kp,
            (showClose ? 26 : 30).kp,
          ),
          child: Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: 8.kp),
                  Center(
                    child: KarryamReveal(
                      offset: const Offset(0, 8),
                      scale: .72,
                      child: KarryamHalo(
                        size: haloSize,
                        child: KarryamIcon(
                          icon,
                          size: iconSize.kp,
                          strokeWidth: 2,
                          color: iconColor,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: 14.kp),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: KarryamType.h2(tokens.textPrimary),
                  ),
                  if (description != null) ...[
                    SizedBox(height: 8.kp),
                    Text(
                      description!,
                      textAlign: TextAlign.center,
                      style: KarryamType.size(
                        18,
                        height: 1.45,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                  SizedBox(height: 24.kp),
                  KarryamAction(
                    action,
                    kind: KarryamButtonKind.red,
                    icon: actionIcon,
                    iconColor: Colors.white,
                    fontSize: actionIcon == null ? 21 : 20,
                    onPressed: onAction,
                  ),
                  SizedBox(height: 10.kp),
                  secondary,
                  if (showClose) ...[
                    SizedBox(height: 8.kp),
                    KarryamAction(
                      'Close',
                      kind: KarryamButtonKind.text,
                      foregroundColor: tokens.textPrimary,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
