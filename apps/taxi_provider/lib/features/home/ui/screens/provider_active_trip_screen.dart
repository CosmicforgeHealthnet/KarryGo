import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:karryam_chat/karryam_chat.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/format/money_format.dart';
import '../../../../core/location/driver_location.dart';
import '../../../../core/motion/karryam_motion.dart';
import '../../../../core/theme/karryam_theme.dart';
import '../../../../core/widgets/driver_code_sheet.dart';
import '../../../../core/widgets/driver_map.dart';
import '../../../../core/widgets/karryam_icons.dart';
import '../../../../core/widgets/karryam_kit.dart';
import '../../../../core/widgets/karryam_ui.dart' show humanize;
import '../../../../core/widgets/trip_action_sheet.dart';
import '../../models/provider_booking.dart';
import '../../state/provider_home_controller.dart';
import '../widgets/provider_widgets.dart';

/// The committed ride, from accept through to complete.
///
/// Each stage gets its own floating sheet with only what that moment needs,
/// and the one next action at the bottom. The two handovers are scans, not
/// typing: the customer's app renders the code as a QR precisely so the
/// driver never has to read six digits aloud at the kerb. Manual entry stays
/// available in the same sheet as a fallback.
class ProviderActiveTripScreen extends StatefulWidget {
  const ProviderActiveTripScreen({
    super.key,
    required this.controller,
    required this.booking,
    this.onSos,
    this.location,
  });

  final ProviderHomeController controller;
  final ProviderBooking booking;

  /// Opens the emergency options; the SOS button is hidden when null.
  final Future<void> Function()? onSos;

  /// The driver's own position, for the map and trip progress.
  final DriverLocation? location;

  @override
  State<ProviderActiveTripScreen> createState() =>
      _ProviderActiveTripScreenState();
}

enum _TripOverlay { cancel, sos, code }

class _ProviderActiveTripScreenState extends State<ProviderActiveTripScreen> {
  ProviderBooking get booking => widget.booking;
  ProviderHomeController get controller => widget.controller;
  _TripOverlay? _overlay;
  final _sheetKey = GlobalKey();
  double _sheetHeight = 0;

  Future<void> _showSos() async {
    setState(() => _overlay = _TripOverlay.sos);
    try {
      await widget.onSos!();
    } finally {
      if (mounted) setState(() => _overlay = null);
    }
  }

  Future<void> _scanAndVerify(
    BuildContext context, {
    required bool delivery,
  }) async {
    setState(() => _overlay = _TripOverlay.code);
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.transparent,
      builder: (_) => DriverCodeSheet(
        title: delivery ? 'Scan the delivery code' : 'Scan the pickup code',
        subtitle: delivery
            ? 'Ask the person receiving the package to show their code.'
            : booking.isParcel
            ? 'Ask the sender to show their code before you take the package.'
            : 'Ask your passenger to show their code before you set off.',
      ),
    );
    if (mounted) setState(() => _overlay = null);
    if (code == null || code.isEmpty) return;

    final ok = delivery
        ? await controller.verifyDelivery(code)
        : await controller.verifyPickup(code);
    if (!ok || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(delivery ? 'Delivery confirmed.' : 'Pickup confirmed.'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _complete(BuildContext context) async {
    final navigator = Navigator.of(context);
    final finished = booking;
    final passenger = _counterpart(context)?.counterpartName;
    final success = await controller.completeTrip();
    if (!success ||
        !navigator.mounted ||
        controller.state.activeBooking != null) {
      return;
    }
    await navigator.push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) =>
            TripCompletePage(booking: finished, passengerName: passenger),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final tripId = booking.id;
    setState(() => _overlay = _TripOverlay.cancel);
    try {
      final confirmed = await showTripActionSheet<bool>(
        context,
        (sheetContext) => TripActionSheet(
          icon: KarryamIcons.alert,
          iconColor: KarryamDesignTokens.of(sheetContext).warning,
          title: 'Cancel this trip?',
          description:
              '${_counterpart(context)?.counterpartName.trim().split(' ').first ?? 'The customer'} '
              'will be told, and it counts against your cancellation rate.',
          action: 'Yes, cancel',
          onAction: () => Navigator.of(sheetContext).pop(true),
          secondary: KarryamAction(
            'Keep the trip',
            kind: KarryamButtonKind.soft,
            onPressed: () => Navigator.of(sheetContext).pop(false),
          ),
        ),
      );
      if (!mounted || confirmed != true) return;
      // The booking can change while the confirmation is on screen.
      final current = controller.state.activeBooking;
      if (current?.id == tripId &&
          current?.status != BookingStatus.inProgress) {
        await controller.cancelTrip();
      }
    } finally {
      if (mounted) setState(() => _overlay = null);
    }
  }

  /// The single next action for the current status. Returning a disabled
  /// placeholder for an unexpected status is deliberate: re-firing the first
  /// step would be worse than a driver waiting a beat for the poll.
  ({String label, VoidCallback? onTap, KarryamIconData? icon}) _action(
    BuildContext context,
  ) {
    switch (booking.status) {
      case BookingStatus.accepted:
        return (
          label: 'Start driving to pickup',
          onTap: controller.markEnRoutePickup,
          icon: null,
        );
      case BookingStatus.enRoutePickup:
        return (
          label: 'I’ve arrived',
          onTap: controller.markArrived,
          icon: null,
        );
      case BookingStatus.arrivedAtPickup:
        if (booking.awaitingPickupVerification) {
          return (
            label: booking.isParcel
                ? 'Scan sender code'
                : 'Scan passenger code',
            onTap: () => _scanAndVerify(context, delivery: false),
            icon: KarryamIcons.scan,
          );
        }
        return (label: 'Start trip', onTap: controller.startTrip, icon: null);
      case BookingStatus.inProgress:
        if (booking.awaitingDeliveryVerification) {
          return (
            label: 'Scan receiver code',
            onTap: () => _scanAndVerify(context, delivery: true),
            icon: KarryamIcons.scan,
          );
        }
        return (
          label: booking.isParcel ? 'Complete delivery' : 'End trip',
          onTap: () => _complete(context),
          icon: null,
        );
      default:
        return (label: 'Updating trip...', onTap: null, icon: null);
    }
  }

  Future<void> _navigate(BuildContext context) async {
    final stop = booking.status == BookingStatus.inProgress
        ? booking.dropoff
        : booking.pickup;
    if (stop == null) return;
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${stop.lat},${stop.lng}',
      'travelmode': 'driving',
    });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open navigation. Try again.')),
      );
    }
  }

  /// The open chat with the customer for this trip, when the chat service
  /// knows it.
  ChatThread? _counterpart(BuildContext context) {
    final threads = [
      for (final t
          in ChatHubScope.maybeOf(context)?.inbox?.threads ??
              const <ChatThread>[])
        if (t.open) t,
    ];
    for (final t in threads) {
      if (t.reference == booking.id) return t;
    }
    for (final t in threads) {
      if (t.kind == 'CUSTOMER_DRIVER' || t.kind == 'CUSTOMER_RIDER') return t;
    }
    return null;
  }

  /// The parcel hand-over has its own full page once the receiver's code is
  /// verified.
  bool get _receiverConfirmed =>
      booking.isParcel &&
      booking.status == BookingStatus.inProgress &&
      booking.deliveryVerification == DeliveryVerification.verified;

  void _measureSheet() {
    final box = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final h = box.size.height;
    if ((h - _sheetHeight).abs() > 1) setState(() => _sheetHeight = h);
  }

  @override
  Widget build(BuildContext context) {
    final state = controller.state;
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final duration = KarryamMotion.of(context, KarryamMotion.standard);
    final overlayVisible = _overlay != null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureSheet());

    if (_receiverConfirmed) {
      return _ReceiverConfirmed(
        booking: booking,
        location: widget.location,
        busy: state.isActionLoading,
        error: state.error,
        onDismissError: controller.clearError,
        onComplete: () => _complete(context),
      );
    }

    final sheetPadding = _sheetHeight == 0
        ? size.height * .5
        : _sheetHeight + 12.kp;
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Stack(
        children: [
          Positioned.fill(
            child: DriverMap(
              booking: booking,
              online: true,
              location: widget.location,
              showStopLabel: _overlay != _TripOverlay.sos,
              padding: EdgeInsets.only(
                top: safe.top + 100.kp,
                bottom: _overlay == _TripOverlay.code
                    ? size.height - math.min(330.kp, size.height * .28)
                    : overlayVisible
                    ? size.height * .42
                    : sheetPadding,
              ),
            ),
          ),
          Positioned(
            top: safe.top + 20.kp,
            left: 24.kp,
            right: 24.kp,
            child: AnimatedSwitcher(
              duration: duration,
              transitionBuilder: KarryamMotion.fadeThrough,
              child:
                  _overlay == _TripOverlay.sos || _overlay == _TripOverlay.code
                  ? const SizedBox.shrink()
                  : _TopBar(
                      key: ValueKey(_overlay),
                      booking: booking,
                      compact: _overlay == _TripOverlay.cancel,
                      onNavigate: () => _navigate(context),
                      onSos: widget.onSos == null ? null : _showSos,
                    ),
            ),
          ),
          Positioned(
            left: 12.kp,
            right: 12.kp,
            bottom: 12.kp + safe.bottom * .5,
            child: IgnorePointer(
              ignoring: overlayVisible,
              child: AnimatedSlide(
                duration: duration,
                curve: KarryamMotion.enter,
                offset: overlayVisible ? const Offset(0, 1.2) : Offset.zero,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: size.height - safe.top - 110.kp,
                  ),
                  child: KarryamFloatingSheet(
                    key: _sheetKey,
                    padding: EdgeInsets.fromLTRB(24.kp, 16.kp, 24.kp, 24.kp),
                    child: Flexible(
                      child: SingleChildScrollView(
                        child: AnimatedSize(
                          duration: duration,
                          curve: KarryamMotion.enter,
                          alignment: Alignment.topCenter,
                          child: AnimatedSwitcher(
                            duration: KarryamMotion.of(
                              context,
                              KarryamMotion.emphasis,
                            ),
                            transitionBuilder: KarryamMotion.fadeThrough,
                            layoutBuilder: KarryamMotion.topLayout,
                            child: KeyedSubtree(
                              key: ValueKey(
                                '${booking.status}-'
                                '${booking.pickupVerification}-'
                                '${booking.deliveryVerification}',
                              ),
                              child: _stage(context, state),
                            ),
                          ),
                        ),
                      ),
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

  Widget _stage(BuildContext context, ProviderHomeState state) {
    final tokens = KarryamDesignTokens.of(context);
    final action = _action(context);
    // Cancelling is refused server-side once a passenger is aboard, so the
    // option disappears rather than being offered and then rejected.
    final canCancel = booking.status != BookingStatus.inProgress;
    final pickup = booking.pickup?.address ?? '';
    final dropoff = booking.dropoff?.address ?? '';
    final fare = booking.displayFareKobo > 0
        ? _naira(booking.displayFareKobo)
        : '--';
    final km = booking.distanceKm == null
        ? null
        : '${booking.distanceKm!.toStringAsFixed(1)} km';
    final tariff = humanize(booking.vehicleClass);
    final thread = _counterpart(context);
    final role = booking.isParcel ? 'Sender' : 'Passenger';

    Widget person({double top = 20}) => thread == null
        ? const SizedBox.shrink()
        : Padding(
            padding: EdgeInsets.only(top: top.kp),
            child: _CounterpartRow(thread: thread, role: role),
          );

    final footer = <Widget>[
      if (state.error != null) ...[
        SizedBox(height: 14.kp),
        InlineBanner(message: state.error!, onDismiss: controller.clearError),
      ],
      SizedBox(height: 16.kp),
      KarryamAction(
        action.label,
        icon: action.icon,
        busy: state.isActionLoading,
        onPressed: state.isActionLoading ? null : action.onTap,
      ),
      if (canCancel) ...[
        SizedBox(height: 6.kp),
        KarryamAction(
          'Cancel trip',
          kind: KarryamButtonKind.text,
          onPressed: state.isActionLoading
              ? null
              : () => _confirmCancel(context),
        ),
      ],
    ];

    final List<Widget> body;
    switch (booking.status) {
      case BookingStatus.accepted:
        body = [
          Text('Trip accepted', style: KarryamType.h2(tokens.textPrimary)),
          SizedBox(height: 4.kp),
          _Sub(
            booking.isParcel
                ? 'Head to the sender to collect the package.'
                : 'Head to your passenger.',
          ),
          SizedBox(height: 18.kp),
          KarryamRoute(from: _orDash(pickup), to: _orDash(dropoff)),
          Container(
            height: 1,
            margin: EdgeInsets.fromLTRB(0, 18.kp, 0, 14.kp),
            color: tokens.border,
          ),
          _DetailLine(
            [
              tariff,
              ?km,
              if (booking.durationMinutes != null)
                '${booking.durationMinutes} min',
            ].join(' · '),
            fare,
            valueSize: 22,
          ),
          person(),
        ];
      case BookingStatus.enRoutePickup:
        body = [
          Text('Heading to pickup', style: KarryamType.h2(tokens.textPrimary)),
          SizedBox(height: 14.kp),
          Row(
            children: [
              KarryamIcon(KarryamIcons.pin, size: 24.kp, color: tokens.accent),
              SizedBox(width: 12.kp),
              Expanded(
                child: Text(
                  _orDash(pickup),
                  style: KarryamType.size(
                    20,
                    weight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (booking.rideNotes.isNotEmpty) ...[
            SizedBox(height: 16.kp),
            _NoteRow(booking.rideNotes),
          ],
          person(),
        ];
      case BookingStatus.arrivedAtPickup
          when booking.awaitingPickupVerification:
        body = [
          Row(
            children: [
              Expanded(
                child: Text(
                  _orDash(pickup),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KarryamType.size(17, color: tokens.textSecondary),
                ),
              ),
              SizedBox(width: 12.kp),
              const KarryamTag('At pickup'),
            ],
          ),
          SizedBox(height: 12.kp),
          Text(
            'Confirm before you set off',
            style: KarryamType.h2(tokens.textPrimary),
          ),
          SizedBox(height: 6.kp),
          _Sub(
            booking.isParcel
                ? 'Scan the sender’s code to confirm you have the parcel.'
                : 'Scan the code on their screen to unlock the trip.',
            height: 1.45,
          ),
          if (booking.isParcel) ...[
            SizedBox(height: 16.kp),
            _ParcelCard(booking: booking),
            if (booking.receiverName.trim().isNotEmpty) ...[
              SizedBox(height: 10.kp),
              _ReceiverCard(name: booking.receiverName),
            ],
          ] else ...[
            Container(
              height: 1,
              margin: EdgeInsets.symmetric(vertical: 18.kp),
              color: tokens.border,
            ),
            if (thread != null) _CounterpartRow(thread: thread, role: role),
            if (booking.rideNotes.isNotEmpty) ...[
              SizedBox(height: thread == null ? 0 : 14.kp),
              _NoteRow(booking.rideNotes),
            ],
          ],
        ];
      case BookingStatus.arrivedAtPickup:
        body = booking.isParcel
            ? [
                Text(
                  'Ready to start',
                  style: KarryamType.h2(tokens.textPrimary),
                ),
                SizedBox(height: 4.kp),
                const _Sub('You can set off now.'),
                SizedBox(height: 16.kp),
                KarryamCard(
                  padding: EdgeInsets.symmetric(
                    horizontal: 20.kp,
                    vertical: 18.kp,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _ParcelLine(booking: booking),
                      SizedBox(height: 16.kp),
                      KarryamRoute(from: _orDash(pickup), to: _orDash(dropoff)),
                      Container(
                        height: 1,
                        margin: EdgeInsets.fromLTRB(0, 16.kp, 0, 12.kp),
                        color: tokens.border,
                      ),
                      _DetailLine(
                        km == null ? 'Fare' : 'Fare & distance',
                        [fare, ?km].join(' · '),
                        valueSize: 20,
                      ),
                    ],
                  ),
                ),
              ]
            : [
                Align(
                  alignment: Alignment.centerLeft,
                  child: KarryamTag(
                    'Pickup confirmed',
                    leading: KarryamIcon(
                      KarryamIcons.check,
                      size: 18.kp,
                      strokeWidth: 2.6,
                      color: tokens.accentText,
                    ),
                  ),
                ),
                SizedBox(height: 14.kp),
                Text(
                  'Ready to start',
                  style: KarryamType.h2(tokens.textPrimary),
                ),
                SizedBox(height: 4.kp),
                const _Sub('You can set off now.'),
                SizedBox(height: 16.kp),
                KarryamCard(
                  padding: EdgeInsets.symmetric(
                    horizontal: 20.kp,
                    vertical: 18.kp,
                  ),
                  child: KarryamRoute(
                    from: _orDash(pickup),
                    to: _orDash(dropoff),
                  ),
                ),
                SizedBox(height: 12.kp),
                KarryamTiles([
                  KarryamTileData(icon: KarryamIcons.car, value: tariff),
                  KarryamTileData(icon: KarryamIcons.coins, value: fare),
                  KarryamTileData(icon: KarryamIcons.route, value: km ?? '--'),
                ]),
                person(top: 16),
              ];
      case BookingStatus.inProgress when booking.awaitingDeliveryVerification:
        body = [
          Text(
            'Confirm the hand-over',
            style: KarryamType.h2(tokens.textPrimary),
          ),
          SizedBox(height: 6.kp),
          const _Sub(
            'Scan the receiver’s code to complete the delivery.',
            height: 1.45,
          ),
          SizedBox(height: 16.kp),
          _HandoverCard(booking: booking),
        ];
      case BookingStatus.inProgress:
        body = [
          Row(
            children: [
              Expanded(
                child: Text(
                  booking.isParcel ? 'Delivering' : 'Trip in progress',
                  style: KarryamType.h2(tokens.textPrimary),
                ),
              ),
              SizedBox(width: 12.kp),
              KarryamTag(booking.isParcel ? 'Delivering' : 'On trip'),
            ],
          ),
          SizedBox(height: 4.kp),
          _Sub(
            [
              booking.isParcel
                  ? 'Take the package to the drop-off.'
                  : 'Drive safely.',
              if (booking.durationMinutes != null)
                '${booking.durationMinutes} min to drop-off.',
            ].join(' '),
          ),
          SizedBox(height: 16.kp),
          KarryamTiles(labelTop: true, [
            KarryamTileData(value: tariff, label: 'Tariff'),
            KarryamTileData(value: fare, label: 'Fare'),
            KarryamTileData(value: km ?? '--', label: 'Trip'),
          ]),
          _TripProgressBar(booking: booking, location: widget.location),
          if (thread != null) _CounterpartRow(thread: thread, role: role),
          SizedBox(height: thread == null ? 0 : 14.kp),
          KarryamCard(
            padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 16.kp),
            child: KarryamRoute(
              from: _orDash(pickup),
              to: _orDash(dropoff),
              labels: const ('Pickup', 'Drop-off'),
            ),
          ),
        ];
      default:
        body = [
          Text('Trip', style: KarryamType.h2(tokens.textPrimary)),
          SizedBox(height: 4.kp),
          const _Sub('Updating your trip…'),
        ];
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 8.kp),
        ...body,
        ...footer,
      ],
    );
  }
}

String _orDash(String s) => s.trim().isEmpty ? '--' : s;

/// Naira without the trailing ".00".
String _naira(int kobo) => formatNaira(kobo).replaceFirst(RegExp(r'\.00$'), '');

/// The job type, the navigation button and SOS above the map.
class _TopBar extends StatelessWidget {
  const _TopBar({
    super.key,
    required this.booking,
    required this.compact,
    required this.onNavigate,
    required this.onSos,
  });

  final ProviderBooking booking;

  /// While a confirmation is open only the job chip shows.
  final bool compact;
  final VoidCallback onNavigate;
  final VoidCallback? onSos;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final parcel = booking.isParcel;
    final confirmed =
        parcel &&
        booking.status == BookingStatus.arrivedAtPickup &&
        !booking.awaitingPickupVerification;
    final delivering = parcel && booking.status == BookingStatus.inProgress;
    // A passenger aboard needs no reminder of what kind of job this is.
    final showChip =
        compact || parcel || booking.status != BookingStatus.inProgress;
    final (Widget icon, String label, Color color) = delivering
        ? (KarryamDot(tokens.accent), 'Delivering', tokens.accentText)
        : confirmed
        ? (
            KarryamIcon(
              KarryamIcons.check,
              size: 22.kp,
              strokeWidth: 2.6,
              color: tokens.accent,
            ),
            'Pickup confirmed',
            tokens.textPrimary,
          )
        : parcel
        ? (
            KarryamIcon(
              KarryamIcons.box,
              size: 22.kp,
              color: tokens.accentText,
            ),
            'Parcel delivery',
            tokens.textPrimary,
          )
        : (
            KarryamIcon(
              KarryamIcons.user,
              size: 22.kp,
              color: tokens.textPrimary,
            ),
            'Passenger ride',
            tokens.textPrimary,
          );
    if (compact) {
      // While a confirmation is open, only where the trip stands.
      final stage = switch (booking.status) {
        BookingStatus.accepted => 'Trip accepted',
        BookingStatus.enRoutePickup => 'Heading to pickup',
        BookingStatus.arrivedAtPickup => 'At pickup',
        BookingStatus.inProgress => parcel ? 'Delivering' : 'On trip',
        _ => 'Trip',
      };
      return Center(
        child: KarryamGlassBox(
          height: 56,
          radius: 28,
          padding: EdgeInsets.symmetric(horizontal: 20.kp),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KarryamIcon(
                parcel ? KarryamIcons.box : KarryamIcons.car,
                size: 22.kp,
                color: tokens.accent,
              ),
              SizedBox(width: 8.kp),
              Text(
                stage,
                style: KarryamType.size(19, color: tokens.textPrimary),
              ),
            ],
          ),
        ),
      );
    }
    final chip = KarryamGlassBox(
      height: 56,
      radius: 28,
      padding: EdgeInsets.symmetric(horizontal: 18.kp),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          SizedBox(width: 8.kp),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KarryamType.size(
                17,
                weight: FontWeight.w500,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: showChip ? chip : const SizedBox.shrink(),
          ),
        ),
        if (!compact) ...[
          KarryamTopCircle(
            icon: KarryamIcons.nav,
            tooltip: booking.status == BookingStatus.inProgress
                ? 'Navigate to destination'
                : 'Navigate to pickup',
            onTap: onNavigate,
          ),
          if (onSos != null) ...[
            SizedBox(width: 12.kp),
            Tooltip(
              message: 'Emergency options',
              child: KarryamSosButton(onTap: onSos),
            ),
          ],
        ],
      ],
    );
  }
}

class _Sub extends StatelessWidget {
  const _Sub(this.text, {this.height});

  final String text;
  final double? height;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: KarryamType.size(
      18,
      height: height,
      color: KarryamDesignTokens.of(context).textSecondary,
    ),
  );
}

/// A label on the left, its value on the right.
class _DetailLine extends StatelessWidget {
  const _DetailLine(this.label, this.value, {this.valueSize = 18});

  final String label;
  final String value;

  /// Board pixels.
  final double valueSize;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            label,
            style: KarryamType.size(18, color: tokens.textSecondary),
          ),
        ),
        SizedBox(width: 12.kp),
        Text(
          value,
          textAlign: TextAlign.right,
          style: KarryamType.size(
            valueSize,
            weight: FontWeight.w500,
            color: tokens.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// The customer's note to the driver.
class _NoteRow extends StatelessWidget {
  const _NoteRow(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 16.kp, vertical: 14.kp),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(16.kp),
      ),
      child: Row(
        children: [
          KarryamIcon(
            KarryamIcons.chat,
            size: 22.kp,
            color: tokens.textSecondary,
          ),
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

/// The customer, with Message and Call. Chats and calls stay inside Karryam,
/// so no phone number is ever shown.
class _CounterpartRow extends StatelessWidget {
  const _CounterpartRow({required this.thread, required this.role});

  final ChatThread thread;
  final String role;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final hub = ChatHubScope.maybeOf(context);
    final unread = hub?.inbox?.unread[thread.conversationId] ?? 0;
    final calls = hub?.calls;
    return KarryamPersonRow(
      name: thread.counterpartName,
      subtitle: Text(role),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hub != null && thread.canMessage)
            Stack(
              clipBehavior: Clip.none,
              children: [
                KarryamIconTile(
                  tooltip: 'Message ${role.toLowerCase()}',
                  onTap: () => Navigator.push(
                    context,
                    chatRoute<void>(ChatRoomScreen(hub: hub, thread: thread)),
                  ),
                  child: KarryamIcon(
                    KarryamIcons.chat,
                    size: 26.kp,
                    color: tokens.textPrimary,
                  ),
                ),
                if (unread > 0)
                  Positioned(
                    top: 12.kp,
                    right: 12.kp,
                    child: IgnorePointer(
                      child: Container(
                        width: 11.kp,
                        height: 11.kp,
                        decoration: BoxDecoration(
                          color: tokens.danger,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: tokens.surfaceRaised,
                            width: 2.kp,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          if (thread.canCall && calls != null) ...[
            SizedBox(width: 10.kp),
            KarryamIconTile(
              tooltip: 'Call ${role.toLowerCase()}',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) =>
                      CallScreen.outgoing(calls: calls, thread: thread),
                ),
              ),
              child: KarryamIcon(
                KarryamIcons.phone,
                size: 26.kp,
                color: tokens.textPrimary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A photo of a parcel. Board size is the width; height is 80% of it.
class _ParcelThumb extends StatelessWidget {
  const _ParcelThumb({this.size = 96});

  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14.kp),
    child: Image.asset(
      'assets/art/box.png',
      width: size.kp,
      height: (size * .8).kp,
      fit: BoxFit.cover,
    ),
  );
}

String _parcelTitle(ProviderBooking b) {
  final what = b.packageDesc.trim();
  final size = b.packageSize.trim();
  if (what.isNotEmpty) return what;
  if (size.isNotEmpty) return '${humanize(size)} parcel';
  return 'Parcel';
}

class _ParcelCard extends StatelessWidget {
  const _ParcelCard({required this.booking});

  final ProviderBooking booking;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final note = [
      if (booking.packageSize.trim().isNotEmpty &&
          booking.packageDesc.trim().isNotEmpty)
        humanize(booking.packageSize),
      if (booking.isFragile) 'Handle with care · marked fragile',
    ].join(' · ');
    return KarryamCard(
      padding: EdgeInsets.all(16.kp),
      child: Row(
        children: [
          const _ParcelThumb(),
          SizedBox(width: 16.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _parcelTitle(booking),
                  style: KarryamType.size(
                    21,
                    weight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                if (note.isNotEmpty) ...[
                  SizedBox(height: 4.kp),
                  Text(
                    note,
                    style: KarryamType.size(
                      16,
                      height: 1.4,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReceiverCard extends StatelessWidget {
  const _ReceiverCard({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return KarryamCard(
      padding: EdgeInsets.symmetric(horizontal: 18.kp, vertical: 14.kp),
      child: Row(
        children: [
          KarryamIcon(
            KarryamIcons.user,
            size: 24.kp,
            color: tokens.textSecondary,
          ),
          SizedBox(width: 14.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Receiver',
                  style: KarryamType.size(15, color: tokens.textSecondary),
                ),
                SizedBox(height: 2.kp),
                Text(
                  name,
                  style: KarryamType.size(
                    19,
                    weight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Small box / Fragile · for Bola James" with a box icon.
class _ParcelLine extends StatelessWidget {
  const _ParcelLine({required this.booking});

  final ProviderBooking booking;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final sub = [
      if (booking.isFragile) 'Fragile',
      if (booking.receiverName.trim().isNotEmpty)
        'for ${booking.receiverName.trim()}',
    ].join(' · ');
    return Row(
      children: [
        KarryamIcon(KarryamIcons.box, size: 28.kp, color: tokens.accentText),
        SizedBox(width: 14.kp),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _parcelTitle(booking),
                style: KarryamType.size(
                  20,
                  weight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              if (sub.isNotEmpty)
                Text(
                  sub,
                  style: KarryamType.size(16, color: tokens.textSecondary),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<void> _callNumber(BuildContext context, String phone) async {
  final uri = Uri(scheme: 'tel', path: phone.replaceAll(' ', ''));
  try {
    if (await launchUrl(uri)) return;
  } catch (_) {}
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Could not start the call.')));
  }
}

/// Drop-off, receiver and parcel, before the receiver's code is scanned.
class _HandoverCard extends StatelessWidget {
  const _HandoverCard({required this.booking});

  final ProviderBooking booking;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final line = BorderSide(color: tokens.border);
    final receiver = booking.receiverName.trim();
    final phone = booking.receiverPhone.trim();
    return KarryamCard(
      padding: EdgeInsets.symmetric(horizontal: 18.kp, vertical: 4.kp),
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(vertical: 14.kp),
            child: Row(
              children: [
                KarryamIcon(
                  KarryamIcons.pin,
                  size: 26.kp,
                  color: tokens.accentText,
                ),
                SizedBox(width: 14.kp),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _orDash(booking.dropoff?.address ?? ''),
                        style: KarryamType.size(
                          20,
                          weight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      SizedBox(height: 2.kp),
                      Text(
                        'Drop-off',
                        style: KarryamType.size(
                          15,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (receiver.isNotEmpty)
            Container(
              decoration: BoxDecoration(border: Border(top: line)),
              padding: EdgeInsets.symmetric(vertical: 14.kp),
              child: KarryamPersonRow(
                name: receiver,
                subtitle: const Text('Receiver'),
                avatarSize: 52,
                trailing: phone.isEmpty
                    ? null
                    : KarryamIconTile(
                        size: 54,
                        tooltip: 'Call receiver',
                        onTap: () => _callNumber(context, phone),
                        child: KarryamIcon(
                          KarryamIcons.phone,
                          size: 24.kp,
                          color: tokens.textPrimary,
                        ),
                      ),
              ),
            ),
          Container(
            decoration: BoxDecoration(border: Border(top: line)),
            padding: EdgeInsets.symmetric(vertical: 14.kp),
            child: Row(
              children: [
                const _ParcelThumb(size: 64),
                SizedBox(width: 14.kp),
                Expanded(
                  child: Text(
                    [
                      _parcelTitle(booking),
                      if (booking.isFragile) 'Fragile',
                    ].join(' · '),
                    style: KarryamType.size(
                      19,
                      weight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// How far along the drop-off leg the driver is, from their live position.
/// Hidden until there is a position to measure from.
class _TripProgressBar extends StatelessWidget {
  const _TripProgressBar({required this.booking, required this.location});

  final ProviderBooking booking;
  final DriverLocation? location;

  @override
  Widget build(BuildContext context) {
    final loc = location;
    final from = booking.pickup;
    final to = booking.dropoff;
    if (loc == null || from == null || to == null) {
      return SizedBox(height: 18.kp);
    }
    return ListenableBuilder(
      listenable: loc,
      builder: (context, _) {
        final at = loc.position;
        if (at == null) return SizedBox(height: 18.kp);
        final total = _metres(
          LatLng(from.lat, from.lng),
          LatLng(to.lat, to.lng),
        );
        final left = _metres(at, LatLng(to.lat, to.lng));
        final value = total <= 0 ? 0.0 : (1 - left / total).clamp(0.0, 1.0);
        final tokens = KarryamDesignTokens.of(context);
        return Semantics(
          label: 'Trip ${(value * 100).round()} percent done',
          excludeSemantics: true,
          child: Container(
            height: 6.kp,
            margin: EdgeInsets.fromLTRB(0, 20.kp, 0, 18.kp),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(3.kp),
            ),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: value,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(3.kp),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

double _metres(LatLng a, LatLng b) {
  const r = 6371000.0;
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final h =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(a.latitude * math.pi / 180) *
          math.cos(b.latitude * math.pi / 180) *
          math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(h)));
}

/// The parcel is with its receiver: one last tap completes the delivery.
class _ReceiverConfirmed extends StatelessWidget {
  const _ReceiverConfirmed({
    required this.booking,
    required this.location,
    required this.busy,
    required this.error,
    required this.onDismissError,
    required this.onComplete,
  });

  final ProviderBooking booking;
  final DriverLocation? location;
  final bool busy;
  final String? error;
  final VoidCallback onDismissError;
  final VoidCallback onComplete;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final receiver = booking.receiverName.trim();
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 520.kp,
            child: Stack(
              fit: StackFit.expand,
              children: [
                DriverMap(
                  booking: booking,
                  online: true,
                  location: location,
                  beacon: false,
                  padding: EdgeInsets.only(top: safe.top, bottom: 120.kp),
                ),
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [.45, 1],
                        colors: [
                          tokens.canvas.withValues(alpha: 0),
                          tokens.canvas,
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned.fill(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                28.kp,
                366.kp + safe.top,
                28.kp,
                safe.bottom + 140.kp,
              ),
              children: [
                const Center(child: KarryamCheckCircle(size: 84)),
                SizedBox(height: 24.kp),
                Text(
                  'Receiver confirmed',
                  textAlign: TextAlign.center,
                  style: KarryamType.h2(tokens.textPrimary),
                ),
                SizedBox(height: 6.kp),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    KarryamIcon(
                      KarryamIcons.pin,
                      size: 20.kp,
                      color: tokens.accentText,
                    ),
                    SizedBox(width: 8.kp),
                    Flexible(
                      child: Text(
                        _orDash(booking.dropoff?.address ?? ''),
                        style: KarryamType.size(
                          18,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 24.kp),
                KarryamTiles([
                  KarryamTileData(
                    icon: KarryamIcons.coins,
                    value: booking.displayFareKobo > 0
                        ? _naira(booking.displayFareKobo)
                        : '--',
                    label: 'Fare',
                  ),
                  KarryamTileData(
                    icon: KarryamIcons.route,
                    value: booking.distanceKm == null
                        ? '--'
                        : '${booking.distanceKm!.toStringAsFixed(1)} km',
                    label: 'Trip',
                  ),
                  KarryamTileData(
                    icon: KarryamIcons.clock,
                    value: booking.durationMinutes == null
                        ? '--'
                        : '${booking.durationMinutes} min',
                    label: 'Time',
                  ),
                ]),
                if (receiver.isNotEmpty) ...[
                  SizedBox(height: 12.kp),
                  KarryamCard(
                    padding: EdgeInsets.symmetric(
                      horizontal: 18.kp,
                      vertical: 16.kp,
                    ),
                    child: KarryamPersonRow(
                      name: receiver,
                      subtitle: const Text('Receiver · code verified'),
                      avatarSize: 52,
                      trailing: Container(
                        width: 34.kp,
                        height: 34.kp,
                        decoration: BoxDecoration(
                          color: tokens.accent,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: KarryamIcon(
                          KarryamIcons.check,
                          size: 20.kp,
                          strokeWidth: 3,
                          color: tokens.onAccent,
                        ),
                      ),
                    ),
                  ),
                ],
                if (error != null) ...[
                  SizedBox(height: 12.kp),
                  InlineBanner(message: error!, onDismiss: onDismissError),
                ],
              ],
            ),
          ),
          Positioned(
            left: 28.kp,
            right: 28.kp,
            bottom: 40.kp + safe.bottom * .5,
            child: KarryamAction(
              'Complete delivery',
              busy: busy,
              onPressed: busy ? null : onComplete,
            ),
          ),
        ],
      ),
    );
  }
}

/// The money and the trip, celebrated, then straight back to work.
class TripCompletePage extends StatelessWidget {
  const TripCompletePage({
    super.key,
    required this.booking,
    this.passengerName,
  });

  final ProviderBooking booking;

  /// The passenger's name, when the chat service gave one.
  final String? passengerName;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final parcel = booking.isParcel;
    final who = parcel ? booking.receiverName.trim() : (passengerName ?? '');
    final rows = <(String, String)>[
      if (who.isNotEmpty) (parcel ? 'Receiver' : 'Passenger', who),
      if ((booking.dropoff?.address ?? '').trim().isNotEmpty)
        ('Drop-off', booking.dropoff!.address),
      if (booking.distanceKm != null || booking.durationMinutes != null)
        (
          'Distance · time',
          [
            if (booking.distanceKm != null)
              '${booking.distanceKm!.toStringAsFixed(1)} km',
            if (booking.durationMinutes != null)
              '${booking.durationMinutes} min',
          ].join(' · '),
        ),
    ];
    final art = parcel
        ? SizedBox(
            width: 220.kp,
            height: 180.kp,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => RadialGradient(
                      radius: .7,
                      stops: const [.6, 1],
                      colors: const [Colors.black, Colors.transparent],
                      transform: _Stretch(rect.width / rect.height),
                    ).createShader(rect),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(28.kp),
                      child: Image.asset(
                        'assets/art/box.png',
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: -6.kp,
                  bottom: -6.kp,
                  child: Container(
                    width: 70.kp,
                    height: 70.kp,
                    decoration: BoxDecoration(
                      color: tokens.accent,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(color: tokens.canvas, spreadRadius: 6.kp),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: KarryamIcon(
                      KarryamIcons.check,
                      size: 36.kp,
                      strokeWidth: 3,
                      color: tokens.onAccent,
                    ),
                  ),
                ),
              ],
            ),
          )
        : const KarryamCheckCircle();
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Stack(
        children: [
          // The map stays faintly behind the celebration.
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: .35,
                child: DriverMap(
                  booking: booking,
                  online: false,
                  beacon: false,
                  showStopLabel: false,
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [.3, .9],
                    colors: [tokens.canvas.withValues(alpha: 0), tokens.canvas],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 700.kp,
            child: IgnorePointer(
              child: _Confetti(center: Offset(242.kp, (parcel ? 236 : 256).kp)),
            ),
          ),
          Positioned.fill(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                28.kp,
                186.kp + safe.top,
                28.kp,
                safe.bottom + 140.kp,
              ),
              children: [
                KarryamReveal(child: Center(child: art)),
                SizedBox(height: 34.kp),
                KarryamReveal(
                  index: 2,
                  child: Text(
                    parcel ? 'Delivery complete' : 'Trip complete',
                    textAlign: TextAlign.center,
                    style: KarryamType.size(
                      32,
                      weight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                if (booking.displayFareKobo > 0) ...[
                  SizedBox(height: 12.kp),
                  KarryamReveal(
                    index: 3,
                    child: Center(
                      child: KarryamCountUp(
                        value: booking.displayFareKobo,
                        format: (k) => '+ ${_naira(k)}',
                        duration: const Duration(milliseconds: 1300),
                        style: KarryamType.size(
                          64,
                          weight: FontWeight.w700,
                          letterSpacing: -1,
                          color: tokens.accentText,
                        ),
                      ),
                    ),
                  ),
                ],
                SizedBox(height: 14.kp),
                KarryamReveal(
                  index: 4,
                  child: Text(
                    'Another connection made.\nReady for the next one?',
                    textAlign: TextAlign.center,
                    style: KarryamType.size(
                      20,
                      height: 1.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
                if (rows.isNotEmpty) ...[
                  SizedBox(height: (parcel ? 129 : 159).kp),
                  KarryamReveal(
                    index: 5,
                    child: KarryamCard(
                      padding: EdgeInsets.symmetric(
                        horizontal: 22.kp,
                        vertical: 6.kp,
                      ),
                      child: Column(
                        children: [
                          for (final (k, v) in rows)
                            Padding(
                              padding: EdgeInsets.symmetric(vertical: 11.kp),
                              child: _DetailLine(k, v),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Positioned(
            left: 28.kp,
            right: 28.kp,
            bottom: 40.kp + safe.bottom * .5,
            child: KarryamAction(
              'Back to Home',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}

/// Stretches a radial gradient into an ellipse that fills its box.
class _Stretch extends GradientTransform {
  const _Stretch(this.aspect);

  final double aspect;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    final c = bounds.center;
    return Matrix4.identity()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..scaleByDouble(
        aspect >= 1 ? aspect : 1,
        aspect >= 1 ? 1 : 1 / aspect,
        1,
        1,
      )
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
  }
}

/// Eight paper strips thrown out around the celebration, falling into place.
class _Confetti extends StatelessWidget {
  const _Confetti({required this.center});

  final Offset center;

  static const _pieces = [
    (-150.0, -90.0, 30.0),
    (150.0, -70.0, -30.0),
    (-120.0, 60.0, 60.0),
    (130.0, 80.0, -50.0),
    (-60.0, -150.0, 15.0),
    (70.0, -140.0, -20.0),
    (-170.0, 10.0, 80.0),
    (170.0, 0.0, -80.0),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final animate = !MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: animate ? 0 : 1, end: 1),
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeOutBack,
      builder: (context, t, _) => Stack(
        children: [
          for (final (i, (x, y, r)) in _pieces.indexed)
            Positioned(
              left: center.dx + x.kp * t,
              top: center.dy + y.kp * t,
              child: Opacity(
                opacity: (.9 * t).clamp(0.0, 1.0),
                child: Transform.rotate(
                  angle: r * math.pi / 180,
                  child: Container(
                    width: (i.isOdd ? 14 : 10).kp,
                    height: 5.kp,
                    decoration: BoxDecoration(
                      color: i % 3 == 0 ? Colors.white : tokens.accent,
                      borderRadius: BorderRadius.circular(3.kp),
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
