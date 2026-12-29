import 'package:flutter/material.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../state/settings_controller.dart';
import '../../orders/ui/order_feedback_dialog.dart';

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
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final s = SettingsStyle(context);
    final bg = danger
        ? s.redTint
        : secondary
        ? s.card
        : const Color(0xFF00A3A3);
    final fg = danger
        ? s.red
        : secondary
        ? s.teal
        : Colors.white;
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton(
        style: FilledButton.styleFrom(
          elevation: 0,
          backgroundColor: bg,
          foregroundColor: fg,
          disabledBackgroundColor: s.dark
              ? const Color(0xFF2A2C30)
              : const Color(0xFFEEF1F2),
          disabledForegroundColor: s.muted,
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: secondary && !danger
                ? BorderSide(color: s.teal.withValues(alpha: .45))
                : BorderSide.none,
          ),
        ),
        onPressed: busy ? null : onPressed,
        child: busy
            ? SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: fg),
              )
            : Text(label, textAlign: TextAlign.center),
      ),
    );
  }
}

class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.child, this.color});
  final Widget child;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final s = SettingsStyle(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: s.box().copyWith(color: color),
      child: Material(
        color: color ?? s.card,
        borderRadius: BorderRadius.circular(22),
        child: child,
      ),
    );
  }
}

class SettingsStatus extends StatelessWidget {
  const SettingsStatus(this.value, {super.key});
  final Object? value;
  @override
  Widget build(BuildContext context) {
    final s = SettingsStyle(context);
    final (label, level) = settingsState(value);
    final color = switch (level) {
      0 => s.teal,
      1 => s.amber,
      _ => s.red,
    };
    final bg = switch (level) {
      0 => s.tint,
      1 => s.amberTint,
      _ => s.redTint,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: s.t(12, w: FontWeight.w600, c: color),
      ),
    );
  }
}

class SettingsNote extends StatelessWidget {
  const SettingsNote(this.message, {super.key, this.warning = false});
  final String message;
  final bool warning;
  @override
  Widget build(BuildContext context) {
    final s = SettingsStyle(context);
    final color = warning ? s.amber : s.red;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: warning ? s.amberTint : s.redTint,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            warning ? Icons.info_outline_rounded : Icons.error_outline_rounded,
            color: color,
            size: 19,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: s.t(14, c: s.ink)),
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
  Widget build(BuildContext context) {
    final s = SettingsStyle(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: s.t(28, w: FontWeight.w700).copyWith(letterSpacing: -.5),
          ),
          if (subtitle?.isNotEmpty == true) ...[
            const SizedBox(height: 6),
            Text(subtitle!, style: s.t(14, c: s.muted).copyWith(height: 1.45)),
          ],
        ],
      ),
    );
  }
}

class SettingsFact extends StatelessWidget {
  const SettingsFact(this.label, this.value, {super.key});
  final String label;
  final Object? value;
  @override
  Widget build(BuildContext context) {
    final s = SettingsStyle(context);
    final empty = value?.toString().isNotEmpty != true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: s.t(13, c: s.muted)),
            const SizedBox(height: 4),
            SelectableText(
              empty ? 'Not added' : value.toString(),
              style: s.t(
                15,
                w: empty ? FontWeight.w400 : FontWeight.w600,
                c: empty ? s.muted : s.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Settings styles: the same scale as Home, Earnings and Account.
class SettingsStyle {
  SettingsStyle(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark;
  final bool dark;
  Color get ink => dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
  Color get muted => dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
  Color get line => dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
  Color get card => dark ? const Color(0xFF202124) : Colors.white;
  Color get canvas => dark ? const Color(0xFF141517) : const Color(0xFFF8FAF8);
  Color get teal => dark ? const Color(0xFF00A3A3) : const Color(0xFF009595);
  Color get tint => dark ? const Color(0xFF103A3A) : const Color(0xFFDDF5F5);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
  Color get redTint => dark ? const Color(0xFF3A1D1D) : const Color(0xFFFDECEC);
  Color get amber => dark ? const Color(0xFFF0B45A) : const Color(0xFF9A6312);
  Color get amberTint =>
      dark ? const Color(0xFF3A2C14) : const Color(0xFFFFF4E0);
  TextStyle t(double size, {FontWeight w = FontWeight.w400, Color? c}) =>
      TextStyle(fontSize: size, fontWeight: w, color: c ?? ink, height: 1.3);
  BoxDecoration box() => BoxDecoration(
    color: card,
    borderRadius: BorderRadius.circular(22),
    border: dark ? Border.all(color: line.withValues(alpha: .45)) : null,
    boxShadow: dark
        ? null
        : const [
            BoxShadow(
              color: Color(0x0A000000),
              blurRadius: 12,
              offset: Offset(0, 2),
            ),
          ],
  );
}

/// Plain words for system states, and whether each needs attention.
(String, int) settingsState(Object? status) =>
    switch ('$status'.toUpperCase()) {
      'ACTIVE' => ('Active', 0),
      'VERIFIED' || 'APPROVED' || 'COMPLETED' || 'READY' => ('Verified', 0),
      'DRAFT' || 'NOT_STARTED' => ('Not live yet', 1),
      'PENDING_REVIEW' ||
      'PENDING_VERIFICATION' ||
      'SUBMITTED' ||
      'IN_REVIEW' => ('In review', 1),
      'PAUSED' => ('Paused', 1),
      'HELD' || 'ACKNOWLEDGED' => ('On hold', 1),
      'SUSPENDED' || 'BLOCKED' => ('Paused', 2),
      'REJECTED' => ('Needs changes', 2),
      'EXPIRED' => ('Expired', 2),
      'CLOSED' || 'BLACKOUT' => ('Closed', 2),
      _ => (dashboardLabel(status), 1),
    };

/// A save that worked gets a short toast; a problem keeps the full message.
Future<void> settingsFeedback(
  BuildContext context, {
  required String title,
  required String message,
  bool success = false,
  bool warning = false,
}) async {
  if (success && !warning) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(title),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    return;
  }
  await showOrderFeedback(
    context,
    title: title,
    message: message,
    success: success,
    warning: warning,
  );
}

/// The page title, once, in the page itself (the top bar stays empty).
class SettingsPageTitle extends StatelessWidget {
  const SettingsPageTitle(this.title, {super.key, this.subtitle});
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) =>
      SettingsHeading(title, subtitle: subtitle);
}

/// The quiet top bar every settings screen uses: back only.
PreferredSizeWidget settingsBar(
  BuildContext context, {
  List<Widget>? actions,
}) => AppBar(
  backgroundColor: SettingsStyle(context).canvas,
  surfaceTintColor: Colors.transparent,
  scrolledUnderElevation: 0,
  toolbarHeight: 48,
  actions: actions,
);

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

class SettingsRow extends StatelessWidget {
  const SettingsRow(
    this.title, {
    super.key,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.danger = false,
    this.icon,
    this.trailingWidget,
    this.oneLine = false,
    this.leading,
  });
  final String title;
  final String? subtitle, trailing;
  final VoidCallback? onTap;
  final bool danger;

  /// Shown in a small tinted badge before the title.
  final IconData? icon;

  /// A switch or tag in place of the trailing text.
  final Widget? trailingWidget;

  /// Keeps the subtitle to one line (lists).
  final bool oneLine;

  /// Shown before the title in place of an icon badge.
  final Widget? leading;
  @override
  Widget build(BuildContext context) {
    final s = SettingsStyle(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 15, 12, 15),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: 14),
              ] else if (icon != null) ...[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: danger ? s.redTint : s.tint,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 19, color: danger ? s.red : s.teal),
                ),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: s.t(
                        15,
                        w: FontWeight.w500,
                        c: danger ? s.red : s.ink,
                      ),
                    ),
                    if (subtitle?.isNotEmpty == true) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        maxLines: oneLine ? 1 : null,
                        overflow: oneLine ? TextOverflow.ellipsis : null,
                        style: s.t(13, c: s.muted),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailingWidget != null) ...[
                const SizedBox(width: 10),
                trailingWidget!,
              ] else if (trailing != null) ...[
                const SizedBox(width: 10),
                ConstrainedBox(
                  // Short values stay beside the title; long ones are cut.
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .42,
                  ),
                  child: Text(
                    trailing!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: s.t(14, c: s.muted),
                  ),
                ),
              ],
              if (onTap != null && !danger && trailingWidget == null) ...[
                const SizedBox(width: 2),
                Icon(Icons.chevron_right_rounded, color: s.muted, size: 22),
              ] else
                const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, this.title, required this.children});
  final String? title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    // A group left with nothing this role can use isn't shown at all.
    if (children.isEmpty) return const SizedBox.shrink();
    final s = SettingsStyle(context);
    final icons = children.any(
      (c) => c is SettingsRow && (c.icon != null || c.leading != null),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 10),
              child: Text(title!, style: s.t(17, w: FontWeight.w700)),
            ),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: s.box(),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: icons ? 66 : 16,
                        color: s.line,
                      ),
                    children[i],
                  ],
                ],
              ),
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
  backgroundColor: SettingsStyle(context).canvas,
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
        children: [
          SettingsHeading(title),
          Text(
            message,
            style: SettingsStyle(
              context,
            ).t(15, c: SettingsStyle(context).muted),
          ),
        ],
      ),
      footer: SettingsAction(
        title,
        danger: danger,
        onPressed: () => Navigator.pop(context, true),
      ),
    ) ==
    true;

/// "Restaurant", "Supermarket": a business type in plain words.
String businessTypeName(Object? type) => switch ('$type'.toUpperCase()) {
  'RESTAURANT' || 'FOOD_RESTAURANT' => 'Restaurant',
  'CLOUD_KITCHEN' => 'Cloud kitchen',
  'PASTRY' || 'BAKERY' || 'PASTRY_SHOP' => 'Bakery & pastries',
  'GROCERY' || 'SUPERMARKET' || 'GROCERY_STORE' => 'Groceries',
  'PHARMACY' => 'Pharmacy',
  'RETAIL' || 'SHOP' || 'GENERAL_RETAIL' => 'Shop',
  'LOCAL_FOODSTUFF' || 'FOODSTUFF' || 'MARKET' => 'Foodstuff & market',
  'DRINKS' || 'BEVERAGES' => 'Drinks',
  'WHOLESALE' => 'Wholesale',
  _ => dashboardLabel(type),
};

IconData businessTypeIcon(Object? type) {
  final t = '$type'.toUpperCase();
  if (t.contains('RESTAURANT') || t.contains('KITCHEN')) {
    return Icons.restaurant_outlined;
  }
  if (t.contains('PASTRY') || t.contains('BAKERY'))
    return Icons.bakery_dining_outlined;
  if (t.contains('PHARMA')) return Icons.local_pharmacy_outlined;
  if (t.contains('DRINK') || t.contains('BEVERAGE'))
    return Icons.local_drink_outlined;
  if (t.contains('GROCER') ||
      t.contains('SUPERMARKET') ||
      t.contains('FOODSTUFF') ||
      t.contains('MARKET')) {
    return Icons.local_grocery_store_outlined;
  }
  return Icons.storefront_outlined;
}

/// A change that happened at once, with Undo for a few seconds.
void settingsUndo(
  BuildContext context,
  String message,
  Future<void> Function() undo,
) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: 'Undo', onPressed: () => undo()),
      ),
    );
}

/// A round tick for "choose one" rows.
class SettingsTick extends StatelessWidget {
  const SettingsTick(this.on, {super.key});
  final bool on;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: on ? const Color(0xFF00A3A3) : Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(
          color: on ? const Color(0xFF00A3A3) : st.line,
          width: 2,
        ),
      ),
      child: on
          ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
          : null,
    );
  }
}

/// The quiet top bar with a small title, for screens without a page title.
PreferredSizeWidget settingsTitledBar(
  BuildContext context,
  String title, {
  List<Widget>? actions,
}) => AppBar(
  backgroundColor: SettingsStyle(context).canvas,
  surfaceTintColor: Colors.transparent,
  scrolledUnderElevation: 0,
  toolbarHeight: 52,
  titleSpacing: 4,
  title: Text(title, style: SettingsStyle(context).t(17, w: FontWeight.w700)),
  actions: actions,
);

/// A soft filter chip: tint and teal when selected, radius 10.
class SettingsChip extends StatelessWidget {
  const SettingsChip(
    this.label, {
    super.key,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? st.tint : st.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: selected ? st.teal.withValues(alpha: .4) : st.line,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Text(label, style: st.t(14, c: selected ? st.teal : st.ink)),
          ),
        ),
      ),
    );
  }
}
