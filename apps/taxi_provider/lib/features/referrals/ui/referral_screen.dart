import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/money_format.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/karryam_ui.dart';
import '../../wallet/data/wallet_api.dart';
import '../../wallet/ui/withdraw_screen.dart';
import '../data/referral_api.dart';
import '../data/referral_dashboard.dart';
import 'referral_rank_badge.dart';

/// The minimum referral cash-out, matching payment-wallet's default.
const _minCashOutKobo = 500000;

/// The driver's referral dashboard: their code, what they have earned, each
/// person they referred and how far that person has got.
class ReferralScreen extends StatefulWidget {
  const ReferralScreen({super.key, required this.api, required this.wallet});

  final ReferralApi api;
  final WalletApi wallet;

  @override
  State<ReferralScreen> createState() => _ReferralScreenState();
}

class _ReferralScreenState extends State<ReferralScreen> {
  ReferralDashboard? _dashboard;
  late Future<ReferralStanding> _rank;
  WalletBalance? _balance;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _rank = widget.api.myRank();
    });
    try {
      final results = await Future.wait([
        widget.api.dashboard(),
        widget.wallet.balance(),
      ]);
      if (!mounted) return;
      setState(() {
        _dashboard = results[0] as ReferralDashboard;
        _balance = results[1] as WalletBalance;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not load your referrals. Please try again.',
        );
      }
    }
  }

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$what copied')));
  }

  Future<void> _share(ReferralDashboard d) async {
    final message =
        'Join me on Karryam. Sign up with my code ${d.code}: ${d.shareLink}';
    final uri = Uri.parse(
      'https://wa.me/?text=${Uri.encodeComponent(message)}',
    );
    final opened = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!opened) await _copy(message, 'Invite message');
  }

  Future<void> _cashOut(int referralKobo) async {
    final accounts = await widget.wallet.bankAccounts();
    if (!mounted) return;
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add a bank account in your wallet first.'),
        ),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => WithdrawScreen(
          api: widget.wallet,
          availableKobo: referralKobo,
          accounts: accounts,
          referral: true,
        ),
      ),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final d = _dashboard;
    final Widget body;
    if (d == null) {
      body = _error != null
          ? KarryamPlaceholder.error(message: _error!, onRetry: _load)
          : const KarryamPlaceholder.loading();
    } else {
      body = RefreshIndicator(
        color: tokens.accent,
        onRefresh: _load,
        child: _content(d),
      );
    }
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(28.kp, safe.top + 20.kp, 28.kp, 0),
                child: const KarryamHeader(
                  'Refer & earn',
                  subtitle: 'Invite drivers and customers',
                ),
              ),
              Expanded(child: body),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 150.kp,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, .8],
                    colors: [tokens.canvas.withValues(alpha: 0), tokens.canvas],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(ReferralDashboard d) {
    final tokens = KarryamDesignTokens.of(context);
    final referralKobo = _balance?.referralKobo ?? 0;
    final canCashOut = referralKobo >= _minCashOutKobo;
    final percent = d.commissionBps / 100;
    final pct = percent == percent.roundToDouble()
        ? percent.toStringAsFixed(0)
        : percent.toStringAsFixed(1);
    final count = d.qualifiedCustomerReferrals;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        28.kp,
        18.kp,
        28.kp,
        MediaQuery.paddingOf(context).bottom + 40.kp,
      ),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: FutureBuilder<ReferralStanding>(
            future: _rank,
            builder: (_, snapshot) => ReferralRankBadge(
              rank: snapshot.data ?? ReferralRankStatus.loading,
            ),
          ),
        ),
        if (d.frozen || d.blocked) ...[
          SizedBox(height: 16.kp),
          KarryamCard(
            padding: EdgeInsets.all(22.kp),
            child: Text(
              d.blocked
                  ? 'Your referral account is closed. Contact support if you think this is a mistake.'
                  : 'Your referrals are under review. Rewards are held until the review is done.',
              style: KarryamType.size(17, color: tokens.warning, height: 1.45),
            ),
          ),
        ],
        SizedBox(height: 16.kp),
        _CodeCard(
          dashboard: d,
          onCopyCode: () => _copy(d.code, 'Code'),
          onInvite: () => _share(d),
          onCopyLink: () => _copy(d.shareLink, 'Link'),
        ),
        SizedBox(height: 20.kp),
        KarryamCard(
          padding: EdgeInsets.all(24.kp),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _figure('Ready to cash out', referralKobo, strong: true),
                  SizedBox(width: 16.kp),
                  _figure('Earned so far', d.earnings.netKobo),
                ],
              ),
              SizedBox(height: 18.kp),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _figure(
                    'Waiting to qualify',
                    d.earnings.pendingKobo + d.earnings.heldKobo,
                  ),
                  SizedBox(width: 16.kp),
                  _figure('Taken back after refunds', d.earnings.takenBackKobo),
                ],
              ),
              if (d.promotional.netKobo > 0) ...[
                SizedBox(height: 16.kp),
                Text(
                  'Plus ${_naira(d.promotional.netKobo)} of bonus credit for rides (not withdrawable).',
                  style: KarryamType.size(
                    16,
                    color: tokens.textSecondary,
                    height: 1.45,
                  ),
                ),
              ],
              SizedBox(height: 18.kp),
              KarryamAction(
                'Cash out',
                height: 66,
                onPressed: canCashOut ? () => _cashOut(referralKobo) : null,
              ),
              if (!canCashOut) ...[
                SizedBox(height: 10.kp),
                Text(
                  'You can cash out from ${_naira(_minCashOutKobo)}.',
                  style: KarryamType.size(15, color: tokens.textSecondary),
                ),
              ],
            ],
          ),
        ),
        _sectionTitle('How it works'),
        SizedBox(height: 14.kp),
        KarryamCard(
          padding: EdgeInsets.all(22.kp),
          child: Column(
            children: [
              _step(
                KarryamIcons.car,
                'Refer a driver: once they finish ${d.activationJobs} paid trips, you earn $pct% of Karryam’s fee on their trips for ${d.windowDays} days.',
              ),
              SizedBox(height: 18.kp),
              _step(
                KarryamIcons.useradd,
                'Refer a customer: you earn ${_naira(d.customerBonusKobo)} after their first paid booking.',
              ),
              SizedBox(height: 18.kp),
              _step(
                KarryamIcons.bolt,
                'Stay active to keep earning: rewards are paid while you are driving on Karryam yourself.',
              ),
            ],
          ),
        ),
        if (d.milestones.isNotEmpty) ...[
          _sectionTitle('Milestones'),
          SizedBox(height: 14.kp),
          KarryamCard(
            padding: EdgeInsets.all(22.kp),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$count qualified customer referral${count == 1 ? '' : 's'}',
                  style: KarryamType.size(
                    19,
                    weight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                for (final m in d.milestones) ...[
                  SizedBox(height: 20.kp),
                  Row(
                    children: [
                      KarryamIcon(
                        m.achieved ? KarryamIcons.check : KarryamIcons.flag,
                        size: 24.kp,
                        color: m.achieved
                            ? tokens.accent
                            : tokens.textSecondary,
                      ),
                      SizedBox(width: 12.kp),
                      Expanded(
                        child: Text(
                          '${m.referrals} referrals: ${_naira(m.amountKobo)}${m.badge ? ' + Power User badge' : ''}',
                          style: KarryamType.size(
                            18,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      SizedBox(width: 12.kp),
                      Text(
                        m.achieved
                            ? 'Reached'
                            : '${count.clamp(0, m.referrals)}/${m.referrals}',
                        style: KarryamType.size(
                          16,
                          weight: FontWeight.w700,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  _Progress(
                    m.referrals == 0
                        ? 0
                        : (count / m.referrals).clamp(0.0, 1.0),
                  ),
                ],
              ],
            ),
          ),
        ],
        _sectionTitle('Your referrals (${d.referrals.length})'),
        SizedBox(height: 14.kp),
        if (d.referrals.isEmpty)
          KarryamCard(
            padding: EdgeInsets.all(22.kp),
            child: Text(
              'No one has joined with your code yet. Share it with drivers and customers you know.',
              style: KarryamType.size(
                17,
                color: tokens.textSecondary,
                height: 1.45,
              ),
            ),
          )
        else
          for (final (i, r) in d.referrals.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 12.kp),
              child: _ReferralTile(entry: r),
            ),
      ],
    );
  }

  Widget _sectionTitle(String text) => Padding(
    padding: EdgeInsets.only(top: 28.kp),
    child: Text(
      text,
      style: KarryamType.size(
        22,
        weight: FontWeight.w600,
        color: KarryamDesignTokens.of(context).textPrimary,
      ),
    ),
  );

  Widget _figure(String label, int kobo, {bool strong = false}) {
    final tokens = KarryamDesignTokens.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: KarryamType.size(16, color: tokens.textSecondary)),
          SizedBox(height: 6.kp),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _naira(kobo),
              style: KarryamType.size(
                strong ? 30 : 23,
                weight: FontWeight.w800,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _step(KarryamIconData icon, String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      KarryamIcon(
        icon,
        size: 26.kp,
        color: KarryamDesignTokens.of(context).accent,
      ),
      SizedBox(width: 16.kp),
      Expanded(
        child: Text(
          text,
          style: KarryamType.size(
            18,
            height: 1.45,
            color: KarryamDesignTokens.of(context).textPrimary,
          ),
        ),
      ),
    ],
  );
}

/// Naira without the trailing ".00".
String _naira(int kobo) => formatNaira(kobo).replaceFirst(RegExp(r'\.00$'), '');

/// The code, a copy button and the two ways to share it.
class _CodeCard extends StatelessWidget {
  const _CodeCard({
    required this.dashboard,
    required this.onCopyCode,
    required this.onInvite,
    required this.onCopyLink,
  });

  final ReferralDashboard dashboard;
  final VoidCallback onCopyCode;
  final VoidCallback onInvite;
  final VoidCallback onCopyLink;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 24.kp, vertical: 26.kp),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30.kp),
        border: Border.all(color: tokens.border),
        // CSS: radial-gradient(120% 90% at 50% 0%, raised, surface 70%).
        gradient: RadialGradient(
          center: Alignment.topCenter,
          radius: 1.2,
          stops: const [0, .7],
          colors: [tokens.surfaceRaised, tokens.surface],
        ),
      ),
      child: Column(
        children: [
          KarryamIcon(
            KarryamIcons.gift,
            size: 44.kp,
            strokeWidth: 1.8,
            color: tokens.accent,
          ),
          SizedBox(height: 10.kp),
          Text(
            'Your referral code',
            style: KarryamType.size(
              17,
              color: tokens.textPrimary.withValues(alpha: .8),
            ),
          ),
          SizedBox(height: 6.kp),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    dashboard.code,
                    style: KarryamType.size(
                      40,
                      weight: FontWeight.w800,
                      letterSpacing: 3,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
              ),
              SizedBox(width: 12.kp),
              Semantics(
                button: true,
                label: 'Copy code',
                child: GestureDetector(
                  onTap: onCopyCode,
                  child: KarryamIcon(
                    KarryamIcons.copy,
                    size: 26.kp,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (dashboard.powerUser) ...[
            SizedBox(height: 6.kp),
            Text(
              '★ Power User',
              style: KarryamType.size(
                17,
                weight: FontWeight.w700,
                color: tokens.accent,
              ),
            ),
          ],
          SizedBox(height: 20.kp),
          Row(
            children: [
              Expanded(
                child: KarryamAction(
                  'Invite',
                  icon: KarryamIcons.share,
                  height: 62,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  onPressed: onInvite,
                ),
              ),
              SizedBox(width: 12.kp),
              Expanded(
                child: KarryamAction(
                  'Copy link',
                  kind: KarryamButtonKind.ghost,
                  icon: KarryamIcons.link,
                  height: 62,
                  fontSize: 19,
                  borderColor: tokens.textPrimary.withValues(alpha: .4),
                  onPressed: onCopyLink,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A 9px teal progress track.
class _Progress extends StatelessWidget {
  const _Progress(this.value);

  final double value;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      height: 9.kp,
      margin: EdgeInsets.only(top: 10.kp),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tokens.border,
        borderRadius: BorderRadius.circular(5.kp),
      ),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: value,
        heightFactor: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.accent,
            borderRadius: BorderRadius.circular(5.kp),
          ),
        ),
      ),
    );
  }
}

class _ReferralTile extends StatelessWidget {
  const _ReferralTile({required this.entry});
  final ReferralEntry entry;

  (String, KarryamChipKind) get _stage => switch (entry.stage) {
    'signed_up' => ('Signed up', KarryamChipKind.neutral),
    'in_progress' => ('In progress', KarryamChipKind.neutral),
    'earning' => ('Earning', KarryamChipKind.mint),
    'qualified' => ('Qualified', KarryamChipKind.mint),
    'ended' => ('Ended', KarryamChipKind.neutral),
    'under_review' => ('Under review', KarryamChipKind.amber),
    _ => ('Not eligible', KarryamChipKind.red),
  };

  String get _detail {
    if (entry.isDriver) {
      return switch (entry.stage) {
        'signed_up' || 'in_progress' =>
          '${entry.jobsCounted} of ${entry.jobsRequired} paid trips done',
        'earning' when entry.earningUntil != null =>
          'Earning until ${_date(entry.earningUntil!)}',
        'ended' => 'Earning window ended',
        _ => '',
      };
    }
    return switch (entry.stage) {
      'signed_up' || 'in_progress' => 'Waiting for their first paid booking',
      'qualified' => 'Booked and qualified',
      _ => '',
    };
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final (label, kind) = _stage;
    final showProgress =
        entry.isDriver &&
        entry.jobsRequired > 0 &&
        (entry.stage == 'signed_up' || entry.stage == 'in_progress');
    return KarryamCard(
      padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 18.kp),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              KarryamIcon(
                entry.isDriver ? KarryamIcons.car : KarryamIcons.user,
                size: 26.kp,
                color: tokens.textSecondary,
              ),
              SizedBox(width: 14.kp),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.isDriver ? 'Driver' : 'Customer',
                      style: KarryamType.size(
                        19,
                        weight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    SizedBox(height: 2.kp),
                    Text(
                      'Joined ${_date(entry.joinedAt)}',
                      style: KarryamType.size(15, color: tokens.textSecondary),
                    ),
                  ],
                ),
              ),
              KarryamTag(label, kind: kind),
            ],
          ),
          if (_detail.isNotEmpty) ...[
            SizedBox(height: 12.kp),
            Text(
              _detail,
              style: KarryamType.size(17, color: tokens.textPrimary),
            ),
          ],
          if (showProgress)
            _Progress((entry.jobsCounted / entry.jobsRequired).clamp(0.0, 1.0)),
          if (entry.earnedKobo > 0 || entry.pendingKobo > 0) ...[
            SizedBox(height: 12.kp),
            Text(
              'Earned ${_naira(entry.earnedKobo)}'
              '${entry.pendingKobo > 0 ? '  ·  ${_naira(entry.pendingKobo)} waiting' : ''}',
              style: KarryamType.size(
                17,
                weight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _date(DateTime d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}
