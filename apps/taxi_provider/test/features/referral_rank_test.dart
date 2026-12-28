import 'package:flutter_test/flutter_test.dart';
import 'package:taxi_provider/core/data/driver_client.dart';
import 'package:taxi_provider/features/referrals/data/referral_api.dart';

class _CampaignClient extends Fake implements DriverClient {
  final requests = <String>[];
  final replies = <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>> getMap(
    String path, {
    Map<String, String>? query,
  }) async {
    requests.add(path);
    final reply = replies[path];
    if (reply == null) throw Exception('Campaigns unavailable');
    return reply;
  }
}

void main() {
  const running = {
    'code': 'IB',
    'name': 'Ibadan drivers',
    'status': 'ACTIVE',
    'leaderboard_public': true,
  };
  const board = '/campaigns/IB/leaderboard';
  const public = {'visibility': 'PUBLIC', 'campaign_code': 'IB'};
  late _CampaignClient client;
  late ReferralApi api;
  setUp(() {
    client = _CampaignClient();
    api = ReferralApi(client);
    client.replies['/campaigns'] = {
      'campaigns': [
        {...running, 'code': 'PRIVATE', 'leaderboard_public': false},
        {...running, 'code': 'SOON', 'status': 'SCHEDULED'},
        {...running, 'code': 'OLD', 'ends_at': '2000-01-01T00:00:00Z'},
        running,
      ],
    };
  });

  test(
    'uses the signed-in driver’s rank, independent of order and metric',
    () async {
      client.replies[board] = {
        ...public,
        'entries': [
          {'rank': 1, 'is_me': false},
          {'rank': 17, 'metric': 502, 'is_me': true},
        ],
      };
      final rank = await api.myRank() as ReferralRank;
      expect(rank.position, 17);
      expect(rank.campaign, 'Ibadan drivers');
      expect(client.requests, ['/campaigns', board]);
    },
  );

  test(
    'no running campaigns means unranked without fetching a board',
    () async {
      client.replies['/campaigns'] = {'campaigns': []};
      expect(await api.myRank(), ReferralRankStatus.unranked);
      expect(client.requests, ['/campaigns']);
    },
  );

  test('skips mismatched, nonpublic and unranked entries', () async {
    const mine = [
      {'is_me': true, 'rank': 4},
    ];
    for (final data in [
      {...public, 'visibility': 'PRIVATE', 'entries': mine},
      {...public, 'campaign_code': 'OTHER', 'entries': mine},
      {
        ...public,
        'entries': [
          {'rank': 1},
          {'rank': 2, 'is_me': false},
          {'rank': 0, 'is_me': true},
          {'is_me': true, 'metric': 33},
        ],
      },
    ]) {
      client.replies[board] = data;
      expect(await api.myRank(), ReferralRankStatus.unranked);
    }
  });

  test('a failure to list or load campaigns leaves Home usable', () async {
    expect(await api.myRank(), ReferralRankStatus.unavailable);
    client.replies.clear();
    expect(await api.myRank(), ReferralRankStatus.unavailable);
  });
}
