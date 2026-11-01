import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../trips/ui/trip_history_design.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../../hauling/data/places_api.dart';
import '../../models/dispatch_models.dart';
import '../../state/dispatch_booking_controller.dart';
import '../dispatch_flow_screen.dart';

/// Read-only details for a terminal dispatch delivery (completed / cancelled /
/// unmatched): rider header, reference + date, route card, fee, receiver and
/// package info, and an inline review section for delivered/completed
/// deliveries. Finished deliveries can be re-ordered with "Book again".
class DispatchTripDetailScreen extends StatefulWidget {
  const DispatchTripDetailScreen({
    super.key,
    required this.booking,
    required this.controller,
    required this.placesApi,
  });

  final DispatchBooking booking;
  final DispatchBookingController controller;
  final PlacesApi placesApi;

  @override
  State<DispatchTripDetailScreen> createState() =>
      _DispatchTripDetailScreenState();
}

class _DispatchTripDetailScreenState extends State<DispatchTripDetailScreen> {
  ProviderSnapshot? _rider;

  // Review form state.
  int _rating = 0;
  final _reviewCtrl = TextEditingController();
  bool? _recommends;
  bool _submitting = false;
  String? _error;

  // The customer's existing review, loaded from the server (or populated right
  // after a successful submit). Non-null → the review section renders
  // read-only instead of a submittable form.
  DispatchBookingReview? _existingReview;
  bool _reviewLoading = false;

  DispatchBooking get booking => widget.booking;

  bool get _canRebook =>
      booking.status == DispatchBookingStatus.completed ||
      booking.status == DispatchBookingStatus.cancelled ||
      booking.status == DispatchBookingStatus.unmatched;

  bool get _canReview =>
      booking.status == DispatchBookingStatus.completed ||
      booking.status == DispatchBookingStatus.delivered;

  @override
  void initState() {
    super.initState();
    _fetchRider();
    _fetchReview();
  }

  @override
  void dispose() {
    _reviewCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchRider() async {
    final token = widget.controller.accessTokenForWallet;
    final providerId = booking.providerId;
    if (token == null || providerId == null || providerId.isEmpty) return;
    try {
      final p = await widget.controller.api.getProvider(
        accessToken: token,
        providerId: providerId,
      );
      if (mounted) setState(() => _rider = p);
    } catch (_) {}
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
          _recommends = review.recommendsRider;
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
        builder: (_) => DispatchFlowScreen(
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
        recommendsRider: _recommends,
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
    appBar: customerAppBar(context, 'Delivery details'),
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
          service: 'Bike delivery',
          kind: 'parcel',
          status: booking.status.name,
          statusLabel: booking.status.displayLabel,
          fare: booking.displayFareKobo,
          reference: booking.id,
          date: booking.completedAt ?? booking.createdAt,
        ),
        JourneyRoute(
          pickup: booking.pickupAddress,
          dropoff: booking.dropoffAddress,
        ),
        const SizedBox(height: 22),
        if (_rider != null) ...[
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
                        'Your rider',
                        style: customerTextStyle(context, journeyBody),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        _rider!.displayName,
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
                booking.packageDesc.isEmpty
                    ? 'No additional description'
                    : booking.packageDesc,
                style: customerTextStyle(context, journeyBody),
              ),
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
              rider: true,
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
