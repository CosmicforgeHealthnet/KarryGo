import 'package:flutter/material.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/karryam_ui.dart' show humanize;
import '../../auth/models/provider_auth_models.dart';
import '../../auth/state/provider_auth_controller.dart';

/// Where the driver's account review stands, and what is still needed
/// before they can go online.
class VerificationScreen extends StatefulWidget {
  const VerificationScreen({
    super.key,
    required this.auth,
    this.onUpdateDetails,
  });
  final ProviderAuthController auth;
  final VoidCallback? onUpdateDetails;

  @override
  State<VerificationScreen> createState() => _VerificationScreenState();
}

class _VerificationScreenState extends State<VerificationScreen> {
  @override
  void initState() {
    super.initState();
    widget.auth.refreshProfile();
  }

  static bool _passed(String status) => const [
    'verified',
    'approved',
    'compliant',
    'active',
    'operational',
  ].contains(status);

  static bool _waiting(String status) => const [
    'pending',
    'pending_review',
    'submitted',
    'in_review',
    'under_review',
  ].contains(status);

  static bool _failed(String status) =>
      status.contains('reject') ||
      status.contains('fail') ||
      status.contains('suspend') ||
      status == 'expired';

  /// The tag for one check: what the board calls Verified, In review and
  /// Pending, with anything else spelled out.
  static (String, KarryamChipKind) _tag(String status) {
    if (_passed(status)) return ('Verified', KarryamChipKind.mint);
    if (status == 'pending' || status == 'pending_review') {
      return ('Pending', KarryamChipKind.amber);
    }
    if (_waiting(status)) return ('In review', KarryamChipKind.neutral);
    if (_failed(status)) return (humanize(status), KarryamChipKind.red);
    return (humanize(status), KarryamChipKind.neutral);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    return AnimatedBuilder(
      animation: widget.auth,
      builder: (context, _) {
        final p = widget.auth.state.provider;
        if (p == null) return const SizedBox.shrink();
        final checks = <(KarryamIconData, String, String)>[
          (KarryamIcons.idcard, 'Identity', p.identityVerificationStatus),
          (KarryamIcons.file, 'Documents', p.documentComplianceStatus),
          (KarryamIcons.car, 'Vehicle', p.vehicleVerificationStatus),
          (
            KarryamIcons.shieldcheck,
            'Vehicle status',
            p.vehicleOperationalStatus,
          ),
        ];
        final allPassed = checks.every((c) => _passed(c.$3));
        return Scaffold(
          backgroundColor: tokens.canvas,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: RefreshIndicator(
                  color: tokens.accent,
                  onRefresh: widget.auth.refreshProfile,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      28.kp,
                      safe.top + 20.kp,
                      28.kp,
                      24.kp,
                    ),
                    children: [
                      const KarryamHeader('Verification'),
                      SizedBox(height: 30.kp),
                      Center(
                        child: KarryamHalo(
                          size: 190,
                          child: KarryamIcon(
                            allPassed
                                ? KarryamIcons.shieldcheck
                                : KarryamIcons.shieldclock,
                            size: 66.kp,
                            color: tokens.accent,
                            strokeWidth: 1.8,
                          ),
                        ),
                      ),
                      SizedBox(height: 26.kp),
                      Text(
                        allPassed
                            ? 'You’re cleared to drive'
                            : 'We review every new driver',
                        textAlign: TextAlign.center,
                        style: KarryamType.h2(tokens.textPrimary),
                      ),
                      SizedBox(height: 10.kp),
                      Text(
                        allPassed
                            ? 'All checks passed. Go online from the home screen to start receiving trips.'
                            : 'Our team checks your documents before you can go online. This usually takes one to two working days.',
                        textAlign: TextAlign.center,
                        style: KarryamType.size(
                          18,
                          color: tokens.textSecondary,
                        ).copyWith(height: 1.5),
                      ),
                      SizedBox(height: 26.kp),
                      KarryamCard(
                        padding: EdgeInsets.symmetric(
                          horizontal: 22.kp,
                          vertical: 2.kp,
                        ),
                        child: Column(
                          children: [
                            for (var i = 0; i < checks.length; i++)
                              _row(tokens, checks[i], divider: i > 0),
                          ],
                        ),
                      ),
                      if (!p.isActive) ...[
                        SizedBox(height: 14.kp),
                        KarryamNotice(
                          'Account ${humanize(p.accountStatus).toLowerCase()}. Contact support to find out why.',
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (widget.onUpdateDetails != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    28.kp,
                    4.kp,
                    28.kp,
                    safe.bottom + 40.kp,
                  ),
                  child: KarryamAction(
                    'Update details or documents',
                    kind: KarryamButtonKind.outline,
                    onPressed: widget.onUpdateDetails,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _row(
    KarryamDesignTokens tokens,
    (KarryamIconData, String, String) check, {
    required bool divider,
  }) {
    final (icon, label, status) = check;
    final (tag, kind) = _tag(status);
    return Container(
      padding: EdgeInsets.symmetric(vertical: 16.kp),
      decoration: BoxDecoration(
        border: divider ? Border(top: BorderSide(color: tokens.border)) : null,
      ),
      child: Row(
        children: [
          KarryamIcon(icon, size: 24.kp, color: tokens.textSecondary),
          SizedBox(width: 16.kp),
          Expanded(
            child: Text(
              label,
              style: KarryamType.size(
                19,
                weight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
          ),
          KarryamTag(tag, kind: kind),
        ],
      ),
    );
  }
}

/// Whether [p] is fully cleared, for badges elsewhere.
bool driverCleared(TaxiProvider p) => [
  p.identityVerificationStatus,
  p.documentComplianceStatus,
  p.vehicleVerificationStatus,
].every(_VerificationScreenState._passed);
