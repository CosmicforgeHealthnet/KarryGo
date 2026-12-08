import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/theme_extensions.dart';
import '../../../shared/widgets/account_components.dart';
import '../../../shared/widgets/async_content.dart';
import '../../../shared/widgets/delivery_collection_widgets.dart';
import '../../../shared/widgets/journey_icon.dart';
import '../data/referral_models.dart';
import '../state/referral_controller.dart';

/// The rider's referral dashboard: their code, what they have earned, each
/// person they referred and how far that person has got.
///
/// Cash-out is deliberately absent: dispatch's wallet has no referral funding
/// source yet, so referral earnings are shown here and withdrawn once that
/// exists. Showing a button that cannot pay would be worse than showing none.
class RiderReferralScreen extends StatefulWidget {
  const RiderReferralScreen({super.key, required this.controller});

  final RiderReferralController controller;

  @override
  State<RiderReferralScreen> createState() => _RiderReferralScreenState();
}

class _RiderReferralScreenState extends State<RiderReferralScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.load();
    });
  }

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$what copied')));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final dashboard = widget.controller.dashboard;
        return AccountPage(
          title: 'Refer and earn',
          description: 'Share your code. Earn when they ride and deliver.',
          symbol: JourneySymbol.transfer,
          onRefresh: widget.controller.load,
          children: [
            if (widget.controller.error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: ActionNotice(
                  message: widget.controller.error!,
                  isError: true,
                  onRetry: widget.controller.load,
                ),
              ),
            if (dashboard == null)
              if (widget.controller.loading)
                const ContentSkeleton(rows: 5)
              else if (widget.controller.error == null)
                const ActionNotice(
                  message: 'Pull down to load your referrals.',
                )
              else
                const SizedBox.shrink()
            else
              ..._dashboardBody(context, dashboard),
          ],
        );
      },
    );
  }

  List<Widget> _dashboardBody(BuildContext context, ReferralDashboard d) {
    final c = context.palette;
    return [
      if (d.blocked)
        Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: ActionNotice(
            message:
                'Your referral account is blocked. Contact support if you '
                'think this is a mistake.',
            isError: true,
          ),
        )
      else if (d.frozen)
        const Padding(
          padding: EdgeInsets.only(bottom: 20),
          child: ActionNotice(
            message:
                'Your referrals are under review. Rewards are held until the '
                'review finishes.',
          ),
        ),
      _CodeCard(code: d.code, shareLink: d.shareLink, onCopy: _copy),
      const SizedBox(height: 24),
      AccountSection(
        title: 'Your referral earnings',
        children: [
          _AmountRow(label: 'Paid to you', kobo: d.earnings.earnedKobo),
          _AmountRow(
            label: 'Pending',
            kobo: d.earnings.pendingKobo,
            hint: 'Not yet released',
          ),
          if (d.earnings.heldKobo > 0)
            _AmountRow(
              label: 'Held',
              kobo: d.earnings.heldKobo,
              hint: 'Under review',
              color: c.warning,
            ),
          if (d.earnings.takenBackKobo > 0)
            _AmountRow(
              label: 'Taken back',
              kobo: d.earnings.takenBackKobo,
              hint: 'Refunded jobs',
              color: c.danger,
            ),
        ],
      ),
      if (d.promotional.netKobo > 0)
        AccountSection(
          title: 'Promotional credit',
          children: [
            _AmountRow(
              label: 'Available to spend',
              kobo: d.promotional.netKobo,
              hint: 'Spend only, not withdrawable',
            ),
          ],
        ),
      AccountSection(
        title: 'How it works',
        children: [
          if (d.commissionBps > 0)
            _FactRow(
              text:
                  'You earn ${(d.commissionBps / 100).toStringAsFixed(
                    d.commissionBps % 100 == 0 ? 0 : 2,
                  )}% of the platform fee on each job a rider you '
                  'referred completes.',
            ),
          if (d.activationJobs > 0)
            _FactRow(
              text:
                  'Their first ${d.activationJobs} jobs are held until they '
                  'qualify.',
            ),
          if (d.windowDays > 0)
            _FactRow(text: 'You then earn for ${d.windowDays} days.'),
          if (d.customerBonusKobo > 0)
            _FactRow(
              text:
                  'A customer you refer earns you '
                  '${_naira(d.customerBonusKobo)} once they book.',
            ),
          _FactRow(
            text:
                'You must be active yourself for a job to earn: referral '
                'income is judged per job.',
          ),
        ],
      ),
      if (d.milestones.isNotEmpty)
        AccountSection(
          title: 'Milestones',
          children: [
            for (final milestone in d.milestones)
              _MilestoneRow(milestone: milestone),
          ],
        ),
      AccountSection(
        title: d.referrals.isEmpty
            ? 'People you referred'
            : 'People you referred (${d.referrals.length})',
        children: [
          if (d.referrals.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 18, 16, 18),
              child: Text(
                'No one yet. Share your code to get started.',
              ),
            )
          else
            for (final entry in d.referrals) _ReferralRow(entry: entry),
        ],
      ),
      if (d.powerUser)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ActionNotice(
            message: 'Power User — you have earned the referral badge.',
            success: true,
          ),
        ),
    ];
  }
}

class _CodeCard extends StatelessWidget {
  const _CodeCard({
    required this.code,
    required this.shareLink,
    required this.onCopy,
  });

  final String code;
  final String shareLink;
  final Future<void> Function(String text, String what) onCopy;

  @override
  Widget build(BuildContext context) {
    final c = context.palette;
    final hasCode = code.isNotEmpty;
    return DeliveryPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Your code', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          SelectableText(
            hasCode ? code : 'Not available yet',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              letterSpacing: 2,
              color: hasCode ? c.text : c.textMuted,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: hasCode ? () => onCopy(code, 'Code') : null,
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy code'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: shareLink.isEmpty
                      ? null
                      : () => onCopy(
                          'Join me on Karryam. Sign up with my code $code: '
                          '$shareLink',
                          'Invite message',
                        ),
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: const Text('Share invite'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AmountRow extends StatelessWidget {
  const _AmountRow({
    required this.label,
    required this.kobo,
    this.hint,
    this.color,
  });

  final String label;
  final int kobo;
  final String? hint;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.titleSmall),
                if (hint != null) ...[
                  const SizedBox(height: 3),
                  Text(hint!, style: Theme.of(context).textTheme.bodySmall),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            _naira(kobo),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(color: color ?? c.text),
          ),
        ],
      ),
    );
  }
}

class _FactRow extends StatelessWidget {
  const _FactRow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
  );
}

class _MilestoneRow extends StatelessWidget {
  const _MilestoneRow({required this.milestone});

  final ReferralMilestone milestone;

  @override
  Widget build(BuildContext context) {
    final c = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        children: [
          Icon(
            milestone.achieved
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            size: 20,
            color: milestone.achieved ? c.success : c.textDisabled,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${milestone.referrals} referrals',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          Text(
            milestone.amountKobo > 0
                ? _naira(milestone.amountKobo)
                : (milestone.badge ? 'Badge' : '—'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _ReferralRow extends StatelessWidget {
  const _ReferralRow({required this.entry});

  final ReferralEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = context.palette;
    final progress = entry.jobsRequired > 0
        ? '${entry.jobsCounted}/${entry.jobsRequired} jobs'
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AccountEmblem(
            symbol: entry.isDriver
                ? JourneySymbol.fleet
                : JourneySymbol.profile,
            size: 38,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.isDriver ? 'Rider' : 'Customer',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 3),
                Text(
                  [entry.stageLabel, ?progress].join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _naira(entry.earnedKobo),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (entry.pendingKobo > 0) ...[
                const SizedBox(height: 3),
                Text(
                  '${_naira(entry.pendingKobo)} pending',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: c.textMuted),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Kobo to naira, with thousands separators. This app has no `intl`
/// dependency, so the grouping is done by hand — the same approach the
/// wallet screens take.
String _naira(int kobo) {
  final naira = kobo ~/ 100;
  final digits = naira.abs().toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(',');
    grouped.write(digits[i]);
  }
  return '${kobo < 0 ? '-' : ''}₦$grouped';
}
