import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/config/customer_app_config.dart';
import '../../../shared/design/customer_journey.dart';
import '../../auth/models/customer_auth_models.dart';
import '../data/referral_api.dart';
import '../../mock/customer_mock_scope.dart';

String _naira(int kobo) {
  final whole = (kobo ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '₦$whole';
}

/// Shows the customer's invite code, lets them share it, and lists the
/// friends who joined with it and what they earned.
class InviteFriendsScreen extends StatefulWidget {
  const InviteFriendsScreen({super.key, required this.session, this.api});

  final CustomerSession session;
  final ReferralApi? api;

  @override
  State<InviteFriendsScreen> createState() => _InviteFriendsScreenState();
}

class _InviteFriendsScreenState extends State<InviteFriendsScreen> {
  late final ReferralApi _api;
  bool _preview = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final mock = CustomerMockScope.maybeOf(context);
    _preview = mock != null;
    _api =
      (mock == null ? widget.api : null) ??
      ReferralApi(
        client: mock?.client('referrals'),
        config: ApiCoreConfig(
          baseUrl: CustomerAppConfig.fromEnvironment().referralApiBaseUrl,
        ),
      );
    _load();
  }
  ReferralSummary? _summary;
  ApiException? _error;
  bool _loading = true;


  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final summary = await _api.dashboard(
        accessToken: widget.session.accessToken,
      );
      if (mounted) setState(() => _summary = summary);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _message(ReferralSummary s) {
    final link = s.shareLink.isEmpty ? '' : '\n${s.shareLink}';
    return 'Join me on Karryam for rides, deliveries and more. '
        'Use my invite code ${s.code} when you sign up.$link';
  }

  Future<void> _share(ReferralSummary s) async {
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        text: _message(s),
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  Future<void> _copy(ReferralSummary s) async {
    await Clipboard.setData(ClipboardData(text: s.code));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Invite code copied')));
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    final canShare = !_preview && s != null && s.code.isNotEmpty;
    return JourneyPage(
      title: 'Invite friends',
      subtitle: s != null && s.bonusKobo > 0
          ? 'Earn ${_naira(s.bonusKobo)} when a friend you invite makes their first paid booking.'
          : 'Share your code. You are rewarded when your friend books.',
      onBack: () => Navigator.of(context).maybePop(),
      steps: 0,
      action: canShare ? 'Share invite' : null,
      onAction: canShare ? () => _share(s) : null,
      children: [
        if (_preview) const Text('Preview rewards only. Sharing is disabled.'),
        if (_loading && s == null)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null && s == null)
          JourneyCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_error!.message, style: journeyBody),
                const SizedBox(height: 12),
                JourneyButton(label: 'Try again', onPressed: _load),
              ],
            ),
          )
        else if (s != null) ...[
          JourneyCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Your invite code', style: journeyBody),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        s.code.isEmpty ? '-' : s.code,
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 2,
                        ),
                      ),
                    ),
                    if (!_preview && s.code.isNotEmpty)
                      IconButton(
                        tooltip: 'Copy code',
                        onPressed: () => _copy(s),
                        icon: const Icon(Icons.copy_rounded),
                      ),
                  ],
                ),
                if (s.status != 'active') ...[
                  const SizedBox(height: 8),
                  Text(
                    'Your rewards are under review. Contact support if this looks wrong.',
                    style: journeyBody,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          JourneyCard(
            child: Row(
              children: [
                Expanded(
                  child: _Stat(
                    label: 'Friends joined',
                    value: '${s.referrals.length}',
                  ),
                ),
                Expanded(
                  child: _Stat(
                    label: 'Qualified',
                    value: '${s.qualifiedReferrals}',
                  ),
                ),
                Expanded(
                  child: _Stat(label: 'Earned', value: _naira(s.earnedKobo)),
                ),
              ],
            ),
          ),
          if (s.pendingKobo > 0) ...[
            const SizedBox(height: 8),
            Text(
              '${_naira(s.pendingKobo)} pending while your friends complete their bookings.',
              style: journeyBody,
            ),
          ],
          if (s.powerUser) ...[
            const SizedBox(height: 8),
            Text(
              'Power User: 10 friends you invited have booked. Thank you!',
              style: journeyBody,
            ),
          ],
          const SizedBox(height: 18),
          if (s.referrals.isEmpty)
            Text(
              'No friends have joined with your code yet.',
              style: journeyBody,
            )
          else
            for (final friend in s.referrals)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: JourneyCard(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${friend.kind == 'driver' ? 'Driver' : 'Friend'} - ${_stageLabel(friend.stage)}',
                          style: const TextStyle(
                            fontFamily: 'Inter',
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(_naira(friend.earnedKobo)),
                    ],
                  ),
                ),
              ),
        ],
      ],
    );
  }

  static String _stageLabel(String stage) => switch (stage) {
    'signed_up' => 'Joined, no booking yet',
    'qualified' => 'Qualified',
    'earning' => 'Earning',
    'held' => 'Under review',
    'expired' => 'Finished',
    'disqualified' => 'Not eligible',
    _ => stage.replaceAll('_', ' '),
  };
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(
        value,
        style: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 20,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        label,
        style: journeyBody.copyWith(fontSize: 13),
        textAlign: TextAlign.center,
      ),
    ],
  );
}
