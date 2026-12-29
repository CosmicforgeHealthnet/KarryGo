import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/foundation.dart';
import 'package:karryam_driver_host/karryam_driver_host.dart';

import '../data/provider_auth_api.dart';
import '../data/provider_session_store.dart';
import '../models/provider_auth_models.dart';

enum ProviderAuthStatus {
  /// Restoring a saved session on launch.
  checking,
  phoneEntry,
  otpVerification,
  authenticated,
}

@immutable
class ProviderAuthState {
  const ProviderAuthState({
    required this.status,
    this.isLoading = false,
    this.error,
    this.phone = '',
    this.email = '',
    this.useEmail = false,
    this.challenge,
    this.session,
  });

  const ProviderAuthState.checking()
    : this(status: ProviderAuthStatus.checking);

  final ProviderAuthStatus status;
  final bool isLoading;
  final String? error;
  final String phone;
  final String email;

  /// Signing in with an email address rather than a phone number.
  final bool useEmail;

  /// Where the code was sent, for the code screen.
  String get destination => useEmail ? email : phone;
  final OtpChallenge? challenge;
  final ProviderSession? session;

  String? get accessToken => session?.accessToken;
  TaxiProvider? get provider => session?.provider;

  ProviderAuthState copyWith({
    ProviderAuthStatus? status,
    bool? isLoading,
    String? error,
    bool clearError = false,
    String? phone,
    String? email,
    bool? useEmail,
    OtpChallenge? challenge,
    ProviderSession? session,
    bool clearSession = false,
  }) {
    return ProviderAuthState(
      status: status ?? this.status,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      phone: phone ?? this.phone,
      email: email ?? this.email,
      useEmail: useEmail ?? this.useEmail,
      challenge: challenge ?? this.challenge,
      session: clearSession ? null : (session ?? this.session),
    );
  }
}

/// Drives OTP sign-in (phone or email) and keeps the session fresh.
class ProviderAuthController extends ChangeNotifier {
  ProviderAuthController({
    required ProviderAuthApi api,
    required ProviderSessionStore sessionStore,
    DriverModeHost? host,
  }) : _api = api,
       _store = sessionStore,
       _host = host;

  final ProviderAuthApi _api;
  final ProviderSessionStore _store;

  /// Set when the app runs inside Karryam Driver: the driver signed in there,
  /// and the host issues this mode's tokens. Null when run on its own.
  final DriverModeHost? _host;

  ProviderAuthState _state = const ProviderAuthState.checking();
  ProviderAuthState get state => _state;

  void _emit(ProviderAuthState next) {
    // A hosted mode has no sign-in screens of its own: wherever it would show
    // one, the driver goes back to the host's mode picker instead.
    final host = _host;
    if (host != null &&
        (next.status == ProviderAuthStatus.phoneEntry ||
            next.status == ProviderAuthStatus.otpVerification)) {
      host.leave(message: next.error);
      return;
    }
    _state = next;
    _keepSessionFresh();
    notifyListeners();
  }

  /// Access tokens last an hour. While signed in, the session is refreshed
  /// well before that, so a long shift never hits an expired token.
  static const _refreshEvery = Duration(minutes: 40);
  Timer? _refreshTimer;

  void _keepSessionFresh() {
    if (_state.status == ProviderAuthStatus.authenticated) {
      _refreshTimer ??= Timer.periodic(
        _refreshEvery,
        (_) => tryRefreshSession(),
      );
    } else {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    }
  }

  /// One refresh at a time: the server rotates the refresh token, so two
  /// concurrent refreshes would revoke each other.
  Future<bool>? _refreshing;

  /// Rotates the session. Returns whether the driver is still signed in.
  Future<bool> tryRefreshSession() {
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<bool> _refresh() async {
    final host = _host;
    if (host != null) {
      try {
        final grant = await host.grant(renew: true);
        _emit(_state.copyWith(session: ProviderSession.fromJson(grant.signIn)));
        return true;
      } catch (_) {
        return false;
      }
    }
    final session = _state.session;
    if (session == null || session.refreshToken.isEmpty) return false;
    try {
      final next = await _api.refresh(refreshToken: session.refreshToken);
      await _store.write(next);
      _emit(_state.copyWith(session: next));
      return true;
    } on ApiException {
      return false;
    }
  }

  /// Reloads the driver's profile (statuses change as documents are
  /// reviewed) and folds it into the session.
  Future<void> refreshProfile() async {
    final token = _state.accessToken;
    if (token == null) return;
    try {
      applyProviderUpdate(await _api.getProfile(accessToken: token));
    } on ApiException {
      // Keep what we have; screens offer their own retry.
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  /// Restores a saved session, refreshing it so a stale access token never
  /// reaches the first real request. A failed refresh is a clean sign-out,
  /// not an error screen.
  Future<void> initialize() async {
    final host = _host;
    if (host != null) return _startHosted(host);
    final saved = await _store.read();
    if (saved == null || saved.refreshToken.isEmpty) {
      _emit(const ProviderAuthState(status: ProviderAuthStatus.phoneEntry));
      return;
    }
    try {
      final session = await _api.refresh(refreshToken: saved.refreshToken);
      await _store.write(session);
      _emit(
        ProviderAuthState(
          status: ProviderAuthStatus.authenticated,
          session: session,
        ),
      );
    } on ApiException {
      await _store.clear();
      _emit(const ProviderAuthState(status: ProviderAuthStatus.phoneEntry));
    }
  }

  /// Opens the mode with a token from the host. A signed-out driver is the
  /// host's to handle; any other failure goes back to the mode picker with
  /// the reason.
  Future<void> _startHosted(DriverModeHost host) async {
    try {
      final grant = await host.grant();
      _emit(
        ProviderAuthState(
          status: ProviderAuthStatus.authenticated,
          session: ProviderSession.fromJson(grant.signIn),
        ),
      );
    } on DriverSignedOut {
      return;
    } on ApiException catch (error) {
      host.leave(message: error.message);
    } catch (_) {
      host.leave(message: 'Taxi could not open. Please try again.');
    }
  }

  /// Switches the sign-in screen between phone and email.
  void setUseEmail(bool useEmail) =>
      _emit(_state.copyWith(useEmail: useEmail, clearError: true));

  Future<void> startAuth(String phone) async {
    final trimmed = phone.trim();
    if (trimmed.isEmpty) {
      _emit(_state.copyWith(error: 'Enter your phone number.'));
      return;
    }
    _emit(
      _state.copyWith(
        isLoading: true,
        clearError: true,
        phone: trimmed,
        useEmail: false,
      ),
    );
    await _start(() => _api.startAuth(phone: trimmed));
  }

  /// Email sign-in: the code arrives by email.
  Future<void> startEmailAuth(String email) async {
    final trimmed = email.trim().toLowerCase();
    final at = trimmed.indexOf('@');
    if (at < 1 || at == trimmed.length - 1) {
      _emit(_state.copyWith(error: 'Enter a valid email address.'));
      return;
    }
    _emit(
      _state.copyWith(
        isLoading: true,
        clearError: true,
        email: trimmed,
        useEmail: true,
      ),
    );
    await _start(() => _api.startAuth(email: trimmed));
  }

  /// Sends a fresh code to the same phone number or email address.
  Future<void> resendCode() async {
    if (_state.isLoading) return;
    final useEmail = _state.useEmail;
    final email = _state.email;
    final phone = _state.phone;
    _emit(_state.copyWith(isLoading: true, clearError: true));
    await _start(
      () => useEmail
          ? _api.startAuth(email: email)
          : _api.startAuth(phone: phone),
    );
  }

  Future<void> _start(Future<OtpChallenge> Function() start) async {
    try {
      final challenge = await start();
      _emit(
        _state.copyWith(
          status: ProviderAuthStatus.otpVerification,
          isLoading: false,
          challenge: challenge,
        ),
      );
    } on ApiException catch (e) {
      _emit(_state.copyWith(isLoading: false, error: e.message));
    }
  }

  Future<void> verifyOtp(String otp) async {
    final challenge = _state.challenge;
    if (challenge == null) return;
    if (otp.trim().length < 4) {
      _emit(_state.copyWith(error: 'Enter the code we sent you.'));
      return;
    }
    _emit(_state.copyWith(isLoading: true, clearError: true));
    try {
      final session = await _api.verifyAuth(
        phone: _state.useEmail ? null : _state.phone,
        email: _state.useEmail ? _state.email : null,
        challengeId: challenge.challengeId,
        otp: otp.trim(),
      );
      await _store.write(session);
      _emit(
        ProviderAuthState(
          status: ProviderAuthStatus.authenticated,
          session: session,
        ),
      );
    } on ApiException catch (e) {
      _emit(_state.copyWith(isLoading: false, error: e.message));
    }
  }

  void backToPhoneEntry() {
    _emit(
      _state.copyWith(status: ProviderAuthStatus.phoneEntry, clearError: true),
    );
  }

  /// Reflects a profile change (e.g. the parcel toggle) back into the session
  /// so every screen reading it stays in step without a re-login.
  void applyProviderUpdate(TaxiProvider provider) {
    final session = _state.session;
    if (session == null) return;
    final next = session.withProvider(provider);
    _emit(_state.copyWith(session: next));
    unawaitedWrite(next);
  }

  void unawaitedWrite(ProviderSession session) {
    // Fire-and-forget: a failed persist only costs a re-login next launch.
    _store.write(session);
  }

  Future<void> logout() async {
    final host = _host;
    if (host != null) return host.signOut();
    final session = _state.session;
    if (session != null && session.refreshToken.isNotEmpty) {
      try {
        await _api.logout(refreshToken: session.refreshToken);
      } on ApiException {
        // Server-side revocation failed; the local session still goes.
      }
    }
    await _store.clear();
    _emit(const ProviderAuthState(status: ProviderAuthStatus.phoneEntry));
  }

  /// Called when any authenticated request comes back 401: the session is
  /// gone server-side, so drop it here rather than leaving the driver on a
  /// screen whose every action will fail.
  Future<void> handleAuthFailure() async {
    if (_state.status != ProviderAuthStatus.authenticated) return;
    // An expired access token is not a lost session: refresh first, and only
    // sign the driver out when the refresh itself is refused.
    if (await tryRefreshSession()) return;
    if (_state.status != ProviderAuthStatus.authenticated) return;
    final host = _host;
    if (host != null) return host.signOut();
    await _store.clear();
    _emit(
      const ProviderAuthState(
        status: ProviderAuthStatus.phoneEntry,
        error: 'Your session expired. Please sign in again.',
      ),
    );
  }
}
