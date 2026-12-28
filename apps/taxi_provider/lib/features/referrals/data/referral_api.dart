import '../../../core/data/driver_client.dart';
import 'referral_dashboard.dart';

/// The driver's referral dashboard from referral-service, which accepts the
/// taxi driver's own sign-in.
class ReferralApi {
  ReferralApi(this._client);
  final DriverClient _client;

  Future<ReferralDashboard> dashboard() async =>
      ReferralDashboard.fromJson(await _client.getMap('/me/dashboard'));

  /// Campaigns are already filtered by market and driver eligibility and
  /// ordered by start date. Show the first public board that ranks this driver.
  Future<ReferralStanding> myRank() async {
    try {
      final data = await _client
          .getMap('/campaigns')
          .timeout(const Duration(seconds: 8));
      for (final campaign in asList(data, 'campaigns')) {
        final code = campaign['code'];
        if (campaign['status'] != 'ACTIVE' ||
            campaign['leaderboard_public'] != true ||
            code is! String ||
            code.isEmpty) {
          continue;
        }
        final ends = DateTime.tryParse(campaign['ends_at']?.toString() ?? '');
        if (ends != null && !ends.isAfter(DateTime.now())) continue;
        final board = await _client
            .getMap('/campaigns/${Uri.encodeComponent(code)}/leaderboard')
            .timeout(const Duration(seconds: 8));
        if (board['campaign_code'] != code || board['visibility'] != 'PUBLIC') {
          continue;
        }
        for (final entry in asList(board, 'entries')) {
          final rank = entry['rank'];
          if (entry['is_me'] == true && rank is int && rank > 0) {
            final name = campaign['name'];
            return ReferralRank(
              position: rank,
              campaign: name is String && name.isNotEmpty ? name : code,
            );
          }
        }
      }
    } on Exception {
      // An outage does not mean that the driver lost their place.
      return ReferralRankStatus.unavailable;
    }
    return ReferralRankStatus.unranked;
  }
}

sealed class ReferralStanding {
  const ReferralStanding();
}

enum ReferralRankStatus implements ReferralStanding {
  loading,
  unranked,
  unavailable,
}

class ReferralRank extends ReferralStanding {
  const ReferralRank({required this.position, required this.campaign});

  final int position;
  final String campaign;
}
