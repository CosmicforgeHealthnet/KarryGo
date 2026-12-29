import 'package:flutter/foundation.dart';

/// The modes Karryam Driver knows, in display order.
enum DriverLine {
  taxi('taxi', 'Taxi'),
  dispatch('dispatch', 'Bike delivery'),
  hauling('hauling', 'Haulage');

  const DriverLine(this.wire, this.label);

  /// The name the driver account uses.
  final String wire;

  /// The name drivers see when the server sends none.
  final String label;

  static DriverLine? fromWire(String? value) {
    for (final line in values) {
      if (line.wire == value) return line;
    }
    return null;
  }
}

Map<String, dynamic> _map(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};

List<Map<String, dynamic>> _list(Object? raw) => raw is List
    ? [for (final item in raw) if (item is Map) Map<String, dynamic>.from(item)]
    : const [];

@immutable
class DriverProfile {
  const DriverProfile({
    required this.id,
    this.phone,
    this.email,
    this.firstName = '',
    this.lastName = '',
    this.photoUrl = '',
  });

  factory DriverProfile.fromJson(Map<String, dynamic> json) => DriverProfile(
    id: (json['id'] as String?) ?? '',
    phone: json['phone'] as String?,
    email: json['email'] as String?,
    firstName: (json['first_name'] as String?) ?? '',
    lastName: (json['last_name'] as String?) ?? '',
    photoUrl: (json['photo_url'] as String?) ?? '',
  );

  final String id;
  final String? phone;
  final String? email;
  final String firstName;
  final String lastName;
  final String photoUrl;

  /// What to call the driver: their first name, else how they signed in.
  String get greetingName {
    if (firstName.trim().isNotEmpty) return firstName.trim();
    return phone ?? email ?? 'driver';
  }
}

/// A mode the driver has joined.
@immutable
class DriverEnrollment {
  const DriverEnrollment({
    required this.line,
    required this.label,
    required this.providerId,
    this.online,
    this.activeJob,
  });

  /// Null for a mode this app version does not know; such rows are skipped.
  static DriverEnrollment? fromJson(Map<String, dynamic> json) {
    final line = DriverLine.fromWire(json['service_line'] as String?);
    if (line == null) return null;
    return DriverEnrollment(
      line: line,
      label: (json['label'] as String?) ?? line.label,
      providerId: (json['provider_id'] as String?) ?? '',
      online: json['online'] as bool?,
      activeJob: json['active_job'] as bool?,
    );
  }

  final DriverLine line;
  final String label;
  final String providerId;

  /// Live state from the mode; null when it could not be read.
  final bool? online;
  final bool? activeJob;

  /// Online or working in this mode right now.
  bool get busy => (online ?? false) || (activeJob ?? false);
}

/// A mode the driver can still join.
@immutable
class ModeOffer {
  const ModeOffer({required this.line, required this.label});

  static ModeOffer? fromJson(Map<String, dynamic> json) {
    final line = DriverLine.fromWire(json['service_line'] as String?);
    if (line == null) return null;
    return ModeOffer(line: line, label: (json['label'] as String?) ?? line.label);
  }

  final DriverLine line;
  final String label;
}

/// The driver and their services (GET /me).
@immutable
class DriverHome {
  const DriverHome({
    required this.driver,
    this.enrollments = const [],
    this.canJoin = const [],
  });

  factory DriverHome.fromJson(Map<String, dynamic> json) => DriverHome(
    driver: DriverProfile.fromJson(_map(json['driver'])),
    enrollments: [
      for (final raw in _list(json['enrollments']))
        ?DriverEnrollment.fromJson(raw),
    ],
    canJoin: [
      for (final raw in _list(json['can_join']))
        ?ModeOffer.fromJson(raw),
    ],
  );

  final DriverProfile driver;
  final List<DriverEnrollment> enrollments;
  final List<ModeOffer> canJoin;

  DriverEnrollment? enrollment(DriverLine line) {
    for (final e in enrollments) {
      if (e.line == line) return e;
    }
    return null;
  }

  /// The mode the driver is online or working in, other than [except].
  DriverEnrollment? busyElsewhere(DriverLine except) {
    for (final e in enrollments) {
      if (e.line != except && e.busy) return e;
    }
    return null;
  }
}

/// The driver account's own session.
@immutable
class DriverTokens {
  const DriverTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  factory DriverTokens.fromJson(Map<String, dynamic> json, DateTime now) =>
      DriverTokens(
        accessToken: (json['access_token'] as String?) ?? '',
        refreshToken: (json['refresh_token'] as String?) ?? '',
        expiresAt: now.add(
          Duration(seconds: (json['expires_in'] as num?)?.toInt() ?? 0),
        ),
      );

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;

  bool expiresWithin(Duration margin, DateTime now) =>
      !now.add(margin).isBefore(expiresAt);

  Map<String, dynamic> toStorage() => {
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'expires_at': expiresAt.toUtc().toIso8601String(),
  };

  static DriverTokens? fromStorage(Map<String, dynamic> json) {
    final access = json['access_token'] as String?;
    final refresh = json['refresh_token'] as String?;
    final expires = DateTime.tryParse((json['expires_at'] as String?) ?? '');
    if (access == null || refresh == null || refresh.isEmpty || expires == null) {
      return null;
    }
    return DriverTokens(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: expires,
    );
  }
}

/// A sign-in code sent to the driver.
@immutable
class SignInChallenge {
  const SignInChallenge({required this.challengeId, this.debugOtp});

  factory SignInChallenge.fromJson(Map<String, dynamic> json) => SignInChallenge(
    challengeId: (json['challenge_id'] as String?) ?? '',
    debugOtp: json['debug_otp'] as String?,
  );

  final String challengeId;

  /// The code itself, only from a development server.
  final String? debugOtp;
}

/// The result of checking a sign-in code.
@immutable
class SignInResult {
  const SignInResult({required this.tokens, required this.home});
  final DriverTokens tokens;
  final DriverHome home;
}

/// The combined wallet balance shared by every mode, in kobo.
@immutable
class WalletBalance {
  const WalletBalance({required this.availableKobo, required this.pendingKobo});

  factory WalletBalance.fromJson(Map<String, dynamic> json) => WalletBalance(
    availableKobo: (json['available_kobo'] as num?)?.toInt() ?? 0,
    pendingKobo: (json['pending_kobo'] as num?)?.toInt() ?? 0,
  );

  final int availableKobo;
  final int pendingKobo;
}
