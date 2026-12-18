import 'package:flutter/material.dart';

/// One live-tracking layout for every delivery (parcel, food, shop): the map
/// fills the screen and the trip lives in a sheet that can be pulled up.
/// The pieces below are shared so each screen reads the same way: status,
/// progress, rider, delivery code, then the details.
class TrackingScaffold extends StatelessWidget {
  const TrackingScaffold({
    super.key,
    required this.map,
    required this.children,
    this.menu = const [],
    this.banner,
  });

  final Widget map;
  final List<Widget> children;

  /// Entries of the ⋯ menu (share tracking, get help). Empty hides it.
  final List<TrackingMenuItem> menu;

  /// Shown over the map under the top buttons (e.g. "Road route unavailable").
  final Widget? banner;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height;
    return Scaffold(
      backgroundColor: colors.surface,
      body: Stack(
        children: [
          Positioned.fill(bottom: height * .38, child: map),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TrackingMapButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Back',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const Spacer(),
                  ?banner,
                  const Spacer(),
                  if (menu.isNotEmpty)
                    _MoreButton(items: menu)
                  else
                    const SizedBox(width: 48),
                ],
              ),
            ),
          ),
          DraggableScrollableSheet(
            initialChildSize: .5,
            minChildSize: .3,
            maxChildSize: .94,
            builder: (context, scroll) => DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .12),
                    blurRadius: 24,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: ListView(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 32),
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.outlineVariant,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  ...children,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class TrackingMenuItem {
  const TrackingMenuItem(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

class _MoreButton extends StatelessWidget {
  const _MoreButton({required this.items});
  final List<TrackingMenuItem> items;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        shape: BoxShape.circle,
        boxShadow: trackingShadow,
      ),
      child: PopupMenuButton<int>(
        tooltip: 'More',
        icon: const Icon(Icons.more_horiz_rounded),
        position: PopupMenuPosition.under,
        color: trackingMenuColor(context),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onSelected: (i) => items[i].onTap(),
        itemBuilder: (_) => [
          for (var i = 0; i < items.length; i++)
            PopupMenuItem<int>(
              value: i,
              child: Row(
                children: [
                  Icon(items[i].icon, size: 20, color: colors.onSurfaceVariant),
                  const SizedBox(width: 12),
                  Text(items[i].label),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Plain menu background (white, or a neutral dark grey) without the theme's
/// tinted surface.
Color trackingMenuColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF1F2624)
    : Colors.white;

final trackingShadow = [
  BoxShadow(
    color: Colors.black.withValues(alpha: .12),
    blurRadius: 16,
    offset: const Offset(0, 4),
  ),
];

class TrackingMapButton extends StatelessWidget {
  const TrackingMapButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      shape: BoxShape.circle,
      boxShadow: trackingShadow,
    ),
    child: IconButton(tooltip: tooltip, onPressed: onTap, icon: Icon(icon)),
  );
}

/// "Your rider is on the way" with the arrival time beside it.
class TrackingStatusHeader extends StatelessWidget {
  const TrackingStatusHeader({
    super.key,
    required this.title,
    this.detail,
    this.etaMinutes,
    this.warning = false,
  });

  final String title;
  final String? detail;
  final int? etaMinutes;

  /// Something needs the customer's attention (late, no rider, returning).
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = warning ? const Color(0xFFB7791F) : colors.primary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 21,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.3,
                  color: colors.onSurface,
                ),
              ),
              if (detail != null && detail!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  detail!,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: warning ? accent : colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (etaMinutes != null) ...[
          const SizedBox(width: 12),
          Container(
            constraints: const BoxConstraints(minWidth: 56),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Text(
                  '$etaMinutes',
                  style: TextStyle(
                    fontSize: 20,
                    height: 1,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                Text('min', style: TextStyle(fontSize: 11, color: accent)),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Step bar: one segment per stage, filled up to [step] (0-based).
class TrackingProgress extends StatelessWidget {
  const TrackingProgress({super.key, required this.step, this.steps = 4});
  final int step;
  final int steps;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var i = 0; i < steps; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              height: 5,
              decoration: BoxDecoration(
                color: i <= step ? colors.primary : colors.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The rider: photo (initials only without one), name, a short line and
/// the ways to reach them on the right.
class TrackingRiderTile extends StatelessWidget {
  const TrackingRiderTile({
    super.key,
    required this.name,
    this.subtitle,
    this.photo,
    this.onCall,
    this.chat,
  });

  final String name;
  final String? subtitle;

  /// The rider's photo, already sized to fill a circle; null shows initials.
  final Widget? photo;
  final VoidCallback? onCall;

  /// The in-app chat action, when chat is available for this delivery.
  final Widget? chat;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        SizedBox.square(
          dimension: 52,
          child: ClipOval(child: photo ?? TrackingInitials(name: name)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: colors.onSurface,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
        if (chat != null) ...[
          const SizedBox(width: 8),
          Theme(
            data: Theme.of(context).copyWith(
              colorScheme: colors.copyWith(
                secondaryContainer: colors.primary.withValues(alpha: .12),
                onSecondaryContainer: colors.primary,
              ),
            ),
            child: chat!,
          ),
        ],
        if (onCall != null) ...[
          const SizedBox(width: 8),
          TrackingRoundAction(
            icon: Icons.call_rounded,
            tooltip: 'Call rider',
            onTap: onCall!,
          ),
        ],
      ],
    );
  }
}

class TrackingInitials extends StatelessWidget {
  const TrackingInitials({super.key, required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final initials = name
        .split(' ')
        .where((x) => x.isNotEmpty)
        .take(2)
        .map((x) => x[0])
        .join()
        .toUpperCase();
    return Container(
      color: colors.primary.withValues(alpha: .14),
      alignment: Alignment.center,
      child: Text(
        initials.isEmpty ? 'R' : initials,
        style: TextStyle(
          color: colors.primary,
          fontWeight: FontWeight.w800,
          fontSize: 17,
        ),
      ),
    );
  }
}

class TrackingRoundAction extends StatelessWidget {
  const TrackingRoundAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.primary.withValues(alpha: .12),
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: Icon(icon, color: colors.primary, size: 22),
      ),
    );
  }
}

/// A titled group in the sheet ("Delivery details", "Your order").
class TrackingSection extends StatelessWidget {
  const TrackingSection({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

/// Pickup and drop-off as two connected stops.
class TrackingStops extends StatelessWidget {
  const TrackingStops({
    super.key,
    required this.pickup,
    required this.dropoff,
    this.pickupLabel = 'Pickup',
    this.dropoffLabel = 'Drop-off',
  });
  final String pickup, dropoff, pickupLabel, dropoffLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget stop(String label, String address, Color dot) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 2),
              Text(
                address,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.35,
                  color: colors.onSurface,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return Column(
      children: [
        stop(pickupLabel, pickup, colors.onSurface),
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 2,
              height: 18,
              color: colors.outlineVariant,
            ),
          ),
        ),
        stop(dropoffLabel, dropoff, colors.primary),
      ],
    );
  }
}
