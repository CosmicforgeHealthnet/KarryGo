import 'dart:async';
import 'dart:math' as math;

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';
import 'package:flutter/foundation.dart';

import '../../auth/models/customer_auth_models.dart';
import '../../auth/state/customer_auth_controller.dart';
import '../../hauling/data/customer_realtime_listener.dart';
import '../../wallet/data/wallet_api.dart';
import '../data/dispatch_api.dart';
import '../models/dispatch_models.dart';

// ─── Flow status ──────────────────────────────────────────────────────────────

enum DispatchFlowStatus {
  idle,
  locationEntry,
  checkingAvailability,
  unavailable,
  packageInfo,
  payment,
  paymentProcessing,
  searching,
  activeTrip,
  review,
  completed,
  cancelled,
  error,
}

// ─── State ────────────────────────────────────────────────────────────────────

class DispatchBookingState {
  const DispatchBookingState({
    required this.status,
    this.isLoading = false,
    this.error,
    this.availability,
    // trip progress (0..1 along pickup→destination while in transit)
    this.tripProgress = 0.0,
    this.tripStartedAt,
    // location inputs
    this.pickupAddress = '',
    this.pickupLat = 0.0,
    this.pickupLng = 0.0,
    this.dropoffAddress = '',
    this.dropoffLat = 0.0,
    this.dropoffLng = 0.0,
    // package info
    this.packageDesc = '',
    this.packageType = '',
    this.packageWeight = 0,
    this.packageSize,
    this.isFragile = false,
    this.serviceTier = ServiceTierOption.standard,
    this.receiverName = '',
    this.receiverPhone = '',
    // review
    this.reviewRating = 0,
    this.reviewText = '',
    this.recommendsRider,
    // payment
    this.paymentMethod,
    this.walletBalanceKobo,
    // fare + booking
    this.fareEstimate,
    this.activeBooking,
    this.bookingHistory = const [],
    // rider snapshot (loaded when booking is accepted)
    this.providerSnapshot,
    // live rider location (map marker during the delivery)
    this.providerLocation,
    // handover verification (pickup: customer verifies rider; delivery:
    // rider verifies customer)
    this.deliveryVerification,
    this.pickupVerifiedLocally = false,
    this.isResendingCode = false,
    this.riderContact,
  });

  const DispatchBookingState.idle() : this(status: DispatchFlowStatus.idle);

  final DispatchFlowStatus status;
  final bool isLoading;
  final String? error;
  final DispatchAvailabilityResult? availability;

  final double tripProgress;
  final DateTime? tripStartedAt;

  final String pickupAddress;
  final double pickupLat;
  final double pickupLng;
  final String dropoffAddress;
  final double dropoffLat;
  final double dropoffLng;

  final String packageDesc;
  final String packageType;
  final double packageWeight;
  final PackageSizeOption? packageSize;
  final bool isFragile;
  final ServiceTierOption serviceTier;
  final String receiverName;
  final String receiverPhone;

  final int reviewRating;
  final String reviewText;
  final bool? recommendsRider;

  final String? paymentMethod;
  final int? walletBalanceKobo;

  final DispatchFareEstimate? fareEstimate;
  final DispatchBooking? activeBooking;
  final List<DispatchBooking> bookingHistory;

  final ProviderSnapshot? providerSnapshot;
  final ProviderLocation? providerLocation;

  final VerificationCodeResult? deliveryVerification;
  final bool pickupVerifiedLocally;
  final bool isResendingCode;

  final DispatchRiderContact? riderContact;

  /// The server's pickup verification wins; the local flag only bridges the
  /// gap until the next booking refresh confirms it.
  bool get pickupVerified =>
      activeBooking?.pickupVerifiedAt != null || pickupVerifiedLocally;

  double get walletBalanceNaira => (walletBalanceKobo ?? 0) / 100;
  bool get locationsReady =>
      pickupAddress.isNotEmpty && dropoffAddress.isNotEmpty;
  bool get packageInfoReady =>
      packageDesc.trim().isNotEmpty &&
      packageSize != null &&
      receiverName.trim().isNotEmpty &&
      receiverPhone.trim().isNotEmpty;

  DispatchBookingState copyWith({
    DispatchFlowStatus? status,
    bool? isLoading,
    String? error,
    DispatchAvailabilityResult? availability,
    double? tripProgress,
    DateTime? tripStartedAt,
    bool clearTripProgress = false,
    String? pickupAddress,
    double? pickupLat,
    double? pickupLng,
    String? dropoffAddress,
    double? dropoffLat,
    double? dropoffLng,
    String? packageDesc,
    String? packageType,
    double? packageWeight,
    PackageSizeOption? packageSize,
    bool? isFragile,
    ServiceTierOption? serviceTier,
    String? receiverName,
    String? receiverPhone,
    int? reviewRating,
    String? reviewText,
    bool? recommendsRider,
    String? paymentMethod,
    int? walletBalanceKobo,
    DispatchFareEstimate? fareEstimate,
    DispatchBooking? activeBooking,
    List<DispatchBooking>? bookingHistory,
    ProviderSnapshot? providerSnapshot,
    ProviderLocation? providerLocation,
    VerificationCodeResult? deliveryVerification,
    bool? pickupVerifiedLocally,
    bool? isResendingCode,
    DispatchRiderContact? riderContact,
    bool clearRiderContact = false,
    bool clearError = false,
    bool clearFare = false,
    bool clearBooking = false,
    bool clearProviderSnapshot = false,
    bool clearRecommendsRider = false,
    bool clearDeliveryVerification = false,
  }) {
    return DispatchBookingState(
      status: status ?? this.status,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      availability: availability ?? this.availability,
      tripProgress: clearTripProgress
          ? 0.0
          : (tripProgress ?? this.tripProgress),
      tripStartedAt: clearTripProgress
          ? null
          : (tripStartedAt ?? this.tripStartedAt),
      pickupAddress: pickupAddress ?? this.pickupAddress,
      pickupLat: pickupLat ?? this.pickupLat,
      pickupLng: pickupLng ?? this.pickupLng,
      dropoffAddress: dropoffAddress ?? this.dropoffAddress,
      dropoffLat: dropoffLat ?? this.dropoffLat,
      dropoffLng: dropoffLng ?? this.dropoffLng,
      packageDesc: packageDesc ?? this.packageDesc,
      packageType: packageType ?? this.packageType,
      packageWeight: packageWeight ?? this.packageWeight,
      packageSize: packageSize ?? this.packageSize,
      isFragile: isFragile ?? this.isFragile,
      serviceTier: serviceTier ?? this.serviceTier,
      receiverName: receiverName ?? this.receiverName,
      receiverPhone: receiverPhone ?? this.receiverPhone,
      reviewRating: reviewRating ?? this.reviewRating,
      reviewText: reviewText ?? this.reviewText,
      recommendsRider: clearRecommendsRider
          ? null
          : (recommendsRider ?? this.recommendsRider),
      paymentMethod: paymentMethod ?? this.paymentMethod,
      walletBalanceKobo: walletBalanceKobo ?? this.walletBalanceKobo,
      fareEstimate: clearFare ? null : (fareEstimate ?? this.fareEstimate),
      activeBooking: clearBooking
          ? null
          : (activeBooking ?? this.activeBooking),
      bookingHistory: bookingHistory ?? this.bookingHistory,
      providerSnapshot: clearProviderSnapshot
          ? null
          : (providerSnapshot ?? this.providerSnapshot),
      providerLocation: clearProviderSnapshot
          ? null
          : (providerLocation ?? this.providerLocation),
      deliveryVerification: clearDeliveryVerification
          ? null
          : (deliveryVerification ?? this.deliveryVerification),
      pickupVerifiedLocally:
          pickupVerifiedLocally ?? this.pickupVerifiedLocally,
      isResendingCode: isResendingCode ?? this.isResendingCode,
      riderContact: clearRiderContact
          ? null
          : (riderContact ?? this.riderContact),
    );
  }
}

// ─── Controller ───────────────────────────────────────────────────────────────

class DispatchBookingController extends ChangeNotifier {
  DispatchBookingController({
    required DispatchApi api,
    required CustomerAuthController authController,
    required WalletApi walletApi,
    CustomerRealtimeListener Function(
      String? Function() accessToken,
      void Function(String eventType) onEvent,
    )?
    realtimeListenerFactory,
    this.savedLocationsLoader,
  }) : _api = api,
       _auth = authController,
       _walletApi = walletApi,
       _realtimeFactory = realtimeListenerFactory;

  final DispatchApi _api;
  final CustomerAuthController _auth;
  final WalletApi _walletApi;

  /// Fetches the customer's saved locations so the location entry view can
  /// offer them as one-tap fills. Optional — the view hides the section when
  /// unset (tests/headless configs) or when the fetch fails.
  final Future<List<SavedLocation>> Function()? savedLocationsLoader;

  /// Exposed so views (e.g. the Trips list) can lazily fetch rider snapshots
  /// for display without duplicating the HTTP client.
  DispatchApi get api => _api;

  /// Builds the realtime websocket listener (fast path for booking updates).
  /// Optional so tests/headless configs can omit it; polling is the fallback.
  final CustomerRealtimeListener Function(
    String? Function(),
    void Function(String),
  )?
  _realtimeFactory;
  CustomerRealtimeListener? _realtime;

  Timer? _pollTimer;
  Timer? _searchTimeoutTimer;
  Timer? _locationTimer;
  WebSocketTrackSource? _locationSocket;

  DispatchBookingState _state = const DispatchBookingState.idle();
  DispatchBookingState get state => _state;

  /// Guards the booking/location polls: one request in flight at a time, and a
  /// response fetched before a local flow mutation (cancel/reset/review/open)
  /// is dropped — otherwise a poll that started just before a cancel can land
  /// after it and revive the searching/active screen with stale data.
  bool _pollInFlight = false;
  int _stateGeneration = 0;

  /// Guards [restoreActiveBookingIfAny] so it only ever runs once per app
  /// session — it's called from a widget rebuild (post session-restore), not a
  /// one-shot lifecycle hook, so it needs its own idempotency flag.
  bool _restoreAttempted = false;

  /// Idempotency key for the booking-create request. Minted once per confirm
  /// draft and reused on retries so a lost response cannot charge twice.
  String? _createKey;

  @visibleForTesting
  String? get pendingIdempotencyKey => _createKey;

  /// Whether [_createKey] has already been sent, so a 409 on a retry can be
  /// read as "this booking already exists" rather than a conflict.
  bool _createKeySent = false;

  bool _deliveryCodeInFlight = false;
  bool _riderContactInFlight = false;

  /// Live-track socket bookkeeping: each connect attempt bumps the epoch so a
  /// stale callback cannot restart a socket that was replaced or stopped.
  int _socketEpoch = 0;
  int _socketRestarts = 0;
  static const _maxSocketRestarts = 3;

  void _bumpGeneration() => _stateGeneration++;

  void _emit(DispatchBookingState next) {
    _state = next;
    notifyListeners();
  }

  String? _accessToken() => _auth.state.session?.accessToken;

  // ─── Flow entry ────────────────────────────────────────────────────────────

  void startDispatchFlow() {
    if (_auth.isMock && _state.activeBooking == null) {
      _state = _state.copyWith(
        pickupAddress: '12 Admiralty Way, Lekki, Lagos',
        pickupLat: 6.4474,
        pickupLng: 3.4723,
        dropoffAddress: '14 Akin Adesola Street, Victoria Island, Lagos',
        dropoffLat: 6.4281,
        dropoffLng: 3.4219,
        receiverName: 'Tobi Adeyemi',
        receiverPhone: '+2348023456789',
        packageDesc: 'Books and a gift',
        packageType: 'documents',
        packageWeight: 1.0,
        packageSize: PackageSizeOption.small,
      );
    }

    _emit(
      _state.copyWith(
        status: DispatchFlowStatus.locationEntry,
        clearError: true,
      ),
    );
  }

  /// Re-opens an in-progress booking (active or still searching) into the live
  /// flow and resumes polling.
  void openActiveBooking(DispatchBooking booking) {
    _bumpGeneration();
    final switching = _state.activeBooking?.id != booking.id;
    if (switching) _stopLocationPolling();
    _emit(
      _state.copyWith(
        activeBooking: booking,
        clearError: true,
        clearProviderSnapshot: true,
        clearTripProgress: switching,
        clearDeliveryVerification: switching,
        pickupVerifiedLocally: switching ? false : null,
        reviewRating: switching ? 0 : null,
        reviewText: switching ? '' : null,
        clearRecommendsRider: switching,
        clearRiderContact: switching,
      ),
    );
    _startPolling();
    _applyBookingUpdate(booking);
  }

  /// Resumes a delivery left in progress when the app was closed. See
  /// [HaulingBookingController.restoreActiveBookingIfAny] for context — same
  /// gap, same fix, mirrored here for bike deliveries. `delivered` is included
  /// because that status still has a pending review step in this flow.
  Future<void> restoreActiveBookingIfAny() async {
    if (_restoreAttempted) return;
    _restoreAttempted = true;
    if (_state.status != DispatchFlowStatus.idle) return;
    await loadHistory();
    if (_state.status != DispatchFlowStatus.idle) return;
    // A delivery still on the way comes first; a delivered one waiting for
    // its review is resumed only when nothing is in progress.
    final history = _state.bookingHistory;
    final match =
        history
            .where((b) => b.status.isActive || b.status.isSearching)
            .firstOrNull ??
        history
            .where((b) => b.status == DispatchBookingStatus.delivered)
            .firstOrNull;
    if (match != null) openActiveBooking(match);
  }

  /// Prefills the booking form from a previous delivery and starts the flow at
  /// location entry.
  void rebookFrom(DispatchBooking booking) {
    reset();
    setPickupLocation(
      booking.pickupAddress,
      booking.pickupLat,
      booking.pickupLng,
    );
    if (booking.dropoffAddress.isNotEmpty) {
      setDropoffLocation(
        booking.dropoffAddress,
        booking.dropoffLat,
        booking.dropoffLng,
      );
    }
    if (booking.packageDesc.isNotEmpty) setPackageDesc(booking.packageDesc);
    if (booking.packageType.isNotEmpty) setPackageType(booking.packageType);
    final size = PackageSizeOption.fromName(booking.packageSize);
    if (size != null) setPackageSize(size);
    final tier = ServiceTierOption.fromName(booking.serviceTier);
    if (tier != null) setServiceTier(tier);
    setIsFragile(booking.isFragile);
    setReceiverName(booking.receiverName);
    setReceiverPhone(booking.receiverPhone);
    startDispatchFlow();
  }

  // ─── Location entry ────────────────────────────────────────────────────────

  void setPickupLocation(String address, double lat, double lng) {
    _emit(
      _state.copyWith(
        pickupAddress: address,
        pickupLat: lat,
        pickupLng: lng,
        clearFare: true,
      ),
    );
  }

  void setDropoffLocation(String address, double lat, double lng) {
    _emit(
      _state.copyWith(
        dropoffAddress: address,
        dropoffLat: lat,
        dropoffLng: lng,
        clearFare: true,
      ),
    );
  }

  /// True when Send parcel can fall back to a car (set by the flow screen).
  /// With no rider nearby the customer still reaches the Bike or Car choice
  /// instead of a dead end; the bike then shows as unavailable.
  bool carChoiceEnabled = false;

  Future<void> checkAvailabilityAndProceed() async {
    final token = _accessToken();
    if (token == null) {
      // Expired/missing session: route to sign-in instead of dead-ending the
      // flow (mirrors the hauling controller).
      await _auth.handleAuthFailure();
      return;
    }

    _emit(
      _state.copyWith(
        status: DispatchFlowStatus.checkingAvailability,
        isLoading: true,
        clearError: true,
      ),
    );

    try {
      final result = await _api.checkAvailability(
        accessToken: token,
        lat: _state.pickupLat,
        lng: _state.pickupLng,
      );
      if (result.available || carChoiceEnabled) {
        _emit(
          _state.copyWith(
            status: DispatchFlowStatus.packageInfo,
            isLoading: false,
            availability: result,
          ),
        );
        _fetchPreviewFare();
      } else {
        _emit(
          _state.copyWith(
            status: DispatchFlowStatus.unavailable,
            isLoading: false,
            availability: result,
          ),
        );
      }
    } catch (e) {
      _emit(
        _state.copyWith(
          status: DispatchFlowStatus.error,
          isLoading: false,
          error: _errorMessage(e),
        ),
      );
    }
  }

  void _fetchPreviewFare() {
    if (_state.pickupLat == 0 && _state.pickupLng == 0) return;
    // An extra large parcel has no bike price; the car is priced later.
    if (_state.packageSize == PackageSizeOption.extraLarge) return;
    _api
        .estimateFare(
          pickupLat: _state.pickupLat,
          pickupLng: _state.pickupLng,
          dropoffLat: _state.dropoffLat,
          dropoffLng: _state.dropoffLng,
          packageSize: _state.packageSize?.wire ?? 'small',
          serviceTier: _state.serviceTier.name,
        )
        .then((estimate) {
          _emit(_state.copyWith(fareEstimate: estimate));
        })
        .catchError((_) {});
  }

  // ─── Package info setters ──────────────────────────────────────────────────

  void setPackageDesc(String v) => _emit(_state.copyWith(packageDesc: v));
  void setPackageType(String v) => _emit(_state.copyWith(packageType: v));
  void setPackageWeight(double v) => _emit(_state.copyWith(packageWeight: v));
  void setPackageSize(PackageSizeOption v) {
    _emit(_state.copyWith(packageSize: v, clearFare: true));
    _fetchPreviewFare();
  }

  void setIsFragile(bool v) => _emit(_state.copyWith(isFragile: v));
  void setServiceTier(ServiceTierOption v) {
    _emit(_state.copyWith(serviceTier: v, clearFare: true));
    _fetchPreviewFare();
  }

  void setReceiverName(String v) => _emit(_state.copyWith(receiverName: v));
  void setReceiverPhone(String v) => _emit(_state.copyWith(receiverPhone: v));

  /// Bike and car prices for the parcel as entered, for the send-by choice.
  ///
  /// A server without the endpoint yet (404) still lets the parcel go by
  /// bike: the bike is priced on its own and the car is reported missing.
  Future<ParcelOptions> loadParcelOptions() async {
    try {
      return await _api.parcelOptions(
        pickupLat: _state.pickupLat,
        pickupLng: _state.pickupLng,
        dropoffLat: _state.dropoffLat,
        dropoffLng: _state.dropoffLng,
        packageSize: _state.packageSize?.wire ?? 'small',
        weightKg: _state.packageWeight,
        isFragile: _state.isFragile,
      );
    } on ApiException catch (error) {
      if (error.statusCode != 404) rethrow;
    }
    final fits = _state.packageSize != PackageSizeOption.extraLarge;
    final estimate = await _api.estimateFare(
      pickupLat: _state.pickupLat,
      pickupLng: _state.pickupLng,
      dropoffLat: _state.dropoffLat,
      dropoffLng: _state.dropoffLng,
      packageSize: fits ? _state.packageSize?.wire ?? 'small' : 'large',
      serviceTier: _state.serviceTier.name,
    );
    final available = fits && (_state.availability?.available ?? true);
    return ParcelOptions(
      options: [
        ParcelOption(
          mode: 'bike',
          label: 'Bike',
          fits: fits,
          available: available,
          reason: fits ? '' : 'Too big for a bike.',
          fareKobo: estimate.fareEstimateKobo,
          eta: estimate.eta,
        ),
      ],
      recommended: available ? 0 : -1,
      carError: 'Car prices are not available right now.',
    );
  }

  void proceedFromPackageInfoToPayment() {
    initiatePayment();
  }

  // ─── Review setters ───────────────────────────────────────────────────────

  void setReviewRating(int v) => _emit(_state.copyWith(reviewRating: v));
  void setReviewText(String v) => _emit(_state.copyWith(reviewText: v));
  void setRecommendsRider(bool? v) {
    if (v == null) {
      _emit(_state.copyWith(clearRecommendsRider: true));
    } else {
      _emit(_state.copyWith(recommendsRider: v));
    }
  }

  Future<void> submitReview() async {
    final token = _accessToken();
    final bookingId = _state.activeBooking?.id;
    if (token == null || bookingId == null) return;

    _emit(_state.copyWith(isLoading: true, clearError: true));
    try {
      await _api.submitReview(
        accessToken: token,
        bookingId: bookingId,
        rating: _state.reviewRating,
        reviewText: _state.reviewText,
        recommendsRider: _state.recommendsRider,
      );
      _bumpGeneration();
      _emit(
        _state.copyWith(status: DispatchFlowStatus.completed, isLoading: false),
      );
      unawaited(loadHistory());
    } catch (e) {
      _emit(_state.copyWith(isLoading: false, error: _errorMessage(e)));
    }
  }

  void skipReview() {
    _bumpGeneration();
    _emit(_state.copyWith(status: DispatchFlowStatus.completed));
    unawaited(loadHistory());
  }

  /// Submits a review for an arbitrary delivered booking (used from the Trips
  /// detail screen). Refreshes history afterwards.
  Future<DispatchBookingReview> submitReviewForBooking({
    required String bookingId,
    required int rating,
    String reviewText = '',
    bool? recommendsRider,
  }) async {
    final token = _accessToken();
    if (token == null) {
      throw StateError('Not authenticated');
    }
    final review = await _api.submitReview(
      accessToken: token,
      bookingId: bookingId,
      rating: rating,
      reviewText: reviewText,
      recommendsRider: recommendsRider,
    );
    unawaited(loadHistory());
    return review;
  }

  // ─── Payment initiation ────────────────────────────────────────────────────

  Future<void> initiatePayment() async {
    final token = _accessToken();
    if (token == null) return;

    _emit(_state.copyWith(isLoading: true, clearError: true));

    try {
      final estimate = await _api.estimateFare(
        pickupLat: _state.pickupLat,
        pickupLng: _state.pickupLng,
        dropoffLat: _state.dropoffLat,
        dropoffLng: _state.dropoffLng,
        packageSize: _state.packageSize?.wire ?? 'small',
        serviceTier: _state.serviceTier.name,
      );

      int? walletBalance;
      try {
        final wallet = await _walletApi.getWallet(accessToken: token);
        walletBalance = wallet.availableKobo;
      } catch (_) {
        // non-fatal: wallet fetch failure just means balance won't show
      }

      _createKey ??= _newIdempotencyKey();
      _emit(
        _state.copyWith(
          status: DispatchFlowStatus.payment,
          isLoading: false,
          fareEstimate: estimate,
          walletBalanceKobo: walletBalance ?? _state.walletBalanceKobo,
          // Wallet is the only payment method; preselect it.
          paymentMethod: _state.paymentMethod ?? 'wallet',
        ),
      );
    } catch (e) {
      _emit(_state.copyWith(isLoading: false, error: _errorMessage(e)));
    }
  }

  /// Booking is wallet-only. The fare is held from the wallet when the booking
  /// is created (fail fast on low balance), then rider matching starts.
  Future<void> confirmPayment() async {
    final token = _accessToken();
    if (token == null) return;

    _emit(
      _state.copyWith(
        status: DispatchFlowStatus.paymentProcessing,
        isLoading: true,
        clearError: true,
      ),
    );

    await _createBookingAndStartSearch(token);
  }

  /// Exposes what the payment view needs to launch the shared wallet top-up
  /// flow (the funding screen wires its own controller from these).
  WalletApi get walletApi => _walletApi;
  String? get accessTokenForWallet => _accessToken();
  String? get riderAvatarUrl => _state.activeBooking == null
      ? null
      : _api.riderAvatarUrl(_state.activeBooking!.id);
  Map<String, String> get riderImageHeaders => {
    'Authorization': 'Bearer ${_accessToken() ?? ''}',
  };

  String get customerEmail {
    final s = _auth.state;
    return s.profileEmail.trim().isNotEmpty
        ? s.profileEmail.trim()
        : s.email.trim();
  }

  /// Re-fetches the wallet balance (e.g. after returning from a top-up).
  Future<void> refreshWalletBalance() async {
    final token = _accessToken();
    if (token == null) return;
    try {
      final wallet = await _walletApi.getWallet(accessToken: token);
      _emit(_state.copyWith(walletBalanceKobo: wallet.availableKobo));
    } catch (_) {
      // non-fatal: balance just won't update
    }
  }

  // ─── Booking creation ──────────────────────────────────────────────────────

  Future<void> _createBookingAndStartSearch(String token) async {
    final key = _createKey ??= _newIdempotencyKey();
    final isRetry = _createKeySent;
    _createKeySent = true;
    try {
      final booking = await _api.createBooking(
        accessToken: token,
        idempotencyKey: key,
        pickupAddress: _state.pickupAddress,
        pickupLat: _state.pickupLat,
        pickupLng: _state.pickupLng,
        dropoffAddress: _state.dropoffAddress,
        dropoffLat: _state.dropoffLat,
        dropoffLng: _state.dropoffLng,
        receiverName: _state.receiverName,
        receiverPhone: _state.receiverPhone,
        packageDesc: _state.packageDesc,
        packageWeight: _state.packageWeight,
        packageType: _state.packageType,
        packageSize: _state.packageSize?.wire ?? 'small',
        isFragile: _state.isFragile,
        serviceTier: _state.serviceTier.name,
        paymentMethod: 'wallet',
      );
      _clearCreateKey();
      _emit(
        _state.copyWith(
          status: DispatchFlowStatus.searching,
          isLoading: false,
          activeBooking: booking,
        ),
      );
      _startPolling();
    } catch (e) {
      if (isRetry && e is ApiException && e.statusCode == 409) {
        // The first attempt did create the booking; pick it up instead of
        // reporting a conflict.
        if (await _resumeCreatedBooking()) return;
      }
      // A definitive rejection means nothing was created, so the corrected
      // retry is a new request. Transport/5xx outcomes are ambiguous: the key
      // is kept and a retry replays the original request.
      if (e is ApiException && _isDefinitiveRejection(e)) _clearCreateKey();
      _emit(
        _state.copyWith(
          status: DispatchFlowStatus.payment,
          isLoading: false,
          error: _errorMessage(e),
        ),
      );
    }
  }

  Future<bool> _resumeCreatedBooking() async {
    await loadHistory();
    for (final b in _state.bookingHistory) {
      if (b.status.isSearching || b.status.isActive) {
        _clearCreateKey();
        _emit(_state.copyWith(isLoading: false, clearError: true));
        openActiveBooking(b);
        return true;
      }
    }
    return false;
  }

  void _clearCreateKey() {
    _createKey = null;
    _createKeySent = false;
  }

  // ─── Cancel ────────────────────────────────────────────────────────────────

  Future<void> cancelBooking({String reason = ''}) async {
    final token = _accessToken();
    final bookingId = _state.activeBooking?.id;
    if (token == null || bookingId == null) return;

    _emit(_state.copyWith(isLoading: true, clearError: true));
    try {
      final updated = await _api.cancelBooking(
        accessToken: token,
        bookingId: bookingId,
        reason: reason,
      );
      _bumpGeneration();
      _stopPolling();
      _emit(
        _state.copyWith(
          status: DispatchFlowStatus.cancelled,
          isLoading: false,
          activeBooking: updated,
        ),
      );
    } catch (e) {
      _emit(_state.copyWith(isLoading: false, error: _errorMessage(e)));
    }
  }

  /// "Edit Destination" while still connecting to a rider: the booking is
  /// already created server-side, so editing means cancelling the current
  /// search and returning to location entry with the addresses still filled.
  Future<void> editDestinationDuringSearch() async {
    await cancelBooking(reason: 'edit_destination');
    if (_state.status == DispatchFlowStatus.cancelled) {
      startDispatchFlow();
    }
  }

  // ─── History ───────────────────────────────────────────────────────────────

  String? historyError;
  Future<void> loadHistory() async {
    final token = _accessToken();
    if (token == null) return;
    try {
      historyError = null;
      final bookings = await _api.listBookings(accessToken: token);
      _emit(_state.copyWith(bookingHistory: bookings));
    } catch (_) {
      historyError = 'Your trip history could not be refreshed.';
      notifyListeners();
    }
  }

  // ─── Polling ───────────────────────────────────────────────────────────────

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _pollBookingStatus(),
    );
    _startSearchTimeout();
    _startRealtime();
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _stopSearchTimeout();
    _stopLocationPolling();
    _stopRealtime();
  }

  // ─── Realtime (websocket fast path) ─────────────────────────────────────────

  void _startRealtime() {
    if (_realtimeFactory == null) return;
    _realtime ??= _realtimeFactory(() => _accessToken(), _onRealtimeEvent);
    _realtime!.start();
  }

  void _stopRealtime() {
    _realtime?.stop();
  }

  /// A pushed event means booking state likely changed — refresh now instead of
  /// waiting for the next 5s poll.
  void _onRealtimeEvent(String _) {
    _pollBookingStatus();
  }

  /// External fast-path poke (e.g. a foreground FCM push): refresh the active
  /// booking immediately when one is being tracked. No-op otherwise.
  void pokeRefresh() {
    if (_pollTimer == null) return;
    _pollBookingStatus();
  }

  // ─── Live rider location ─────────────────────────────────────────────────────

  void _startLocationPolling() {
    if (_locationTimer != null) return;
    _pollRiderLocation();
    // The websocket is the fast path: it carries every fix the rider reports
    // instead of whatever a poll happens to catch. The poll stays on as the
    // safety net, relaxed because the socket is doing the work.
    _locationTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _pollRiderLocation(),
    );
    unawaited(_startLocationSocket());
  }

  void _stopLocationPolling() {
    _locationTimer?.cancel();
    _locationTimer = null;
    _socketEpoch++;
    _socketRestarts = 0;
    _locationSocket?.stop();
    _locationSocket = null;
  }

  /// Connects the live-track socket with a freshly minted track token. The
  /// token lives only minutes, so every reconnect (including after a rejected
  /// handshake) mints a new one. Repeated failures fall back to polling.
  Future<void> _startLocationSocket() async {
    if (_auth.isMock) return;
    final token = _accessToken();
    final bookingId = _state.activeBooking?.id;
    if (token == null || bookingId == null) return;

    final epoch = ++_socketEpoch;
    String? trackToken;
    try {
      trackToken = await _api.fetchTrackToken(
        accessToken: token,
        bookingId: bookingId,
      );
    } catch (_) {
      trackToken = null;
    }
    if (epoch != _socketEpoch ||
        _locationTimer == null ||
        _state.activeBooking?.id != bookingId) {
      return;
    }
    final uri = trackToken == null
        ? null
        : _api.bookingTrackUri(trackToken: trackToken, bookingId: bookingId);
    if (uri == null) {
      _tightenLocationPoll();
      return;
    }

    _locationSocket?.stop();
    _locationSocket = WebSocketTrackSource(
      url: uri.toString(),
      onUnavailable: () {
        if (epoch != _socketEpoch) return;
        if (++_socketRestarts > _maxSocketRestarts) {
          _tightenLocationPoll();
          return;
        }
        unawaited(_startLocationSocket());
      },
    );
    _locationSocket!.start((point) {
      _socketRestarts = 0;
      _onTrackedPosition(point);
    });
  }

  /// Falls back to the original poll cadence once the socket has given up.
  void _tightenLocationPoll() {
    if (_locationTimer == null) return;
    _locationTimer?.cancel();
    _locationTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _pollRiderLocation(),
    );
  }

  /// Applies a position pushed over the websocket.
  void _onTrackedPosition(TrackPoint point) {
    final booking = _state.activeBooking;
    if (booking == null) return;

    final location = ProviderLocation(
      lat: point.lat,
      lng: point.lng,
      available: true,
      updatedAt:
          (point.recordedAt ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/
          1000,
      heading: point.headingDegrees,
      speed: point.speedMetersPerSecond,
      accuracy: point.accuracyMeters,
    );
    _emit(
      _state.copyWith(
        providerLocation: location,
        tripProgress: _computeTripProgress(booking, location: location),
      ),
    );
  }

  Future<void> _pollRiderLocation() async {
    final token = _accessToken();
    final bookingId = _state.activeBooking?.id;
    if (token == null || bookingId == null) return;
    final generation = _stateGeneration;
    try {
      final loc = await _api.getBookingLocation(
        accessToken: token,
        bookingId: bookingId,
      );
      // Flow moved on (cancelled/reset) while this was in flight — drop it.
      if (generation != _stateGeneration) return;
      final booking = _state.activeBooking;
      if (booking == null) return;
      if (loc.hasFix) {
        final progress = _computeTripProgress(booking, location: loc);
        _emit(_state.copyWith(providerLocation: loc, tripProgress: progress));
      } else {
        // No fix: still advance the time-based bar.
        _emit(_state.copyWith(tripProgress: _computeTripProgress(booking)));
      }
    } catch (_) {
      // non-fatal — advance time-based bar anyway
      if (generation != _stateGeneration) return;
      final booking = _state.activeBooking;
      if (booking != null) {
        _emit(_state.copyWith(tripProgress: _computeTripProgress(booking)));
      }
    }
  }

  /// How long to wait for a rider before giving up. Slightly longer than the
  /// backend's full broadcast window (3 attempts x 60s = 180s) so the
  /// server-side no-provider-found path (which also refunds) usually lands
  /// first. On expiry the booking is cancelled server-side and the wallet hold
  /// refunded. Keep this above BROADCAST_MAX_ATTEMPTS x BROADCAST_WINDOW_SECONDS.
  static const searchTimeout = Duration(seconds: 190);

  void _startSearchTimeout() {
    _searchTimeoutTimer?.cancel();
    // Anchored to the booking's creation so re-opening the flow does not
    // restart the clock.
    final createdAt = _state.activeBooking?.createdAt;
    var remaining = createdAt == null
        ? searchTimeout
        : createdAt.add(searchTimeout).difference(DateTime.now());
    if (remaining.isNegative) remaining = Duration.zero;
    _searchTimeoutTimer = Timer(remaining, () async {
      if (_state.status != DispatchFlowStatus.searching) return;
      final bookingId = _state.activeBooking?.id;
      final token = _accessToken();
      if (bookingId != null && token != null) {
        try {
          final updated = await _api.cancelBooking(
            accessToken: token,
            bookingId: bookingId,
            reason: 'search_timeout',
          );
          _bumpGeneration();
          _stopPolling();
          _emit(
            _state.copyWith(
              status: DispatchFlowStatus.cancelled,
              isLoading: false,
              activeBooking: updated,
              error: 'No riders found nearby. Please try again later.',
            ),
          );
          return;
        } catch (_) {
          // Fall through to local cancel if the server call fails.
        }
      }
      _bumpGeneration();
      _stopPolling();
      _emit(
        _state.copyWith(
          status: DispatchFlowStatus.cancelled,
          isLoading: false,
          error: 'No riders found nearby. Please try again later.',
        ),
      );
    });
  }

  void _stopSearchTimeout() {
    _searchTimeoutTimer?.cancel();
    _searchTimeoutTimer = null;
  }

  // ─── Trip progress computation ──────────────────────────────────────────────

  /// Returns a 0..1 value for the delivery-leg progress slider.
  double _computeTripProgress(
    DispatchBooking booking, {
    ProviderLocation? location,
  }) {
    final prev = _state.tripProgress;

    if (booking.status != DispatchBookingStatus.inTransit) return prev;

    final totalKm = _haversine(
      booking.pickupLat,
      booking.pickupLng,
      booking.dropoffLat,
      booking.dropoffLng,
    );
    if (totalKm < 0.05) return prev;

    double computed;
    final loc = location ?? _state.providerLocation;
    if (loc != null && loc.hasFix) {
      final remaining = _haversine(
        loc.lat,
        loc.lng,
        booking.dropoffLat,
        booking.dropoffLng,
      );
      computed = (1 - remaining / totalKm).clamp(0.05, 0.95);
    } else {
      // Time-based fallback: estimate progress from elapsed time since pickup.
      final started = _state.tripStartedAt;
      if (started == null) return prev;
      final etaMinutes = (totalKm / 18.0 * 60).ceil().clamp(1, 300);
      final elapsedSeconds = DateTime.now().difference(started).inSeconds;
      computed = (elapsedSeconds / (etaMinutes * 60)).clamp(0.05, 0.95);
    }

    // Monotonic: never regress even if GPS jitters or the clock re-anchors.
    return math.max(prev, computed);
  }

  static double _haversine(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLng = (lng2 - lng1) * math.pi / 180;
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(a)));
  }

  Future<void> _pollBookingStatus() async {
    final token = _accessToken();
    final bookingId = _state.activeBooking?.id;
    if (token == null || bookingId == null || _pollInFlight) return;

    _pollInFlight = true;
    final generation = _stateGeneration;
    try {
      final booking = await _api.getBooking(
        accessToken: token,
        bookingId: bookingId,
      );
      // A local mutation (cancel/reset/review) happened while this response was
      // in flight — the data is stale, don't let it revive the old screen.
      if (generation != _stateGeneration) return;
      await _applyBookingUpdate(booking);
    } catch (_) {
      // network hiccup — keep polling
    } finally {
      _pollInFlight = false;
    }
  }

  Future<void> _applyBookingUpdate(DispatchBooking booking) async {
    final status = booking.status;

    if (status.isTerminal && status != DispatchBookingStatus.completed) {
      _stopPolling();
      _emit(
        _state.copyWith(
          status: DispatchFlowStatus.cancelled,
          activeBooking: booking,
        ),
      );
      unawaited(loadHistory());
      return;
    }

    // Delivered and completed both end the trip; the server can move from one
    // to the other between two refreshes, so both offer the rating once.
    if (status == DispatchBookingStatus.delivered ||
        status == DispatchBookingStatus.completed) {
      if (_state.status == DispatchFlowStatus.review ||
          _state.status == DispatchFlowStatus.completed) {
        _stopPolling();
        _emit(_state.copyWith(activeBooking: booking));
        return;
      }
      _stopPolling();
      // The customer may already have reviewed this delivery (e.g. from the
      // Trips detail screen). Skip straight to completed instead of offering a
      // form whose submit the server would reject as a duplicate.
      final token = _accessToken();
      if (token != null) {
        try {
          final existing = await _api.getReviewForBooking(
            accessToken: token,
            bookingId: booking.id,
          );
          if (existing != null) {
            _emit(
              _state.copyWith(
                status: DispatchFlowStatus.completed,
                activeBooking: booking,
              ),
            );
            unawaited(loadHistory());
            return;
          }
        } catch (_) {
          // Review lookup failing must not block the flow — show the form; the
          // server still guards against duplicates.
        }
      }
      _emit(
        _state.copyWith(
          status: DispatchFlowStatus.review,
          activeBooking: booking,
        ),
      );
      return;
    }

    if (status.isActive) {
      // Delivery is live — start streaming the rider's location for the map.
      _startLocationPolling();

      // Anchor the start time the first time the package is picked up so the
      // time-based progress branch has a reference point.
      final startedAt =
          (status == DispatchBookingStatus.inTransit &&
              _state.tripStartedAt == null)
          ? DateTime.now()
          : _state.tripStartedAt;

      _emit(
        _state.copyWith(
          status: DispatchFlowStatus.activeTrip,
          activeBooking: booking,
          tripStartedAt: startedAt,
          tripProgress: _computeTripProgress(booking),
        ),
      );
      _maybeFetchRiderInfo(booking);
      if (_state.riderContact?.phone.isNotEmpty != true) {
        unawaited(_fetchRiderContact());
      }
      // The delivery code is generated once the rider starts the trip; keep
      // asking on each poll until it arrives.
      if (status == DispatchBookingStatus.inTransit &&
          _state.deliveryVerification == null) {
        unawaited(_fetchDeliveryCode());
      } else if (status == DispatchBookingStatus.inTransit) {
        _renewExpiredDeliveryCode();
      }
      return;
    }

    // Still searching, or a status this build does not know yet (treated as
    // in progress without dropping a live trip screen). Clear a stale rider
    // snapshot if the booking fell back to searching without a provider.
    final keepLiveScreen =
        status == DispatchBookingStatus.unknown &&
        _state.status == DispatchFlowStatus.activeTrip;
    _emit(
      _state.copyWith(
        status: keepLiveScreen
            ? DispatchFlowStatus.activeTrip
            : DispatchFlowStatus.searching,
        activeBooking: booking,
        clearProviderSnapshot: booking.providerId == null,
      ),
    );
    _maybeFetchRiderInfo(booking);
  }

  /// Loads the assigned rider's public profile once a provider is known.
  void _maybeFetchRiderInfo(DispatchBooking booking) {
    final providerId = booking.providerId;
    if (providerId == null) return;
    final token = _accessToken();
    if (token == null) return;

    if (_state.providerSnapshot?.id != providerId) {
      _api
          .getProvider(accessToken: token, providerId: providerId)
          .then((p) {
            _emit(_state.copyWith(providerSnapshot: p));
          })
          .catchError((_) {});
    }
  }

  Future<void> _fetchRiderContact() async {
    final token = _accessToken();
    final bookingId = _state.activeBooking?.id;
    if (token == null || bookingId == null || _riderContactInFlight) return;
    _riderContactInFlight = true;
    try {
      final contact = await _api.getRiderContact(
        accessToken: token,
        bookingId: bookingId,
      );
      if (contact == null || _state.activeBooking?.id != bookingId) return;
      _emit(_state.copyWith(riderContact: contact));
    } catch (_) {
      // Retried on the next poll.
    } finally {
      _riderContactInFlight = false;
    }
  }

  // ─── Handover verification ─────────────────────────────────────────────────

  /// Submits the rider's pickup credential (scanned or typed) for the
  /// customer to verify. On success, the rider's own "start trip" action
  /// becomes unblocked server-side.
  Future<bool> verifyDriver(String code) async {
    final token = _accessToken();
    final bookingId = _state.activeBooking?.id;
    if (token == null || bookingId == null) return false;
    _emit(_state.copyWith(isLoading: true, clearError: true));
    try {
      await _api.verifyDriver(
        accessToken: token,
        bookingId: bookingId,
        code: code,
      );
      _emit(
        _state.copyWith(
          isLoading: false,
          pickupVerifiedLocally: true,
          clearError: true,
        ),
      );
      return true;
    } catch (e) {
      _emit(_state.copyWith(isLoading: false, error: _errorMessage(e)));
      return false;
    }
  }

  Future<void> _fetchDeliveryCode() async {
    final token = _accessToken();
    final bookingId = _state.activeBooking?.id;
    if (token == null || bookingId == null || _deliveryCodeInFlight) return;
    _deliveryCodeInFlight = true;
    try {
      final result = await _api.getVerificationCode(
        accessToken: token,
        bookingId: bookingId,
      );
      if (_state.activeBooking?.id != bookingId) return;
      _emit(_state.copyWith(deliveryVerification: result));
    } catch (_) {
      // Retried on the next poll while the code is still missing.
    } finally {
      _deliveryCodeInFlight = false;
    }
  }

  // Codes expire after a few minutes, often before the rider arrives; renew
  // an expired one for the customer (at most every 30 seconds).
  DateTime? _lastCodeRenewal;
  void _renewExpiredDeliveryCode() {
    final expires = _state.deliveryVerification?.expiresAt;
    final now = DateTime.now();
    if (expires == null || expires.isAfter(now) || _state.isResendingCode) {
      return;
    }
    if (_lastCodeRenewal != null &&
        now.difference(_lastCodeRenewal!) < const Duration(seconds: 30)) {
      return;
    }
    _lastCodeRenewal = now;
    unawaited(resendDeliveryCode());
  }

  Future<void> resendDeliveryCode() async {
    final token = _accessToken();
    final bookingId = _state.activeBooking?.id;
    if (token == null || bookingId == null) return;
    _emit(_state.copyWith(isResendingCode: true, clearError: true));
    try {
      final result = await _api.resendVerificationCode(
        accessToken: token,
        bookingId: bookingId,
      );
      _emit(
        _state.copyWith(deliveryVerification: result, isResendingCode: false),
      );
    } catch (e) {
      _emit(_state.copyWith(isResendingCode: false, error: _errorMessage(e)));
    }
  }

  // ─── Navigation helpers ────────────────────────────────────────────────────

  void reset() {
    _bumpGeneration();
    _stopPolling();
    _clearCreateKey();
    _emit(const DispatchBookingState.idle());
  }

  /// Returns a finished flow to idle so the next entry starts a fresh draft.
  /// A booking that is still live is left untouched.
  void resetIfFinished() {
    switch (_state.status) {
      case DispatchFlowStatus.completed:
      case DispatchFlowStatus.cancelled:
      case DispatchFlowStatus.error:
      case DispatchFlowStatus.unavailable:
        reset();
      default:
        break;
    }
  }

  void backToPackageInfo() {
    _clearCreateKey();
    _emit(
      _state.copyWith(status: DispatchFlowStatus.packageInfo, clearError: true),
    );
  }

  void backToLocationEntry() {
    _clearCreateKey();
    _emit(
      _state.copyWith(
        status: DispatchFlowStatus.locationEntry,
        clearError: true,
      ),
    );
  }

  // ─── Utilities ─────────────────────────────────────────────────────────────

  String _errorMessage(Object e) {
    if (e is ApiException) {
      final fieldMessages = e.fields
          .map((f) => f.message.trim())
          .where((m) => m.isNotEmpty)
          .toList();
      if (fieldMessages.isNotEmpty) return fieldMessages.join('\n');
      return e.message;
    }
    return 'Something went wrong. Please try again.';
  }

  static bool _isDefinitiveRejection(ApiException e) {
    final code = e.statusCode;
    if (code == null || code < 400 || code >= 500) return false;
    return code != 408 && code != 409 && code != 429;
  }

  static String _newIdempotencyKey() {
    final random = math.Random.secure();
    final hex = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'dispatch-create-$hex';
  }

  @override
  void dispose() {
    _stopPolling();
    _stopSearchTimeout();
    _stopLocationPolling();
    super.dispose();
  }
}
