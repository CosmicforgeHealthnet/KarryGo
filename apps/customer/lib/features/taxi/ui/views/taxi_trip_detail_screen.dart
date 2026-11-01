import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../hauling/data/places_api.dart';
import '../../../trips/ui/trip_history_design.dart';
import '../../models/taxi_models.dart';
import '../../state/taxi_booking_controller.dart';
import '../taxi_flow_screen.dart';

class TaxiTripDetailScreen extends StatefulWidget {
  const TaxiTripDetailScreen({
    super.key,
    required this.booking,
    required this.controller,
    required this.placesApi,
  });
  final TaxiBooking booking;
  final TaxiBookingController controller;
  final PlacesApi placesApi;
  @override
  State<TaxiTripDetailScreen> createState() => _TaxiTripDetailScreenState();
}

class _TaxiTripDetailScreenState extends State<TaxiTripDetailScreen> {
  TaxiBooking get b => widget.booking;
  final _text = TextEditingController();
  int _rating = 0;
  bool? _recommend;
  bool _loading = true, _busy = false, _saved = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _loadReview();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadReview() async {
    if (b.status != TaxiBookingStatus.completed) {
      setState(() => _loading = false);
      return;
    }
    final token = widget.controller.accessTokenForWallet;
    if (token == null) {
      setState(() {
        _error = 'Sign in again to load your review.';
        _loading = false;
      });
      return;
    }
    try {
      final reviews = await widget.controller.api.getReviews(
        accessToken: token,
        bookingId: b.id,
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = null;
        if (reviews?.iHaveReviewed ?? false) {
          _saved = true;
          _rating = reviews!.mine.rating ?? 0;
          _text.text = reviews.mine.reviewText;
          _recommend = reviews.mine.recommendsDriver;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Your review could not load. Try again before submitting.';
        });
      }
    }
  }

  Future<void> _submit() async {
    final token = widget.controller.accessTokenForWallet;
    if (token == null || _rating == 0 || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.controller.api.submitReview(
        accessToken: token,
        bookingId: b.id,
        rating: _rating,
        reviewText: _text.text.trim(),
        recommendsDriver: _recommend,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _saved = true;
        _error = null;
      });
      showJourneyToast(context, 'Your review has been saved.');
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Your review could not be saved. Please try again.';
        });
      }
    }
  }

  void _again() {
    final c = widget.controller;
    final active = c.state.activeBooking;
    if (active != null && !active.status.isTerminal) {
      showJourneyToast(
        context,
        'Finish your current ride before booking another.',
        error: true,
      );
      return;
    }
    c.reset();
    c.startTaxiFlow();
    c.selectMode(b.rideMode);
    final pickup = b.pickup, dropoff = b.dropoff;
    if (pickup != null) {
      c.setPickup(address: pickup.address, lat: pickup.lat, lng: pickup.lng);
    }
    if (dropoff != null) {
      c.setDropoff(
        address: dropoff.address,
        lat: dropoff.lat,
        lng: dropoff.lng,
      );
    }
    if (b.isParcel) {
      c.setReceiverName(b.receiverName);
      c.setReceiverPhone(b.receiverPhone);
      c.setPackageDesc(b.packageDesc);
      c.setPackageType(b.packageType);
      c.setPackageSize(b.packageSize);
      c.setIsFragile(b.isFragile);
    }
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) =>
            TaxiFlowScreen(controller: c, placesApi: widget.placesApi),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: customerColor(
      context,
      journeyPaper,
      role: CustomerColorRole.surface,
    ),
    appBar: customerAppBar(context, 'Trip details'),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
        child: JourneyButton(label: 'Book again', onPressed: _again),
      ),
    ),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
      children: [
        TripReceiptHeader(
          service: b.isParcel ? 'Parcel by car' : 'Car ride',
          kind: 'car',
          status: b.status.name,
          statusLabel: b.status.displayLabel,
          fare: b.displayFareKobo,
          reference: b.id,
          date: b.completedAt ?? b.createdAt,
        ),
        JourneyRoute(
          pickup: b.pickup?.address ?? 'Pickup address unavailable',
          dropoff: b.dropoff?.address ?? 'Destination unavailable',
        ),
        const SizedBox(height: 22),
        JourneyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Trip details',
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
              const SizedBox(height: 14),
              if (b.vehicleClass.isNotEmpty)
                Text(
                  'Car type: ${b.vehicleClass}',
                  style: customerTextStyle(context, journeyBody),
                ),
              if (b.distanceKm != null)
                Text(
                  '${b.distanceKm!.toStringAsFixed(1)} km',
                  style: customerTextStyle(context, journeyBody),
                ),
              if (b.durationMinutes != null)
                Text(
                  '${b.durationMinutes} minutes',
                  style: customerTextStyle(context, journeyBody),
                ),
              if (b.paymentStatus.isNotEmpty)
                Text(
                  'Payment: ${b.paymentStatus.replaceAll('_', ' ')}',
                  style: customerTextStyle(context, journeyBody),
                ),
              if (b.receiverName.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Receiver: ${b.receiverName}',
                  style: customerTextStyle(context, journeyBody),
                ),
              ],
              if (b.packageDesc.isNotEmpty)
                Text(
                  b.packageDesc,
                  style: customerTextStyle(context, journeyBody),
                ),
            ],
          ),
        ),
        if (b.status == TaxiBookingStatus.completed) ...[
          const SizedBox(height: 25),
          if (_loading)
            const LinearProgressIndicator()
          else if (_error != null && !_saved) ...[
            JourneyNotice(_error!, tone: JourneyTone.error),
            TextButton(
              onPressed: () {
                setState(() => _loading = true);
                _loadReview();
              },
              child: const Text('Reload review'),
            ),
          ] else ...[
            TripReviewFields(
              rating: _rating,
              reviewController: _text,
              recommends: _recommend,
              readOnly: _saved,
              onRate: _saved ? null : (v) => setState(() => _rating = v),
              onRecommend: _saved
                  ? null
                  : (v) => setState(() => _recommend = v),
            ),
            if (!_saved) ...[
              const SizedBox(height: 16),
              JourneyButton(
                label: 'Send review',
                busy: _busy,
                onPressed: _rating > 0 && !_busy ? _submit : null,
              ),
            ],
          ],
        ],
      ],
    ),
  );
}
