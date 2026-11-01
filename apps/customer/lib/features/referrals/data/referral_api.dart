import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:http/http.dart' as http;

/// What the referral service says about the signed-in customer.
class ReferralSummary {
  const ReferralSummary({
    required this.code,
    required this.shareLink,
    required this.status,
    required this.qualifiedReferrals,
    required this.powerUser,
    required this.earnedKobo,
    required this.pendingKobo,
    required this.bonusKobo,
    required this.referrals,
  });

  final String code, shareLink, status;
  final int qualifiedReferrals;
  final bool powerUser;
  final int earnedKobo, pendingKobo, bonusKobo;
  final List<ReferredFriend> referrals;

  factory ReferralSummary.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};
    int number(Object? v) => v is num ? v.toInt() : 0;
    final earnings = map(json['earnings']);
    final rules = map(json['rules']);
    final raw = json['referrals'];
    return ReferralSummary(
      code: json['code']?.toString() ?? '',
      shareLink: json['share_link']?.toString() ?? '',
      status: json['status']?.toString() ?? 'active',
      qualifiedReferrals: number(json['qualified_customer_referrals']),
      powerUser: json['power_user'] == true,
      earnedKobo: number(earnings['net_kobo'] ?? earnings['earned_kobo']),
      pendingKobo: number(earnings['pending_kobo']),
      bonusKobo: number(rules['customer_referral_bonus_kobo']),
      referrals: raw is List
          ? raw.whereType<Map>().map((e) => ReferredFriend.fromJson(Map<String, dynamic>.from(e))).toList()
          : const [],
    );
  }
}

class ReferredFriend {
  const ReferredFriend({required this.kind, required this.stage, required this.joinedAt, required this.earnedKobo});
  final String kind, stage;
  final DateTime? joinedAt;
  final int earnedKobo;

  factory ReferredFriend.fromJson(Map<String, dynamic> json) => ReferredFriend(
    kind: json['kind']?.toString() ?? '',
    stage: json['stage']?.toString() ?? '',
    joinedAt: DateTime.tryParse(json['joined_at']?.toString() ?? '')?.toLocal(),
    earnedKobo: json['earned_kobo'] is num ? (json['earned_kobo'] as num).toInt() : 0,
  );
}

class ReferralApi {
  ReferralApi({required ApiCoreConfig config, http.Client? client})
    : _config = config,
      _client = client ?? http.Client();

  final ApiCoreConfig _config;
  final http.Client _client;

  Future<ReferralSummary> dashboard({required String accessToken}) async {
    try {
      final response = await _client.get(
        _config.uri('/me/dashboard'),
        headers: {'Accept': 'application/json', 'Authorization': 'Bearer $accessToken'},
      );
      final decoded = response.body.isEmpty ? const {} : jsonDecode(response.body);
      final map = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
      if (response.statusCode < 200 || response.statusCode >= 300 || map['success'] != true) {
        throw ApiException.fromErrorEnvelope(map, statusCode: response.statusCode);
      }
      final data = map['data'];
      return ReferralSummary.fromJson(data is Map ? Map<String, dynamic>.from(data) : const {});
    } on ApiException {
      rethrow;
    } catch (error) {
      throw ApiException.network(error);
    }
  }
}
