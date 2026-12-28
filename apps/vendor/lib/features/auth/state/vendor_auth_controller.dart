import 'package:flutter/foundation.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/network/vendor_api_client.dart';
import '../../../core/network/vendor_feature_api.dart';
import '../models/vendor_session.dart';

enum VendorAuthPhase {
  signedOut,
  challenge,
  inviteDecision,
  vendorChoice,
  authenticated,
}

class VendorAuthController extends ChangeNotifier {
  VendorAuthController({required this.api, required this.client});
  final VendorFeatureApi api;
  final VendorApiClient client;
  VendorAuthPhase phase = VendorAuthPhase.signedOut;
  VendorChallenge? challenge;
  VendorSession? session;
  List<String> availableVendorIds = const [];

  /// Invitations waiting for Accept or Decline, from the last verify.
  List<JsonObject> pendingInvites = const [];
  Map<String, String> vendorNames = const {};
  bool busy = false;
  Object? error;
  String? _phone, _email, _pendingOtp, _deviceId;
  JsonObject? _registration;
  int _generation = 0;
  bool _disposed = false;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> restore() async {
    final value = await client.sessions.read();
    sessionChanged(value);
  }

  void sessionChanged(VendorSession? value) {
    if (_disposed) return;
    session = value;
    phase = value == null
        ? VendorAuthPhase.signedOut
        : VendorAuthPhase.authenticated;
    if (value == null) {
      _generation++;
      challenge = null;
      _registration = null;
      _pendingOtp = null;
      availableVendorIds = const [];
    }
    _notify();
  }

  JsonObject _identifier() => {
    if (_phone != null) 'phone': _phone,
    if (_email != null) 'email': _email,
  };
  Future<T> _run<T>(Future<T> Function() action) async {
    if (busy) throw StateError('Authentication operation already pending');
    busy = true;
    error = null;
    _notify();
    try {
      return await action();
    } catch (e) {
      error = e;
      rethrow;
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<VendorChallenge> start({
    String? phone,
    String? email,
    JsonObject? registration,
  }) => _run(() async {
    if ((phone == null) == (email == null)) {
      throw ArgumentError('Provide phone OR email');
    }
    _registration = registration;
    _phone = phone;
    _email = email;
    _pendingOtp = null;
    availableVendorIds = const [];
    challenge = null;
    final result = await api.request(
      'POST',
      '/api/v1/vendor/auth/start',
      body: VendorPayload(_identifier()),
    );
    challenge = VendorChallenge.fromJson(result.object);
    phase = VendorAuthPhase.challenge;
    return challenge!;
  });
  Future<VendorChallenge> resend() => _run(() async {
    if (challenge == null) throw StateError('Start a challenge first');
    final result = await api.request(
      'POST',
      '/api/v1/vendor/auth/resend',
      body: VendorPayload({
        ..._identifier(),
        'challenge_id': challenge!.challengeId,
      }),
    );
    challenge = VendorChallenge.fromJson(result.object);
    _pendingOtp = null;
    availableVendorIds = const [];
    phase = VendorAuthPhase.challenge;
    return challenge!;
  });
  Future<VendorVerification> verify({required String otp, String? deviceId}) =>
      _run(() async {
        if (challenge == null) throw StateError('Start a challenge first');
        _deviceId = deviceId;
        _pendingOtp = otp;
        return _verify(otp: otp);
      });

  /// Answers the invitations with the same still-active code, then carries
  /// on signing in.
  Future<VendorVerification> answerInvites({
    required List<String> accept,
    required List<String> decline,
  }) => _run(() async {
    if (phase != VendorAuthPhase.inviteDecision || _pendingOtp == null) {
      throw StateError('No invitations to answer');
    }
    return _verify(otp: _pendingOtp!, accept: accept, decline: decline);
  });
  Future<VendorVerification> chooseVendor(String vendorId) => _run(() async {
    if (phase != VendorAuthPhase.vendorChoice ||
        _pendingOtp == null ||
        !availableVendorIds.contains(vendorId)) {
      throw StateError('No matching vendor choice');
    }
    return _verify(otp: _pendingOtp!, vendorId: vendorId);
  });
  Future<VendorVerification> _verify({
    required String otp,
    String? vendorId,
    List<String> accept = const [],
    List<String> decline = const [],
  }) async {
    final generation = _generation;
    final result = await api.request(
      'POST',
      _registration != null && vendorId == null
          ? '/api/v1/vendor/auth/register/verify'
          : '/api/v1/vendor/auth/verify',
      body: VendorPayload({
        ..._identifier(),
        if (vendorId == null && _registration != null) ..._registration!,
        'otp': otp,
        'challenge_id': challenge!.challengeId,
        'vendor_id': ?vendorId,
        if (_deviceId != null) 'device_id': _deviceId,
        if (accept.isNotEmpty) 'accept_invites': accept,
        if (decline.isNotEmpty) 'decline_invites': decline,
      }),
    );
    final value = VendorVerification.fromJson(result.object);
    if (generation != _generation) {
      throw StateError('Authentication attempt cancelled');
    }
    if (value.requiresInviteDecision) {
      pendingInvites = value.pendingInvites;
      phase = VendorAuthPhase.inviteDecision;
    } else if (value.requiresVendorChoice) {
      pendingInvites = const [];
      availableVendorIds = value.availableVendorIds;
      vendorNames = value.vendorNames;
      phase = VendorAuthPhase.vendorChoice;
    } else {
      await client.acceptSession(value.session!);
      session = value.session;
      phase = VendorAuthPhase.authenticated;
      challenge = null;
      _pendingOtp = null;
      availableVendorIds = const [];
    }
    return value;
  }

  /// The businesses this signed-in person can open (id and name).
  Future<List<JsonObject>> businesses() async {
    final data = (await api.request(
      'GET',
      '/api/v1/vendor/auth/businesses',
    )).object;
    return [
      for (final v in data['items'] as List? ?? const [])
        if (v is Map) jsonObject(v),
    ];
  }

  /// Moves to another of this person's businesses without a new code: the
  /// server issues tokens for it and ends the current session.
  Future<void> switchBusiness(String vendorId) => _run(() async {
    final result = await api.request(
      'POST',
      '/api/v1/vendor/auth/switch',
      body: VendorPayload({
        'vendor_id': vendorId,
        if (_deviceId != null) 'device_id': _deviceId,
      }),
    );
    final next = VendorSession.fromJson(result.object);
    await client.acceptSession(next);
    session = next;
    phase = VendorAuthPhase.authenticated;
  });

  Future<VendorChallenge> startStepUp(String purpose) => _run(() async {
    await client.refreshSession();
    return VendorChallenge.fromJson(
      (await api.request(
        'POST',
        '/api/v1/vendor/auth/step-up/start',
        body: VendorPayload({'purpose': purpose}),
      )).object,
    );
  });
  Future<VendorStepUpGrant> verifyStepUp({
    required String purpose,
    required String challengeId,
    required String otp,
  }) => _run(
    () async => VendorStepUpGrant.fromJson(
      (await api.request(
        'POST',
        '/api/v1/vendor/auth/step-up/verify',
        retryAuthentication: false,
        body: VendorPayload({
          'purpose': purpose,
          'challenge_id': challengeId,
          'otp': otp,
        }),
      )).object,
    ),
  );
  Future<void> logout() => _run(() async {
    _generation++;
    final current = await client.sessions.read();
    try {
      if (current != null) {
        await api.request(
          'POST',
          '/api/v1/vendor/auth/logout',
          body: VendorPayload({'refresh_token': current.refreshToken}),
        );
      }
    } finally {
      await client.clearSession();
      sessionChanged(null);
    }
  });
  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _pendingOtp = null;
    super.dispose();
  }
}
