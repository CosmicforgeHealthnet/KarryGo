import '../../chat/ui/rider_chat_contacts.dart';
import 'package:karryam_chat/karryam_chat.dart';
import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../settings/ui/business_switcher.dart';
import 'rider_map.dart';
import 'rider_qr_scanner.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/rider_location_sharer.dart';
import '../state/rider_workspace_controller.dart';

String riderActionLabel(String action) => switch (action) {
  'acknowledge' => 'Accept the job',
  'start-pickup' => 'Head to the shop',
  'arrive-pickup' => 'I’m at the shop',
  'complete-pickup' => 'I have the order',
  'start-receiver' => 'Head to the customer',
  'arrive-receiver' => 'I’ve arrived',
  'complete-delivery' => 'Hand it to the customer',
  'receiver-unavailable' => 'Customer isn’t there',
  'start-return' => 'Take it back to the shop',
  _ => 'Confirm the return',
};

String riderStage(Object? stage) => switch ('$stage') {
  'ASSIGNED' => 'New job',
  'ACKNOWLEDGED' => 'Accepted',
  'EN_ROUTE_PICKUP' => 'Going to the shop',
  'ARRIVED_PICKUP' => 'At the shop',
  'IN_CUSTODY' => 'Order picked up',
  'EN_ROUTE_RECEIVER' => 'On the way to the customer',
  'ARRIVED_RECEIVER' => 'At the customer',
  'RECEIVER_UNAVAILABLE' => 'Customer not there',
  'RETURNING' => 'Bringing it back',
  'COMPLETED' => 'Delivered',
  'RETURNED' => 'Returned to the shop',
  'FAILED' => 'Didn’t go through',
  'FALLBACK_STARTED' || 'FALLBACK_COMPLETED' => 'Given to a Karryam rider',
  'PLANNED' => 'Coming up',
  _ => dashboardLabel(stage),
};

class RiderWorkspaceScreen extends StatefulWidget {
  const RiderWorkspaceScreen({
    super.key,
    required this.runtime,
    this.id,
    this.onSignOut,
  });
  final VendorRuntime runtime;
  final String? id;

  /// Set when this is a rider's whole app: shows Sign out under the jobs.
  final Future<void> Function()? onSignOut;
  @override
  State<RiderWorkspaceScreen> createState() => _RiderWorkspaceScreenState();
}

class _RiderWorkspaceScreenState extends State<RiderWorkspaceScreen>
    with WidgetsBindingObserver {
  late final c = RiderWorkspaceController(widget.runtime, id: widget.id);

  /// The rider's own app (signed in as a rider only): Home, Jobs, Account.
  bool get _shell => widget.onSignOut != null && widget.id == null;
  int _tab = 0;

  static const _finished = {
    'COMPLETED',
    'RETURNED',
    'FAILED',
    'FALLBACK_STARTED',
    'FALLBACK_COMPLETED',
  };
  List<JsonObject> get _active => [
    for (final m in c.missions)
      if (!_finished.contains('${m['stage']}')) m,
  ];
  List<JsonObject> get _done => [
    for (final m in c.missions)
      if (_finished.contains('${m['stage']}')) m,
  ];
  Timer? checkIn;

  /// Shares the rider's position with the customer while they're on a job.
  late final _location = RiderLocationSharer(widget.runtime);
  @override
  void initState() {
    super.initState();
    c.load();
    if (widget.id == null) {
      WidgetsBinding.instance.addObserver(this);
      checkIn = Timer.periodic(const Duration(minutes: 10), (_) => c.checkIn());
      if (!Platform.environment.containsKey('FLUTTER_TEST')) _location.start();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) c.checkIn();
  }

  @override
  void dispose() {
    checkIn?.cancel();
    _location.stop();
    WidgetsBinding.instance.removeObserver(this);
    c.dispose();
    super.dispose();
  }

  Future<void> feedback(bool ok) async {
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: ok ? 'Done' : 'Couldn’t update',
      message: ok ? '' : c.error ?? 'Please try again.',
      success: ok,
    );
  }

  Future<void> action(String action) async {
    final secure = ['complete-delivery', 'return'].contains(action);
    // Dispatch resolves the live challenge for delivery and return. Preserve
    // a saved reference only when retrying an older pending command.
    final pending = c.attempt.pending;
    final saved = pending == null
        ? <String, dynamic>{}
        : jsonObject(pending['body']);
    final mock = widget.runtime.mode == VendorDataMode.mock;
    final evidence = saved['evidence_ref']?.toString();
    final credential = TextEditingController(text: mock ? '654321' : '');
    final reason = TextEditingController(
      text:
          saved['reason_code']?.toString() ??
          (mock ? 'Receiver could not be reached' : ''),
    );
    // The rider types the 6-digit code, or scans the customer's QR code.
    JsonObject? input = {};
    if (secure || action == 'receiver-unavailable') {
      input = await settingsSheet<JsonObject>(
        context,
        StatefulBuilder(
          builder: (context, set) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                riderActionLabel(action),
                style: SettingsStyle(context).t(20, w: FontWeight.w700),
              ),
              if (secure) ...[
                const SizedBox(height: 6),
                Text(
                  action == 'return'
                      ? 'Enter the return code from the shop.'
                      : 'Ask the customer for their delivery code.',
                  style: SettingsStyle(
                    context,
                  ).t(14, c: SettingsStyle(context).muted),
                ),
              ],
              const SizedBox(height: 20),
              if (action == 'complete-delivery') ...[
                SettingsAction(
                  'Scan their QR code',
                  icon: Icons.qr_code_scanner_rounded,
                  secondary: true,
                  onPressed: () async {
                    final token = await scanDeliveryQr(context);
                    if (token == null || !context.mounted) return;
                    Navigator.pop(context, {
                      'evidence': ?evidence,
                      'method': 'QR',
                      'credential': token,
                    });
                  },
                ),
                const SizedBox(height: 14),
                Text(
                  'Or type the code they tell you',
                  style: SettingsStyle(
                    context,
                  ).t(13, c: SettingsStyle(context).muted),
                ),
                const SizedBox(height: 6),
              ],
              if (secure) ...[
                TextField(
                  controller: credential,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: action == 'return'
                        ? 'Return code'
                        : 'Delivery code',
                  ),
                  onChanged: (_) => set(() {}),
                ),
              ] else
                TextField(
                  controller: reason,
                  maxLines: 3,
                  readOnly: pending != null,
                  decoration: const InputDecoration(labelText: 'What happened'),
                  onChanged: (_) => set(() {}),
                ),
              const SizedBox(height: 24),
              SettingsAction(
                'Continue',
                onPressed: secure
                    ? (credential.text.isEmpty
                          ? null
                          : () => Navigator.pop(context, {
                              'evidence': ?evidence,
                              'method': 'OTP',
                              'credential': credential.text,
                            }))
                    : reason.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, {
                        'reason': reason.text.trim(),
                      }),
              ),
            ],
          ),
        ),
      );
    }
    credential.dispose();
    reason.dispose();
    if (input == null || !mounted) return;
    if (pending == null) {
      final confirm = await confirmSettings(
        context,
        riderActionLabel(action),
        action == 'complete-pickup'
            ? 'Only confirm once the shop has handed you the order.'
            : action == 'start-return'
            ? 'You’ll get a return code to show at the shop.'
            : secure
            ? 'This completes the handover.'
            : input['reason']?.toString() ?? 'Update this delivery?',
      );
      if (!confirm || !mounted) return;
    }
    final ok = await c.execute(
      action,
      evidence: input['evidence'] as String?,
      method: input['method'] as String?,
      credential: input['credential'] as String?,
      reason: input['reason'] as String?,
    );
    if (ok && (action == 'complete-delivery' || action == 'return')) {
      if (!mounted) return;
      await settingsFeedback(
        context,
        title: action == 'return' ? 'Back at the shop' : 'Delivered',
        message: action == 'return'
            ? 'The order is back with the shop.'
            : 'Nice work. The customer has their order.',
        success: true,
      );
      return;
    }
    await feedback(ok);
  }

  Future<void> availability() async {
    final pending = c.attempt.pending;
    if (pending != null) {
      final body = jsonObject(pending['body']);
      await feedback(
        await c.setAvailability(
          body['branch_id'] as String,
          body['state'] as String,
        ),
      );
      return;
    }
    String? branch = c.availability?['branch_id'] as String?;
    if (!c.branches.any((b) => b['id'] == branch)) {
      branch = c.branches.length == 1
          ? c.branches.single['id'] as String
          : await growPick(context, 'Which branch are you at?', {
              for (final b in c.branches)
                b['id'] as String: '${b['display_name'] ?? 'Branch'}',
            });
    }
    if (branch == null || branch.isEmpty || !mounted) return;
    await feedback(
      await c.setAvailability(
        branch,
        c.availability?['state'] == 'AVAILABLE' ? 'OFFLINE' : 'AVAILABLE',
      ),
    );
  }

  Future<void> openJob(JsonObject mission) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        RiderWorkspaceScreen(
          runtime: widget.runtime,
          id: mission['vendor_mission_id'] as String,
        ),
      ),
    );
    if (mounted) await c.load();
  }

  Widget code(String title, JsonObject? value, String? error, String help) {
    final st = SettingsStyle(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.all(20),
      decoration: st.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: st.t(15, c: st.muted)),
          const SizedBox(height: 8),
          if (value != null) ...[
            Text(
              '${value['otp']}',
              style: st.t(32, w: FontWeight.w800).copyWith(letterSpacing: 6),
            ),
            const SizedBox(height: 8),
            Text(help, style: st.t(13, c: st.muted)),
          ] else
            Text(
              error ?? '',
              style: st.t(14, c: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }

  /// One job as a row: what's happening and where it's going.
  Widget jobRow(JsonObject value) {
    final mission = jsonObject(value['mission']);
    final stops = (mission['stops'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final drop = stops.where((x) => x['stop_type'] != 'PICKUP');
    return SettingsRow(
      riderStage(value['stage']),
      subtitle: drop.isEmpty ? null : '${drop.last['address'] ?? ''}',
      onTap: () => openJob(mission),
    );
  }

  /// Home: the map, the on/off switch and the job in hand.
  List<Widget> homeTab() {
    final st = SettingsStyle(context);
    final current = _active.firstOrNull;
    final mission = current == null ? null : jsonObject(current['mission']);
    final stops = mission == null
        ? const <JsonObject>[]
        : (mission['stops'] as List? ?? const []).map(jsonObject).toList();
    final drop = stops.where((x) => x['stop_type'] != 'PICKUP').lastOrNull;
    return [
      const GrowTitle('Deliveries', subtitle: 'Your shop gives you the jobs.'),
      const RiderLocationNotice(),
      RiderMap(stops: stops, height: 300),
      ...availabilityCard(),
      if (current == null)
        const GrowEmpty(
          icon: Icons.delivery_dining_outlined,
          title: 'No job right now',
          message: 'Stay online. Your next delivery shows here.',
        )
      else
        Container(
          margin: const EdgeInsets.only(bottom: 24),
          padding: const EdgeInsets.all(20),
          decoration: st.box(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Current job',
                      style: st.t(13, w: FontWeight.w600, c: st.muted),
                    ),
                  ),
                  if (_active.length > 1)
                    GrowTag('${_active.length - 1} more', level: 0),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                riderStage(current['stage']),
                style: st.t(20, w: FontWeight.w700),
              ),
              if (drop != null) ...[
                const SizedBox(height: 4),
                Text(
                  '${drop['address'] ?? ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: st.t(14, c: st.muted),
                ),
              ],
              const SizedBox(height: 16),
              SettingsAction('Open job', onPressed: () => openJob(mission!)),
            ],
          ),
        ),
    ];
  }

  /// Jobs: what's on now, then what's done.
  List<Widget> jobsTab() => [
    const GrowTitle('Jobs'),
    if (c.missions.isEmpty && c.error == null)
      const GrowEmpty(
        icon: Icons.receipt_long_outlined,
        title: 'No jobs yet',
        message: 'Deliveries your shop gives you show here.',
      ),
    if (_active.isNotEmpty)
      SettingsGroup(
        title: 'Now',
        children: [for (final m in _active) jobRow(m)],
      ),
    if (_done.isNotEmpty)
      SettingsGroup(
        title: 'Done',
        children: [for (final m in _done) jobRow(m)],
      ),
  ];

  /// Account: which business, switching, leaving, signing out.
  List<Widget> accountTab() {
    final st = SettingsStyle(context);
    final current = widget.runtime.businesses
        .where((b) => b['id'] == widget.runtime.auth.session?.vendorId)
        .firstOrNull;
    return [
      const GrowTitle('Account'),
      Container(
        margin: const EdgeInsets.only(bottom: 24),
        padding: const EdgeInsets.all(18),
        decoration: st.box(),
        child: Row(
          children: [
            GrowAvatar('${current?['name'] ?? 'Rider'}', size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${current?['name'] ?? 'Your shop'}',
                    style: st.t(17, w: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text('Rider', style: st.t(14, c: st.muted)),
                ],
              ),
            ),
          ],
        ),
      ),
      ...accountRows(),
    ];
  }

  List<Widget> availabilityCard() {
    final st = SettingsStyle(context);
    final state = c.availability?['state'];
    final on = state == 'AVAILABLE' || state == 'BUSY';
    final locked =
        c.busy ||
        c.loading ||
        c.attempt.blocked ||
        c.branchError != null && c.attempt.pending == null ||
        c.attempt.pending == null &&
            (state == 'BUSY' ||
                c.availability?['current_vendor_mission_id']
                        ?.toString()
                        .isNotEmpty ==
                    true);
    return [
      Container(
        margin: const EdgeInsets.only(bottom: 24),
        padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
        decoration: on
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
                    state == 'BUSY'
                        ? 'You’re on a job'
                        : on
                        ? 'You’re available'
                        : 'You’re offline',
                    style: st.t(17, w: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    state == 'BUSY'
                        ? 'Finish this delivery to go offline.'
                        : on
                        ? 'You can get new deliveries.'
                        : 'Turn on when you can take deliveries.',
                    style: st.t(14, c: on ? st.ink : st.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch.adaptive(
              value: on,
              onChanged: locked ? null : (_) => availability(),
            ),
          ],
        ),
      ),
      if (c.branchError != null) GrowNotice(c.branchError!),
      if (c.attempt.pending != null)
        GrowNotice(
          'Your last change hasn’t been confirmed yet.',
          tone: GrowTone.attention,
          action: locked ? null : 'Try again',
          onAction: availability,
        ),
    ];
  }

  List<Widget> listPage() {
    return [
      const GrowTitle(
        'My delivery jobs',
        subtitle: 'Deliveries your shop has given you.',
      ),
      ...availabilityCard(),
      if (c.missions.isEmpty && c.error == null)
        const GrowEmpty(
          icon: Icons.delivery_dining_outlined,
          title: 'No jobs right now',
          message: 'When your shop gives you a delivery, it shows here.',
        )
      else if (c.missions.isNotEmpty)
        SettingsGroup(
          title: 'Your jobs',
          children: [for (final value in c.missions) jobRow(value)],
        ),
    ];
  }

  List<Widget> accountRows() {
    return [
      if (widget.onSignOut != null)
        SettingsGroup(
          children: [
            if (widget.runtime.businesses.length > 1)
              SettingsRow(
                'Switch business',
                subtitle:
                    'You work with ${widget.runtime.businesses.length} businesses',
                onTap: () => showBusinessSwitcher(context, widget.runtime),
              ),
            SettingsRow(
              'Leave this business',
              onTap: () async {
                final sure = await confirmSettings(
                  context,
                  'Leave this business?',
                  'You\u2019ll stop getting their deliveries straight away. They can invite you again later.',
                  danger: true,
                );
                if (!sure || !mounted) return;
                try {
                  await widget.runtime.backend.accessApi.request(
                    'POST',
                    '/api/v1/vendor/staff/me/leave',
                  );
                  await widget.onSignOut!();
                } catch (e) {
                  if (mounted) {
                    await settingsFeedback(
                      this.context,
                      title: 'Couldn\u2019t leave',
                      message: '$e',
                    );
                  }
                }
              },
            ),
            SettingsRow('Sign out', onTap: () => widget.onSignOut!()),
          ],
        ),
    ];
  }

  List<Widget> jobPage(JsonObject value) {
    final mission = jsonObject(value['mission']);
    final stage = value['stage'];
    final stops = (mission['stops'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final done = stage == 'COMPLETED' || stage == 'RETURNED';
    return [
      GrowTitle(
        riderStage(stage),
        subtitle: done ? 'This job is finished.' : 'Follow the steps below.',
        trailing: done ? const GrowTag('Done', level: 0) : null,
      ),
      // The code is what the rider needs most right now: above the map.
      if (c.pickupCode != null || c.pickupCodeError != null)
        code(
          'Your pickup code',
          c.pickupCode,
          c.pickupCodeError,
          'Show this to the shop staff before they hand you the order.',
        ),
      if (c.returnCode != null || c.returnCodeError != null)
        code(
          'Your return code',
          c.returnCode,
          c.returnCodeError,
          'Use this to confirm the return when you’re back at the shop.',
        ),
      if (!done) RiderMap(stops: stops, height: 240),
      if (stops.isNotEmpty)
        SettingsGroup(
          title: 'Route',
          children: [
            for (final (i, stop) in stops.indexed)
              SettingsRow(
                switch ('${stop['stop_type']}') {
                  'PICKUP' => 'Pick up',
                  'DROPOFF' || 'DELIVERY' || 'RECEIVER' => 'Deliver to',
                  'RETURN' => 'Return to',
                  _ => 'Stop ${i + 1}',
                },
                subtitle: '${stop['address'] ?? 'No address given'}',
                trailingWidget: done
                    ? null
                    : TextButton.icon(
                        onPressed: () => openDirections(context, stop),
                        icon: const Icon(Icons.near_me_rounded, size: 18),
                        label: const Text('Directions'),
                      ),
              ),
          ],
        ),
      if (value['receiver_unavailable_reason'] != null)
        GrowNotice(
          '${value['receiver_unavailable_reason']}',
          title: 'Customer wasn’t there',
          tone: GrowTone.attention,
        ),
      if (widget.runtime.riderChat case final hub?)
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: RiderChatContacts(
            hub: hub,
            missionId: mission['vendor_mission_id']?.toString() ?? widget.id!,
          ),
        ),
      if (c.attempt.pending != null)
        GrowNotice(
          'Your last step hasn’t been confirmed yet.',
          tone: GrowTone.attention,
          action: c.busy || c.loading || c.attempt.blocked ? null : 'Try again',
          onAction: () => action(
            jsonObject(c.attempt.pending!['params'])['action'] as String,
          ),
        ),
      if (c.attempt.blocked)
        GrowNotice(c.attempt.error ?? 'Close this page and open it again.'),
    ];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final steps = widget.id == null || c.attempt.pending != null
          ? const <String>[]
          : c.actions;
      return PopScope(
        canPop: !c.busy,
        child: GrowPage(
          onRefresh: c.load,
          actions: [
            if (widget.id == null && widget.runtime.riderChat != null)
              ListenableBuilder(
                listenable: widget.runtime.riderChat!,
                builder: (_, _) => widget.runtime.riderChat!.inbox == null
                    ? const SizedBox.shrink()
                    : ChatHeaderButton(hub: widget.runtime.riderChat!),
              ),
          ],
          bottom: _shell
              ? _RiderTabs(
                  selected: _tab,
                  onTap: (i) => setState(() => _tab = i),
                )
              : steps.isEmpty
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (i, a) in steps.indexed) ...[
                      if (i > 0) const SizedBox(height: 10),
                      SettingsAction(
                        riderActionLabel(a),
                        busy: c.busy && i == 0,
                        secondary:
                            a == 'receiver-unavailable' || a == 'start-return',
                        onPressed: c.busy ? null : () => action(a),
                      ),
                    ],
                  ],
                ),
          children: [
            if (c.loading && c.record == null && c.missions.isEmpty)
              const PremiumSkeleton(detail: true)
            else ...[
              if (c.error != null)
                GrowNotice(
                  c.error!,
                  tone: GrowTone.danger,
                  action: c.busy || c.loading ? null : 'Try again',
                  onAction: c.load,
                ),
              if (_shell)
                ...switch (_tab) {
                  0 => homeTab(),
                  1 => jobsTab(),
                  _ => accountTab(),
                }
              else if (widget.id == null)
                ...listPage()
              else if (c.record != null)
                ...jobPage(c.record!),
            ],
          ],
        ),
      );
    },
  );
}

/// The rider's own tabs: Home, Jobs, Account.
class _RiderTabs extends StatelessWidget {
  const _RiderTabs({required this.selected, required this.onTap});
  final int selected;
  final ValueChanged<int> onTap;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    Widget item(int i, IconData off, IconData on, String label) {
      final active = i == selected;
      final color = active ? st.teal : st.muted;
      return Expanded(
        child: Semantics(
          button: true,
          selected: active,
          label: label,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onTap(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(active ? on : off, color: color, size: 26),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        item(0, Icons.map_outlined, Icons.map_rounded, 'Home'),
        item(
          1,
          Icons.receipt_long_outlined,
          Icons.receipt_long_rounded,
          'Jobs',
        ),
        item(2, Icons.person_outline_rounded, Icons.person_rounded, 'Account'),
      ],
    );
  }
}
