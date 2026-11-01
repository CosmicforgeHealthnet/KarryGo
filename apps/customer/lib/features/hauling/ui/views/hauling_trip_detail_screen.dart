import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../trips/ui/trip_history_design.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../data/places_api.dart';
import '../../models/hauling_models.dart';
import '../../state/hauling_booking_controller.dart';
import '../hauling_flow_screen.dart';
import '../widgets/hauling_trip_sheet_widgets.dart' show formatHaulingFare;

/// Read-only details for a terminal booking (completed / cancelled / unmatched),
/// matching the Figma "Trip Detail" design: driver header, completed reference +
/// date, route card, fee, receiver/package info, proof of completion, and an
/// inline review section for completed trips. Finished trips can be re-ordered
/// with "Book again".
class HaulingTripDetailScreen extends StatefulWidget {
  const HaulingTripDetailScreen({
    super.key,
    required this.booking,
    required this.controller,
    required this.placesApi,
  });

  final HaulageBooking booking;
  final HaulingBookingController controller;
  final PlacesApi placesApi;

  @override
  State<HaulingTripDetailScreen> createState() =>
      _HaulingTripDetailScreenState();
}

class _HaulingTripDetailScreenState extends State<HaulingTripDetailScreen> {
  ProviderSnapshot? _provider;
  TruckSnapshot? _truck;

  // Review form state.
  int _rating = 0;
  final _reviewCtrl = TextEditingController();
  bool? _recommends;
  bool _submitting = false;
  String? _error;

  // The customer's existing review for this booking, loaded from the server
  // (or populated locally right after a successful submit). Whenever this is
  // non-null the review section renders read-only instead of a submittable
  // form — this is what actually prevents "review already given" from
  // reappearing, rather than relying on local-only submitted state.
  BookingReview? _existingReview;
  bool _reviewLoading = false;

  HaulageBooking get booking => widget.booking;

  bool get _canRebook =>
      booking.status == HaulingBookingStatus.completed ||
      booking.status == HaulingBookingStatus.cancelled ||
      booking.status == HaulingBookingStatus.unmatched;

  // A delivered trip can still be reviewed — the backend accepts a review for a
  // delivered or completed booking and promotes it to completed on submit.
  bool get _canReview =>
      booking.status == HaulingBookingStatus.completed ||
      booking.status == HaulingBookingStatus.delivered;

  @override
  void initState() {
    super.initState();
    _fetchProvider();
    _fetchReview();
    _fetchWaiting();
  }

  HaulingWaiting? _waiting;

  Future<void> _fetchWaiting() async {
    final token = widget.controller.accessTokenForWallet;
    if (token == null || booking.status == HaulingBookingStatus.unmatched) {
      return;
    }
    try {
      final w = await widget.controller.api.getWaiting(
        accessToken: token,
        bookingId: booking.id,
      );
      if (mounted) setState(() => _waiting = w);
    } catch (_) {}
  }

  @override
  void dispose() {
    _reviewCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchProvider() async {
    final token = widget.controller.accessTokenForWallet;
    final providerId = booking.providerId;
    if (token == null || providerId == null || providerId.isEmpty) return;
    final api = widget.controller.api;
    try {
      final p = await api.getBookingProvider(
        accessToken: token,
        bookingId: booking.id,
      );
      if (mounted && p != null) setState(() => _provider = p);
    } catch (_) {}
    final truckId = booking.truckId;
    if (truckId != null && truckId.isNotEmpty) {
      try {
        final t = await api.getBookingTruck(
          accessToken: token,
          bookingId: booking.id,
        );
        if (mounted && t != null) setState(() => _truck = t);
      } catch (_) {}
    }
  }

  Future<void> _fetchReview() async {
    if (!_canReview) return;
    final token = widget.controller.accessTokenForWallet;
    if (token == null) return;
    setState(() => _reviewLoading = true);
    try {
      final review = await widget.controller.api.getReviewForBooking(
        accessToken: token,
        bookingId: booking.id,
      );
      if (!mounted) return;
      setState(() {
        _reviewLoading = false;
        if (review != null) {
          _existingReview = review;
          _rating = review.rating;
          _reviewCtrl.text = review.reviewText;
          _recommends = review.recommendsDriver;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _reviewLoading = false);
    }
  }

  void _bookAgain() {
    widget.controller.rebookFrom(booking);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => HaulingFlowScreen(
          controller: widget.controller,
          placesApi: widget.placesApi,
        ),
      ),
    );
  }

  Future<void> _submitReview() async {
    if (_rating <= 0) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final review = await widget.controller.submitReviewForBooking(
        bookingId: booking.id,
        rating: _rating,
        reviewText: _reviewCtrl.text.trim(),
        recommendsDriver: _recommends,
      );
      if (mounted) {
        setState(() {
          _submitting = false;
          _existingReview = review;
        });
        showJourneyToast(context, 'Your review has been saved.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: customerColor(
      context,
      journeyPaper,
      role: CustomerColorRole.surface,
    ),
    appBar: customerAppBar(context, 'Truck trip details'),
    bottomNavigationBar: _canRebook
        ? SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
              child: JourneyButton(label: 'Book again', onPressed: _bookAgain),
            ),
          )
        : null,
    body: ListView(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
      children: [
        TripReceiptHeader(
          service: 'Truck delivery',
          kind: 'truck',
          status: booking.status.name,
          statusLabel: booking.status.displayLabel,
          fare: booking.displayFareKobo,
          reference: booking.id,
          date: booking.completedAt ?? booking.scheduledAt ?? booking.createdAt,
        ),
        JourneyRoute(
          pickup: booking.pickupAddress,
          dropoff: booking.dropoffAddress,
        ),
        const SizedBox(height: 22),
        if ((_waiting?.totalFeeKobo ?? 0) > 0) ...[
          JourneyCard(
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _waitingLabel(_waiting!.feeStatus),
                    style: customerTextStyle(context, journeyBody),
                  ),
                ),
                Text(
                  formatHaulingFare(_waiting!.totalFeeKobo),
                  style: customerTextStyle(context, journeyTitle),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
        ],
        if (_provider != null) ...[
          JourneyCard(
            child: Row(
              children: [
                const CustomerIcon(CustomerSymbol.person, size: 27),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your driver',
                        style: customerTextStyle(context, journeyBody),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        _provider!.displayName,
                        style: customerTextStyle(
                          context,
                          journeyTitle,
                        ).copyWith(fontSize: 20),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
        ],
        if (booking.receiverName.isNotEmpty || booking.receiverPhone.isNotEmpty)
          JourneyCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Receiver',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: customerColor(
                      context,
                      journeyInk,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  booking.receiverName,
                  style: customerTextStyle(context, journeyBody).copyWith(
                    color: customerColor(
                      context,
                      journeyInk,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
                if (booking.receiverPhone.isNotEmpty)
                  Text(
                    booking.receiverPhone,
                    style: customerTextStyle(context, journeyBody),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 22),
        JourneyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Package details',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                booking.cargoDescription.isEmpty
                    ? 'No additional description'
                    : booking.cargoDescription,
                style: customerTextStyle(context, journeyBody),
              ),
              if (booking.cargoWeightKg > 0) ...[
                const SizedBox(height: 8),
                Text(
                  'Load: ${booking.cargoWeightKg} kg',
                  style: customerTextStyle(context, journeyBody),
                ),
              ],
              if (booking.requiresHelpers) ...[
                const SizedBox(height: 8),
                Text(
                  'Loaders: ${booking.helperCount}',
                  style: customerTextStyle(context, journeyBody),
                ),
              ],
              if (booking.packageContent.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  booking.packageContent,
                  style: customerTextStyle(context, journeyBody),
                ),
              ],
              if (booking.packageSize.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Size: ${booking.packageSize}',
                  style: customerTextStyle(context, journeyBody),
                ),
              ],
              if (booking.isFragile) ...[
                const SizedBox(height: 8),
                Text(
                  'Fragile - handle with care',
                  style: customerTextStyle(context, journeyBody),
                ),
              ],
            ],
          ),
        ),
        if (_truck != null) ...[
          const SizedBox(height: 20),
          JourneyCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Vehicle',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: customerColor(
                      context,
                      journeyInk,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  [
                    _truck!.make,
                    _truck!.model,
                    _truck!.color,
                  ].where((s) => s.isNotEmpty).join(' '),
                  style: customerTextStyle(context, journeyBody),
                ),
                if (_truck!.plateNumber.isNotEmpty)
                  Text(
                    _truck!.plateNumber,
                    style: customerTextStyle(context, journeyBody).copyWith(
                      color: customerColor(
                        context,
                        journeyInk,
                        role: CustomerColorRole.foreground,
                      ),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (booking.cancelReason?.isNotEmpty ?? false) ...[
          const SizedBox(height: 20),
          JourneyNotice(
            booking.cancelReason!,
            title: 'Cancellation details',
            tone: JourneyTone.warning,
          ),
        ],
        if (_canReview) ...[
          const SizedBox(height: 26),
          if (_reviewLoading)
            const LinearProgressIndicator()
          else ...[
            TripReviewFields(
              rating: _rating,
              reviewController: _reviewCtrl,
              recommends: _recommends,
              readOnly: _existingReview != null,
              rider: false,
              onRate: _existingReview != null
                  ? null
                  : (v) => setState(() => _rating = v),
              onRecommend: _existingReview != null
                  ? null
                  : (v) => setState(() => _recommends = v),
              error: _error,
            ),
            if (_existingReview == null) ...[
              const SizedBox(height: 16),
              JourneyButton(
                label: 'Send review',
                busy: _submitting,
                onPressed: _rating > 0 && !_submitting ? _submitReview : null,
              ),
            ],
          ],
        ],
      ],
    ),
  );
}

String _waitingLabel(String status) => switch (status) {
  'PAID' => 'Waiting fee (paid from wallet):',
  'OWED' => 'Waiting fee (owed):',
  'CASH' => 'Waiting fee (paid in cash):',
  _ => 'Waiting fee:',
};
