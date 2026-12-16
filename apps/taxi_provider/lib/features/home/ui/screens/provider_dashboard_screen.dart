import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:karryam_chat/karryam_chat.dart';

import '../../../../core/format/money_format.dart';
import '../../../../core/location/driver_location.dart';
import '../../../../core/location/location_gate.dart';
import '../../../../core/motion/karryam_motion.dart';
import '../../../../core/theme/karryam_theme.dart';
import '../../../../core/widgets/driver_map.dart';
import '../../../../core/widgets/karryam_ui.dart';
import '../../../auth/state/provider_auth_controller.dart';
import '../../models/provider_booking.dart';
import '../../state/provider_home_controller.dart';
import '../../../earnings/models/earnings_insights.dart';
import '../widgets/home_today_widgets.dart';
import '../widgets/provider_widgets.dart';

/// The driver's map-first home: go online, then answer offers as they arrive.
class ProviderDashboardScreen extends StatelessWidget {
  const ProviderDashboardScreen({
    super.key,
    required this.controller,
    required this.authController,
    this.onOpenNotifications,
    this.todayEarningsKobo,
    this.todayEarningsLoading = false,
    this.onOpenEarnings,
    this.onOpenTrips,
    this.onRefresh,
    this.todayInsights,
    this.locationIssue = LocationIssue.none,
    this.onFixLocation,
    this.location,
  });

  final ProviderHomeController controller;
  final ProviderAuthController authController;
  final VoidCallback? onOpenNotifications;
  final int? todayEarningsKobo;
  final bool todayEarningsLoading;
  final VoidCallback? onOpenEarnings;
  final VoidCallback? onOpenTrips;
  final Future<void> Function()? onRefresh;

  /// Today's real report; null while loading or when it failed.
  final EarningsInsights? todayInsights;

  /// Why the driver's position can't be shown, if anything.
  final LocationIssue locationIssue;
  final VoidCallback? onFixLocation;

  /// The driver's tracked position, shown as an address chip.
  final DriverLocation? location;

  @override
  Widget build(BuildContext context) {
    final state = controller.state;
    final hasOffers = state.offers.isNotEmpty;

    return Scaffold(
      backgroundColor: Colors.transparent,
      // The map runs edge to edge, under the status bar and the floating
      // navigation; everything else stays clear of both.
      body: _MapStage(
        top: location == null ? 72 : 144,
        map: (padding) => DriverMap(
          booking: state.offers.firstOrNull,
          online: state.online,
          location: location,
          padding: padding,
        ),
        controls: (onCardsHeight) => Stack(
          children: [
            Positioned(
              top: 16,
              left: 20,
              right: 20,
              child: Row(
                children: [
                  _HomeAvatar(
                    photoUrl: authController.state.provider?.profilePhotoUrl,
                    initial: authController.state.provider?.initial ?? 'D',
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _TodayEarningsPill(
                      amountKobo: todayEarningsKobo,
                      loading: todayEarningsLoading,
                      onTap: onOpenEarnings,
                    ),
                  ),
                  if (ChatHubScope.maybeOf(context) case final chat?)
                    ListenableBuilder(
                      listenable: chat,
                      builder: (_, _) => chat.inbox == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: KarryamGlass(
                                shape: BoxShape.circle,
                                floating: true,
                                child: ChatHeaderButton(hub: chat),
                              ),
                            ),
                    ),
                  if (onOpenNotifications != null) ...[
                    const SizedBox(width: 8),
                    KarryamIconButton(
                      tooltip: 'Notifications',
                      icon: Icons.notifications_none_rounded,
                      onPressed: onOpenNotifications,
                    ),
                  ],
                ],
              ),
            ),
            if (location case final loc?)
              Positioned(
                top: 80,
                left: 20,
                right: 20,
                child: ListenableBuilder(
                  listenable: loc,
                  builder: (context, _) => AnimatedSwitcher(
                    duration: KarryamMotion.of(context, KarryamMotion.emphasis),
                    switchInCurve: KarryamMotion.enter,
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(
                          begin: const Offset(0, -.4),
                          end: Offset.zero,
                        ).animate(a),
                        child: child,
                      ),
                    ),
                    child: loc.position == null
                        ? const SizedBox(
                            key: ValueKey('none'),
                            width: double.infinity,
                          )
                        : _LocationChip(
                            key: const ValueKey('chip'),
                            location: loc,
                          ),
                  ),
                ),
              ),
            // Fixed floating cards over the map — nothing to drag. The status
            // card and the offer deck swap with a rise-and-fade.
            Positioned(
              top: location == null ? 84 : 150,
              left: 16,
              right: 16,
              bottom: 8,
              child: Align(
                alignment: Alignment.bottomCenter,
                // Bottom-anchored; scrolls only if large text makes the
                // cards taller than the space below the top bar.
                child: SingleChildScrollView(
                  reverse: true,
                  child: _SizeReporter(
                    onHeight: onCardsHeight,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AnimatedSize(
                          duration: KarryamMotion.of(
                            context,
                            KarryamMotion.standard,
                          ),
                          curve: KarryamMotion.enter,
                          alignment: Alignment.bottomCenter,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (locationIssue != LocationIssue.none &&
                                  onFixLocation != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _LocationBanner(
                                    issue: locationIssue,
                                    onFix: onFixLocation!,
                                  ),
                                ),
                              if (state.error != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _FloatingBanner(
                                    child: InlineBanner(
                                      message: state.error!,
                                      onDismiss: controller.clearError,
                                    ),
                                  ),
                                ),
                              if (state.notice != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _FloatingBanner(
                                    child: InlineBanner(
                                      message: state.notice!,
                                      isError: false,
                                      onDismiss: controller.clearNotice,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        AnimatedSwitcher(
                          duration: KarryamMotion.of(
                            context,
                            KarryamMotion.emphasis,
                          ),
                          reverseDuration: KarryamMotion.of(
                            context,
                            KarryamMotion.standard,
                          ),
                          switchInCurve: KarryamMotion.enter,
                          switchOutCurve: KarryamMotion.exit,
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.bottomCenter,
                            children: [...previous, ?current],
                          ),
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween(
                                    begin: const Offset(0, .18),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: ScaleTransition(
                                    scale: Tween(
                                      begin: .96,
                                      end: 1.0,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                              ),
                          child: hasOffers
                              ? _OfferDeck(
                                  key: const ValueKey('offers'),
                                  offers: state.offers,
                                  busy: state.isActionLoading,
                                  onAccept: controller.acceptOffer,
                                  onReject: controller.rejectOffer,
                                )
                              : _StatusCard(
                                  key: const ValueKey('status'),
                                  online: state.online,
                                  busy: state.isTogglingOnline,
                                  onToggle: () =>
                                      controller.setOnline(!state.online),
                                  firstName:
                                      authController
                                          .state
                                          .provider
                                          ?.firstName ??
                                      '',
                                  rating:
                                      authController.state.provider?.rating ??
                                      0,
                                  insights: todayInsights,
                                  insightsLoading: todayEarningsLoading,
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
      ),
    );
  }
}

/// A map behind everything with floating controls in the safe area, telling
/// the map how much of it the controls cover.
class _MapStage extends StatefulWidget {
  const _MapStage({
    required this.top,
    required this.map,
    required this.controls,
  });

  /// Height of the controls along the top, below the status bar.
  final double top;
  final Widget Function(EdgeInsets covered) map;
  final Widget Function(ValueChanged<double> onCardsHeight) controls;

  @override
  State<_MapStage> createState() => _MapStageState();
}

class _MapStageState extends State<_MapStage> {
  double _cards = 0;
  Timer? _settle;

  /// Cards animate between sizes; the map recentres once they settle rather
  /// than sliding about along the way.
  void _onCardsHeight(double height) {
    _settle?.cancel();
    if ((height - _cards).abs() < 1) return;
    _settle = Timer(Duration(milliseconds: _cards == 0 ? 0 : 350), () {
      if (mounted) setState(() => _cards = height);
    });
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final height = MediaQuery.sizeOf(context).height;
    final top = safe.top + widget.top;
    // Always leave the cab a strip to sit in, however tall the cards get.
    final bottom = math.max(
      safe.bottom,
      math.min(safe.bottom + 8 + _cards, height - top - 120),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          (tokens.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.map(EdgeInsets.only(top: top, bottom: bottom)),
          // Keep the clock and battery, and the navigation icons, readable
          // over map labels.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: safe.top + 24,
            child: const _MapFade(begin: Alignment.topCenter),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: safe.bottom + 32,
            child: const _MapFade(begin: Alignment.bottomCenter),
          ),
          SafeArea(child: widget.controls(_onCardsHeight)),
        ],
      ),
    );
  }
}

/// Fades the map into the canvas colour towards one edge of the screen.
class _MapFade extends StatelessWidget {
  const _MapFade({required this.begin});

  /// The edge where the fade is strongest.
  final Alignment begin;

  @override
  Widget build(BuildContext context) {
    final canvas = KarryamDesignTokens.of(context).canvas;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: begin,
            end: -begin,
            stops: const [0, .6, 1],
            colors: [
              canvas.withValues(alpha: .9),
              canvas.withValues(alpha: .7),
              canvas.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}

/// Reports its child's laid-out height after each change.
class _SizeReporter extends SingleChildRenderObjectWidget {
  const _SizeReporter({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSizeReporter(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSizeReporter renderObject,
  ) => renderObject.onHeight = onHeight;
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onHeight);

  ValueChanged<double> onHeight;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _reported) return;
    _reported = height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onHeight(height);
    });
  }
}

/// The floating availability card: status at a glance and one big action.
class _StatusCard extends StatelessWidget {
  const _StatusCard({
    super.key,
    required this.online,
    required this.busy,
    required this.onToggle,
    this.firstName = '',
    this.rating = 0,
    this.insights,
    this.insightsLoading = false,
  });

  final bool online;
  final bool busy;
  final VoidCallback onToggle;
  final String firstName;
  final double rating;
  final EarningsInsights? insights;
  final bool insightsLoading;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final text = Theme.of(context).textTheme;
    return KarryamGlass(
      floating: true,
      radius: BorderRadius.circular(tokens.radiusSheet),
      padding: EdgeInsets.all(tokens.space20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HomeGreeting(firstName: firstName, rating: rating),
          SizedBox(height: tokens.space12),
          AnimatedSwitcher(
            duration: KarryamMotion.of(context, KarryamMotion.emphasis),
            transitionBuilder: KarryamMotion.fadeThrough,
            layoutBuilder: KarryamMotion.topLayout,
            child: Row(
              key: ValueKey(online),
              children: [
                _RadarDot(online: online, size: 60),
                SizedBox(width: tokens.space16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              online ? 'You’re online' : 'You’re offline',
                              style: text.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (online) ...[
                            const SizedBox(width: 8),
                            const _LivePill(),
                          ],
                        ],
                      ),
                      SizedBox(height: tokens.space4),
                      Text(
                        online
                            ? 'Looking for requests near you.'
                            : 'Ready when you are.',
                        style: text.bodyMedium?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: tokens.space16),
          HomeTodayStats(insights: insights, loading: insightsLoading),
          SizedBox(height: tokens.space16),
          _OnlineToggleButton(online: online, busy: busy, onPressed: onToggle),
        ],
      ),
    );
  }
}

/// The floating offer deck: offers scroll inside a capped card, and the
/// first offer's accept/decline stay pinned at the bottom.
class _OfferDeck extends StatelessWidget {
  const _OfferDeck({
    super.key,
    required this.offers,
    required this.busy,
    required this.onAccept,
    required this.onReject,
  });

  final List<ProviderBooking> offers;
  final bool busy;
  final void Function(String id) onAccept;
  final void Function(String id) onReject;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final first = offers.first;
    return KarryamGlass(
      floating: true,
      radius: BorderRadius.circular(tokens.radiusSheet),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .64,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final offer in offers)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: KarryamReveal(
                          key: ValueKey(offer.id),
                          offset: const Offset(0, 40),
                          scale: .96,
                          child: _OfferCard(
                            booking: offer,
                            showActions: offer != first,
                            busy: busy,
                            onAccept: () => onAccept(offer.id),
                            onReject: () => onReject(offer.id),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: tokens.border)),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: _OfferActions(
                  busy: busy,
                  onAccept: () => onAccept(first.id),
                  onReject: () => onReject(first.id),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The driver's current address, with a button that brings the map back to
/// their cab.
class _LocationChip extends StatelessWidget {
  const _LocationChip({super.key, required this.location});

  final DriverLocation location;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final text = Theme.of(context).textTheme;
    final at = location.position!;
    final address =
        location.address ??
        '${at.latitude.toStringAsFixed(5)}, ${at.longitude.toStringAsFixed(5)}';
    return Semantics(
      label: 'Your location: $address',
      child: KarryamGlass(
        floating: true,
        radius: BorderRadius.circular(28),
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 36,
              child: KarryamPulseRings(
                color: tokens.accent,
                size: 36,
                active: true,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tokens.accent,
                  ),
                  child: Icon(
                    Icons.local_taxi_rounded,
                    size: 14,
                    color: tokens.onAccent,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'YOU’RE HERE',
                    style: TextStyle(
                      color: tokens.accentText,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.3,
                    ),
                  ),
                  const SizedBox(height: 1),
                  AnimatedSwitcher(
                    duration: KarryamMotion.of(context, KarryamMotion.standard),
                    transitionBuilder: KarryamMotion.fadeThrough,
                    layoutBuilder: KarryamMotion.topLayout,
                    child: Text(
                      address,
                      key: ValueKey(address),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            KarryamPressable(
              child: Material(
                type: MaterialType.transparency,
                child: IconButton(
                  tooltip: 'Show me on the map',
                  onPressed: () {
                    KarryamHaptics.tap();
                    location.recenter();
                  },
                  style: IconButton.styleFrom(
                    backgroundColor: tokens.glassFillStrong,
                    minimumSize: const Size(36, 36),
                  ),
                  icon: Icon(
                    Icons.my_location_rounded,
                    size: 18,
                    color: tokens.accent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Location is off or not allowed: explain why it matters and fix it in one tap.
class _LocationBanner extends StatelessWidget {
  const _LocationBanner({required this.issue, required this.onFix});

  final LocationIssue issue;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final text = Theme.of(context).textTheme;
    final serviceOff = issue == LocationIssue.serviceOff;
    return KarryamGlass(
      floating: true,
      radius: BorderRadius.circular(tokens.radiusCard),
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: tokens.warningSurface,
            ),
            child: Icon(
              Icons.location_off_rounded,
              size: 20,
              color: tokens.warning,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  serviceOff ? 'Location is off' : 'Location access needed',
                  style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  'Turn it on to show your taxi on the map.',
                  style: text.bodySmall?.copyWith(color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () {
              KarryamHaptics.tap();
              onFix();
            },
            style: FilledButton.styleFrom(
              backgroundColor: tokens.accent,
              foregroundColor: tokens.onAccent,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              minimumSize: const Size(0, 40),
              shape: const StadiumBorder(),
            ),
            child: Text(serviceOff ? 'Turn on' : 'Allow'),
          ),
        ],
      ),
    );
  }
}

/// Banners float over the map, so they get their own frosted backing.
class _FloatingBanner extends StatelessWidget {
  const _FloatingBanner({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return KarryamGlass(
      floating: true,
      radius: BorderRadius.circular(tokens.radiusAction),
      child: child,
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({
    required this.booking,
    required this.busy,
    required this.onAccept,
    required this.onReject,
    this.showActions = true,
  });

  final ProviderBooking booking;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  /// False for the first offer, whose actions are pinned under the sheet.
  final bool showActions;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final text = Theme.of(context).textTheme;
    final pickup = booking.pickup?.address ?? '';
    final dropoff = booking.dropoff?.address ?? '';
    final fare = booking.displayFareKobo > 0
        ? formatNaira(booking.displayFareKobo)
        : '--';
    final distance = booking.distanceKm == null
        ? null
        : '${booking.distanceKm!.toStringAsFixed(1)} km';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          booking.isParcel ? 'New delivery' : 'New ride request',
          textAlign: TextAlign.center,
          style: text.headlineSmall,
        ),
        SizedBox(height: tokens.space4),
        Text(
          '#${booking.shortId}',
          textAlign: TextAlign.center,
          style: text.bodyMedium?.copyWith(color: tokens.textSecondary),
        ),
        SizedBox(height: tokens.space12),
        const Center(child: _WaitingChip()),
        SizedBox(height: tokens.space16),
        _OfferPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      pickup.isEmpty ? 'Pickup not recorded' : pickup,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  SizedBox(width: tokens.space8),
                  JobTypeBadge(isParcel: booking.isParcel),
                ],
              ),
              SizedBox(height: tokens.space4),
              Text(
                booking.isParcel ? 'Collect from' : 'Pickup',
                style: text.bodyMedium?.copyWith(color: tokens.textSecondary),
              ),
              if (booking.rideNotes.isNotEmpty ||
                  (booking.isParcel && booking.packageDesc.isNotEmpty)) ...[
                SizedBox(height: tokens.space12),
                Divider(color: tokens.border),
                SizedBox(height: tokens.space12),
                if (booking.isParcel && booking.packageDesc.isNotEmpty)
                  _NoteBubble(
                    icon: Icons.inventory_2_outlined,
                    text:
                        '${booking.packageDesc}'
                        '${booking.isFragile ? ' · fragile' : ''}',
                  ),
                if (booking.isParcel &&
                    booking.packageDesc.isNotEmpty &&
                    booking.rideNotes.isNotEmpty)
                  SizedBox(height: tokens.space8),
                if (booking.rideNotes.isNotEmpty)
                  _NoteBubble(
                    icon: Icons.chat_bubble_outline_rounded,
                    text: booking.rideNotes,
                  ),
              ],
            ],
          ),
        ),
        SizedBox(height: tokens.space12),
        _OfferPanel(
          child: Column(
            children: [
              KarryamDetailRow(
                label: 'Tariff',
                value: humanize(booking.vehicleClass),
              ),
              KarryamDetailRow(
                label: 'Drop-off',
                value: dropoff.isEmpty ? 'Not recorded' : dropoff,
              ),
              KarryamDetailRow(
                label: distance == null ? 'Fare' : 'Fare & distance',
                value: distance == null ? fare : '$fare · $distance',
              ),
              if (booking.durationMinutes != null)
                KarryamDetailRow(
                  label: 'Trip time',
                  value: '${booking.durationMinutes} min',
                ),
            ],
          ),
        ),
        if (showActions) ...[
          SizedBox(height: tokens.space16),
          _OfferActions(busy: busy, onAccept: onAccept, onReject: onReject),
        ],
      ],
    );
  }
}

/// Slide to accept, with a square decline button beside it.
class _OfferActions extends StatelessWidget {
  const _OfferActions({
    required this.busy,
    required this.onAccept,
    required this.onReject,
  });

  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Row(
      children: [
        Expanded(
          child: KarryamSlideToConfirm(
            label: 'Slide to accept',
            busy: busy,
            onConfirmed: onAccept,
          ),
        ),
        SizedBox(width: tokens.space8),
        SizedBox.square(
          dimension: tokens.actionHeight + 8,
          child: KarryamGlass(
            radius: BorderRadius.circular(tokens.radiusAction),
            child: IconButton(
              tooltip: 'Decline',
              onPressed: busy ? null : onReject,
              icon: Icon(Icons.close_rounded, color: tokens.textPrimary),
            ),
          ),
        ),
      ],
    );
  }
}

class _OfferPanel extends StatelessWidget {
  const _OfferPanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return KarryamGlass(padding: EdgeInsets.all(tokens.space20), child: child);
  }
}

class _NoteBubble extends StatelessWidget {
  const _NoteBubble({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(tokens.space16),
      decoration: BoxDecoration(
        color: tokens.glassFill,
        borderRadius: BorderRadius.circular(tokens.radiusSmall),
        border: Border.all(color: tokens.glassBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: tokens.textSecondary),
          SizedBox(width: tokens.space8),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}

/// Yellow-dot status pill under the offer heading.
class _WaitingChip extends StatelessWidget {
  const _WaitingChip();

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: tokens.glassFillStrong,
        borderRadius: BorderRadius.circular(tokens.radiusChip),
        border: Border.all(color: tokens.glassBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KarryamPulseDot(color: tokens.warning),
          const SizedBox(width: 4),
          Text(
            'Waiting for your answer',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _TodayEarningsPill extends StatelessWidget {
  const _TodayEarningsPill({
    required this.amountKobo,
    required this.loading,
    required this.onTap,
  });

  final int? amountKobo;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Semantics(
      button: onTap != null,
      label: loading
          ? 'Loading today earnings'
          : 'Today earnings ${amountKobo == null ? 'unavailable' : formatNaira(amountKobo!)}',
      child: KarryamGlass(
        floating: true,
        radius: BorderRadius.circular(28),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.toll_rounded, size: 20, color: tokens.highlight),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'TODAY',
                        style: TextStyle(
                          color: tokens.textSecondary,
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.4,
                        ),
                      ),
                      AnimatedSwitcher(
                        duration: KarryamMotion.of(
                          context,
                          KarryamMotion.standard,
                        ),
                        transitionBuilder: KarryamMotion.fadeThrough,
                        layoutBuilder: KarryamMotion.topLayout,
                        child: loading
                            ? const Padding(
                                key: ValueKey('loading'),
                                padding: EdgeInsets.only(top: 5),
                                child: KarryamShimmer(
                                  child: KarryamSkeleton(
                                    width: 72,
                                    height: 14,
                                    radius: 6,
                                  ),
                                ),
                              )
                            : amountKobo == null
                            ? Text(
                                '—',
                                key: const ValueKey('none'),
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              )
                            : KarryamCountUp(
                                key: const ValueKey('amount'),
                                value: amountKobo!,
                                format: formatNaira,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: tokens.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RadarDot extends StatelessWidget {
  const _RadarDot({required this.online, this.size = 84});

  final bool online;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    // Online, the rings ripple outward like a beacon; offline, two still
    // hairline rings around a power glyph.
    return KarryamPulseRings(
      color: tokens.accent,
      size: size,
      active: online,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (!online)
            for (final ring in [size * .76, size * .52])
              Container(
                width: ring,
                height: ring,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: tokens.border),
                ),
              ),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: .4, end: 1),
            duration: KarryamMotion.of(context, KarryamMotion.emphasis),
            curve: KarryamMotion.pop,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: online ? tokens.accent : tokens.glassFillStrong,
                border: online ? null : Border.all(color: tokens.border),
                boxShadow: online
                    ? [
                        BoxShadow(
                          color: tokens.accent.withValues(alpha: .6),
                          blurRadius: 16,
                        ),
                      ]
                    : null,
              ),
              child: online
                  ? Center(
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: tokens.onAccent,
                        ),
                      ),
                    )
                  : Icon(
                      Icons.power_settings_new_rounded,
                      size: 15,
                      color: tokens.textSecondary,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The availability switch: a tall pill with a power disc, a two-line label
/// and an arrow. Offline it is the bright call to action, with a light sheen
/// sweeping across it now and then; online it turns into a calm glass pill
/// with a live dot, so it is never tapped by habit.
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
  // One short pass drives the sheen and the arrow nudge, then the button
  // rests completely: a running animation redraws the screen every frame
  // even while nothing is moving.
  static const _rest = Duration(milliseconds: 3400);
  late final _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  Timer? _next;

  bool get _invite => !widget.online && !widget.busy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_OnlineToggleButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (_invite && KarryamAmbientClock.runsIn(context)) {
      _next ??= Timer.periodic(_rest + _loop.duration!, (_) {
        if (mounted) _loop.forward(from: 0);
      });
    } else {
      _next?.cancel();
      _next = null;
      _loop
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _next?.cancel();
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final online = widget.online;
    final busy = widget.busy;
    final foreground = online ? tokens.textPrimary : tokens.onAccent;
    final title = busy
        ? (online ? 'Going offline…' : 'Going online…')
        : (online ? 'Go offline' : 'Go online');
    final subtitle = online
        ? 'Pause new trip requests'
        : 'Start receiving trip requests';

    final content = Row(
      children: [
        // Power disc.
        AnimatedContainer(
          duration: KarryamMotion.of(context, KarryamMotion.standard),
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: online
                ? tokens.glassFillStrong
                : tokens.onAccent.withValues(alpha: .14),
            border: Border.all(
              color: online
                  ? tokens.glassBorder
                  : tokens.onAccent.withValues(alpha: .18),
            ),
          ),
          child: AnimatedSwitcher(
            duration: KarryamMotion.of(context, KarryamMotion.standard),
            transitionBuilder: (child, a) => ScaleTransition(
              scale: CurvedAnimation(parent: a, curve: KarryamMotion.pop),
              child: FadeTransition(opacity: a, child: child),
            ),
            child: busy
                ? SizedBox(
                    key: const ValueKey('busy'),
                    width: 48,
                    height: 48,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: foreground,
                      ),
                    ),
                  )
                : Icon(
                    online
                        ? Icons.stop_rounded
                        : Icons.power_settings_new_rounded,
                    key: ValueKey(online),
                    size: online ? 22 : 24,
                    color: online ? tokens.danger : foreground,
                  ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: AnimatedSwitcher(
            duration: KarryamMotion.of(context, KarryamMotion.standard),
            transitionBuilder: KarryamMotion.fadeThrough,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.centerLeft,
              children: [...previous, ?current],
            ),
            child: Column(
              key: ValueKey(title),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground.withValues(alpha: online ? .6 : .72),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        // Arrow chip; offline it nudges forward on each sheen pass.
        AnimatedBuilder(
          animation: _loop,
          builder: (context, child) {
            final t = _loop.value;
            final nudge = math.sin(t * math.pi) * 4;
            return Transform.translate(offset: Offset(nudge, 0), child: child);
          },
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: online
                  ? Colors.transparent
                  : tokens.onAccent.withValues(alpha: .12),
            ),
            child: online
                ? _LiveDot(color: tokens.accent)
                : Icon(
                    Icons.arrow_forward_rounded,
                    size: 20,
                    color: foreground,
                  ),
          ),
        ),
      ],
    );

    final radius = BorderRadius.circular(40);
    return Semantics(
      button: true,
      enabled: !busy,
      label: busy ? title : '$title. $subtitle',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(40),
          boxShadow: _invite
              ? [
                  BoxShadow(
                    color: tokens.accent.withValues(alpha: .3),
                    blurRadius: 22,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: KarryamPressable(
          enabled: !busy,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: busy
                ? null
                : () {
                    KarryamHaptics.confirm();
                    widget.onPressed();
                  },
            child: AnimatedContainer(
              duration: KarryamMotion.of(context, KarryamMotion.emphasis),
              curve: KarryamMotion.enter,
              constraints: const BoxConstraints(minHeight: 68),
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient: online
                    ? null
                    : LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.lerp(tokens.accent, Colors.white, .18)!,
                          tokens.accent,
                        ],
                      ),
                color: online ? tokens.glassFillStrong : null,
                border: Border.all(
                  color: online
                      ? tokens.glassBorder
                      : Colors.white.withValues(alpha: .22),
                ),
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: AnimatedBuilder(
                  animation: _loop,
                  builder: (context, child) {
                    final t = _loop.value;
                    if (!_invite || !_loop.isAnimating) return child!;
                    // A soft highlight band sweeps left to right.
                    final x = -1.6 + t * 3.2;
                    return Stack(
                      children: [
                        child!,
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment(x - .5, -1),
                                  end: Alignment(x + .5, 1),
                                  colors: [
                                    Colors.white.withValues(alpha: 0),
                                    Colors.white.withValues(alpha: .28),
                                    Colors.white.withValues(alpha: 0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                  // Padded here, inside the clip, so the sheen spans the pill.
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
                    child: content,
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

/// Small pulsing dot marking the switch as live.
class _LiveDot extends StatelessWidget {
  const _LiveDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) =>
      Center(child: KarryamPulseDot(color: color));
}

class _LivePill extends StatelessWidget {
  const _LivePill();

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: tokens.accentSurface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        'LIVE',
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: tokens.accentText,
          fontSize: 9,
          letterSpacing: 1,
        ),
      ),
    );
  }
}

class _HomeAvatar extends StatelessWidget {
  const _HomeAvatar({required this.photoUrl, required this.initial});

  final String? photoUrl;
  final String initial;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final fallback = Center(
      child: Text(
        initial,
        style: TextStyle(
          color: tokens.accentText,
          fontWeight: FontWeight.w800,
          fontSize: 18,
        ),
      ),
    );
    return Container(
      width: 52,
      height: 52,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tokens.mapOverlay,
        border: Border.all(color: tokens.glassBorder),
      ),
      child: ClipOval(
        child: photoUrl?.trim().isNotEmpty == true
            ? Image.network(
                photoUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );
  }
}
