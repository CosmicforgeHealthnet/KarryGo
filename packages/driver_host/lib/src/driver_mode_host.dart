import 'package:flutter/widgets.dart';

/// A mode's own access token for the signed-in driver's account in that mode.
@immutable
class ModeGrant {
  const ModeGrant({
    required this.serviceLine,
    required this.providerId,
    required this.accessToken,
    required this.expiresAt,
    required this.signIn,
  });

  /// `taxi`, `dispatch` or `hauling`.
  final String serviceLine;

  /// The driver's account id in this mode.
  final String providerId;

  final String accessToken;
  final DateTime expiresAt;

  /// The mode's own sign-in result, as its sign-in endpoint would return it:
  /// the driver's account in that mode and its fleet details, with
  /// [accessToken] filled in. The refresh token is empty: a hosted mode never
  /// refreshes on its own, it asks the host for a new grant.
  final Map<String, dynamic> signIn;

  /// Whether the token runs out within [margin].
  bool expiresWithin(Duration margin, {DateTime? now}) =>
      !(now ?? DateTime.now()).add(margin).isBefore(expiresAt);
}

/// The driver is no longer signed in to Karryam Driver, so no grant can be
/// issued. The host has already started taking the driver back to sign-in.
class DriverSignedOut implements Exception {
  const DriverSignedOut([this.message = 'You are signed out.']);
  final String message;

  @override
  String toString() => 'DriverSignedOut: $message';
}

/// What a mode can ask of the app hosting it.
abstract interface class DriverModeHost {
  /// The mode this host runs: `taxi`, `dispatch` or `hauling`.
  String get serviceLine;

  /// A token for this mode. A cached one is returned while it is still good;
  /// [renew] asks for a new one (after a request came back unauthorized).
  ///
  /// Throws [DriverSignedOut] when the driver's own session is gone, and
  /// other errors (network, server) as they come.
  Future<ModeGrant> grant({bool renew = false});

  /// Leaves this mode for the mode picker. The driver stays signed in.
  /// [message], when given, is shown there (for example why the mode could
  /// not open).
  void leave({String? message});

  /// Signs the driver out of Karryam Driver altogether.
  Future<void> signOut();
}

/// Puts a [DriverModeHost] above a mode's app, so any screen in it can find
/// the host (for example to offer "Switch service").
class DriverModeHostScope extends InheritedWidget {
  const DriverModeHostScope({
    super.key,
    required this.host,
    required super.child,
  });

  final DriverModeHost host;

  /// The host above [context], or null when the mode runs as its own app.
  static DriverModeHost? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<DriverModeHostScope>()
      ?.host;

  @override
  bool updateShouldNotify(DriverModeHostScope oldWidget) =>
      host != oldWidget.host;
}

/// The words every mode uses for leaving to the mode picker, so they read the
/// same in all three.
abstract final class DriverHostCopy {
  static const switchService = 'Switch service';
  static const switchServiceHint = 'Taxi, bike delivery or haulage';
}
