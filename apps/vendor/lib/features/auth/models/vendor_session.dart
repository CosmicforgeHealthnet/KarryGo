import 'dart:convert';
import '../../../core/contracts/vendor_contract.dart';

/// Exact token response fields in auth/http/dto.go. No decoded-token authority.
class VendorSession {
  const VendorSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
    required this.staffId,
    required this.vendorId,
  });
  final String accessToken, refreshToken, staffId, vendorId;
  final int expiresIn;
  factory VendorSession.fromJson(JsonObject json) => VendorSession(
    accessToken: json['access_token'] as String,
    refreshToken: json['refresh_token'] as String,
    expiresIn: json['expires_in'] as int,
    staffId: json['staff_id'] as String,
    vendorId: json['vendor_id'] as String,
  );
  JsonObject toJson() => {
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'expires_in': expiresIn,
    'staff_id': staffId,
    'vendor_id': vendorId,
  };
  String encode() => jsonEncode(toJson());
}

class VendorChallenge {
  const VendorChallenge({
    required this.challengeId,
    required this.expiresIn,
    this.debugOtp,
  });
  final String challengeId;
  final int expiresIn;
  final String? debugOtp;
  factory VendorChallenge.fromJson(JsonObject json) => VendorChallenge(
    challengeId: json['challenge_id'] as String,
    expiresIn: json['expires_in'] as int,
    debugOtp: json['debug_otp'] as String?,
  );
}

class VendorVerification {
  VendorVerification.fromJson(JsonObject json)
    : requiresVendorChoice = json['requires_vendor_choice'] == true,
      requiresInviteDecision = json['requires_invite_decision'] == true,
      pendingInvites = [
        for (final v in json['pending_invites'] as List? ?? const [])
          if (v is Map) jsonObject(v),
      ],
      availableVendorIds = List<String>.from(
        json['available_vendor_ids'] as List? ?? const [],
      ),
      vendorNames = {
        for (final v in json['available_vendors'] as List? ?? const [])
          if (v is Map && '${v['name'] ?? ''}'.isNotEmpty)
            '${v['id']}': '${v['name']}',
      },
      session =
          json['requires_vendor_choice'] == true ||
              json['requires_invite_decision'] == true
          ? null
          : VendorSession.fromJson(json);
  final bool requiresVendorChoice;

  /// Businesses that invited this person and are waiting for an answer.
  final bool requiresInviteDecision;
  final List<JsonObject> pendingInvites;
  final List<String> availableVendorIds;

  /// Business names by ID, when the server sends them.
  final Map<String, String> vendorNames;
  final VendorSession? session;
}

class VendorStepUpGrant {
  const VendorStepUpGrant({required this.grantId, required this.expiresIn});
  final String grantId;
  final int expiresIn;
  factory VendorStepUpGrant.fromJson(JsonObject json) => VendorStepUpGrant(
    grantId: json['grant_id'] as String,
    expiresIn: json['expires_in'] as int,
  );
}
