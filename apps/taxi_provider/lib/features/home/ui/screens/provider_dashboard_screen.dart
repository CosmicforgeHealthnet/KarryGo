import 'package:karryam_chat/karryam_chat.dart';
import '../../../../core/widgets/driver_map.dart';
import '../../../../core/widgets/driver_state_art.dart';
import '../../../../core/theme/karryam_theme.dart';
import 'package:flutter/material.dart';

import '../../../auth/state/provider_auth_controller.dart';
import '../../models/provider_booking.dart';
import '../../state/provider_home_controller.dart';
import '../widgets/provider_widgets.dart';

/// The driver's home: go online, then answer offers as they arrive.
class ProviderDashboardScreen extends StatelessWidget {
  const ProviderDashboardScreen({
    super.key,
    required this.controller,
    required this.authController,
    this.onOpenNotifications,
  });

  final ProviderHomeController controller;
  final ProviderAuthController authController;

  /// Opens the notification history; the bell is hidden when null.
  final VoidCallback? onOpenNotifications;

  @override
  Widget build(BuildContext context) {
    final state = controller.state;
    final colors = KarryamColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Stack(
              children: [
                Positioned.fill(
                  child: DriverMap(
                    booking: state.offers.firstOrNull,
                    online: state.online,
                  ),
                ),
                Positioned(
                  top: 16,
                  left: 20,
                  right: 20,
                  child: Row(
                    children: [
                      _HomeAvatar(
                        photoUrl:
                            authController.state.provider?.profilePhotoUrl,
                        initial: authController.state.provider?.initial ?? 'D',
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: colors.card,
                            borderRadius: BorderRadius.circular(28),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: .08),
                                blurRadius: 16,
                              ),
                            ],
                          ),
                          child: Text(
                            'Karryam Driver',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: colors.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      // Messages, only while chat is connected.
                      if (ChatHubScope.maybeOf(context) case final chat?)
                        ListenableBuilder(
                          listenable: chat,
                          builder: (_, _) => chat.inbox == null
                              ? const SizedBox.shrink()
                              : Padding(
                                  padding: const EdgeInsets.only(left: 12),
                                  child: Material(
                                    color: colors.card,
                                    shape: const CircleBorder(),
                                    child: ChatHeaderButton(hub: chat),
                                  ),
                                ),
                        ),
                      if (onOpenNotifications != null) ...[
                        const SizedBox(width: 12),
                        Material(
                          color: colors.card,
                          shape: const CircleBorder(),
                          child: IconButton(
                            tooltip: 'Notifications',
                            icon: Icon(
                              Icons.notifications_none_rounded,
                              color: colors.text,
                            ),
                            onPressed: onOpenNotifications,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                DraggableScrollableSheet(
                  initialChildSize: .43,
                  minChildSize: .30,
                  maxChildSize: .87,
                  builder: (context, scrollController) => Container(
                    decoration: BoxDecoration(
                      color: colors.card,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(28),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .12),
                          blurRadius: 30,
                          offset: const Offset(0, -5),
                        ),
                      ],
                    ),
                    child: RefreshIndicator(
                      onRefresh: controller.refreshBookings,
                      child: ListView(
                        controller: scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                        children: [
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              margin: const EdgeInsets.only(bottom: 22),
                              decoration: BoxDecoration(
                                color: colors.border,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              _OnlineStatusBadge(online: state.online),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            state.online
                                                ? 'You’re online'
                                                : 'You’re offline',
                                            style: const TextStyle(
                                              fontSize: 22,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (state.online) ...[
                                          const SizedBox(width: 8),
                                          const _LivePill(),
                                        ],
                                      ],
                                    ),
                                    Text(
                                      state.online
                                          ? 'Ready for your next opportunity.'
                                          : 'Your next opportunity is out there.',
                                      style: TextStyle(
                                        color: colors.textMuted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          _OnlineToggleButton(
                            online: state.online,
                            busy: state.isTogglingOnline,
                            onPressed: () =>
                                controller.setOnline(!state.online),
                          ),
                          if (state.error != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: InlineBanner(
                                message: state.error!,
                                onDismiss: controller.clearError,
                              ),
                            ),
                          if (state.notice != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: InlineBanner(
                                message: state.notice!,
                                isError: false,
                                onDismiss: controller.clearNotice,
                              ),
                            ),
                          const SizedBox(height: 20),
                          if (state.offers.isEmpty) ...[
                            DriverStateArt(
                              kind: state.online
                                  ? DriverArt.searching
                                  : DriverArt.offline,
                              height: 100,
                            ),
                            Text(
                              state.online
                                  ? 'Looking for your next trip'
                                  : 'Ready when you are',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              state.online
                                  ? 'New requests will appear here.'
                                  : 'Go online to receive nearby requests.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: colors.textMuted),
                            ),
                          ] else
                            for (final offer in state.offers)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: KarryamEntrance(
                                  key: ValueKey(offer.id),
                                  child: _OfferCard(
                                    booking: offer,
                                    busy: state.isActionLoading,
                                    onAccept: () =>
                                        controller.acceptOffer(offer.id),
                                    onReject: () =>
                                        controller.rejectOffer(offer.id),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({
    required this.booking,
    required this.busy,
    required this.onAccept,
    required this.onReject,
  });

  final ProviderBooking booking;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: KarryamColors.of(context).card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: KarryamColors.of(context).border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '#${booking.shortId}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: KarryamColors.of(context).textMuted,
                  ),
                ),
              ),
              JobTypeBadge(isParcel: booking.isParcel),
            ],
          ),
          SizedBox(height: 14),
          RouteSummary(booking: booking),
          SizedBox(height: 14),
          JobStatsRow(booking: booking),

          if (booking.isParcel && booking.packageDesc.isNotEmpty) ...[
            SizedBox(height: 10),
            Text(
              'Package: ${booking.packageDesc}'
              '${booking.isFragile ? ' · fragile' : ''}',
              style: TextStyle(
                color: KarryamColors.of(context).textMuted,
                fontSize: 12,
              ),
            ),
          ],
          if (booking.rideNotes.isNotEmpty) ...[
            SizedBox(height: 8),
            Text(
              'Note: ${booking.rideNotes}',
              style: TextStyle(
                color: KarryamColors.of(context).textMuted,
                fontSize: 12,
              ),
            ),
          ],

          SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: busy ? null : onReject,
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(0, 46),
                    side: BorderSide(color: KarryamColors.of(context).border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    'Decline',
                    style: TextStyle(
                      color: KarryamColors.of(context).danger,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: busy ? null : onAccept,
                  style: FilledButton.styleFrom(
                    minimumSize: Size(0, 46),
                    backgroundColor: KarryamColors.of(context).primary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    'Accept',
                    style: TextStyle(
                      color: KarryamColors.of(context).onPrimary,
                      fontWeight: FontWeight.w700,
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

/// The status badge at the top of the dashboard, which ripples while the
/// driver is online.
///
/// Going online is the one action that decides whether the driver earns, and
/// its only previous feedback was a swapped icon and a line of text — easy to
/// miss, and easy to misread as still-offline after a toggle. Motion is the
/// signal here precisely because it cannot be mistaken for a static screen:
/// if it is moving, the driver is live.
class _OnlineStatusBadge extends StatefulWidget {
  const _OnlineStatusBadge({required this.online});
  final bool online;

  @override
  State<_OnlineStatusBadge> createState() => _OnlineStatusBadgeState();
}

class _OnlineStatusBadgeState extends State<_OnlineStatusBadge>
    with SingleTickerProviderStateMixin {
  // Built eagerly in initState rather than as a lazy `late final`: dispose()
  // touches the controller, so a widget disposed before its first build would
  // create a ticker on a deactivated element and throw.
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    if (widget.online) _pulse.repeat();
  }

  @override
  void didUpdateWidget(covariant _OnlineStatusBadge old) {
    super.didUpdateWidget(old);
    if (widget.online == old.online) return;
    // Stopping on going offline matters as much as starting: a badge still
    // rippling after the driver went offline would say they are earning when
    // they are not. reset() also returns the rings to zero so the next
    // go-online starts from the centre rather than mid-flight.
    widget.online ? _pulse.repeat() : _pulse.reset();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KarryamColors.of(context);
    final badge = Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.primaryTint,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Icon(
        widget.online ? Icons.route : Icons.power_settings_new,
        color: colors.primarySoft,
      ),
    );
    if (!widget.online) return badge;

    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) => CustomPaint(
        painter: _PulsePainter(
          progress: _pulse.value,
          color: colors.primarySoft,
        ),
        child: child,
      ),
      child: badge,
    );
  }
}

/// Two rings expanding out of the badge, offset so one is always mid-flight.
class _PulsePainter extends CustomPainter {
  const _PulsePainter({required this.progress, required this.color});
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = Offset(size.width / 2, size.height / 2);
    final base = size.shortestSide / 2;
    for (final offset in const [0.0, 0.5]) {
      final t = (progress + offset) % 1.0;
      // Fades to nothing as it grows, so the ring dissolves outward instead of
      // stopping abruptly at the end of the cycle.
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = color.withValues(alpha: (1 - t) * .45);
      canvas.drawCircle(centre, base + (base * 1.35 * t), paint);
    }
  }

  @override
  bool shouldRepaint(_PulsePainter old) =>
      old.progress != progress || old.color != color;
}

/// A small blinking "LIVE" tag beside the online heading.
class _LivePill extends StatefulWidget {
  const _LivePill();

  @override
  State<_LivePill> createState() => _LivePillState();
}

class _LivePillState extends State<_LivePill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _blink;

  @override
  void initState() {
    super.initState();
    _blink = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KarryamColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: colors.primaryTint,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            // Never fully transparent: a dot that vanishes reads as a
            // rendering fault rather than as a pulse.
            opacity: Tween(begin: 0.35, end: 1.0).animate(_blink),
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: colors.primarySoft,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'LIVE',
            style: TextStyle(
              color: colors.primarySoft,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// The go online / go offline control.
///
/// Offline it is an ordinary primary button. Online it changes colour and
/// breathes, so the one state the driver must never misread — am I earning? —
/// is readable from across the cab without parsing a word of text. The colour
/// change alone would not be enough: the two brand tones are close in dark
/// mode, and a driver glancing at a parked phone sees a still image either
/// way. Motion is what separates live from merely rendered.
class _OnlineToggleButton extends StatefulWidget {
  const _OnlineToggleButton({
    required this.online,
    required this.busy,
    required this.onPressed,
  });

  final bool online;
  final bool busy;
  final VoidCallback onPressed;

  @override
  State<_OnlineToggleButton> createState() => _OnlineToggleButtonState();
}

class _OnlineToggleButtonState extends State<_OnlineToggleButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breathe;

  @override
  void initState() {
    super.initState();
    _breathe = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    if (widget.online) _breathe.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _OnlineToggleButton old) {
    super.didUpdateWidget(old);
    if (widget.online == old.online) return;
    // Going offline must stop the animation and settle the colour, or the
    // button would keep advertising a live session that has ended.
    if (widget.online) {
      _breathe.repeat(reverse: true);
    } else {
      _breathe.stop();
      _breathe.value = 0;
    }
  }

  @override
  void dispose() {
    _breathe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KarryamColors.of(context);

    if (!widget.online) {
      return _button(colors, colors.primary, 0);
    }

    return AnimatedBuilder(
      animation: _breathe,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(_breathe.value);
        final background = Color.lerp(colors.primarySoft, colors.primary, t)!;
        return _button(colors, background, t);
      },
    );
  }

  Widget _button(KarryamColors colors, Color background, double glow) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: glow == 0
            ? const []
            : [
                BoxShadow(
                  color: colors.primarySoft.withValues(alpha: .18 + glow * .22),
                  blurRadius: 12 + glow * 16,
                  spreadRadius: glow * 2,
                ),
              ],
      ),
      child: FilledButton.icon(
        onPressed: widget.busy ? null : widget.onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: background,
          foregroundColor: colors.onPrimary,
        ),
        icon: widget.busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                widget.online
                    ? Icons.stop_circle_outlined
                    : Icons.power_settings_new,
              ),
        label: Text(widget.online ? 'Go offline' : 'Go online'),
      ),
    );
  }
}

/// The driver's avatar in the home top bar: their photo once they have one,
/// their initial until then.
///
/// The initial is also the fallback when the image cannot be fetched — a
/// broken-image glyph on the home screen would read as a fault in the app
/// rather than a slow network.
class _HomeAvatar extends StatelessWidget {
  const _HomeAvatar({required this.photoUrl, required this.initial});

  final String? photoUrl;
  final String initial;

  @override
  Widget build(BuildContext context) {
    final colors = KarryamColors.of(context);
    final fallback = CircleAvatar(
      backgroundColor: colors.card,
      foregroundColor: colors.text,
      child: Text(initial),
    );
    final url = photoUrl;
    if (url == null || url.isEmpty) return fallback;

    return CircleAvatar(
      backgroundColor: colors.card,
      child: ClipOval(
        child: Image.network(
          url,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          errorBuilder: (context, _, _) => fallback,
        ),
      ),
    );
  }
}
