import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/delivery_policy_controller.dart';
import '../state/delivery_policy_rules.dart';
import 'delivery_policy_advanced_screen.dart';

class DeliveryPolicyScreen extends StatefulWidget {
  const DeliveryPolicyScreen({
    super.key,
    required this.runtime,
    required this.branch,
  });
  final VendorRuntime runtime;
  final JsonObject branch;
  @override
  State<DeliveryPolicyScreen> createState() => _DeliveryPolicyScreenState();
}

class _DeliveryPolicyScreenState extends State<DeliveryPolicyScreen> {
  late final c = DeliveryPolicyController(widget.runtime, widget.branch);
  final currency = TextEditingController(), reason = TextEditingController();
  final fields = {
    for (final key in [
      'base_fee_minor',
      'per_km_fee_minor',
      'minimum_order_minor',
      'free_delivery_threshold_minor',
      'max_delivery_radius_meters',
      'max_package_weight_grams',
      'max_package_count',
      'max_volume_ml',
      'estimated_minutes_base',
      'estimated_minutes_per_km',
    ])
      key: TextEditingController(),
  };
  bool enabled = false, filled = false;
  JsonObject advanced = {};
  String mode = 'PLATFORM', fee = 'DISTANCE_TIER';
  @override
  void initState() {
    super.initState();
    c.load();
  }

  @override
  void dispose() {
    currency.dispose();
    reason.dispose();
    for (final t in fields.values) {
      t.dispose();
    }
    c.dispose();
    super.dispose();
  }

  void fill() {
    if (filled || c.loading || c.stale) return;
    filled = true;
    final record = c.record ?? {};
    currency.text = 'NGN';
    enabled = record['enabled'] == true;
    mode = record['delivery_mode']?.toString() ?? 'PLATFORM';
    fee = record['fee_rule']?.toString() ?? 'DISTANCE_TIER';
    advanced = {
      'operating_timezone':
          record['operating_timezone'] ?? c.business?['timezone'] ?? 'UTC',
      for (final key in [
        'service_zones',
        'distance_tiers',
        'operating_periods',
        'supported_vehicle_classes',
        'fallback_triggers',
      ])
        key: record[key] ?? [],
      'rider_availability': record['rider_availability'] ?? 'UNKNOWN',
      'hybrid_fallback_funding_sponsor':
          record['hybrid_fallback_funding_sponsor'] ?? 'VENDOR',
      'hybrid_vendor_share_bps': record['hybrid_vendor_share_bps'] ?? 10000,
      'hybrid_platform_approval_ref':
          record['hybrid_platform_approval_ref'] ?? '',
    };
    for (final e in fields.entries) {
      final value = record[e.key];
      e.value.text = value == null
          ? (widget.runtime.mode == VendorDataMode.mock &&
                    (e.key == 'base_fee_minor' ||
                        e.key == 'minimum_order_minor' ||
                        e.key == 'per_km_fee_minor')
                ? '0.00'
                : '')
          : e.key.endsWith('_minor')
          ? ((value as num) / 100).toStringAsFixed(2)
          : value.toString();
    }
  }

  int? money(String value) {
    if (!RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(value)) return null;
    final pieces = value.split('.');
    final whole = int.tryParse(pieces[0]);
    if (whole == null) return null;
    return whole * 100 +
        (pieces.length == 1 ? 0 : int.parse(pieces[1].padRight(2, '0')));
  }

  int? number(String key) => key.endsWith('_minor')
      ? money(fields[key]!.text)
      : int.tryParse(fields[key]!.text);
  bool get valid =>
      RegExp(r'^[A-Z]{3}$').hasMatch(currency.text.trim().toUpperCase()) &&
      [
        'base_fee_minor',
        'per_km_fee_minor',
        'minimum_order_minor',
      ].every((key) => number(key) != null) &&
      fields.entries.every(
        (e) => e.value.text.isEmpty || number(e.key) != null,
      ) &&
      validateDeliveryPolicy(draft()) == null;
  JsonObject draft() => {
    ...advanced,
    'enabled': enabled,
    'delivery_mode': mode,
    'fee_rule': fee,
    'currency': currency.text.trim().toUpperCase(),
    'reason': reason.text.trim(),
    for (final e in fields.entries)
      e.key: e.value.text.isNotEmpty
          ? number(e.key)
          : e.key.startsWith('estimated_minutes_')
          ? 0
          : mode == 'PLATFORM' &&
                [
                  'base_fee_minor',
                  'per_km_fee_minor',
                  'minimum_order_minor',
                ].contains(e.key)
          ? 0
          : null,
  };
  Future<void> editAdvanced() async {
    final value = await Navigator.push<JsonObject>(
      context,
      setupRoute<JsonObject>(
        DeliveryPolicyAdvancedScreen(
          values: advanced,
          currency: currency.text.trim().toUpperCase(),
          hybrid: mode == 'HYBRID',
          mock: widget.runtime.mode == VendorDataMode.mock,
          readOnly: !c.canWrite,
        ),
      ),
    );
    if (value != null && mounted) setState(() => advanced = value);
  }

  Future<void> save() async {
    if (c.attempt.pending == null) {
      final confirm = await confirmSettings(
        context,
        'Save delivery settings?',
        mode == 'PLATFORM'
            ? 'Karryam riders will deliver your orders and work out the fee.'
            : 'Your riders will deliver using the charges you set.',
      );
      if (!confirm || !mounted) return;
    }
    final ok = await c.save(draft());
    if (!mounted) return;
    if (ok) {
      setState(() {
        filled = false;
        fill();
      });
    }
    await settingsFeedback(
      context,
      title: ok ? 'Saved' : 'Couldn’t save',
      message: ok ? '' : c.error ?? 'Please try again.',
      success: ok,
    );
  }

  static const modes = {
    'PLATFORM': 'Karryam riders',
    'VENDOR': 'My own riders',
    'HYBRID': 'My riders, Karryam as backup',
  };
  static const fees = {
    'FLAT': 'Same fee everywhere',
    'DISTANCE_TIER': 'By distance',
    'ZONE_BASED': 'By area',
  };

  Widget numField(String key, String label, {String? prefix, String? suffix}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: TextField(
          controller: fields[key],
          readOnly: !c.canWrite,
          keyboardType: TextInputType.numberWithOptions(
            decimal: key.endsWith('_minor'),
          ),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              RegExp(key.endsWith('_minor') ? r'[0-9.]' : r'[0-9]'),
            ),
          ],
          decoration: InputDecoration(
            labelText: label,
            prefixText: prefix,
            suffixText: suffix,
          ),
          onChanged: (_) => setState(() {}),
        ),
      );

  Future<void> reload() async {
    filled = false;
    await c.load();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      fill();
      final st = SettingsStyle(context);
      final ready = !c.loading && !(c.stale && c.attempt.pending == null);
      return PopScope(
        canPop: !c.busy,
        child: GrowPage(
          onRefresh: c.loading || c.busy ? null : reload,
          bottom: !ready
              ? null
              : SettingsAction(
                  c.attempt.pending == null ? 'Save' : 'Try again',
                  busy: c.busy,
                  onPressed: c.attempt.blocked
                      ? null
                      : c.attempt.pending != null
                      ? save
                      : c.canWrite && valid
                      ? save
                      : null,
                ),
          children: [
            GrowTitle(
              'Delivery',
              subtitle:
                  '${widget.branch['display_name'] ?? widget.branch['name'] ?? 'This branch'}',
            ),
            if (c.loading)
              const PremiumSkeleton(detail: true)
            else if (c.stale && c.attempt.pending == null)
              GrowEmpty(
                icon: Icons.local_shipping_outlined,
                title: 'Couldn’t load delivery settings',
                message: c.error ?? 'Pull down to try again.',
                action: 'Try again',
                onAction: reload,
              )
            else ...[
              if (c.error != null) GrowNotice(c.error!, tone: GrowTone.danger),
              if (c.attempt.pending != null)
                const GrowNotice(
                  'Your last save hasn’t been confirmed yet.',
                  tone: GrowTone.attention,
                ),
              if (c.attempt.blocked)
                GrowNotice(
                  c.attempt.error ?? 'Close this page and open it again.',
                ),
              Container(
                margin: const EdgeInsets.only(bottom: 24),
                padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
                decoration: enabled
                    ? BoxDecoration(
                        color: st.tint,
                        borderRadius: BorderRadius.circular(22),
                      )
                    : st.box(),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            enabled ? 'Delivery is on' : 'Delivery is off',
                            style: st.t(17, w: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            enabled
                                ? 'Customers can order for delivery.'
                                : 'Turn on to let customers order for delivery.',
                            style: st.t(14, c: enabled ? st.ink : st.muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Switch.adaptive(
                      value: enabled,
                      onChanged: c.canWrite
                          ? (v) => setState(() => enabled = v)
                          : null,
                    ),
                  ],
                ),
              ),
              GrowField(
                label: 'Who delivers',
                value: modes[mode],
                onTap: !c.canWrite
                    ? () {}
                    : () async {
                        final pick = await growPick(
                          context,
                          'Who delivers',
                          modes,
                          selected: mode,
                        );
                        if (pick != null && pick.isNotEmpty) {
                          setState(() => mode = pick);
                        }
                      },
              ),
              const SizedBox(height: 18),
              if (mode == 'PLATFORM')
                const GrowNotice(
                  'Karryam finds a rider and works out the fee. Customers see it before they pay, so you don’t need to set one.',
                )
              else ...[
                const SizedBox(height: 10),
                const GrowSectionTitle('What customers pay'),
                GrowField(
                  label: 'How you charge',
                  value: fees[fee] ?? dashboardLabel(fee),
                  onTap: !c.canWrite
                      ? () {}
                      : () async {
                          final pick = await growPick(
                            context,
                            'How you charge',
                            fees,
                            selected: fee,
                          );
                          if (pick != null && pick.isNotEmpty) {
                            setState(() => fee = pick);
                          }
                        },
                ),
                const SizedBox(height: 18),
                if (fee == 'ZONE_BASED' &&
                    (advanced['service_zones'] as List? ?? []).isEmpty)
                  const GrowNotice(
                    'Add at least one delivery area in More settings to charge by area.',
                    tone: GrowTone.attention,
                  ),
                numField('base_fee_minor', 'Delivery fee', prefix: '₦ '),
                numField('per_km_fee_minor', 'Extra per km', prefix: '₦ '),
                numField('minimum_order_minor', 'Smallest order', prefix: '₦ '),
                numField(
                  'free_delivery_threshold_minor',
                  'Free delivery above (optional)',
                  prefix: '₦ ',
                ),
                const SizedBox(height: 10),
                const GrowSectionTitle('Limits'),
                numField(
                  'max_delivery_radius_meters',
                  'Furthest you deliver (optional)',
                  suffix: 'metres',
                ),
                numField(
                  'max_package_weight_grams',
                  'Heaviest order (optional)',
                  suffix: 'grams',
                ),
                numField('max_package_count', 'Most bags per order (optional)'),
                numField(
                  'max_volume_ml',
                  'Biggest size (optional)',
                  suffix: 'ml',
                ),
                const SizedBox(height: 10),
                const GrowSectionTitle('Delivery time'),
                numField(
                  'estimated_minutes_base',
                  'Usual delivery time',
                  suffix: 'min',
                ),
                numField(
                  'estimated_minutes_per_km',
                  'Extra time per km',
                  suffix: 'min',
                ),
                const SizedBox(height: 6),
                SettingsGroup(
                  children: [
                    SettingsRow(
                      'More settings',
                      subtitle: 'Areas, opening hours, vehicles and backup',
                      onTap:
                          c.loading ||
                              c.stale ||
                              c.busy ||
                              c.attempt.pending != null
                          ? null
                          : editAdvanced,
                    ),
                  ],
                ),
                if (c.record?['hybrid_fallback_funding_sponsor'] != null &&
                    c.record?['hybrid_fallback_funding_sponsor'] != 'VENDOR')
                  const GrowNotice(
                    'Karryam manages the backup costs for this branch.',
                  ),
                TextField(
                  controller: reason,
                  readOnly: !c.canWrite,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Note about this change (optional)',
                  ),
                ),
              ],
            ],
          ],
        ),
      );
    },
  );
}
