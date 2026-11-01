import 'dart:async';
import 'dart:math' as math;

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';
import 'package:flutter/foundation.dart';

import '../../auth/models/customer_auth_models.dart';
import '../../auth/state/customer_auth_controller.dart';
import '../../wallet/data/wallet_api.dart';
import '../data/customer_realtime_listener.dart';
import '../data/hauling_api.dart';
import '../models/hauling_models.dart';

// ─── Flow status ──────────────────────────────────────────────────────────────

enum HaulingFlowStatus {
  idle,
  details,
  packageInfo,
  locationEntry,
  checkingAvailability,
  unavailable,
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

class HaulingBookingState {
  const HaulingBookingState({
    required this.status,
    this.isLoading = false,
    this.error,
    this.availability,
    // trip progress (0..1 along pickup→destination during cargo leg)
    this.tripProgress = 0.0,
    this.tripStartedAt,
    // location inputs
    this.pickupAddress = '',
    this.pickupLat = 0.0,
    this.pickupLng = 0.0,
    this.dropoffAddress = '',
    this.dropoffLat = 0.0,
    this.dropoffLng = 0.0,
    // form selections
    this.weightCategory,
    this.truckTypeOption,
    this.cargoDescription = '',
    this.requiresHelpers = false,
    this.helperCount = 0,
    this.scheduledAt,
    // derived weight (set when weightCategory is chosen)
    this.cargoWeightKg = 100,
    // package info
    this.receiverName = '',
    this.receiverPhone = '',
    this.packageContent = '',
    this.packageSize = '',
    this.isFragile = false,
    // review
    this.reviewRating = 0,
    this.reviewText = '',
    this.recommendsDriver,
    // payment
    this.paymentMethod,
    this.walletBalanceKobo,
    // fare + booking
    this.fareEstimate,
    this.activeBooking,
    this.bookingHistory = const [],
    // provider snapshot (loaded when booking is accepted)
    this.providerSnapshot,
    this.truckSnapshot,
    // live provider location (driver map marker during the trip)
    this.providerLocation,
    // handover verification (pickup: customer verifies driver; delivery:
    // driver verifies customer)
    this.deliveryVerification,
    this.pickupVerifiedLocally = false,
    this.isResendingCode = false,
  });

  const HaulingBookingState.idle() : this(status: HaulingFlowStatus.idle);

  final HaulingFlowStatus status;
  final bool isLoading;
  final String? error;
  final AvailabilityResult? availability;

  final double tripProgress;
  final DateTime? tripStartedAt;

  final String pickupAddress;
  final double pickupLat;
  final double pickupLng;
  final String dropoffAddress;
  final double dropoffLat;
  final double dropoffLng;

  final WeightCategory? weightCategory;
  final HaulingTruckTypeOption? truckTypeOption;
  final String cargoDescription;
  final bool requiresHelpers;
  final int helperCount;
  final DateTime? scheduledAt;
  final int cargoWeightKg;

  final String receiverName;
  final String receiverPhone;
  final String packageContent;
  final String packageSize;
  final bool isFragile;

  final int reviewRating;
  final String reviewText;
  final bool? recommendsDriver;

  final String? paymentMethod;
  final int? walletBalanceKobo;

  final FareEstimate? fareEstimate;
  final HaulageBooking? activeBooking;
  final List<HaulageBooking> bookingHistory;

  final ProviderSnapshot? providerSnapshot;
  final TruckSnapshot? truckSnapshot;
  final ProviderLocation? providerLocation;

  final VerificationCodeResult? deliveryVerification;
  final bool pickupVerifiedLocally;
  final bool isResendingCode;

  double get walletBalanceNaira => (walletBalanceKobo ?? 0) / 100;
  bool get locationsReady =>
      pickupAddress.isNotEmpty && dropoffAddress.isNotEmpty;
  bool get detailsReady =>
      cargoDescription.trim().isNotEmpty &&
      weightCategory != null &&
      truckTypeOption != null &&
      (requiresHelpers ? helperCount > 0 : true);

  HaulingBookingState copyWith({
    HaulingFlowStatus? status,
    bool? isLoading,
    String? error,
    AvailabilityResult? availability,
    double? tripProgress,
    DateTime? tripStartedAt,
    bool clearTripProgress = false,
    String? pickupAddress,
    double? pickupLat,
    double? pickupLng,
    String? dropoffAddress,
    double? dropoffLat,
    double? dropoffLng,
    WeightCategory? weightCategory,
    HaulingTruckTypeOption? truckTypeOption,
    String? cargoDescription,
    bool? requiresHelpers,
    int? helperCount,
    DateTime? scheduledAt,
    int? cargoWeightKg,
    String? receiverName,
    String? receiverPhone,
    String? packageContent,
    String? packageSize,
    bool? isFragile,
    int? reviewRating,
    String? reviewText,
    bool? recommendsDriver,
    String? paymentMethod,
    int? walletBalanceKobo,
    FareEstimate? fareEstimate,
    HaulageBooking? activeBooking,
    List<HaulageBooking>? bookingHistory,
    ProviderSnapshot? providerSnapshot,
    TruckSnapshot? truckSnapshot,
    ProviderLocation? providerLocation,
    VerificationCodeResult? deliveryVerification,
    bool? pickupVerifiedLocally,
    bool? isResendingCode,
    bool clearError = false,
    bool clearFare = false,
    bool clearBooking = false,
    bool clearScheduledAt = false,
    bool clearProviderSnapshot = false,
    bool clearRecommendsDriver = false,
    bool clearDeliveryVerification = false,
  }) {
    return HaulingBookingState(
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
      weightCategory: weightCategory ?? this.weightCategory,
      truckTypeOption: truckTypeOption ?? this.truckTypeOption,
      cargoDescription: cargoDescription ?? this.cargoDescription,
      requiresHelpers: requiresHelpers ?? this.requiresHelpers,
      helperCount: helperCount ?? this.helperCount,
      scheduledAt: clearScheduledAt ? null : (scheduledAt ?? this.scheduledAt),
      cargoWeightKg: cargoWeightKg ?? this.cargoWeightKg,
      receiverName: receiverName ?? this.receiverName,
      receiverPhone: receiverPhone ?? this.receiverPhone,
      packageContent: packageContent ?? this.packageContent,
      packageSize: packageSize ?? this.packageSize,
      isFragile: isFragile ?? this.isFragile,
      reviewRating: reviewRating ?? this.reviewRating,
      reviewText: reviewText ?? this.reviewText,
      recommendsDriver: clearRecommendsDriver
          ? null
          : (recommendsDriver ?? this.recommendsDriver),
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
      truckSnapshot: clearProviderSnapshot
          ? null
          : (truckSnapshot ?? this.truckSnapshot),
      providerLocation: clearProviderSnapshot
          ? null
          : (providerLocation ?? this.providerLocation),
      deliveryVerification: clearDeliveryVerification
          ? null
          : (deliveryVerification ?? this.deliveryVerification),
      pickupVerifiedLocally:
          pickupVerifiedLocally ?? this.pickupVerifiedLocally,
      isResendingCode: isResendingCode ?? this.isResendingCode,
    );
  }
}

// ─── Controller ───────────────────────────────────────────────────────────────

class HaulingBookingController extends ChangeNotifier {
  HaulingBookingController({
    required HaulingApi api,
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

  final HaulingApi _api;
  final CustomerAuthController _auth;
  final WalletApi _walletApi;

  /// Fetches the customer's saved locations so the location entry view can
  /// offer them as one-tap fills. Optional — the view hides the section when
  /// unset (tests/headless configs) or when the fetch fails.
  final Future<List<SavedLocation>> Function()? savedLocationsLoader;

  /// Exposed so views (e.g. the Trips list) can lazily fetch provider snapshots
  /// for display without duplicating the HTTP client.
  HaulingApi get api => _api;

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
  int _socketEpoch = 0;
  int _socketRestarts = 0;
  static const _maxSocketRestarts = 3;

  HaulingBookingState _state = const HaulingBookingState.idle();
  HaulingBookingState get state => _state;

  /// Guards the booking/location polls: one request in flight at a time, and a
  /// response fetched before a local flow mutation (cancel/reset/review/open)
  /// is dropped — otherwise a poll that started just before a cancel can land
  /// after it and revive the searching/active screen with stale data.
  bool _pollInFlight = false;
  bool _deliveryCodeInFlight = false;
  int _stateGeneration = 0;

  /// Guards [restoreActiveBookingIfAny] so it only ever runs once per app
  /// session — it's called from a widget rebuild (post session-restore), not a
  /// one-shot lifecycle hook, so it needs its own idempotency flag.
  bool _restoreAttempted = false;

  void _bumpGeneration() => _stateGeneration++;

  void _emit(HaulingBookingState next) {
    _state = next;
    notifyListeners();
  }

  String? _accessToken() => _auth.state.session?.accessToken;

  /// The active booking's waiting time; null when it can't be read. Waiting
  /// is informational here, so a failure never surfaces as an error.
  Future<HaulingWaiting?> loadWaiting() async {
    final token = _accessToken();
    final booking = _state.activeBooking;
    if (token == null || booking == null) return null;
    try {
      return await _api.getWaiting(accessToken: token, bookingId: booking.id);
    } catch (_) {
      return null;
    }
  }

  // ─── Flow entry ────────────────────────────────────────────────────────────

  void startHaulingFlow() {
    if (_auth.isMock && !kReleaseMode && _state.activeBooking == null) {
      _state = _state.copyWith(
        pickupAddress: '12 Admiralty Way, Lekki, Lagos',
        pickupLat: 6.4474,
        pickupLng: 3.4723,
        dropoffAddress: '14 Akin Adesola Street, Victoria Island, Lagos',
        dropoffLat: 6.4281,
        dropoffLng: 3.4219,
        receiverName: 'Tobi Adeyemi',
        receiverPhone: '+2348023456789',
        cargoDescription: 'Boxed furniture',
        packageContent: 'Household items',
        cargoWeightKg: 100,
        weightCategory: WeightCategory.light,
        truckTypeOption: HaulingTruckTypeOption.boxTruck,
        packageSize: '2 boxes',
      );
    }

    _emit(
      _state.copyWith(
        status: HaulingFlowStatus.locationEntry,
        clearError: true,
      ),
    );
  }

  /// Re-opens an in-progress booking (active or still searching) into the live
  /// flow and resumes polling. `_applyBookingUpdate` maps the booking to the
  /// right flow status (activeTrip / searching / review) and kicks off the
  /// provider/location fetches.
  void openActiveBooking(HaulageBooking booking) {
    _bumpGeneration();
    final base = _state.activeBooking?.id == booking.id
        ? _state
        : _withoutBookingScopedState(_state);
    _emit(
      base.copyWith(
        activeBooking: booking,
        clearError: true,
        clearProviderSnapshot: true,
      ),
    );
    _startPolling();
    _applyBookingUpdate(booking);
  }

  /// Resumes a booking left in progress when the app was closed. The customer
  /// app previously had no cold-start recovery at all: closing the app during
  /// an active/searching booking left it invisible on reopen even though it
  /// was still live server-side. Called once after the session is confirmed
  /// authenticated; a no-op if a flow is already underway (e.g. the customer
  /// just started one) or nothing active/searching is found in history.
  Future<void> restoreActiveBookingIfAny() async {
    if (_restoreAttempted) return;
    _restoreAttempted = true;
    if (_state.status != HaulingFlowStatus.idle) return;
    await loadHistory();
    if (_state.status != HaulingFlowStatus.idle) return;
    HaulageBooking? match;
    for (final b in _state.bookingHistory) {
      if (b.status.isActive || b.status.isSearching) {
        match = b;
        break;
      }
    }
    if (match != null) openActiveBooking(match);
  }

  /// Prefills the booking form from a previous trip and starts the normal flow
  /// at location entry, so the customer can confirm addresses and walk through
  /// details → package → payment with everything pre-filled.
  void rebookFrom(HaulageBooking booking) {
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

    final weight = WeightCategory.fromName(booking.weightCategory);
    if (weight != null) setWeightCategory(weight);

    final truckType = HaulingTruckTypeOption.fromApiValue(
      booking.preferredTruckType,
    );
    if (truckType != null) setTruckTypeOption(truckType);

    if (booking.cargoDescription.isNotEmpty) {
      setCargoDescription(booking.cargoDescription);
    }
    setRequiresHelpers(booking.requiresHelpers);
    if (booking.requiresHelpers) setHelperCount(booking.helperCount);

    setReceiverName(booking.receiverName);
    setReceiverPhone(booking.receiverPhone);
    setPackageContent(booking.packageContent);
    setPackageSize(booking.packageSize);
    setIsFragile(booking.isFragile);

    startHaulingFlow();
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

  Future<void> checkAvailabilityAndProceed() async {
    final token = _accessToken();
    if (token == null) {
      // No local session — treat as an expired/revoked session and drive the
      // global logout (clears the session and routes back to sign in), the same
      // way a server 401 is handled. Don't just show a dead-end error.
      await _auth.handleAuthFailure();
      return;
    }

    _emit(
      _state.copyWith(
        status: HaulingFlowStatus.checkingAvailability,
        isLoading: true,
        clearError: true,
      ),
    );

    try {
      final result = await _api.checkAvailability(accessToken: token);
      if (result.available) {
        _emit(
          _state.copyWith(
            status: HaulingFlowStatus.details,
            isLoading: false,
            availability: result,
          ),
        );
        _fetchPreviewFare();
      } else {
        _emit(
          _state.copyWith(
            status: HaulingFlowStatus.unavailable,
            isLoading: false,
            availability: result,
          ),
        );
      }
    } catch (e) {
      _emit(
        _state.copyWith(
          status: HaulingFlowStatus.error,
          isLoading: false,
          error: _errorMessage(e),
        ),
      );
    }
  }

  void _fetchPreviewFare() {
    if (_state.pickupLat == 0 && _state.pickupLng == 0) return;
    // Use the real cargo weight/helpers once the customer has chosen them, so
    // the preview matches what's charged. Falls back to a light default before
    // details are entered.
    final weight = _state.weightCategory != null ? _state.cargoWeightKg : 100;
    _api
        .estimateFare(
          pickupLat: _state.pickupLat,
          pickupLng: _state.pickupLng,
          dropoffLat: _state.dropoffLat,
          dropoffLng: _state.dropoffLng,
          cargoWeightKg: weight,
          helperCount: _state.helperCount,
        )
        .then((estimate) {
          _emit(_state.copyWith(fareEstimate: estimate));
        })
        .catchError((_) {});
  }

  // ─── Step transitions ──────────────────────────────────────────────────────

  void proceedFromDetailsToPackageInfo() {
    if (!_state.detailsReady) {
      _emit(
        _state.copyWith(
          error: 'Add a load description, weight and truck type to continue.',
        ),
      );
      return;
    }
    if (_state.scheduledAt != null &&
        !_state.scheduledAt!.isAfter(DateTime.now())) {
      _emit(_state.copyWith(error: 'Choose a pickup time later than now.'));
      return;
    }
    _emit(
      _state.copyWith(status: HaulingFlowStatus.packageInfo, clearError: true),
    );
  }

  void proceedFromPackageInfoToPayment() {
    initiatePayment();
  }

  // ─── Details form ──────────────────────────────────────────────────────────

  void setWeightCategory(WeightCategory cat) {
    _emit(
      _state.copyWith(
        weightCategory: cat,
        cargoWeightKg: cat.kg,
        clearFare: true,
      ),
    );
  }

  void setTruckTypeOption(HaulingTruckTypeOption opt) {
    _emit(_state.copyWith(truckTypeOption: opt));
  }

  void setCargoDescription(String d) {
    _emit(_state.copyWith(cargoDescription: d));
  }

  void setRequiresHelpers(bool v) {
    _emit(
      _state.copyWith(
        requiresHelpers: v,
        helperCount: v ? (_state.helperCount > 0 ? _state.helperCount : 1) : 0,
      ),
    );
  }

  void setHelperCount(int n) {
    _emit(
      _state.copyWith(helperCount: n < 1 && _state.requiresHelpers ? 1 : n),
    );
  }

  void setScheduledAt(DateTime? dt) {
    if (dt == null) {
      _emit(_state.copyWith(clearScheduledAt: true));
    } else {
      _emit(_state.copyWith(scheduledAt: dt));
    }
  }

  // ─── Package info setters ──────────────────────────────────────────────────

  void setReceiverName(String v) => _emit(_state.copyWith(receiverName: v));
  void setReceiverPhone(String v) => _emit(_state.copyWith(receiverPhone: v));
  void setPackageContent(String v) => _emit(_state.copyWith(packageContent: v));
  void setPackageSize(String v) => _emit(_state.copyWith(packageSize: v));
  void setIsFragile(bool v) => _emit(_state.copyWith(isFragile: v));

  // ─── Review setters ───────────────────────────────────────────────────────

  void setReviewRating(int v) => _emit(_state.copyWith(reviewRating: v));
  void setReviewText(String v) => _emit(_state.copyWith(reviewText: v));
  void setRecommendsDriver(bool? v) {
    if (v == null) {
      _emit(_state.copyWith(clearRecommendsDriver: true));
    } else {
      _emit(_state.copyWith(recommendsDriver: v));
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
        recommendsDriver: _state.recommendsDriver,
      );
      _bumpGeneration();
      _emit(
        _state.copyWith(status: HaulingFlowStatus.completed, isLoading: false),
      );
      // Refresh the history so the just-completed trip shows under "Past".
      unawaited(loadHistory());
    } catch (e) {
      _emit(_state.copyWith(isLoading: false, error: _errorMessage(e)));
    }
  }

  void skipReview() {
    _bumpGeneration();
    _emit(_state.copyWith(status: HaulingFlowStatus.completed));
    unawaited(loadHistory());
  }

  /// Submits a review for an arbitrary completed booking (used from the Trips
  /// detail screen, where the booking isn't the live `activeBooking`). Returns
  /// the created review on success, or throws so the caller can surface the
  /// error. Refreshes history afterwards.
  Future<BookingReview> submitReviewForBooking({
    required String bookingId,
    required int rating,
    String reviewText = '',
    bool? recommendsDriver,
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
      recommendsDriver: recommendsDriver,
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
        cargoWeightKg: _state.cargoWeightKg,
        helperCount: _state.helperCount,
      );

      int? walletBalance;
      try {
        final wallet = await _walletApi.getWallet(accessToken: token);
        walletBalance = wallet.availableKobo;
      } catch (_) {
        // non-fatal: wallet fetch failure just means balance won't show
      }

      _emit(
        _state.copyWith(
          status: HaulingFlowStatus.payment,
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

  /// Booking is wallet-only. The wallet is charged (held) when a provider
  /// accepts (see the service's ensurePaymentSecured); we just create the
  /// booking and start searching.
  Future<void> confirmPayment() async {
    final token = _accessToken();
    if (token == null) return;

    _emit(
      _state.copyWith(
        status: HaulingFlowStatus.paymentProcessing,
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
  String get customerEmail {
    final s = _auth.state;
    return s.profileEmail.trim().isNotEmpty
        ? s.profileEmail.trim()
        : s.email.trim();
  }

  /// Re-fetches the wallet balance (e.g. after returning from a top-up) so the
  /// payment screen can re-enable Confirm once the balance covers the fare.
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

  /// Idempotency-Key for the booking-create request. Minted once per confirm
  /// attempt and reused on retries after an ambiguous failure (network, 5xx,
  /// 408, 429) so a lost response cannot create a second booking. Cleared on
  /// success, on a definitive 4xx, on [reset], and replaced whenever the
  /// request inputs change.
  String? _createKey;
  String? _createKeyInputs;

  @visibleForTesting
  String? get pendingIdempotencyKey => _createKey;

  String _createInputsSignature() => [
    _state.pickupAddress,
    _state.pickupLat,
    _state.pickupLng,
    _state.dropoffAddress,
    _state.dropoffLat,
    _state.dropoffLng,
    _state.truckTypeOption?.apiValue ?? '',
    _state.cargoWeightKg,
    _state.cargoDescription,
    _state.requiresHelpers,
    _state.helperCount,
    _state.weightCategory?.name ?? '',
    _state.receiverName,
    _state.receiverPhone,
    _state.packageContent,
    _state.packageSize,
    _state.isFragile,
    _state.scheduledAt?.toUtc().toIso8601String() ?? '',
  ].join('|');

  void _clearCreateKey() {
    _createKey = null;
    _createKeyInputs = null;
  }

  static bool _isRetryableCreateFailure(ApiException e) {
    final code = e.statusCode;
    if (code == null || code >= 500) return true;
    return code == 408 || code == 429;
  }

  /// A UUID v4 from a secure random source.
  static String _newIdempotencyKey() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  /// After a 409 idempotency_conflict the key already produced a booking:
  /// pick it up from history instead of reporting an error.
  Future<bool> _resumeCreatedBooking() async {
    await loadHistory();
    for (final b in _state.bookingHistory) {
      if (b.status.isSearching || b.status.isActive) {
        _emit(
          _state.copyWith(
            status: HaulingFlowStatus.searching,
            isLoading: false,
            clearError: true,
          ),
        );
        openActiveBooking(b);
        return true;
      }
    }
    return false;
  }

  Future<void> _createBookingAndStartSearch(String token) async {
    final inputs = _createInputsSignature();
    if (_createKey == null || _createKeyInputs != inputs) {
      _createKey = _newIdempotencyKey();
      _createKeyInputs = inputs;
    }
    final key = _createKey!;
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
        preferredTruckType: _state.truckTypeOption?.apiValue ?? '',
        cargoWeightKg: _state.cargoWeightKg,
        cargoDescription: _state.cargoDescription,
        requiresHelpers: _state.requiresHelpers,
        helperCount: _state.helperCount,
        weightCategory: _state.weightCategory?.name ?? '',
        receiverName: _state.receiverName,
        receiverPhone: _state.receiverPhone,
        packageContent: _state.packageContent,
        packageSize: _state.packageSize,
        isFragile: _state.isFragile,
        paymentMethod: 'wallet',
        scheduledAt: _state.scheduledAt,
      );
      _clearCreateKey();
      _bumpGeneration();
      _emit(
        _withoutBookingScopedState(_state).copyWith(
          status: HaulingFlowStatus.searching,
          isLoading: false,
          activeBooking: booking,
          clearProviderSnapshot: true,
        ),
      );
      _startPolling();
    } catch (e) {
      if (e is ApiException &&
          e.statusCode == 409 &&
          e.code == 'idempotency_conflict') {
        _clearCreateKey();
        if (await _resumeCreatedBooking()) return;
      } else if (e is! ApiException || !_isRetryableCreateFailure(e)) {
        // A definitive rejection created nothing, so the corrected retry is a
        // new request. Ambiguous outcomes keep the key for a safe replay.
        _clearCreateKey();
      }
      _emit(
        _state.copyWith(
          status: HaulingFlowStatus.payment,
          isLoading: false,
          error: _errorMessage(e),
        ),
      );
    }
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
          status: HaulingFlowStatus.cancelled,
          isLoading: false,
          activeBooking: updated,
        ),
      );
    } catch (e) {
      _emit(_state.copyWith(isLoading: false, error: _errorMessage(e)));
    }
  }

  /// "Edit Destination" while still connecting to a driver (Figma 1736):
  /// the booking is already created server-side, so editing means cancelling
  /// the current search and returning to location entry with the addresses
  /// still filled in.
  Future<void> editDestinationDuringSearch() async {
    await cancelBooking(reason: 'edit_destination');
    if (_state.status == HaulingFlowStatus.cancelled) {
      startHaulingFlow();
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

  // ─── Live driver location ────────────────────────────────────────────────────

  void _startLocationPolling() {
    if (_locationTimer != null) return;
    _pollDriverLocation();
    // The websocket is the fast path: it carries every fix the driver reports
    // (about one every four seconds on a trip) instead of whatever a poll
    // happens to catch. The poll stays on as the safety net, relaxed because
    // the socket is doing the work.
    unawaited(_startLocationSocket());
    _locationTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _pollDriverLocation(),
    );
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
  /// token only lives a few minutes, so every reconnect after the socket gives
  /// up (an expired token fails the handshake) mints a new one. Repeated
  /// failures without a single position mean tracking is down: poll instead.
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
      (_) => _pollDriverLocation(),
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

  Future<void> _pollDriverLocation() async {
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

  /// How long to wait for a driver before giving up. On expiry the booking is
  /// cancelled server-side and the cancelled view explains that no trucks were
  /// found.
  static const searchTimeout = Duration(seconds: 90);

  void _startSearchTimeout() {
    _searchTimeoutTimer?.cancel();
    _searchTimeoutTimer = Timer(searchTimeout, () async {
      if (_state.status != HaulingFlowStatus.searching) return;
      // Cancel server-side too — otherwise the booking stays live and a provider
      // could still accept (and, for wallet, be charged) after the customer has
      // given up. cancelBooking stops polling and surfaces any error itself.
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
              status: HaulingFlowStatus.cancelled,
              isLoading: false,
              activeBooking: updated,
              error: 'No trucks found nearby. Please try again later.',
            ),
          );
          return;
        } catch (_) {
          // The server refused the cancel. The usual reason is that a provider
          // accepted while this timer was pending — the trip is live (and, for
          // wallet, already charged), so cancelling locally would strand the
          // booking: the customer would see "cancelled" while the driver is en
          // route, and could no longer reach the pickup-verification step.
          // Re-sync instead and let the server's status decide what to show.
          if (await _resyncAfterFailedTimeoutCancel(bookingId, token)) return;
        }
      }
      _bumpGeneration();
      _stopPolling();
      _emit(
        _state.copyWith(
          status: HaulingFlowStatus.cancelled,
          isLoading: false,
          error: 'No trucks found nearby. Please try again later.',
        ),
      );
    });
  }

  /// Whether the search-timeout handler must abandon its local cancel and adopt
  /// the server's status instead.
  ///
  /// True for anything past the search phase: a provider accepted (the trip is
  /// live and, for wallet, already charged), or the server already resolved the
  /// booking itself. Showing "cancelled" in those cases strands the booking —
  /// the customer loses access to pickup verification while a driver is en
  /// route and the fare stays held.
  ///
  /// False while still searching, where the cancel failed for an unrelated
  /// reason (network, transient 5xx) and giving up locally is correct.
  @visibleForTesting
  static bool shouldAdoptServerStatusOnTimeout(HaulingBookingStatus status) {
    return status != HaulingBookingStatus.pendingMatch &&
        status != HaulingBookingStatus.awaitingAcceptance;
  }

  /// Re-reads the booking after a failed timeout cancel. Returns true when the
  /// server state has been adopted (so the caller must not cancel locally), and
  /// false only when the booking is genuinely still searching or cannot be read
  /// at all — in which case falling back to the local cancel is correct.
  Future<bool> _resyncAfterFailedTimeoutCancel(
    String bookingId,
    String token,
  ) async {
    try {
      final booking = await _api.getBooking(
        accessToken: token,
        bookingId: bookingId,
      );
      if (!shouldAdoptServerStatusOnTimeout(booking.status)) return false;
      _bumpGeneration();
      await _applyBookingUpdate(booking);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _stopSearchTimeout() {
    _searchTimeoutTimer?.cancel();
    _searchTimeoutTimer = null;
  }

  // ─── Trip progress computation ──────────────────────────────────────────────

  /// Returns a 0..1 value for the cargo-leg progress slider:
  /// - GPS branch: `1 - driverRemaining / totalPickupToDropoff` (real geography)
  /// - Time branch: elapsed / ETA (fallback when no GPS fix)
  /// Both branches are clamped to [0.05, 0.95] and monotonic (never regress).
  double _computeTripProgress(
    HaulageBooking booking, {
    ProviderLocation? location,
  }) {
    final prev = _state.tripProgress;

    final cargoStatuses = [
      HaulingBookingStatus.pickedUp,
      HaulingBookingStatus.enRouteDelivery,
    ];
    if (!cargoStatuses.contains(booking.status)) return prev;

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
      final etaMinutes = (totalKm / 30.0 * 60).ceil().clamp(1, 300);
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
    } on ApiException catch (e) {
      if (generation != _stateGeneration) return;
      // The booking is gone or no longer ours: polling again cannot recover it.
      if (isBookingGone(e)) {
        _stopPolling();
        _stopLocationPolling();
        _stopSearchTimeout();
        _emit(
          _state.copyWith(
            status: HaulingFlowStatus.error,
            isLoading: false,
            error:
                'We could not load this booking any more. '
                'Check your trips for its latest status.',
          ),
        );
      }
    } catch (_) {
      // Transient network failure: the next tick retries.
    } finally {
      _pollInFlight = false;
    }
  }

  Future<void> _applyBookingUpdate(HaulageBooking booking) async {
    final status = booking.status;

    if (status.isTerminal) {
      _stopPolling();
      final flowStatus = status == HaulingBookingStatus.completed
          ? HaulingFlowStatus.completed
          : HaulingFlowStatus.cancelled;
      _emit(_state.copyWith(status: flowStatus, activeBooking: booking));
      // Keep the Trips list in sync with the terminal outcome.
      unawaited(loadHistory());
      return;
    }

    if (status == HaulingBookingStatus.delivered) {
      _stopPolling();
      // The customer may already have reviewed this trip (e.g. from the Trips
      // detail screen). Skip straight to completed instead of offering a form
      // whose submit the server would reject as a duplicate.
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
                status: HaulingFlowStatus.completed,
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
          status: HaulingFlowStatus.review,
          activeBooking: booking,
        ),
      );
      return;
    }

    if (status.isActive) {
      // Trip is live — start streaming the driver's location for the map.
      _startLocationPolling();

      // Anchor the start time the first time we enter the cargo leg so the
      // time-based progress branch has a reference point.
      final cargoStatuses = [
        HaulingBookingStatus.pickedUp,
        HaulingBookingStatus.enRouteDelivery,
      ];
      final startedAt =
          (cargoStatuses.contains(status) && _state.tripStartedAt == null)
          ? DateTime.now()
          : _state.tripStartedAt;

      _emit(
        _state.copyWith(
          status: HaulingFlowStatus.activeTrip,
          activeBooking: booking,
          tripStartedAt: startedAt,
          tripProgress: _computeTripProgress(booking),
        ),
      );
      // Load the assigned provider/truck snapshot if not yet loaded.
      _maybeFetchProviderAndTruckInfo(booking);
      // The delivery code is generated once the driver starts hauling. Every
      // poll retries until it arrives, so one failed fetch is not final.
      if (status == HaulingBookingStatus.enRouteDelivery &&
          _state.deliveryVerification == null) {
        unawaited(_fetchDeliveryCode());
      }
      return;
    }

    // searching: pendingMatch or awaitingAcceptance
    // Load provider snapshot when we know the provider (awaitingAcceptance).
    // When the booking dropped back to pendingMatch (provider timed out or
    // rejected), clear the previous driver so the searching view returns to the
    // "connecting" placeholder instead of showing a stale driver.
    _emit(
      _state.copyWith(
        activeBooking: booking,
        clearProviderSnapshot: booking.providerId == null,
      ),
    );
    _maybeFetchProviderAndTruckInfo(booking);
  }

  /// Loads the assigned provider (and truck, when present) for the booking once
  /// a provider is known. The truck is optional: a provider that used "Go
  /// Online" is matched without a specific truck, so `truckId` is null — the
  /// driver card renders fine without it, but the provider details must still
  /// show (otherwise the customer is stuck on the shimmer placeholder).
  void _maybeFetchProviderAndTruckInfo(HaulageBooking booking) {
    final providerId = booking.providerId;
    if (providerId == null) return;
    final token = _accessToken();
    if (token == null) return;

    // Phone is only released once the driver accepts, so refetch until it is.
    final known = _state.providerSnapshot;
    if (known?.id != providerId ||
        (booking.status.isActive && (known?.phone ?? '').isEmpty)) {
      _api
          .getBookingProvider(accessToken: token, bookingId: booking.id)
          .then((p) {
            if (p == null || _state.activeBooking?.id != booking.id) return;
            _emit(_state.copyWith(providerSnapshot: p));
          })
          .catchError((_) {});
    }

    final truckId = booking.truckId;
    if (truckId != null && _state.truckSnapshot?.id != truckId) {
      _api
          .getBookingTruck(accessToken: token, bookingId: booking.id)
          .then((t) {
            if (t == null || _state.activeBooking?.id != booking.id) return;
            _emit(_state.copyWith(truckSnapshot: t));
          })
          .catchError((_) {});
    }
  }

  // ─── Handover verification ─────────────────────────────────────────────────

  /// Submits the driver's pickup credential (scanned or typed) for the
  /// customer to verify. On success, the driver's own "confirm pickup"
  /// action becomes unblocked server-side.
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

  /// Returns a finished flow to idle so the next booking starts clean. A flow
  /// still in progress (including one being filled in) is left untouched.
  /// Unmatched bookings land on [HaulingFlowStatus.cancelled]; a submitted or
  /// skipped review lands on [HaulingFlowStatus.completed].
  void resetIfFinished() {
    const finished = {
      HaulingFlowStatus.completed,
      HaulingFlowStatus.cancelled,
      HaulingFlowStatus.error,
    };
    if (finished.contains(_state.status)) reset();
  }

  void reset() {
    _bumpGeneration();
    _stopPolling();
    _clearCreateKey();
    _emit(const HaulingBookingState.idle());
    // tripProgress/tripStartedAt are reset by the idle constructor defaults.
  }

  void backToDetails() {
    _emit(_state.copyWith(status: HaulingFlowStatus.details, clearFare: true));
  }

  void backToPackageInfo() {
    _emit(
      _state.copyWith(status: HaulingFlowStatus.packageInfo, clearError: true),
    );
  }

  void backToLocationEntry() {
    _emit(
      _state.copyWith(
        status: HaulingFlowStatus.locationEntry,
        clearError: true,
      ),
    );
  }

  // ─── Utilities ─────────────────────────────────────────────────────────────

  static const genericErrorMessage = 'Something went wrong. Please try again.';

  /// Server messages are written for customers; anything else (socket errors,
  /// parse failures) is not, so it is replaced by a generic line.
  @visibleForTesting
  static String errorMessageFor(Object e) {
    if (e is ApiException && e.message.trim().isNotEmpty) return e.message;
    return genericErrorMessage;
  }

  /// A booking the server no longer shows us will not come back by polling.
  @visibleForTesting
  static bool isBookingGone(ApiException e) =>
      e.statusCode == 404 || e.statusCode == 403;

  String _errorMessage(Object e) => errorMessageFor(e);

  /// Drops everything that belongs to one booking so a different booking never
  /// shows the previous trip's code, driver position or review draft.
  HaulingBookingState _withoutBookingScopedState(HaulingBookingState s) {
    return s.copyWith(
      clearDeliveryVerification: true,
      pickupVerifiedLocally: false,
      isResendingCode: false,
      clearProviderSnapshot: true,
      clearTripProgress: true,
      reviewRating: 0,
      reviewText: '',
      clearRecommendsDriver: true,
    );
  }

  @override
  void dispose() {
    _stopPolling();
    _stopSearchTimeout();
    _stopLocationPolling();
    _stopRealtime();
    super.dispose();
  }
}
