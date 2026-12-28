import 'package:flutter/material.dart';

import '../motion/karryam_motion.dart';
import '../theme/karryam_theme.dart';
import 'karryam_icons.dart';
import 'karryam_kit.dart';
import 'nav_art.dart';

/// The touch target stays still while the selected icon lifts and fills.
class KarryamNavGlass extends StatelessWidget {
  const KarryamNavGlass({
    super.key,
    required this.art,
    required this.selected,
    required this.label,
    required this.onTap,
    this.photoUrl,
  });

  final KarryamNavArt art;

  /// Shown instead of the icon when set; the icon returns if it fails.
  final String? photoUrl;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  /// The photo filling the circle, inset so a selected tab keeps its teal
  /// ring; null when there is no photo.
  Widget? _photo(Widget icon) {
    final url = photoUrl?.trim();
    if (url == null || url.isEmpty) return null;
    final size = (selected ? 76 - 10 : 66 - 6).kp;
    return ClipOval(
      key: ValueKey('photo$selected'),
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => icon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final duration = KarryamMotion.of(context, KarryamMotion.standard);
    final icon = KarryamIcon(
      art.icon,
      key: ValueKey(selected),
      size: (selected ? 30 : 27).kp,
      strokeWidth: 2.1,
      color: selected ? tokens.onAccent : tokens.textPrimary,
    );
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: KarryamPressable(
          child: AnimatedContainer(
            duration: duration,
            curve: KarryamMotion.enter,
            height: (selected ? 76 : 66).kp,
            width: (selected ? 76 : 66).kp,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? tokens.accent : null,
              gradient: selected
                  ? null
                  : LinearGradient(
                      colors: [
                        Color.alphaBlend(
                          tokens.glassFillStrong,
                          tokens.mapOverlay,
                        ),
                        Color.alphaBlend(
                          tokens.glassFillStrong,
                          tokens.mapOverlay,
                        ),
                      ],
                    ),
              border: selected ? null : Border.all(color: tokens.glassBorder),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: tokens.accent.withValues(alpha: .28),
                        blurRadius: 20.kp,
                        offset: Offset(0, 8.kp),
                      ),
                    ]
                  : null,
            ),
            child: Material(
              type: MaterialType.transparency,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Center(
                  child: AnimatedSwitcher(
                    duration: duration,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween(begin: .6, end: 1.0).animate(
                          CurvedAnimation(
                            parent: animation,
                            curve: KarryamMotion.pop,
                          ),
                        ),
                        child: child,
                      ),
                    ),
                    child: _photo(icon) ?? icon,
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
