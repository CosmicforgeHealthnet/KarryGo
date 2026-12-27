import 'hybrid_fallback_screen.dart';
import 'fulfilment_workspace_screen.dart';
import 'rider_assignment_screen.dart';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/vendor_missions_controller.dart';

String missionActionLabel(String status) => switch (status) {
  'READY_FOR_PICKUP' => 'Ready for the rider',
  'OUT_FOR_DELIVERY' => 'Mark as on the way',
  'RETURN_REQUIRED' => 'Bring it back',
  _ => 'Report a problem',
};

class VendorMissionsScreen extends StatefulWidget {
  const VendorMissionsScreen({super.key, required this.runtime, this.id});
  final VendorRuntime runtime;
  final String? id;
  @override
  State<VendorMissionsScreen> createState() => _VendorMissionsScreenState();
}

class _VendorMissionsScreenState extends State<VendorMissionsScreen> {
  late final c = VendorMissionsController(
    widget.runtime.backend,
    id: widget.id,
  );
  @override
  void initState() {
    super.initState();
    c.load();
    loadRiders();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> update(String status) async {
    String? reason;
    if (status == 'FAILED') {
      final text = TextEditingController();
      reason = await settingsSheet<String>(
        context,
        StatefulBuilder(
          builder: (context, set) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'What went wrong?',
                style: SettingsStyle(context).t(20, w: FontWeight.w700),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: text,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'What happened',
                  helperText: 'E.g. Customer not home, wrong address.',
                ),
                onChanged: (_) => set(() {}),
              ),
              const SizedBox(height: 24),
              SettingsAction(
                'Continue',
                onPressed: text.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, text.text.trim()),
              ),
            ],
          ),
        ),
      );
      text.dispose();
      if (reason == null || !mounted) return;
    }
    if (!mounted) return;
    final confirm = await confirmSettings(
      context,
      '${missionActionLabel(status)}?',
      reason ??
          switch (status) {
            'READY_FOR_PICKUP' => 'The rider will see it’s ready to collect.',
            'OUT_FOR_DELIVERY' => 'The customer will see it’s on the way.',
            _ => 'The rider will bring the order back to you.',
          },
      danger: status == 'FAILED',
    );
    if (!confirm || !mounted) return;
    final success = await c.update(status, reason: reason);
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: success ? 'Updated' : 'Couldn’t update',
      message: success ? '' : c.error ?? 'Please try again.',
      success: success,
    );
  }

  (String, int) state(Object? v) => switch ('$v') {
    'PLANNED' || 'CREATED' || 'PENDING' => ('Needs a rider', 1),
    'ASSIGNED' => ('Rider chosen', 0),
    'READY_FOR_PICKUP' => ('Ready for pickup', 1),
    'CUSTODY_TRANSFERRED' => ('Picked up', 0),
    'OUT_FOR_DELIVERY' => ('On the way', 0),
    'DELIVERED' => ('Delivered', 0),
    'FAILED' => ('Failed', 2),
    'RETURN_REQUIRED' => ('Coming back', 1),
    'RETURNED' => ('Returned', 0),
    'CANCELLED' => ('Cancelled', 1),
    _ => (dashboardLabel(v), 1),
  };

  String place(JsonObject m) {
    final stops = (m['stops'] as List? ?? const []).map(jsonObject).toList();
    final drop = stops
        .where(
          (s) =>
              '${s['stop_type']}'.contains('DROP') ||
              '${s['stop_type']}'.contains('DELIVER'),
        )
        .firstOrNull;
    final a = '${(drop ?? stops.lastOrNull)?['address'] ?? ''}'.trim();
    return a.isEmpty ? 'Delivery' : a;
  }

  String rider(Object? id) =>
      id == null ? '' : riders['$id'] ?? 'A team member';

  Map<String, String> riders = {};

  Future<void> loadRiders() async {
    try {
      final data = (await widget.runtime.backend.accessApi.request(
        'GET',
        '/api/v1/vendor/staff',
      )).data;
      final list = data is Map ? data['staff'] ?? data['items'] : data;
      if (list is List && mounted) {
        setState(
          () => riders = {
            for (final s in list.map(jsonObject))
              '${s['id']}':
                  '${s['display_name'] ?? s['full_name'] ?? 'Team member'}',
          },
        );
      }
    } catch (_) {}
  }

  Future<void> openMission(JsonObject value) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        VendorMissionsScreen(
          runtime: widget.runtime,
          id: value['vendor_mission_id'] as String,
        ),
      ),
    );
    if (mounted) await c.load();
  }

  bool get changeable =>
      c.record != null &&
      !(c.record!['failure_reason']?.toString().startsWith(
            'HYBRID_FALLBACK:',
          ) ??
          false) &&
      !c.stale &&
      ![
        'CUSTODY_TRANSFERRED',
        'OUT_FOR_DELIVERY',
        'RETURN_REQUIRED',
        'DELIVERED',
        'RETURNED',
      ].contains(c.record!['status']);

  List<Widget> listPage() => [
    const GrowTitle(
      'Your riders’ deliveries',
      subtitle:
          'Orders your own team delivers. Choose a rider and follow each one.',
    ),
    if (c.missions.isEmpty && c.error == null)
      const GrowEmpty(
        icon: Icons.delivery_dining_outlined,
        title: 'No deliveries for your team',
        message:
            'When an order is delivered by your own staff, it shows here so you can pick the rider.',
      )
    else
      SettingsGroup(
        children: [
          for (final m in c.missions)
            Builder(
              builder: (context) {
                final (w, l) = state(m['status']);
                return SettingsRow(
                  place(m),
                  subtitle: [
                    m['assigned_staff_id'] == null
                        ? 'No rider yet'
                        : rider(m['assigned_staff_id']),
                    if (m['updated_at'] != null) growWhen(m['updated_at']),
                  ].join(' · '),
                  oneLine: true,
                  trailingWidget: GrowTag(
                    m['assigned_staff_id'] == null && l > 0
                        ? 'Needs a rider'
                        : w,
                    level: m['assigned_staff_id'] == null ? 1 : l,
                  ),
                  onTap: () => openMission(m),
                );
              },
            ),
        ],
      ),
    if (c.missions.length == 200)
      const GrowNotice('Showing your latest 200 deliveries.'),
  ];

  List<Widget> detailPage(JsonObject m) {
    final (w, l) = state(m['status']);
    final stops = (m['stops'] as List? ?? const []).map(jsonObject).toList();
    final parcels = (m['parcel_ids'] as List? ?? const []).length;
    final fallback =
        m['failure_reason']?.toString().startsWith('HYBRID_FALLBACK:') ?? false;
    final ready = c.actions.where((a) => a != 'FAILED').toList();
    return [
      GrowTitle(
        place(m),
        subtitle: m['assigned_staff_id'] == null
            ? 'No rider yet'
            : 'Rider: ${rider(m['assigned_staff_id'])}',
        trailing: GrowTag(w, level: l),
      ),
      if (fallback)
        const GrowNotice('A Karryam rider is taking this delivery instead.'),
      if (m['failure_reason'] != null && !fallback)
        GrowNotice(
          '${m['failure_reason']}',
          title: 'What went wrong',
          tone: GrowTone.danger,
        ),
      if (changeable && m['assigned_staff_id'] == null) ...[
        SettingsAction(
          'Choose a rider',
          busy: c.busy,
          onPressed: c.busy ? null : chooseRider,
        ),
        const SizedBox(height: 24),
      ],
      for (final (i, status) in ready.indexed) ...[
        SettingsAction(
          missionActionLabel(status),
          secondary: i > 0 || status == 'RETURN_REQUIRED',
          onPressed: () => update(status),
        ),
        const SizedBox(height: 12),
      ],
      if (ready.isNotEmpty) const SizedBox(height: 12),
      if (stops.isNotEmpty)
        SettingsGroup(
          title: 'Route',
          children: [
            for (final (i, stop) in stops.indexed)
              SettingsRow(
                '${stop['address'] ?? 'Stop ${i + 1}'}',
                subtitle: switch ('${stop['stop_type']}') {
                  final t when t.contains('PICK') => 'Pick up',
                  final t when t.contains('RETURN') => 'Return',
                  _ => 'Drop off',
                },
                leading: Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: SettingsStyle(context).tint,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${i + 1}',
                    style: SettingsStyle(
                      context,
                    ).t(13, w: FontWeight.w700, c: SettingsStyle(context).teal),
                  ),
                ),
              ),
          ],
        ),
      GrowFacts([
        if (parcels > 0) ('Packages', '$parcels'),
        if (m['updated_at'] != null) ('Last update', growWhen(m['updated_at'])),
      ]),
      SettingsGroup(
        children: [
          if (changeable && m['assigned_staff_id'] != null)
            SettingsRow('Change rider', onTap: c.busy ? null : chooseRider),
          if (m['fulfilment_group_id'] is String)
            SettingsRow(
              'Packing & parcels',
              onTap: () => Navigator.push(
                context,
                setupRoute<void>(
                  FulfilmentWorkspaceScreen(
                    runtime: widget.runtime,
                    groupId: m['fulfilment_group_id'] as String,
                  ),
                ),
              ),
            ),
          if (changeable)
            SettingsRow(
              'Use a Karryam rider instead',
              subtitle: 'If your team can’t take it',
              onTap: c.busy || c.loading
                  ? null
                  : () async {
                      await Navigator.push(
                        context,
                        setupRoute<void>(
                          HybridFallbackScreen(
                            runtime: widget.runtime,
                            mission: m,
                          ),
                        ),
                      );
                      if (mounted) await c.load();
                    },
            ),
        ],
      ),
      if (c.actions.contains('FAILED'))
        SettingsGroup(
          children: [
            SettingsRow(
              'Report a problem',
              subtitle: 'The delivery couldn’t be completed',
              danger: true,
              onTap: () => update('FAILED'),
            ),
          ],
        ),
      if ([
        'READY_FOR_PICKUP',
        'OUT_FOR_DELIVERY',
        'RETURN_REQUIRED',
      ].contains(m['status']))
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            'The rider confirms pickup and delivery with a handover code.',
            style: SettingsStyle(
              context,
            ).t(13, c: SettingsStyle(context).muted),
          ),
        ),
    ];
  }

  Future<void> chooseRider() async {
    await Navigator.push(
      context,
      setupRoute<bool>(
        RiderAssignmentScreen(runtime: widget.runtime, mission: c.record!),
      ),
    );
    if (mounted) await c.load();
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
          if (c.loading && c.record == null && c.missions.isEmpty)
            const PremiumSkeleton(detail: true)
          else if (widget.id == null)
            ...listPage()
          else if (c.record != null)
            ...detailPage(c.record!),
        ],
      ),
    ),
  );
}
