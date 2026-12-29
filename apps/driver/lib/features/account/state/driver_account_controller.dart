import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/foundation.dart';
import 'package:karryam_driver_host/karryam_driver_host.dart';

import '../data/driver_api.dart';
import '../data/driver_session_store.dart';
import '../models/driver_models.dart';

enum DriverAuthStatus {
  /// Restoring a saved session on launch.
  checking,
  signedOut,
  codeSent,
  signedIn,
}

/// The driver's one account: signing in, the services they work in, the
/// combined wallet, and which mode is open.
///
/// It is also what every hosted mode asks for its tokens ([grant]). A mode
/// never refreshes on its own; the driver session here is the only one that
/// refreshes, and mode tokens are issued from it.
class DriverAccountController extends ChangeNotifier {
  DriverAccountController({
    required DriverApi api,
    required DriverSessionStore store,
    DateTime Function()? clock,
  }) : _api = api,
       _store = store,
       _now = clock ?? DateTime.now;

  final DriverApi _api;
  final DriverSessionStore _store;
  final DateTime Function() _now;

  /// A token used within this long of its expiry is renewed first, so it
  /// never runs out in the middle of a request.
  static const refreshMargin = Duration(seconds: 60);

  DriverAuthStatus _status = DriverAuthStatus.checking;
  DriverAuthStatus get status => _status;

  bool _busy = false;

  /// A sign-in step is in flight.
  bool get busy => _busy;

  String? _error;

  /// Why the last sign-in step failed.
  String? get error => _error;

  bool _useEmail = false;
  bool get useEmail => _useEmail;

  String _identifier = '';

  /// The phone number or email the code went to.
  String get identifier => _identifier;

  SignInChallenge? _challenge;

  /// The code, only when a development server sends it back.
  String? get debugOtp => _challenge?.debugOtp;

  DriverTokens? _tokens;

  DriverHome? _home;

  /// The driver and their services; null until first loaded.
  DriverHome? get home => _home;

  bool _homeLoading = false;
  bool get homeLoading => _homeLoading;

  String? _homeError;

  /// Why the services could not be loaded.
  String? get homeError => _homeError;

  WalletBalance? _wallet;

  /// The combined balance; null when it could not be read.
  WalletBalance? get wallet => _wallet;

  DriverLine? _openMode;

  /// The mode on screen; null while the mode picker shows.
  DriverLine? get openMode => _openMode;

  int _modeGeneration = 0;

  /// Bumped each time a mode opens, so a reopened mode starts fresh.
  int get modeGeneration => _modeGeneration;

  DriverLine? _joining;

  /// The mode being joined right now.
  DriverLine? get joining => _joining;

  String? _notice;

  /// A message for the mode picker (why a mode closed or could not open).
  String? get notice => _notice;

  final Map<DriverLine, ModeGrant> _grants = {};
  Future<bool>? _refreshing;

  // ─── Launch ──────────────────────────────────────────────────────────────

  /// Restores a saved session and reopens the mode the driver was in.
  Future<void> initialize() async {
    final saved = await _store.readTokens();
    if (saved == null) {
      _status = DriverAuthStatus.signedOut;
      notifyListeners();
      return;
    }
    _tokens = saved;
    // A stale access token must never reach the first real request, so the
    // session is rotated now. Refused means signed out; a network failure
    // keeps the saved session and the picker offers a retry.
    try {
      await _rotate(saved);
    } on ApiException catch (error) {
      if (_isUnauthorized(error)) {
        await _store.clear();
        _tokens = null;
        _status = DriverAuthStatus.signedOut;
        notifyListeners();
        return;
      }
    }
    _status = DriverAuthStatus.signedIn;
    notifyListeners();
    await refreshHome();
    final last = await _store.readLastMode();
    if (last != null && _home?.enrollment(last) != null) {
      _open(last);
    }
  }

  // ─── Sign-in ─────────────────────────────────────────────────────────────

  void setUseEmail(bool value) {
    _useEmail = value;
    _error = null;
    notifyListeners();
  }

  /// Sends a code to [identifier] (a phone number, or an email address when
  /// [useEmail] is set).
  Future<void> start(String identifier) async {
    final value = identifier.trim();
    if (value.isEmpty) {
      _error = _useEmail
          ? 'Enter your email address.'
          : 'Enter your phone number.';
      notifyListeners();
      return;
    }
    await _step(() async {
      _challenge = _useEmail
          ? await _api.start(email: value)
          : await _api.start(phone: value);
      _identifier = value;
      _status = DriverAuthStatus.codeSent;
    });
  }

  Future<void> resendCode() => start(_identifier);

  Future<void> verify(String code) async {
    final challenge = _challenge;
    if (challenge == null || _busy) return;
    await _step(() async {
      final result = await _api.verify(
        phone: _useEmail ? null : _identifier,
        email: _useEmail ? _identifier : null,
        challengeId: challenge.challengeId,
        code: code.trim(),
      );
      _tokens = result.tokens;
      _home = result.home;
      _challenge = null;
      await _store.writeTokens(result.tokens);
      _status = DriverAuthStatus.signedIn;
    });
    if (_status == DriverAuthStatus.signedIn) unawaited(refreshHome());
  }

  void backToSignIn() {
    _challenge = null;
    _error = null;
    _status = DriverAuthStatus.signedOut;
    notifyListeners();
  }

  Future<void> _step(Future<void> Function() body) async {
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await body();
    } on ApiException catch (error) {
      _error = _describe(error);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  // ─── Services ────────────────────────────────────────────────────────────

  /// Reloads the driver's services (with whether each is online) and the
  /// combined wallet.
  Future<void> refreshHome() async {
    if (_tokens == null) return;
    _homeLoading = true;
    _homeError = null;
    notifyListeners();
    try {
      _home = await _authed(_api.me);
    } on DriverSignedOut {
      return;
    } on ApiException catch (error) {
      _homeError = _describe(error);
    } finally {
      _homeLoading = false;
      notifyListeners();
    }
    // The balance is a nice-to-have on the picker: a failure leaves it out.
    try {
      _wallet = await _authed(_api.walletBalance);
    } on DriverSignedOut {
      return;
    } on ApiException {
      _wallet = null;
    }
    notifyListeners();
  }

  /// Opens [line]. Refused (with a [notice]) while the driver is online or on
  /// a job in another mode: only one mode at a time can match the driver.
  /// The server enforces the same rule when a mode goes online.
  Future<bool> enterMode(DriverLine line) async {
    _notice = null;
    await refreshHome();
    final home = _home;
    if (home == null || home.enrollment(line) == null) {
      _notice ??= 'That service could not be opened. Pull down to try again.';
      notifyListeners();
      return false;
    }
    final busy = home.busyElsewhere(line);
    if (busy != null) {
      final what = (busy.activeJob ?? false) ? 'on a job' : 'online';
      _notice =
          'You are $what in ${busy.label}. Finish or go offline there before '
          'opening ${home.enrollment(line)!.label}.';
      notifyListeners();
      return false;
    }
    _open(line);
    return true;
  }

  void _open(DriverLine line) {
    _openMode = line;
    _modeGeneration++;
    _notice = null;
    unawaited(_store.writeLastMode(line));
    notifyListeners();
  }

  /// Joins [line] and opens it; the mode's own onboarding takes over.
  Future<void> join(DriverLine line) async {
    if (_joining != null) return;
    _joining = line;
    _notice = null;
    notifyListeners();
    try {
      await _authed((token) => _api.enroll(token, line));
      await enterMode(line);
    } on DriverSignedOut {
      return;
    } on ApiException catch (error) {
      _notice = _describe(error);
    } finally {
      _joining = null;
      notifyListeners();
    }
  }

  /// Back to the mode picker. Runs after the current frame: a mode can ask
  /// for this from inside its own state changes.
  void leaveMode({String? message}) {
    scheduleMicrotask(() {
      if (_openMode == null) return;
      _openMode = null;
      _notice = message;
      unawaited(_store.writeLastMode(null));
      notifyListeners();
      unawaited(refreshHome());
    });
  }

  void dismissNotice() {
    _notice = null;
    notifyListeners();
  }

  // ─── Mode tokens ─────────────────────────────────────────────────────────

  /// A token for [line], from the cache while it is still good.
  Future<ModeGrant> grant(DriverLine line, {bool renew = false}) async {
    final cached = _grants[line];
    if (!renew && cached != null && !cached.expiresWithin(refreshMargin, now: _now())) {
      return cached;
    }
    final fresh = await _authed((token) => _api.modeSession(token, line));
    _grants[line] = fresh;
    return fresh;
  }

  // ─── Session ─────────────────────────────────────────────────────────────

  /// Runs [call] with a live access token: renewed first when it is about to
  /// run out, and once more if the server still refuses it. A refused renewal
  /// signs the driver out and throws [DriverSignedOut].
  Future<T> _authed<T>(Future<T> Function(String token) call) async {
    var tokens = _tokens;
    if (tokens == null) throw const DriverSignedOut();
    if (tokens.expiresWithin(refreshMargin, _now())) {
      await _refreshOrSignOut();
      tokens = _tokens!;
    }
    try {
      return await call(tokens.accessToken);
    } on ApiException catch (error) {
      if (!_isUnauthorized(error)) rethrow;
      await _refreshOrSignOut();
      return call(_tokens!.accessToken);
    }
  }

  Future<void> _refreshOrSignOut() async {
    final ok = await (_refreshing ??= _refreshOnce().whenComplete(
      () => _refreshing = null,
    ));
    if (!ok) {
      await _signOutLocally('Your session ended. Please sign in again.');
      throw const DriverSignedOut();
    }
  }

  /// One refresh at a time: the server rotates the refresh token, so two
  /// concurrent refreshes would revoke each other. Network failures are
  /// passed on; only a refusal returns false.
  Future<bool> _refreshOnce() async {
    final tokens = _tokens;
    if (tokens == null) return false;
    try {
      await _rotate(tokens);
      return true;
    } on ApiException catch (error) {
      if (_isUnauthorized(error)) return false;
      rethrow;
    }
  }

  Future<void> _rotate(DriverTokens tokens) async {
    final next = await _api.refresh(tokens.refreshToken);
    _tokens = next;
    // Rotating ends the mode sessions issued for the old session, so their
    // tokens stop working: the next grant asks for new ones.
    _grants.clear();
    await _store.writeTokens(next);
  }

  /// Signs the driver out of Karryam Driver and every mode. Runs after the
  /// current frame, like [leaveMode].
  Future<void> signOut() {
    final done = Completer<void>();
    scheduleMicrotask(() async {
      final tokens = _tokens;
      if (tokens != null) {
        try {
          await _api.logout(tokens.refreshToken);
        } on ApiException {
          // The local session goes regardless.
        }
      }
      await _signOutLocally(null);
      done.complete();
    });
    return done.future;
  }

  Future<void> _signOutLocally(String? message) async {
    await _store.clear();
    _tokens = null;
    _home = null;
    _wallet = null;
    _openMode = null;
    _grants.clear();
    _challenge = null;
    _notice = null;
    _error = message;
    _status = DriverAuthStatus.signedOut;
    notifyListeners();
  }

  static bool _isUnauthorized(ApiException error) =>
      error.statusCode == 401 || error.code == ApiErrorCode.unauthorized;

  static String _describe(ApiException error) {
    if (error.code == ApiErrorCode.network) {
      return 'Could not reach Karryam. Check your connection and try again.';
    }
    if (error.fields.isNotEmpty) {
      return error.fields.map((f) => f.message).join(' ');
    }
    return error.message;
  }
}
