import '../../orders/ui/order_handover_sheet.dart';
import '../../orchestration/ui/orchestration_workspace_screen.dart';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/fulfilment_workspace_controller.dart';
import 'parcel_manifest_screen.dart';

class FulfilmentWorkspaceScreen extends StatefulWidget {
  const FulfilmentWorkspaceScreen({
    super.key,
    required this.runtime,
    required this.groupId,
    this.parcelId,
  });
  final VendorRuntime runtime;
  final String groupId;
  final String? parcelId;
  @override
  State<FulfilmentWorkspaceScreen> createState() =>
      _FulfilmentWorkspaceScreenState();
}

class _FulfilmentWorkspaceScreenState extends State<FulfilmentWorkspaceScreen> {
  late final c = FulfilmentWorkspaceController(
    widget.runtime,
    widget.groupId,
    parcelId: widget.parcelId,
  );
  @override
  void initState() {
    super.initState();
    c.load();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  bool counterLoading = false;
  List<JsonObject> missionsFor(JsonObject unit) {
    final parcels = c.parcels
        .where((p) => p['fulfilment_unit_id'] == unit['fulfilment_unit_id'])
        .map((p) => p['parcel_id'])
        .toSet();
    return (c.view?['vendor_missions'] as List? ?? [])
        .map(jsonObject)
        .where(
          (m) =>
              m['assigned_staff_id'] != null &&
              m['status'] == 'READY_FOR_PICKUP' &&
              (m['parcel_ids'] as List? ?? []).any(parcels.contains),
        )
        .toList();
  }

  Future<void> counterPickup(JsonObject unit, JsonObject mission) async {
    if (counterLoading) return;
    setState(() => counterLoading = true);
    try {
      final order = await c.order(unit['vendor_order_id'] as String);
      if (!mounted) return;
      if (![
        'READY',
        'READY_FOR_PICKUP',
        'HANDED_OVER',
      ].contains(order['status'])) {
        await settingsFeedback(
          context,
          title: 'Mark the order ready first',
          message: 'Finish preparing it and mark it ready, then hand it over.',
          warning: true,
        );
        return;
      }
      final verified = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => OrderHandoverSheet(
          runtime: widget.runtime,
          orderId: unit['vendor_order_id'] as String,
          missionId: mission['vendor_mission_id'] as String,
        ),
      );
      if (verified == true && mounted) {
        await c.load();
        if (!mounted) return;
        await settingsFeedback(
          context,
          title: 'Handed over',
          message: '',
          success: true,
        );
      }
    } catch (_) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Couldn’t open the handover',
          message: 'Pull down to refresh, then try again.',
        );
      }
    } finally {
      if (mounted) setState(() => counterLoading = false);
    }
  }

  Future<void> feedback(bool ok) async {
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: ok ? 'Saved' : 'Couldn’t save',
      message: ok ? '' : c.error ?? 'Please try again.',
      success: ok,
    );
  }

  Future<void> manifest(JsonObject unit, {JsonObject? parcel}) async {
    await Navigator.push(
      context,
      setupRoute<bool>(
        ParcelManifestScreen(
          controller: c,
          unit: unit,
          parcel: parcel,
          mock: widget.runtime.mode == VendorDataMode.mock,
        ),
      ),
    );
    if (mounted) await c.load();
  }

  Future<void> ready(JsonObject unit, String state) async {
    if (state == 'READY' &&
        !await confirmSettings(
          context,
          'Ready for pickup?',
          'The rider will be told the order is ready to collect.',
        )) {
      return;
    }
    if (!mounted) return;
    await feedback(
      await c.command(
        method: 'PUT',
        path: '/api/v1/vendor/fulfilment/units/{unitId}/readiness',
        params: {'unitId': unit['fulfilment_unit_id'] as String},
        version: unit['version'] as int,
        body: {'readiness': state},
      ),
    );
  }

  Future<void> initiateReturn() async {
    final reason = TextEditingController(
      text: widget.runtime.mode == VendorDataMode.mock
          ? 'Receiver requested a return'
          : '',
    );
    final input = await settingsSheet<String>(
      context,
      StatefulBuilder(
        builder: (context, set) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Start a return',
              style: SettingsStyle(context).t(20, w: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: reason,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Why is it coming back',
              ),
              onChanged: (_) => set(() {}),
            ),
            const SizedBox(height: 24),
            SettingsAction(
              'Continue',
              onPressed: reason.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, reason.text.trim()),
            ),
          ],
        ),
      ),
    );
    reason.dispose();
    if (input == null || !mounted) return;
    final confirm = await confirmSettings(context, 'Start this return?', input);
    if (!confirm || !mounted) return;
    await feedback(
      await c.command(
        method: 'POST',
        path: '/api/v1/vendor/fulfilment/parcels/{parcelId}/returns',
        params: {'parcelId': widget.parcelId!},
        body: {'reason_code': input},
      ),
    );
  }

  String word(Object? v) => switch ('$v') {
    'NOT_READY' => 'Not packed yet',
    'PACKING' => 'Packing',
    'READY' => 'Ready for pickup',
    'PACKED' => 'Packed',
    'HANDED_OVER' || 'CUSTODY_TRANSFERRED' => 'With the rider',
    'IN_TRANSIT' || 'OUT_FOR_DELIVERY' => 'On the way',
    'DELIVERED' => 'Delivered',
    'RETURNED' => 'Returned',
    'RETURN_REQUESTED' || 'RETURN_REQUIRED' => 'Coming back',
    'VENDOR' => 'Your shop',
    'RIDER' || 'COURIER' => 'The rider',
    'CUSTOMER' || 'RECEIVER' => 'The customer',
    'AMBIENT' => 'Room temperature',
    _ => dashboardLabel(v),
  };

  String parcelName(JsonObject p, int i) =>
      '${p['parcel_ref'] ?? ''}'.isNotEmpty
      ? 'Parcel ${p['parcel_ref']}'
      : 'Parcel ${i + 1}';

  Future<void> openParcel(JsonObject parcel) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        FulfilmentWorkspaceScreen(
          runtime: widget.runtime,
          groupId: widget.groupId,
          parcelId: parcel['parcel_id'] as String,
        ),
      ),
    );
    if (mounted) await c.load();
  }

  List<Widget> groupPage() {
    final st = SettingsStyle(context);
    final returns = (c.view?['returns'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    return [
      const GrowTitle(
        'Packing & parcels',
        subtitle: 'Pack the order, mark it ready and hand it to the rider.',
      ),
      for (final unit in c.units) ...[
        Container(
          margin: const EdgeInsets.only(bottom: 24),
          padding: const EdgeInsets.all(18),
          decoration: st.box(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      word(unit['readiness']),
                      style: st.t(17, w: FontWeight.w700),
                    ),
                  ),
                  GrowTag(
                    unit['readiness'] == 'READY'
                        ? 'Ready'
                        : word(unit['readiness']),
                    level: unit['readiness'] == 'READY' ? 0 : 1,
                  ),
                ],
              ),
              if ('${unit['pickup_address'] ?? ''}'.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Pick up from ${unit['pickup_address']}',
                  style: st.t(14, c: st.muted),
                ),
              ],
              const SizedBox(height: 16),
              if (unit['readiness'] == 'NOT_READY' ||
                  unit['readiness'] == 'PACKING') ...[
                SettingsAction(
                  unit['readiness'] == 'NOT_READY'
                      ? 'Start packing'
                      : 'Mark ready for pickup',
                  onPressed: c.canWrite
                      ? () => ready(
                          unit,
                          unit['readiness'] == 'NOT_READY'
                              ? 'PACKING'
                              : 'READY',
                        )
                      : null,
                ),
                const SizedBox(height: 10),
              ],
              for (final mission in missionsFor(unit)) ...[
                SettingsAction(
                  'Hand over to the rider',
                  busy: counterLoading,
                  onPressed: c.canWrite && !counterLoading
                      ? () => counterPickup(unit, mission)
                      : null,
                ),
                const SizedBox(height: 10),
              ],
              SettingsAction(
                'Pack a parcel',
                secondary: true,
                onPressed: c.canWrite ? () => manifest(unit) : null,
              ),
            ],
          ),
        ),
      ],
      GrowSectionTitle('Parcels'),
      if (c.parcels.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 24),
          child: GrowEmpty(
            icon: Icons.inventory_2_outlined,
            title: 'Nothing packed yet',
            message: 'Pack the order into one or more parcels for the rider.',
          ),
        )
      else
        SettingsGroup(
          children: [
            for (final (i, p) in c.parcels.indexed)
              SettingsRow(
                parcelName(p, i),
                subtitle: [
                  word(p['status']),
                  if (p['manifest']?['package_count'] != null)
                    growCount(p['manifest']['package_count'], 'package'),
                ].join(' · '),
                onTap: () => openParcel(p),
              ),
          ],
        ),
      if (returns.isNotEmpty)
        SettingsGroup(
          title: 'Returns',
          children: [
            for (final (i, r) in returns.indexed)
              SettingsRow('Return ${i + 1}', trailing: word(r['state'])),
          ],
        ),
      SettingsGroup(
        children: [
          SettingsRow(
            'How this order is delivered',
            subtitle: 'Who delivers it and when',
            onTap: () => Navigator.push(
              context,
              setupRoute<void>(
                OrchestrationWorkspaceScreen(
                  runtime: widget.runtime,
                  groupId: widget.groupId,
                ),
              ),
            ),
          ),
        ],
      ),
      if (c.plans.length > 1 && c.historyError == null)
        SettingsGroup(
          title: 'Changes to the plan',
          children: [
            for (final plan in c.plans)
              SettingsRow(
                'Version ${plan['version']}',
                subtitle: [
                  dashboardLabel(plan['status']),
                  if (plan['reason_code'] != null)
                    dashboardLabel(plan['reason_code']),
                ].join(' · '),
              ),
          ],
        ),
    ];
  }

  List<Widget> parcelPage(JsonObject parcel) {
    final lines = (parcel['manifest']?['lines'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    return [
      GrowTitle(
        parcelName(parcel, 0),
        subtitle: 'With ${word(parcel['custodian_type']).toLowerCase()}',
        trailing: GrowTag(word(parcel['status']), level: 0),
      ),
      GrowFacts([
        if (parcel['weight_grams'] != null)
          ('Weight', '${parcel['weight_grams']} g'),
        ('Packages inside', '${parcel['manifest']?['package_count'] ?? 0}'),
        if (parcel['temperature_control'] != null)
          ('Keep it', word(parcel['temperature_control'])),
        if (parcel['fragile'] == true) ('Handling', 'Fragile'),
      ]),
      if (lines.isNotEmpty)
        SettingsGroup(
          title: 'What’s inside',
          children: [
            for (final line in lines)
              SettingsRow(
                '${line['description'] ?? 'Item'}',
                trailing: '× ${line['quantity']}',
              ),
          ],
        ),
      if (c.sealed)
        const GrowNotice(
          'This parcel has been handed over, so its contents are locked.',
        ),
      SettingsGroup(
        children: [
          if (!c.sealed)
            SettingsRow(
              'Change what’s inside',
              onTap: c.canWrite
                  ? () => manifest({
                      'vendor_order_id': parcel['vendor_order_id'],
                      'fulfilment_unit_id': parcel['fulfilment_unit_id'],
                    }, parcel: parcel)
                  : null,
            ),
          SettingsRow(
            'Start a return',
            onTap: c.canWrite ? initiateReturn : null,
          ),
        ],
      ),
      if (c.historyError == null && c.custody.isNotEmpty)
        SettingsGroup(
          title: 'Where it’s been',
          children: [
            for (final event in c.custody)
              SettingsRow(
                dashboardLabel(event['event_type']),
                subtitle: [
                  'To ${word(event['to_custodian_type']).toLowerCase()}',
                  growWhen(event['occurred_at']),
                ].join(' · '),
              ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, _) => PopScope(
      canPop: !c.busy,
      child: GrowPage(
        onRefresh: c.load,
        children: [
          if (c.error != null)
            GrowNotice(
              c.error!,
              tone: GrowTone.danger,
              action: c.loading || c.busy ? null : 'Try again',
              onAction: c.load,
            ),
          if (c.attempt.pending != null)
            GrowNotice(
              'Your last change hasn’t been confirmed yet.',
              tone: GrowTone.attention,
              action: c.loading || c.attempt.blocked || c.busy
                  ? null
                  : 'Try again',
              onAction: () async => feedback(await c.retry()),
            ),
          if (c.attempt.blocked)
            GrowNotice(c.attempt.error ?? 'Close this page and open it again.'),
          if (c.loading && c.view == null && c.parcel == null)
            const PremiumSkeleton(detail: true)
          else if (widget.parcelId == null)
            ...groupPage()
          else if (c.parcel != null)
            ...parcelPage(c.parcel!),
        ],
      ),
    ),
  );
}
