import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/hybrid_fallback_controller.dart';

class HybridFallbackScreen extends StatefulWidget {
  const HybridFallbackScreen({
    super.key,
    required this.runtime,
    required this.mission,
  });
  final VendorRuntime runtime;
  final JsonObject mission;
  @override
  State<HybridFallbackScreen> createState() => _HybridFallbackScreenState();
}

class _HybridFallbackScreenState extends State<HybridFallbackScreen> {
  late final c = HybridFallbackController(widget.runtime, widget.mission);
  String? reason;
  @override
  void initState() {
    super.initState();
    if (widget.runtime.mode == VendorDataMode.mock) {
      reason = 'PROVIDER_UNAVAILABLE';
    }
    c.load();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  static const reasons = {
    'OWN_RIDER_FIRST': 'My rider couldn’t take it',
    'DISTANCE_OVERFLOW': 'Too far for my rider',
    'TIME_OVERFLOW': 'My rider would be too late',
    'CAPACITY_OVERFLOW': 'My riders are all busy',
    'VEHICLE_OVERFLOW': 'Order is too big for my rider',
    'SLA_OVERFLOW': 'It’s running late',
    'PROVIDER_UNAVAILABLE': 'Delivery partner unavailable',
    'VENDOR_UNAVAILABLE': 'My shop can’t deliver now',
    'CUSTOMER_APPROVED_CHANGE': 'The customer agreed to the change',
    'MISSION_REPLACED': 'Replacing this delivery',
    'RETURN': 'It’s a return',
    'TRANSFER': 'Moving it to another delivery',
  };

  String reasonWord(Object? r) => reasons['$r'] ?? dashboardLabel(r);

  String stateWord(Object? v) => switch ('$v') {
    'REQUESTED' || 'PENDING' => 'Asking for a Karryam rider',
    'APPROVED' || 'ACCEPTED' => 'A Karryam rider is on it',
    'COMPLETED' || 'APPLIED' => 'A Karryam rider is on it',
    'REJECTED' || 'DENIED' => 'A Karryam rider isn’t available',
    'FAILED' => 'This didn’t go through',
    'CANCELLED' => 'Cancelled',
    _ => dashboardLabel(v),
  };

  Future<void> submit() async {
    if (c.attempt.pending == null) {
      final confirm = await confirmSettings(
        context,
        'Use a Karryam rider?',
        'We’ll find a Karryam rider to deliver this order instead of your own rider.',
      );
      if (!confirm || !mounted) return;
    }
    final ok = await c.request(reason);
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: ok ? 'Request sent' : 'Couldn’t send the request',
      message: ok
          ? stateWord(c.record!['State'])
          : c.error ?? 'Please try again.',
      success: ok,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final r = c.record;
      final canSend = c.canRequest || c.attempt.pending != null;
      return PopScope(
        canPop: !c.busy,
        child: GrowPage(
          onRefresh: c.load,
          bottom: c.loading || !canSend
              ? null
              : SettingsAction(
                  c.attempt.pending == null
                      ? 'Find a Karryam rider'
                      : 'Try again',
                  busy: c.busy,
                  onPressed:
                      c.attempt.blocked ||
                          c.attempt.pending == null && reason == null
                      ? null
                      : submit,
                ),
          children: [
            const GrowTitle(
              'Use a Karryam rider',
              subtitle:
                  'Hand this delivery to a Karryam rider before your rider picks it up.',
            ),
            if (c.loading)
              const PremiumSkeleton(detail: true)
            else ...[
              if (c.error != null)
                GrowNotice(
                  c.error!,
                  tone: GrowTone.danger,
                  action: c.busy ? null : 'Try again',
                  onAction: c.load,
                ),
              if (c.attempt.pending != null)
                const GrowNotice(
                  'Your last request hasn’t been confirmed yet.',
                  tone: GrowTone.attention,
                ),
              if (c.attempt.blocked)
                GrowNotice(
                  c.attempt.error ?? 'Close this page and open it again.',
                ),
              if (r == null)
                GrowField(
                  label: 'Why',
                  value: reason == null ? null : reasonWord(reason),
                  onTap: c.attempt.pending != null
                      ? () {}
                      : () async {
                          final pick = await growPick(context, 'Why', {
                            for (final k in fallbackReasons) k: reasonWord(k),
                          }, selected: reason);
                          if (pick != null && pick.isNotEmpty) {
                            setState(() => reason = pick);
                          }
                        },
                )
              else ...[
                GrowNotice(
                  stateWord(r['State']),
                  title: 'Status',
                  tone:
                      '${r['State']}' == 'REJECTED' ||
                          '${r['State']}' == 'FAILED'
                      ? GrowTone.danger
                      : GrowTone.info,
                ),
                GrowFacts([
                  if ('${r['ReasonCode'] ?? ''}'.isNotEmpty)
                    ('Why', reasonWord(r['ReasonCode'])),
                  if ('${r['FailureReason'] ?? ''}'.isNotEmpty)
                    ('What went wrong', dashboardLabel(r['FailureReason'])),
                ]),
              ],
            ],
          ],
        ),
      );
    },
  );
}
