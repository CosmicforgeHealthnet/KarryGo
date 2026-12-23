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
import '../../../../core/widgets/karryam_icons.dart';
import '../../../../core/widgets/karryam_kit.dart';
import '../../../../core/widgets/karryam_ui.dart';
import '../../../auth/models/provider_auth_models.dart';
import '../../../auth/state/provider_auth_controller.dart';
import '../../../earnings/models/earnings_insights.dart';
import '../../../profile/ui/vehicle_art.dart';
import '../../../referrals/data/referral_api.dart';
import '../../../referrals/ui/referral_rank_badge.dart';
import '../../models/provider_booking.dart';
import '../../state/provider_home_controller.dart';
import '../widgets/home_today_widgets.dart';
import '../widgets/offline_home_motion.dart';
import '../widgets/provider_widgets.dart';

/// The driver's home.
///
/// Offline, it is a page: who you are, where you are, today so far, your car
/// and your last trips. Going online swaps it for the full-screen map, where
/// offers arrive.
class ProviderDashboardScreen extends StatelessWidget {
  const ProviderDashboardScreen({
    super.key,
    required this.controller,
    required this.authController,
    this.onOpenNotifications,
    this.onOpenProfile,
    this.referralRank = ReferralRankStatus.unranked,
    this.onOpenReferrals,
    this.todayEarningsKobo,
    this.todayEarningsLoading = false,
    this.onOpenEarnings,
    this.onOpenTrips,
    this.onRefresh,
    this.todayInsights,
    this.locationIssue = LocationIssue.none,
    this.onFixLocation,
    this.location,
    this.vehicle,
    this.recentTrips,
    this.onOpenTrip,
    this.onOpenVehicle,
  });

  final ProviderHomeController controller;
  final ProviderAuthController authController;
  final VoidCallback? onOpenNotifications;
  final VoidCallback? onOpenProfile;
  final ReferralStanding referralRank;
  final VoidCallback? onOpenReferrals;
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

  /// The driver's tracked position, shown as an address.
  final DriverLocation? location;

  /// The car the driver is using today, if known.
  final ProviderVehicle? vehicle;

  /// The driver's latest trips, newest first; null while loading.
  final List<ProviderBooking>? recentTrips;
  final ValueChanged<ProviderBooking>? onOpenTrip;

  /// Opens the car's details. Falls back to the profile tab when null.
  final ValueChanged<ProviderVehicle>? onOpenVehicle;

  @override
  Widget build(BuildContext context) {
    final state = controller.state;
    final mapHome = state.online || state.offers.isNotEmpty;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AnimatedSwitcher(
        duration: KarryamMotion.of(context, KarryamMotion.emphasis),
        switchInCurve: KarryamMotion.enter,
        switchOutCurve: KarryamMotion.exit,
        transitionBuilder: KarryamMotion.fadeThrough,
        child: mapHome
            ? KeyedSubtree(key: const ValueKey('map'), child: _mapHome(context))
            : KeyedSubtree(
                key: const ValueKey('page'),
                child: _OfflineHome(screen: this),
              ),
      ),
    );
  }

  Widget _mapHome(BuildContext context) {
    final state = controller.state;
    final hasOffers = state.offers.isNotEmpty;
    final tokens = KarryamDesignTokens.of(context);
    final provider = authController.state.provider;
    return _MapStage(
      map: (padding) => DriverMap(
        booking: state.offers.firstOrNull,
        online: state.online,
        location: location,
        locationUnavailable: locationIssue != LocationIssue.none,
        padding: padding,
      ),
      header: AnimatedSwitcher(
        duration: KarryamMotion.of(context, KarryamMotion.standard),
        transitionBuilder: KarryamMotion.fadeThrough,
        child: hasOffers
            ? Padding(
                key: ValueKey(state.offers.first.id),
                padding: EdgeInsets.only(top: 36.kp, bottom: 16.kp),
                child: _OfferHeading(booking: state.offers.first),
              )
            : Padding(
                key: const ValueKey('home-head'),
                padding: EdgeInsets.fromLTRB(24.kp, 20.kp, 24.kp, 8.kp),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        KarryamReveal(
                          offset: const Offset(-16, 0),
                          child: Semantics(
                            button: true,
                            label: 'Driver profile',
                            child: GestureDetector(
                              onTap: onOpenProfile,
                              child: KarryamAvatar(
                                photoUrl: provider?.profilePhotoUrl,
                                initial: provider?.initial ?? 'D',
                                size: 62,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: 14.kp),
                        // Shrinks on narrow phones instead of pushing the
                        // chat and bell off the edge.
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: KarryamReveal(
                                index: 1,
                                offset: const Offset(0, -20),
                                child: _TodayPill(
                                  amountKobo: todayEarningsKobo,
                                  loading: todayEarningsLoading,
                                  onTap: onOpenEarnings,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (ChatHubScope.maybeOf(context) case final chat?)
                          ListenableBuilder(
                            listenable: chat,
                            builder: (context, _) => chat.inbox == null
                                ? const SizedBox.shrink()
                                : Padding(
                                    padding: EdgeInsets.only(left: 12.kp),
                                    child: KarryamReveal(
                                      index: 2,
                                      offset: const Offset(12, 0),
                                      child: _ChatCircle(hub: chat),
                                    ),
                                  ),
                          ),
                        if (onOpenNotifications != null) ...[
                          SizedBox(width: 12.kp),
                          KarryamReveal(
                            index: 3,
                            offset: const Offset(16, 0),
                            child: KarryamTopCircle(
                              icon: KarryamIcons.bell,
                              tooltip: 'Notifications',
                              onTap: onOpenNotifications,
                            ),
                          ),
                        ],
                      ],
                    ),
                    SizedBox(height: 20.kp),
                    KarryamReveal(
                      index: 2,
                      offset: const Offset(0, -12),
                      scale: .86,
                      child: ReferralRankBadge(
                        rank: referralRank,
                        onTap: onOpenReferrals,
                        overMap: true,
                      ),
                    ),
                  ],
                ),
              ),
      ),
      controls: KarryamReveal(
        index: 2,
        offset: const Offset(0, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSize(
              duration: KarryamMotion.of(context, KarryamMotion.standard),
              curve: KarryamMotion.enter,
              alignment: Alignment.bottomCenter,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (locationIssue != LocationIssue.none &&
                      onFixLocation != null)
                    Padding(
                      padding: EdgeInsets.fromLTRB(4.kp, 0, 4.kp, 16.kp),
                      child: _LocationBanner(
                        issue: locationIssue,
                        onFix: onFixLocation!,
                      ),
                    )
                  else if (!hasOffers && location != null)
                    ListenableBuilder(
                      listenable: location!,
                      builder: (context, _) => location!.position == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: EdgeInsets.fromLTRB(
                                12.kp,
                                0,
                                12.kp,
                                16.kp,
                              ),
                              child: _HereRow(location: location!),
                            ),
                    ),
                  if (state.error != null)
                    Padding(
                      padding: EdgeInsets.only(bottom: 10.kp),
                      child: KarryamGlassBox(
                        child: InlineBanner(
                          message: state.error!,
                          onDismiss: controller.clearError,
                        ),
                      ),
                    ),
                  if (state.notice != null)
                    Padding(
                      padding: EdgeInsets.only(bottom: 10.kp),
                      child: KarryamGlassBox(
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
              duration: KarryamMotion.of(context, KarryamMotion.emphasis),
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
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, .18),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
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
                  : KarryamFloatingSheet(
                      key: const ValueKey('status'),
                      padding: EdgeInsets.fromLTRB(24.kp, 16.kp, 24.kp, 20.kp),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _StatusHeader(online: state.online),
                          SizedBox(height: 18.kp),
                          _TodayTiles(
                            insights: todayInsights,
                            loading: todayEarningsLoading,
                            onOpenTrips: onOpenTrips,
                            onOpenEarnings: onOpenEarnings,
                          ),
                          SizedBox(height: 16.kp),
                          _OnlineButton(
                            online: state.online,
                            busy: state.isTogglingOnline,
                            onPressed: () =>
                                controller.setOnline(!state.online),
                          ),
                          // The navigation floats over the bottom of the sheet.
                          SizedBox(height: 96.kp),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
      background: tokens.canvas,
    );
  }
}

/// The offline home page (board 00, middle).
class _OfflineHome extends StatelessWidget {
  const _OfflineHome({required this.screen});

  final ProviderDashboardScreen screen;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final state = screen.controller.state;
    final provider = screen.authController.state.provider;
    final trips = screen.recentTrips;
    final page = ListView(
      padding: EdgeInsets.fromLTRB(
        28.kp,
        MediaQuery.paddingOf(context).top + 28.kp,
        28.kp,
        MediaQuery.paddingOf(context).bottom + 140.kp,
      ),
      children: [
        KarryamReveal(
          offset: const Offset(0, -16),
          child: Row(
            children: [
              Semantics(
                button: true,
                label: 'Driver profile',
                child: GestureDetector(
                  onTap: screen.onOpenProfile,
                  child: Padding(
                    padding: EdgeInsets.all(7.kp),
                    child: KarryamAvatar(
                      photoUrl: provider?.profilePhotoUrl,
                      initial: provider?.initial ?? 'D',
                      size: 104,
                      ring: true,
                    ),
                  ),
                ),
              ),
              SizedBox(width: 13.kp),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      provider?.fullName ?? 'Driver',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KarryamType.h2(tokens.textPrimary),
                    ),
                    SizedBox(height: 4.kp),
                    KarryamRatingText(
                      [
                        if ((provider?.rating ?? 0) > 0)
                          provider!.rating.toStringAsFixed(2),
                        '${_count(provider?.totalTrips ?? 0)} '
                            '${provider?.totalTrips == 1 ? 'trip' : 'trips'}',
                      ].join(' · '),
                      size: 17,
                    ),
                    SizedBox(height: 10.kp),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ReferralRankBadge(
                          rank: screen.referralRank,
                          onTap: screen.onOpenReferrals,
                          compact: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: 11.kp),
        KarryamReveal(
          index: 1,
          offset: const Offset(0, 20),
          child: _HereCard(
            location: screen.location,
            issue: screen.locationIssue,
            onFix: screen.onFixLocation,
          ),
        ),
        if (state.error != null) ...[
          SizedBox(height: 12.kp),
          InlineBanner(
            message: state.error!,
            onDismiss: screen.controller.clearError,
          ),
        ],
        if (state.notice != null) ...[
          SizedBox(height: 12.kp),
          InlineBanner(
            message: state.notice!,
            isError: false,
            onDismiss: screen.controller.clearNotice,
          ),
        ],
        SizedBox(height: 18.kp),
        KarryamReveal(
          index: 2,
          offset: const Offset(0, 20),
          child: GoOnlineShine(
            enabled: !state.isTogglingOnline,
            child: _OnlineButton(
              online: false,
              busy: state.isTogglingOnline,
              onPressed: () => screen.controller.setOnline(true),
            ),
          ),
        ),
        SizedBox(height: 12.kp),
        KarryamReveal(
          index: 3,
          offset: const Offset(0, 20),
          child: _TodayTiles(
            insights: screen.todayInsights,
            loading: screen.todayEarningsLoading,
            onOpenTrips: screen.onOpenTrips,
            onOpenEarnings: screen.onOpenEarnings,
          ),
        ),
        if (screen.vehicle case final vehicle?) ...[
          SizedBox(height: 12.kp),
          KarryamReveal(
            index: 4,
            offset: const Offset(0, 20),
            child: _VehicleCard(
              vehicle: vehicle,
              onTap: screen.onOpenVehicle == null
                  ? screen.onOpenProfile
                  : () => screen.onOpenVehicle!(vehicle),
            ),
          ),
        ],
        SizedBox(height: 26.kp),
        Row(
          children: [
            Expanded(
              child: Text(
                'Recent trips',
                style: KarryamType.h3(tokens.textPrimary),
              ),
            ),
            if (screen.onOpenTrips != null)
              GestureDetector(
                onTap: screen.onOpenTrips,
                child: Text(
                  'See all',
                  style: KarryamType.size(
                    17,
                    weight: FontWeight.w600,
                    color: tokens.accent,
                  ),
                ),
              ),
          ],
        ),
        SizedBox(height: 14.kp),
        if (trips == null)
          Row(
            children: [
              for (var i = 0; i < 2; i++) ...[
                if (i > 0) SizedBox(width: 12.kp),
                Expanded(
                  child: KarryamShimmer(
                    child: KarryamSkeleton(
                      width: double.infinity,
                      height: 146.kp,
                      radius: 30.kp,
                    ),
                  ),
                ),
              ],
            ],
          )
        else if (trips.isEmpty)
          KarryamCard(
            padding: EdgeInsets.symmetric(horizontal: 22.kp, vertical: 20.kp),
            child: Text(
              'Your finished trips will show here.',
              style: KarryamType.size(17, color: tokens.textSecondary),
            ),
          )
        else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < 2; i++) ...[
                  if (i > 0) SizedBox(width: 12.kp),
                  Expanded(
                    child: i < trips.length
                        ? _RecentTripCard(
                            trip: trips[i],
                            onTap: screen.onOpenTrip == null
                                ? null
                                : () => screen.onOpenTrip!(trips[i]),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: tokens.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: ColoredBox(
        color: tokens.canvas,
        child: screen.onRefresh == null
            ? page
            : RefreshIndicator(
                color: tokens.accent,
                onRefresh: screen.onRefresh!,
                child: page,
              ),
      ),
    );
  }
}

String _count(int n) {
  final digits = '$n';
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Naira without the trailing ".00".
String _naira(num kobo) =>
    formatNaira(kobo.round()).replaceFirst(RegExp(r'\.00$'), '');

/// "Today, 4:15 PM", "Yesterday, 9:02 AM" or "12 Dec, 6:40 PM".
String _when(DateTime? at) {
  if (at == null) return '';
  final local = at.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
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
  final date = switch (today.difference(day).inDays) {
    0 => 'Today',
    1 => 'Yesterday',
    _ => '${local.day} ${months[local.month - 1]}',
  };
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  return '$date, $hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
}

/// A small map card showing where the driver is (offline home).
class _HereCard extends StatelessWidget {
  const _HereCard({required this.location, required this.issue, this.onFix});

  final DriverLocation? location;
  final LocationIssue issue;
  final VoidCallback? onFix;

  @override
  Widget build(BuildContext context) {
    final lost = issue != LocationIssue.none;
    return KarryamCard(
      height: 180,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // A live radar around the cab, placed by the map itself so it
          // stays centred on the car as it moves and turns.
          DriverMap(
            location: location,
            locationUnavailable: lost,
            beacon: !lost,
            beaconOverlay: const ReadyRadar(size: 220, ring: 96),
            beaconOverlaySize: 220.kp,
            padding: EdgeInsets.only(bottom: 40.kp),
          ),
          // Until the first fix the radar waits where the cab will appear
          // (70 px down: the card is 180 high with 40 of map padding).
          if (!lost)
            Positioned(
              left: 0,
              right: 0,
              top: (70 - 110).kp,
              child: ListenableBuilder(
                listenable: location ?? const AlwaysStoppedAnimation(0),
                builder: (context, _) => location?.position == null
                    ? const Center(child: ReadyRadar(size: 220, ring: 96))
                    : const SizedBox.shrink(),
              ),
            ),
          Positioned(
            left: 12.kp,
            right: 12.kp,
            bottom: 12.kp,
            child: lost && onFix != null
                ? _LocationBanner(issue: issue, onFix: onFix!, compact: true)
                : location == null
                ? const SizedBox.shrink()
                : _HereRow(location: location!),
          ),
        ],
      ),
    );
  }
}

/// The address pill and the recentre button.
class _HereRow extends StatelessWidget {
  const _HereRow({required this.location});

  final DriverLocation location;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return ListenableBuilder(
      listenable: location,
      builder: (context, _) {
        final at = location.position;
        final address =
            location.address ??
            (at == null
                ? 'Finding your location…'
                : '${at.latitude.toStringAsFixed(5)}, '
                      '${at.longitude.toStringAsFixed(5)}');
        return Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  label: 'Your location: $address',
                  excludeSemantics: true,
                  child: KarryamGlassBox(
                    height: 52,
                    radius: 26,
                    padding: EdgeInsets.only(left: 14.kp, right: 20.kp),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        KarryamDot(tokens.accent, size: 14, halo: 5),
                        SizedBox(width: 12.kp),
                        Flexible(
                          child: AnimatedSwitcher(
                            duration: KarryamMotion.of(
                              context,
                              KarryamMotion.standard,
                            ),
                            transitionBuilder: KarryamMotion.fadeThrough,
                            child: Text(
                              address,
                              key: ValueKey(address),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: KarryamType.size(
                                17,
                                weight: FontWeight.w600,
                                color: tokens.textPrimary,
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
            SizedBox(width: 10.kp),
            Tooltip(
              message: 'Show me on the map',
              child: KarryamGlassBox(
                circle: true,
                width: 52,
                height: 52,
                onTap: location.recenter,
                child: Center(
                  child: KarryamIcon(
                    KarryamIcons.locate,
                    size: 26.kp,
                    strokeWidth: 2.2,
                    color: tokens.accent,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Location is off or not allowed: say why it matters and fix it in one tap.
class _LocationBanner extends StatelessWidget {
  const _LocationBanner({
    required this.issue,
    required this.onFix,
    this.compact = false,
  });

  final LocationIssue issue;
  final VoidCallback onFix;

  /// Tighter, for the map card on the offline home.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final serviceOff = issue == LocationIssue.serviceOff;
    return KarryamGlassBox(
      radius: compact ? 22 : 30,
      padding: EdgeInsets.symmetric(
        horizontal: (compact ? 14 : 18).kp,
        vertical: (compact ? 12 : 16).kp,
      ),
      child: Row(
        children: [
          KarryamIcon(
            KarryamIcons.pin,
            size: 26.kp,
            color: KarryamColors.yellow,
          ),
          SizedBox(width: 14.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  serviceOff ? 'Location is off' : 'Location access needed',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KarryamType.size(
                    18,
                    weight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                SizedBox(height: 3.kp),
                Text(
                  'Turn it on to show your taxi on the map.',
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: KarryamType.size(15, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          SizedBox(width: 10.kp),
          KarryamPressable(
            child: Material(
              color: KarryamColors.yellow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22.kp),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  KarryamHaptics.tap();
                  onFix();
                },
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 18.kp,
                    vertical: 10.kp,
                  ),
                  child: Text(
                    switch (issue) {
                      LocationIssue.serviceOff => 'Turn on',
                      LocationIssue.permissionBlocked => 'Settings',
                      _ => 'Allow',
                    },
                    style: KarryamType.size(
                      17,
                      weight: FontWeight.w700,
                      color: tokens.onAccent,
                    ),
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

/// "You're online / offline" with the power tile.
class _StatusHeader extends StatelessWidget {
  const _StatusHeader({required this.online});

  final bool online;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return AnimatedSwitcher(
      duration: KarryamMotion.of(context, KarryamMotion.standard),
      transitionBuilder: KarryamMotion.fadeThrough,
      layoutBuilder: KarryamMotion.topLayout,
      child: Row(
        key: ValueKey(online),
        children: [
          KarryamIconTile(
            size: 60,
            radius: 18,
            child: KarryamIcon(
              KarryamIcons.power,
              size: 28.kp,
              strokeWidth: 2.2,
              color: online ? tokens.accent : tokens.textSecondary,
            ),
          ),
          SizedBox(width: 16.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        online ? 'You’re online' : 'You’re offline',
                        style: KarryamType.h3(tokens.textPrimary),
                      ),
                    ),
                    if (online) ...[
                      SizedBox(width: 10.kp),
                      KarryamTag(
                        'LIVE',
                        leading: KarryamPulseDot(color: tokens.accent),
                      ),
                    ],
                  ],
                ),
                SizedBox(height: 4.kp),
                Text(
                  online
                      ? 'Looking for requests near you.'
                      : 'Ready when you are.',
                  style: KarryamType.size(17, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Go online (filled) or go offline (outlined).
class _OnlineButton extends StatelessWidget {
  const _OnlineButton({
    required this.online,
    required this.busy,
    required this.onPressed,
  });

  final bool online;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final label = busy
        ? (online ? 'Going offline…' : 'Going online…')
        : (online ? 'Go offline' : 'Go online');
    return KarryamAction(
      label,
      kind: online ? KarryamButtonKind.outline : KarryamButtonKind.primary,
      icon: KarryamIcons.power,
      iconColor: online ? tokens.accent : null,
      busy: busy,
      onPressed: onPressed,
    );
  }
}

/// Trips, online time and earnings per hour today.
class _TodayTiles extends StatelessWidget {
  const _TodayTiles({
    required this.insights,
    required this.loading,
    this.onOpenTrips,
    this.onOpenEarnings,
  });

  final EarningsInsights? insights;
  final bool loading;
  final VoidCallback? onOpenTrips;
  final VoidCallback? onOpenEarnings;

  @override
  Widget build(BuildContext context) {
    final data = insights;
    final perHour = data?.earningsPerOnlineHourKobo;
    return KarryamTiles(loading: loading && data == null, [
      KarryamTileData(
        icon: KarryamIcons.car,
        value: data == null ? '—' : '${data.tripsCompleted}',
        label: 'Trips',
        onTap: onOpenTrips,
      ),
      KarryamTileData(
        icon: KarryamIcons.clock,
        value: data == null ? '—' : formatOnlineTime(data.onlineTimeSeconds),
        label: 'Online',
        onTap: onOpenEarnings,
      ),
      KarryamTileData(
        icon: KarryamIcons.bars,
        value: perHour == null ? '—' : _naira(perHour),
        label: 'Per hour',
        onTap: onOpenEarnings,
      ),
    ]);
  }
}

/// The driver's car with its plate and a photo peeking in from the right.
class _VehicleCard extends StatelessWidget {
  const _VehicleCard({required this.vehicle, this.onTap});

  final ProviderVehicle vehicle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final name = [
      vehicle.make,
      vehicle.model,
    ].where((p) => p.trim().isNotEmpty).join(' ');
    final details = [
      if (vehicle.color.trim().isNotEmpty) vehicle.color.trim(),
      if (vehicle.vehicleClass.trim().isNotEmpty)
        humanize(vehicle.vehicleClass),
      if (vehicle.seats > 0) '${vehicle.seats} seats',
    ].join(' · ');
    return KarryamCard(
      height: 116,
      onTap: onTap,
      child: Stack(
        children: [
          Positioned(
            right: -26.kp,
            bottom: -4.kp,
            width: 200.kp,
            height: 78.kp,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              // CSS: radial-gradient(ellipse 70% 70% at 55% 55%, #000 60%,
              // transparent 100%).
              shaderCallback: (rect) => RadialGradient(
                center: const Alignment(.1, .1),
                radius: .7,
                stops: const [.6, 1],
                colors: const [Colors.black, Colors.transparent],
                transform: _Stretch(rect.width / rect.height),
              ).createShader(rect),
              child: VehicleArt(photoUrl: vehicle.displayPhotoUrl),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 22.kp, vertical: 20.kp),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name.isEmpty ? humanize(vehicle.vehicleClass) : name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KarryamType.size(
                          22,
                          weight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    if (vehicle.plateNumber.trim().isNotEmpty) ...[
                      SizedBox(width: 12.kp),
                      KarryamPlate(vehicle.plateNumber),
                    ],
                  ],
                ),
                SizedBox(height: 10.kp),
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KarryamType.size(17, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One of the last two trips.
class _RecentTripCard extends StatelessWidget {
  const _RecentTripCard({required this.trip, this.onTap});

  final ProviderBooking trip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final cancelled =
        trip.status == BookingStatus.cancelled ||
        trip.status == BookingStatus.unmatched;
    return KarryamCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(horizontal: 18.kp, vertical: 16.kp),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: KarryamTag(
                    switch (trip.status) {
                      BookingStatus.completed => 'Completed',
                      BookingStatus.cancelled ||
                      BookingStatus.unmatched => 'Cancelled',
                      _ => 'In progress',
                    },
                    kind: cancelled
                        ? KarryamChipKind.red
                        : KarryamChipKind.mint,
                  ),
                ),
              ),
              KarryamIcon(
                trip.isParcel ? KarryamIcons.box : KarryamIcons.car,
                size: 22.kp,
                color: tokens.textSecondary,
              ),
            ],
          ),
          SizedBox(height: 22.kp),
          Text(
            trip.displayFareKobo > 0 ? _naira(trip.displayFareKobo) : '—',
            style: KarryamType.size(
              24,
              weight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          SizedBox(height: 4.kp),
          Text(
            _when(trip.createdAt),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KarryamType.size(16, color: tokens.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// Today's earnings in a frosted pill beside the avatar.
class _TodayPill extends StatelessWidget {
  const _TodayPill({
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
          ? 'Loading today’s earnings'
          : 'Today’s earnings ${amountKobo == null ? 'unavailable' : formatNaira(amountKobo!)}',
      excludeSemantics: true,
      child: KarryamGlassBox(
        radius: 20,
        onTap: onTap,
        padding: EdgeInsets.symmetric(horizontal: 18.kp, vertical: 8.kp),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Today',
              style: KarryamType.size(14, color: tokens.textSecondary),
            ),
            AnimatedSwitcher(
              duration: KarryamMotion.of(context, KarryamMotion.standard),
              transitionBuilder: KarryamMotion.fadeThrough,
              child: loading
                  ? Padding(
                      padding: EdgeInsets.symmetric(vertical: 6.kp),
                      child: KarryamShimmer(
                        child: KarryamSkeleton(
                          width: 90.kp,
                          height: 16.kp,
                          radius: 6,
                        ),
                      ),
                    )
                  : amountKobo == null
                  ? Text(
                      '—',
                      style: KarryamType.size(
                        23,
                        weight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    )
                  : KarryamCountUp(
                      value: amountKobo!,
                      format: _naira,
                      style: KarryamType.size(
                        23,
                        weight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The passenger-chat button over the map, with its unread dot.
class _ChatCircle extends StatelessWidget {
  const _ChatCircle({required this.hub});

  final ChatHub hub;

  @override
  Widget build(BuildContext context) => KarryamTopCircle(
    icon: KarryamIcons.chat,
    tooltip: 'Messages',
    badge: hub.unread > 0,
    onTap: () =>
        Navigator.push(context, chatRoute<void>(ChatListScreen(hub: hub))),
  );
}

/// A map behind everything: a header in the safe area at the top, cards
/// anchored to the bottom edge. Tells the map how much of it they cover.
class _MapStage extends StatefulWidget {
  const _MapStage({
    required this.header,
    required this.map,
    required this.controls,
    required this.background,
  });

  final Widget header;
  final Widget Function(EdgeInsets covered) map;
  final Widget controls;
  final Color background;

  @override
  State<_MapStage> createState() => _MapStageState();
}

class _MapStageState extends State<_MapStage> {
  double _header = 80;
  double _cards = 0;
  Timer? _settle;

  /// Cards animate between sizes; the map recentres once they settle rather
  /// than sliding about along the way.
  void _onCardsHeight(double height) {
    _settle?.cancel();
    if ((height - _cards).abs() < 1) return;
    if (_cards == 0 || KarryamMotion.reduced(context)) {
      setState(() => _cards = height);
      return;
    }
    _settle = Timer(const Duration(milliseconds: 350), () {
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
    final top = safe.top + math.min(_header, height * .42);
    final edge = 12.kp;
    // Always leave the cab a strip to sit in, however tall the cards get.
    final bottom = math.min(edge + _cards, height - top - 120);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          (tokens.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              ),
      child: ColoredBox(
        color: widget.background,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.map(EdgeInsets.only(top: top, bottom: math.max(0, bottom))),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: height * .16,
              child: const _MapFade(begin: Alignment.topCenter),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              height: height * .22,
              child: const _MapFade(begin: Alignment.bottomCenter),
            ),
            Positioned(
              top: safe.top,
              left: 0,
              right: 0,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height * .42),
                child: SingleChildScrollView(
                  child: _SizeReporter(
                    onHeight: (h) {
                      if (mounted && (_header - h).abs() > 1) {
                        setState(() => _header = h);
                      }
                    },
                    child: widget.header,
                  ),
                ),
              ),
            ),
            Positioned(
              left: edge,
              right: edge,
              bottom: edge,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height - top - edge),
                child: SingleChildScrollView(
                  reverse: true,
                  child: _SizeReporter(
                    onHeight: _onCardsHeight,
                    child: widget.controls,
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

/// The offer heading floating over the map: title, reference, waiting chip.
class _OfferHeading extends StatelessWidget {
  const _OfferHeading({required this.booking});

  final ProviderBooking booking;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          booking.isParcel ? 'New delivery' : 'New ride request',
          textAlign: TextAlign.center,
          style: KarryamType.h2(tokens.textPrimary).copyWith(fontSize: 30.kp),
        ),
        SizedBox(height: 8.kp),
        Text(
          '#${booking.shortId}',
          textAlign: TextAlign.center,
          style: KarryamType.size(19, color: tokens.textSecondary),
        ),
        SizedBox(height: 18.kp),
        KarryamGlassBox(
          radius: 11,
          padding: EdgeInsets.symmetric(horizontal: 16.kp, vertical: 9.kp),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KarryamPulseDot(color: KarryamColors.yellow, size: 10.kp),
              SizedBox(width: 8.kp),
              Text(
                'Waiting for your answer',
                style: KarryamType.size(
                  18,
                  weight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The offer sheet: offers scroll inside it; the first offer's slide and
/// decline stay pinned at the bottom.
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
    final first = offers.first;
    return KarryamFloatingSheet(
      padding: EdgeInsets.fromLTRB(16.kp, 12.kp, 16.kp, 22.kp),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .62,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final offer in offers)
                      KarryamReveal(
                        key: ValueKey(offer.id),
                        offset: const Offset(0, 40),
                        scale: .96,
                        child: Padding(
                          padding: EdgeInsets.only(
                            bottom: offer == offers.last ? 0 : 24.kp,
                          ),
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
            SizedBox(height: 16.kp),
            _OfferActions(
              busy: busy,
              onAccept: () => onAccept(first.id),
              onReject: () => onReject(first.id),
            ),
          ],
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
    final pickup = booking.pickup?.address ?? '';
    final dropoff = booking.dropoff?.address ?? '';
    final fare = booking.displayFareKobo > 0
        ? _naira(booking.displayFareKobo)
        : '—';
    final distance = booking.distanceKm == null
        ? null
        : '${booking.distanceKm!.toStringAsFixed(1)} km';
    final package = [
      if (booking.packageDesc.isNotEmpty) booking.packageDesc,
      if (booking.isFragile) 'Fragile',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showActions) ...[
          _OfferHeading(booking: booking),
          SizedBox(height: 16.kp),
        ],
        KarryamCard(
          padding: EdgeInsets.fromLTRB(22.kp, 22.kp, 22.kp, 18.kp),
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
                      style: KarryamType.size(
                        26,
                        weight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  SizedBox(width: 10.kp),
                  KarryamTag(
                    booking.isParcel ? 'Parcel' : 'Ride',
                    kind: KarryamChipKind.neutral,
                    leading: KarryamIcon(
                      booking.isParcel ? KarryamIcons.box : KarryamIcons.car,
                      size: 18.kp,
                      color: tokens.textPrimary,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 6.kp),
              Text(
                booking.isParcel ? 'Collect from' : 'Pickup',
                style: KarryamType.size(17, color: tokens.textSecondary),
              ),
              if (booking.isParcel && package.isNotEmpty)
                _NoteBubble(
                  icon: KarryamIcons.box,
                  iconColor: tokens.accentText,
                  text: package,
                ),
              if (booking.rideNotes.isNotEmpty)
                _NoteBubble(
                  icon: KarryamIcons.chat,
                  iconColor: tokens.textSecondary,
                  text: booking.rideNotes,
                ),
            ],
          ),
        ),
        SizedBox(height: 12.kp),
        KarryamDetails([
          ('Tariff', humanize(booking.vehicleClass)),
          ('Drop-off', dropoff.isEmpty ? 'Not recorded' : dropoff),
          (
            distance == null ? 'Fare' : 'Fare & distance',
            distance == null ? fare : '$fare · $distance',
          ),
          if (booking.durationMinutes != null)
            ('Trip time', '${booking.durationMinutes} min'),
        ]),
        if (showActions) ...[
          SizedBox(height: 16.kp),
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
        SizedBox(width: 10.kp),
        KarryamIconTile(
          size: 78,
          radius: 22,
          tooltip: 'Decline',
          onTap: busy ? null : onReject,
          child: KarryamIcon(
            KarryamIcons.x,
            size: 26.kp,
            strokeWidth: 2.4,
            color: tokens.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// A rider's note or the parcel description inside the offer.
class _NoteBubble extends StatelessWidget {
  const _NoteBubble({
    required this.icon,
    required this.iconColor,
    required this.text,
  });

  final KarryamIconData icon;
  final Color iconColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      width: double.infinity,
      margin: EdgeInsets.only(top: 16.kp),
      padding: EdgeInsets.symmetric(horizontal: 16.kp, vertical: 14.kp),
      decoration: BoxDecoration(
        color: tokens.dark
            ? Colors.white.withValues(alpha: .06)
            : tokens.glassFillStrong,
        borderRadius: BorderRadius.circular(16.kp),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KarryamIcon(icon, size: 22.kp, color: iconColor),
          SizedBox(width: 12.kp),
          Expanded(
            child: Text(
              text,
              style: KarryamType.size(18, color: tokens.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Stretches a radial gradient sideways about its centre, turning the
/// circle into the ellipse CSS draws for a wide box.
class _Stretch extends GradientTransform {
  const _Stretch(this.factor);
  final double factor;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    final cx = bounds.left + bounds.width * .55;
    return Matrix4.identity()
      ..translateByDouble(cx, 0, 0, 1)
      ..scaleByDouble(factor, 1, 1, 1)
      ..translateByDouble(-cx, 0, 0, 1);
  }
}
