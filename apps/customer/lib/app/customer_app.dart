import '../features/chat/customer_chat_backend.dart';
import 'package:karryam_chat/karryam_chat.dart';
import 'package:flutter/services.dart';
import '../core/customer_appearance.dart';
import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../features/mock/customer_mock_backend.dart';
import '../features/mock/customer_mock_scope.dart';

import '../core/config/customer_app_config.dart';
import '../core/cosmicforge_logistics_app_theme.dart';
import '../core/tour/customer_tour_store.dart';
import '../features/auth/data/customer_auth_api.dart';
import '../features/auth/data/customer_session_store.dart';
import '../features/auth/models/customer_auth_models.dart';
import '../features/auth/state/customer_auth_controller.dart';
import '../features/commerce/data/commerce_api.dart';
import '../features/commerce/state/commerce_controller.dart';
import '../features/dispatch/data/dispatch_api.dart';
import '../features/dispatch/state/dispatch_booking_controller.dart';
import '../features/taxi/data/taxi_api.dart';
import '../features/taxi/state/taxi_booking_controller.dart';
import '../features/hauling/data/customer_realtime_listener.dart';
import '../features/hauling/data/hauling_api.dart';
import '../features/hauling/data/places_api.dart';
import '../features/hauling/state/hauling_booking_controller.dart';
import '../features/media/data/media_file_api.dart';
import '../features/media/data/media_upload_service.dart';
import '../features/notifications/data/firebase_push.dart';
import '../features/notifications/data/notification_api.dart';
import '../features/notifications/data/push_registration_service.dart';
import '../features/notifications/state/notification_controller.dart';
import '../features/support/data/support_api.dart';
import '../shared/trip/trip_safety_actions.dart';
import '../features/wallet/data/wallet_api.dart';
import '../features/auth/ui/otp_verification_screen.dart';
import '../features/auth/ui/phone_entry_screen.dart';
import '../features/auth/ui/splash_screen.dart';
import '../features/home/ui/customer_home_screen.dart';
import '../features/onboarding/ui/onboarding_screen.dart';
import '../features/profile_setup/ui/all_set_screen.dart';
import '../features/profile_setup/ui/photo_upload_screen.dart';
import '../features/profile_setup/ui/profile_details_screen.dart';

class CustomerApp extends StatefulWidget {
  const CustomerApp({
    super.key,
    this.controller,
    this.autoInitialize = true,
    this.mock = false,
    this.onSourceChanged,
    this.onReplay,
    this.mockBackend,
  });

  final CustomerAuthController? controller;
  final bool autoInitialize;
  final bool mock;
  final ValueChanged<bool>? onSourceChanged;
  final VoidCallback? onReplay;
  final CustomerMockBackend? mockBackend;
  bool get preview => mock && !kReleaseMode;

  @override
  State<CustomerApp> createState() => _CustomerAppState();
}

class _CustomerAppState extends State<CustomerApp> {
  // Root navigator key so a session-end (logout / 401 expiry) can pop any
  // pushed screens (booking flow, profile edit, …) and reveal the login screen
  // underneath, instead of leaving the cleared session hidden behind them.
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  final _appearance = CustomerAppearanceController();
  late final CustomerAuthController _controller;
  late final CustomerMockBackend? _mockBackend = widget.preview
      ? (widget.mockBackend ?? CustomerMockBackend())
      : null;
  late final bool _ownsController;
  late final SupportApi _supportApi;
  late final WalletApi _walletApi;
  late final CustomerAuthApi _authApi;
  late final MediaUploadService _mediaUploadService;
  late final HaulingBookingController _haulingController;
  late final DispatchBookingController _dispatchController;
  late final TaxiBookingController _taxiController;
  late final CommerceController _commerceController;
  late final PlacesApi _placesApi;
  late final NotificationApi _notificationApi;
  late final NotificationController _notificationController;
  // First-login spotlight tour. A real secure-storage flag in production; a
  // pre-seeded in-memory flag in preview/tests so the overlay never auto-opens
  // there (it can still be replayed from Profile).
  static const _tourId = 'home.v1';
  late final AppTourController _tourController = AppTourController(
    tourId: _tourId,
    scope: 'customer.home.tour',
    store: widget.preview
        ? MemoryTourStore(seen: {_tourId})
        : SecureCustomerTourStore(),
  );

  /// Chat and calls with vendors and riders; connected while signed in.
  late final ChatHub _chat = ChatHub(
    storage: CustomerChatStorage(),
    copy: ChatCopy.customer,
  );
  StreamSubscription<String>? _fcmTokenRefreshSub;
  StreamSubscription<dynamic>? _fcmForegroundSub;

  @override
  void initState() {
    super.initState();
    _appearance.load();

    _ownsController = widget.controller == null;
    if (_ownsController) {
      _controller = _buildController();
    } else {
      _initApis();
      _controller = widget.controller!;
    }

    _initHaulingController();

    if (widget.autoInitialize) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _controller.initialize();
      });
    }
  }

  /// Chat runs while a customer is signed in to the live service, and stops
  /// on sign-out. The preview's mock backend has no chat.
  void _syncChat(CustomerAuthState state) {
    final session = state.session;
    final live =
        !widget.preview &&
        state.status == CustomerAuthStatus.authenticated &&
        session != null;
    unawaited(
      _chat.connect(
        live
            ? CustomerChatBackend(
                customerId: session.customer.id,
                apiBaseUrl:
                    CustomerAppConfig.fromEnvironment().customerApiBaseUrl,
                auth: _controller,
              )
            : null,
      ),
    );
  }

  @override
  void dispose() {
    _chat.dispose();
    _appearance.dispose();
    _fcmTokenRefreshSub?.cancel();
    _fcmForegroundSub?.cancel();
    if (_ownsController) _controller.dispose();
    _haulingController.dispose();
    _dispatchController.dispose();
    _commerceController.dispose();
    _taxiController.dispose();
    _notificationController.dispose();
    _tourController.dispose();
    _notificationApi.close();
    if (widget.mockBackend == null) _mockBackend?.dispose();
    _supportApi.close();
    _walletApi.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _appearance,
      builder: (context, _) => CustomerAppearance(
        controller: _appearance,
        child: CustomerSupportScope(
          supportApi: _supportApi,
          session: () => _controller.state.session,
          child: MaterialApp(
            title: 'Karryam',
            debugShowCheckedModeBanner: false,
            theme: buildCosmicforgeLogisticsAppTheme(),
            darkTheme: buildCustomerDarkTheme(),
            themeMode: _appearance.mode,
            navigatorKey: _navigatorKey,
            builder: (context, child) {
              final dark = Theme.of(context).brightness == Brightness.dark;
              child = AnnotatedRegion<SystemUiOverlayStyle>(
                value:
                    (dark
                            ? SystemUiOverlayStyle.light
                            : SystemUiOverlayStyle.dark)
                        .copyWith(
                          statusBarColor: Colors.transparent,
                          systemNavigationBarColor: Theme.of(
                            context,
                          ).scaffoldBackgroundColor,
                          systemNavigationBarIconBrightness: dark
                              ? Brightness.light
                              : Brightness.dark,
                        ),
                child: child!,
              );
              // Above the navigator, so order and trip screens find chat.
              child = ChatHubScope(hub: _chat, child: child);
              final backend = _mockBackend;
              if (backend == null) {
                if (kReleaseMode || widget.onSourceChanged == null)
                  return child;
                return Stack(
                  children: [
                    child,
                    Positioned(
                      right: 12,
                      bottom: MediaQuery.paddingOf(context).bottom + 84,
                      child: Material(
                        borderRadius: BorderRadius.circular(24),
                        child: IconButton(
                          // This button sits above Navigator; a Tooltip here has
                          // no Overlay ancestor. Keep its label in semantics instead.
                          icon: const Icon(
                            Icons.science_outlined,
                            semanticLabel: 'Switch to mock data',
                          ),
                          onPressed: () => widget.onSourceChanged?.call(true),
                        ),
                      ),
                    ),
                  ],
                );
              }
              return CustomerMockScope(
                backend: backend,
                child: Stack(
                  children: [
                    child,
                    Positioned(
                      right: 12,
                      bottom: MediaQuery.paddingOf(context).bottom + 84,
                      child: Builder(
                        builder: (context) => Material(
                          color: const Color(0xFF092339),
                          borderRadius: BorderRadius.circular(24),
                          child: IconButton(
                            icon: const Icon(
                              Icons.science_outlined,
                              semanticLabel: 'Mock controls',
                              color: Colors.white,
                            ),
                            onPressed: () => showCustomerMockControls(
                              _navigatorKey.currentContext!,
                              backend,
                              onReplay: widget.onReplay,
                              onLive: widget.onSourceChanged == null
                                  ? null
                                  : () => widget.onSourceChanged?.call(false),
                              onRefresh: () {
                                _haulingController.pokeRefresh();
                                _dispatchController.pokeRefresh();
                                _taxiController.pokeRefresh();
                                if (_controller.state.session != null) {
                                  _commerceController.refreshStorefronts();
                                  _commerceController.loadOrders();
                                  _notificationController.loadFeed();
                                  _haulingController.loadHistory();
                                  _dispatchController.loadHistory();
                                  _taxiController.loadHistory();
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
            home: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final state = _controller.state;
                // Open the realtime feed once authenticated; tear it down otherwise.
                _syncChat(state);
                if (state.status == CustomerAuthStatus.authenticated) {
                  _notificationController.start();
                  // Resume a booking left in progress if the app was closed mid-trip
                  // (both calls are idempotent — see restoreActiveBookingIfAny).
                  _haulingController.restoreActiveBookingIfAny();
                  _dispatchController.restoreActiveBookingIfAny();
                  _taxiController.restoreActiveBookingIfAny();
                } else {
                  _notificationController.stop();
                  // Session ended (logout or expired-token 401): drop any pushed
                  // routes so the pre-auth screen this builder now returns is
                  // actually visible rather than hidden behind a stale screen.
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    _navigatorKey.currentState?.popUntil(
                      (route) => route.isFirst,
                    );
                  });
                }
                final screen = switch (state.status) {
                  CustomerAuthStatus.checking => const SplashScreen(),
                  CustomerAuthStatus.onboarding => OnboardingScreen(
                    controller: _controller,
                    onSourceChanged: kReleaseMode
                        ? null
                        : widget.onSourceChanged,
                  ),
                  CustomerAuthStatus.phoneEntry => PhoneEntryScreen(
                    controller: _controller,
                    state: state,
                  ),
                  CustomerAuthStatus.otpVerification => OtpVerificationScreen(
                    controller: _controller,
                    state: state,
                  ),
                  CustomerAuthStatus.profileDetails => ProfileDetailsScreen(
                    controller: _controller,
                    state: state,
                  ),
                  CustomerAuthStatus.photoUpload => PhotoUploadScreen(
                    controller: _controller,
                    state: state,
                  ),
                  CustomerAuthStatus.allSet ||
                  CustomerAuthStatus.setupComplete => AllSetScreen(
                    controller: _controller,
                    state: state,
                    onReplay: widget.onReplay,
                    onGoLive: () => widget.onSourceChanged?.call(false),
                  ),
                  CustomerAuthStatus.authenticated => IncomingCallListener(
                    hub: _chat,
                    child: CustomerHomeScreen(
                      controller: _controller,
                      state: state,
                      authApi: _authApi,
                      supportApi: _supportApi,
                      walletApi: _walletApi,
                      mediaUploadService: _mediaUploadService,
                      haulingController: _haulingController,
                      dispatchController: _dispatchController,
                      taxiController: _taxiController,
                      commerceController: _commerceController,
                      placesApi: _placesApi,
                      notificationController: _notificationController,
                      tourController: _tourController,
                    ),
                  ),
                };
                return AnimatedSwitcher(
                  duration: Duration(
                    milliseconds: MediaQuery.disableAnimationsOf(context)
                        ? 0
                        : 250,
                  ),
                  child: KeyedSubtree(
                    key: ValueKey(state.status),
                    child: screen,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  // Lazily reaches the controller so a 401 on any authenticated request drives
  // a global logout. Safe even though APIs are built before `_controller` is
  // assigned in the owns-controller path — it is only ever called in response
  // to a network call, long after construction.
  void _onAuthFailure() {
    _controller.handleAuthFailure();
  }

  void _initApis() {
    final config = CustomerAppConfig.fromEnvironment();
    _authApi = CustomerAuthApi(
      config: ApiCoreConfig(baseUrl: config.customerApiBaseUrl),
      client: _mockBackend?.client('customer'),
      onAuthFailure: _onAuthFailure,
    );
    _supportApi = SupportApi(
      accessTokenProvider: () => _controller.state.session?.accessToken,
      client: _mockBackend?.client('support'),
      config: ApiCoreConfig(baseUrl: config.supportApiBaseUrl),
      onAuthFailure: _onAuthFailure,
    );
    _walletApi = WalletApi(
      client: _mockBackend?.client('wallet'),
      config: ApiCoreConfig(baseUrl: config.walletApiBaseUrl),
      onAuthFailure: _onAuthFailure,
    );
    final mediaApi = MediaFileApi(
      config: ApiCoreConfig(baseUrl: config.customerApiBaseUrl),
      sessionStore: SecureCustomerSessionStore(),
    );
    _mediaUploadService = widget.preview
        ? MockMediaUploadService(api: mediaApi, backend: _mockBackend!)
        : MediaUploadService(api: mediaApi);
  }

  void _initHaulingController() {
    final config = CustomerAppConfig.fromEnvironment();
    _placesApi = widget.preview
        ? const MockPlacesApi()
        : PlacesApi(apiKey: config.googleMapsApiKey);
    final haulingApi = HaulingApi(
      client: _mockBackend?.client('hauling'),
      config: ApiCoreConfig(baseUrl: config.haulingApiBaseUrl),
      onAuthFailure: _onAuthFailure,
    );
    _haulingController = HaulingBookingController(
      api: haulingApi,
      authController: _controller,
      walletApi: _walletApi,
      realtimeListenerFactory: widget.preview
          ? null
          : (accessToken, onEvent) => CustomerRealtimeListener(
              fetchToken: (token) =>
                  haulingApi.fetchRealtimeToken(accessToken: token),
              wsUrl: config.notificationWsUrl,
              accessToken: accessToken,
              onEvent: onEvent,
            ),
      savedLocationsLoader: () async {
        final session = _controller.state.session;
        if (session == null) return const <SavedLocation>[];
        return _authApi.getSavedLocations(accessToken: session.accessToken);
      },
    );

    // Bike delivery (dispatch) flow. Realtime mirrors hauling: the token is
    // minted by the dispatch-service notification proxy, the websocket connects
    // directly to notification-service; polling remains the fallback.
    final dispatchApi = DispatchApi(
      client: _mockBackend?.client('dispatch'),
      config: ApiCoreConfig(baseUrl: config.dispatchApiBaseUrl),
      onAuthFailure: _onAuthFailure,
    );
    _dispatchController = DispatchBookingController(
      api: dispatchApi,
      authController: _controller,
      walletApi: _walletApi,
      realtimeListenerFactory: widget.preview
          ? null
          : (accessToken, onEvent) => CustomerRealtimeListener(
              fetchToken: (token) =>
                  dispatchApi.fetchRealtimeToken(accessToken: token),
              wsUrl: config.notificationWsUrl,
              accessToken: accessToken,
              onEvent: onEvent,
            ),
      savedLocationsLoader: () async {
        final session = _controller.state.session;
        if (session == null) return const <SavedLocation>[];
        return _authApi.getSavedLocations(accessToken: session.accessToken);
      },
    );

    // Food and shop ordering from vendor-service. Order screens poll while
    // an order is moving, so no realtime listener is needed here.
    _commerceController = CommerceController(
      api: CommerceApi(
        client: _mockBackend?.client('commerce'),
        config: ApiCoreConfig(baseUrl: config.commerceApiBaseUrl),
        onAuthFailure: _onAuthFailure,
      ),
      authController: _controller,
      walletApi: _walletApi,
      savedLocationsLoader: () async {
        final session = _controller.state.session;
        if (session == null) return const <SavedLocation>[];
        return _authApi.getSavedLocations(accessToken: session.accessToken);
      },
    );

    // Car ride (taxi) flow. No realtime listener: taxi-service exposes
    // neither a customer realtime channel nor a customer-facing
    // driver-location endpoint, so this controller polls only. It does take
    // the wallet client -- rides are wallet-only, like hauling and dispatch.
    final taxiApi = TaxiApi(
      client: _mockBackend?.client('taxi'),
      config: ApiCoreConfig(baseUrl: config.taxiApiBaseUrl),
      onAuthFailure: _onAuthFailure,
    );
    _taxiController = TaxiBookingController(
      api: taxiApi,
      authController: _controller,
      walletApi: _walletApi,
      realtimeListenerFactory: widget.preview
          ? null
          : (accessToken, onEvent) => CustomerRealtimeListener(
              fetchToken: (token) =>
                  taxiApi.fetchRealtimeToken(accessToken: token),
              wsUrl: config.notificationWsUrl,
              accessToken: accessToken,
              onEvent: onEvent,
            ),
      savedLocationsLoader: () async {
        final session = _controller.state.session;
        if (session == null) return const <SavedLocation>[];
        return _authApi.getSavedLocations(accessToken: session.accessToken);
      },
    );

    // Notifications proxy lives on the customer API base; the websocket connects
    // directly to notification-service.
    _notificationApi = NotificationApi(
      client: _mockBackend?.client('customer'),
      config: ApiCoreConfig(baseUrl: config.customerApiBaseUrl),
      onAuthFailure: _onAuthFailure,
    );
    // FCM device registration: NotificationController.start() registers the
    // token once authenticated. Degrades to a no-op when Firebase is not
    // configured on this platform (e.g. iOS until it is registered).
    final pushRegistration = PushRegistrationService(
      api: _notificationApi,
      tokenProvider: FirebasePush.deviceToken,
    );
    _notificationController = NotificationController(
      api: _notificationApi,
      authController: _controller,
      wsUrl: config.notificationWsUrl,
      pushRegistration: widget.preview ? null : pushRegistration,
    );
    if (widget.preview) return;
    // Rotated FCM tokens must be re-registered or background push goes dark.
    _fcmTokenRefreshSub = FirebasePush.tokenRefresh().listen((_) {
      final accessToken = _controller.state.session?.accessToken;
      if (accessToken != null) {
        pushRegistration.register(accessToken: accessToken);
      }
    });
    // Foreground pushes show no system tray entry — refresh the in-app feed and
    // poke the booking poll so the update is visible immediately.
    _fcmForegroundSub = FirebasePush.foregroundMessages().listen((_) {
      _notificationController.loadFeed();
      _haulingController.pokeRefresh();
      _dispatchController.pokeRefresh();
      _taxiController.pokeRefresh();
    });
  }

  CustomerAuthController _buildController() {
    _initApis();
    return CustomerAuthController(
      api: _authApi,
      sessionStore: widget.preview
          ? MemoryCustomerSessionStore()
          : SecureCustomerSessionStore(),
      isMock: widget.preview,
      mediaUploadService: _mediaUploadService,
    );
  }
}
