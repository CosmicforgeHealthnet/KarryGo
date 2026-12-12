import 'package:flutter/material.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../state/settings_controller.dart';

Color settingsColor(Object? status) => switch (status) {
  'ACTIVE' ||
  'active' ||
  'VERIFIED' ||
  'READY' ||
  'COMPLETED' => KarryamColors.tealInk,
  'SUSPENDED' ||
  'suspended' ||
  'REJECTED' ||
  'EXPIRED' ||
  'BLOCKED' ||
  'BLACKOUT' ||
  'CLOSED' => KarryamColors.error,
  'HELD' ||
  'ACKNOWLEDGED' ||
  'PAUSED' ||
  'PENDING_REVIEW' ||
  'PENDING_VERIFICATION' => const Color(0xFF986013),
  _ => const Color(0xFF64768A),
};
IconData settingsIcon(SettingsKind kind) => switch (kind) {
  SettingsKind.profile => Icons.business_outlined,
  SettingsKind.brands => Icons.auto_awesome_mosaic_outlined,
  SettingsKind.branches => Icons.storefront_outlined,
  SettingsKind.capabilities => Icons.widgets_outlined,
  SettingsKind.staff => Icons.groups_2_outlined,
  SettingsKind.roles => Icons.admin_panel_settings_outlined,
};
Color settingsAccent(SettingsKind kind) => switch (kind) {
  SettingsKind.brands => const Color(0xFFA66028),
  SettingsKind.staff => const Color(0xFF326AA2),
  SettingsKind.roles => const Color(0xFF7660A6),
  _ => KarryamColors.tealInk,
};

class SettingsAction extends StatelessWidget {
  const SettingsAction(
    this.label, {
    super.key,
    this.onPressed,
    this.busy = false,
    this.secondary = false,
    this.danger = false,
    this.icon,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool busy, secondary, danger;

  /// Kept for existing callers; buttons read cleaner as plain labels.
  final IconData? icon;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 54),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        elevation: 0,
        backgroundColor:
            (danger
                    ? KarryamColors.error.withValues(alpha: .08)
                    : secondary
                    ? KarryamColors.mint
                    : KarryamColors.teal)
                .forSurface(context),
        foregroundColor: danger
            ? KarryamColors.error.forInk(context)
            : secondary
            ? KarryamColors.tealInk.forInk(context)
            : KarryamColors.navy,
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      onPressed: busy ? null : onPressed,
      child: busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label, textAlign: TextAlign.center),
    ),
  );
}

class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.child,
    this.color = Colors.white,
  });
  final Widget child;
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Material(
      color: (color).forSurface(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: const Color(0xFFE4E9EC).forOutline(context)),
      ),
      child: Padding(padding: const EdgeInsets.all(18), child: child),
    ),
  );
}

class SettingsStatus extends StatelessWidget {
  const SettingsStatus(this.value, {super.key});
  final Object? value;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: (settingsColor(value).withValues(alpha: .08)).forSurface(context),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      dashboardLabel(value),
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: (settingsColor(value)).forInk(context),
      ),
    ),
  );
}

class SettingsNote extends StatelessWidget {
  const SettingsNote(this.message, {super.key, this.warning = false});
  final String message;
  final bool warning;
  @override
  Widget build(BuildContext context) {
    final color = warning ? const Color(0xFF986013) : KarryamColors.error;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: (color.withValues(alpha: .07)).forSurface(context),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            warning ? Icons.info_outline_rounded : Icons.error_outline_rounded,
            color: (color).forInk(context),
            size: 21,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: (color).forInk(context)),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsHeading extends StatelessWidget {
  const SettingsHeading(this.title, {super.key, this.subtitle});
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: -.5,
          ),
        ),
        if (subtitle?.isNotEmpty == true) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              color: settingsMuted(context),
            ),
          ),
        ],
      ],
    ),
  );
}

class SettingsFact extends StatelessWidget {
  const SettingsFact(this.label, this.value, {super.key});
  final String label;
  final Object? value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: Color(0xFF647780).forInk(context),
            ),
          ),
          const SizedBox(height: 5),
          SelectableText(
            value?.toString().isNotEmpty == true
                ? value.toString()
                : 'Not provided',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
  );
}

/// Secondary text colour for settings screens, in both themes.
Color settingsMuted(BuildContext context) =>
    KarryamColors.indigo.forInk(context).withValues(alpha: .72);

/// A tappable row: what it is, one line on what it is for, and a chevron.
/// No icon box: the words carry the meaning.
class SettingsLink extends StatelessWidget {
  const SettingsLink(
    this.title,
    this.icon, {
    super.key,
    required this.onTap,
    this.subtitle,
    this.color = KarryamColors.tealInk,
  });
  final String title;
  final String? subtitle;

  /// Kept for existing callers; rows no longer draw it.
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: Colors.white.forSurface(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: const Color(0xFFE4E9EC).forOutline(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SettingsRow(
        title,
        subtitle: subtitle,
        onTap: onTap,
        danger: color == KarryamColors.error,
      ),
    ),
  );
}

/// One line in a [SettingsGroup] or a [SettingsLink].
class SettingsRow extends StatelessWidget {
  const SettingsRow(
    this.title, {
    super.key,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.danger = false,
  });
  final String title;
  final String? subtitle, trailing;
  final VoidCallback? onTap;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final muted = settingsMuted(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 15, 12, 15),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                      color: danger
                          ? KarryamColors.error.forInk(context)
                          : null,
                    ),
                  ),
                  if (subtitle?.isNotEmpty == true) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        color: muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              Text(trailing!, style: TextStyle(fontSize: 13, color: muted)),
            ],
            if (onTap != null && !danger)
              Icon(
                Icons.chevron_right_rounded,
                color: const Color(0xFF9AA8AD).forInk(context),
                size: 22,
              )
            else
              const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }
}

/// A titled block of rows in one card, divided by hairlines: the standard
/// settings-list layout.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, this.title, required this.children});
  final String? title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final line = const Color(0xFFEDF1F2).forOutline(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                title!.toUpperCase(),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .6,
                  color: settingsMuted(context),
                ),
              ),
            ),
          Material(
            color: Colors.white.forSurface(context),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: const Color(0xFFE4E9EC).forOutline(context),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) Divider(height: 1, indent: 18, color: line),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A small, quiet mark for the top of a settings screen.
class SettingsEmblem extends StatelessWidget {
  const SettingsEmblem(this.kind, {super.key, this.size = 88});
  final SettingsKind kind;
  final double size;
  @override
  Widget build(BuildContext context) {
    final side = (size * .6).clamp(40.0, 56.0);
    final accent = settingsAccent(kind).forInk(context);
    return ExcludeSemantics(
      child: Container(
        width: side,
        height: side,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(side * .3),
        ),
        child: Icon(settingsIcon(kind), size: side * .48, color: accent),
      ),
    );
  }
}

Future<T?> settingsSheet<T>(
  BuildContext context,
  Widget child, {
  Widget? footer,
}) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  isScrollControlled: true,
  backgroundColor: KarryamColors.canvas.forSurface(context),
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight:
            (MediaQuery.sizeOf(context).height * .85 -
                    MediaQuery.viewInsetsOf(context).bottom)
                .clamp(120, double.infinity),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: child,
            ),
          ),
          if (footer != null)
            Padding(padding: EdgeInsets.fromLTRB(24, 8, 24, 24), child: footer),
        ],
      ),
    ),
  ),
);
Future<bool> confirmSettings(
  BuildContext context,
  String title,
  String message, {
  bool danger = false,
}) async =>
    await settingsSheet<bool>(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [SettingsHeading(title), Text(message)],
      ),
      footer: SettingsAction(
        title,
        danger: danger,
        onPressed: () => Navigator.pop(context, true),
      ),
    ) ==
    true;
