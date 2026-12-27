import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/orchestration_workspace_controller.dart';

class OrchestrationWorkspaceScreen extends StatefulWidget {
  const OrchestrationWorkspaceScreen({
    super.key,
    required this.runtime,
    required this.groupId,
  });
  final VendorRuntime runtime;
  final String groupId;
  @override
  State<OrchestrationWorkspaceScreen> createState() =>
      _OrchestrationWorkspaceScreenState();
}

class _OrchestrationWorkspaceScreenState
    extends State<OrchestrationWorkspaceScreen> {
  late final c = OrchestrationWorkspaceController(
    widget.runtime,
    widget.groupId,
  );
  @override
  void initState() {
    super.initState();
    unawaited(c.load());
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> reviewOverride() async {
    final version = c.record!['version'] as int;
    final selected = await showModalBottomSheet<JsonObject>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _OverrideSheet(
        current: c.record!,
        decisions: c.decisions,
        mock: widget.runtime.mode == VendorDataMode.mock,
      ),
    );
    if (selected == null || !mounted) return;
    final confirmed = await confirmSettings(
      context,
      'Change who delivers?',
      '${authorityWord(selected['authority'])}\n${selected['reason']}',
    );
    if (!confirmed || !mounted) return;
    final ok = await c.submitOverride(selected, version);
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: ok ? 'Changed' : 'Couldn’t change it',
      message: ok ? '' : c.error ?? 'Pull down to refresh, then try again.',
      success: ok,
      warning: c.pending != null,
    );
  }

  (String, int) stateWord(Object? v) => switch ('$v') {
    'PENDING_REQUIREMENTS' => ('Getting the details', 1),
    'PLANNED' => ('Planned', 0),
    'WAITING_READINESS' => ('Waiting for the order to be ready', 1),
    'WARM_MATCH' => ('Finding a rider', 1),
    'COMMIT_DUE' || 'COMMITTING' => ('Booking a rider', 1),
    'COMMITTED' => ('Rider booked', 0),
    'IN_EXECUTION' => ('On the way', 0),
    'COMPLETED' => ('Delivered', 0),
    'RECOVERING' => ('Sorting out a problem', 1),
    'OPS_REVIEW' => ('Karryam is checking it', 1),
    'CANCELLED' => ('Cancelled', 2),
    'FAILED' => ('Didn’t go through', 2),
    _ => (dashboardLabel(v), 1),
  };

  List<Widget> content() {
    final row = c.record!;
    final (word, level) = stateWord(row['state']);
    final req = row['requirements_snapshot'] is Map
        ? jsonObject(row['requirements_snapshot'])
        : <String, dynamic>{};
    final handling = (req['handling'] as List? ?? const []);
    return [
      GrowTitle(
        'How it’s delivered',
        subtitle: word,
        trailing: level == 2 ? GrowTag(word, level: 2) : null,
      ),
      if (c.feedback != null) GrowNotice(c.feedback!),
      GrowFacts([
        (
          'Delivered by',
          (row['selected_authority'] ?? '') == ''
              ? 'Not decided yet'
              : authorityWord(row['selected_authority']),
        ),
        if (row['desired_pickup_start'] != null)
          ('Pick up from', growWhen(row['desired_pickup_start'])),
        if (row['desired_pickup_end'] != null)
          ('Pick up by', growWhen(row['desired_pickup_end'])),
        if (row['next_evaluation_at'] != null)
          ('Next check', growWhen(row['next_evaluation_at'])),
      ]),
      if (req.isNotEmpty)
        GrowFacts(title: 'What’s being sent', [
          if (req['package_count'] != null)
            ('Bags or boxes', '${req['package_count']}'),
          if (req['dropoff_count'] != null && req['dropoff_count'] != 1)
            ('Drop-offs', '${req['dropoff_count']}'),
          if (req['weight_grams'] != null)
            ('Weight', '${req['weight_grams']} g'),
          if ((req['temperature_band'] ?? '') != '')
            ('Keep it', dashboardLabel(req['temperature_band'])),
          if (handling.isNotEmpty)
            ('Handling', handling.map(dashboardLabel).join(', ')),
          if (req['secure_pickup'] == true) ('Code at pickup', 'Yes'),
          if (req['secure_delivery'] == true) ('Code at delivery', 'Yes'),
        ]),
      if (c.canOverride)
        SettingsGroup(
          children: [
            SettingsRow(
              'Change who delivers',
              subtitle: 'Only before a rider is on the way',
              onTap: reviewOverride,
            ),
          ],
        ),
      if (c.historyError != null)
        GrowNotice(
          c.historyError!,
          title: 'Couldn’t load what happened',
          tone: GrowTone.attention,
          action: 'Try again',
          onAction: c.load,
        )
      else if (c.decisions.isNotEmpty)
        SettingsGroup(
          title: 'What happened',
          children: [
            for (final e in c.decisions)
              SettingsRow(
                switch ('${e['event_type']}') {
                  'OVERRIDDEN' => 'Changed by your team',
                  'SELECTED' => 'Chosen',
                  'EVALUATED' => 'Checked',
                  _ => dashboardLabel(e['event_type']),
                },
                subtitle: [
                  if ((e['candidate_authority'] ?? '') != '')
                    authorityWord(e['candidate_authority']),
                  if (e['serviceable'] == false) 'Not available',
                  if ((e['override_reason'] ?? '') != '')
                    '${e['override_reason']}'
                  else if ((e['reason_code'] ?? '') != '')
                    dashboardLabel(e['reason_code']),
                  growWhen(e['created_at']),
                ].where((x) => x.isNotEmpty).join(' · '),
              ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) => PopScope(
      canPop: !c.busy,
      child: GrowPage(
        onRefresh: c.load,
        children: [
          if (c.pending != null || c.blocked)
            GrowNotice(
              c.blocked
                  ? 'Close this page and open it again.'
                  : 'Your last change hasn’t been confirmed yet.',
              tone: GrowTone.attention,
              action: c.loading || c.busy ? null : 'Check again',
              onAction: c.load,
            ),
          if (c.loading || c.busy)
            const PremiumSkeleton(detail: true)
          else if (c.error != null && c.stale)
            GrowEmpty(
              icon: Icons.route_outlined,
              title: c.errorCode == 'ORCHESTRATION_NOT_FOUND'
                  ? 'Not planned yet'
                  : c.errorCode == 'ORCHESTRATION_FORBIDDEN'
                  ? 'You can’t see this'
                  : 'Couldn’t load this',
              message: c.errorCode == 'ORCHESTRATION_NOT_FOUND'
                  ? 'The delivery plan shows here once the order is placed.'
                  : c.error!,
              action: 'Try again',
              onAction: c.load,
            )
          else if (c.record != null)
            ...content(),
        ],
      ),
    ),
  );
}

String authorityWord(Object? v) => switch ('$v') {
  'DISPATCH' => 'Delivery rider',
  'TAXI' => 'Car',
  'HAULING' => 'Truck',
  _ => dashboardLabel(v),
};

class _OverrideSheet extends StatefulWidget {
  const _OverrideSheet({
    required this.current,
    required this.decisions,
    required this.mock,
  });
  final JsonObject current;
  final List<JsonObject> decisions;
  final bool mock;
  @override
  State<_OverrideSheet> createState() => _OverrideSheetState();
}

class _OverrideSheetState extends State<_OverrideSheet> {
  late String authority =
      executionAuthorities.contains(widget.current['selected_authority'])
      ? widget.current['selected_authority']
      : executionAuthorities.first;
  late final product = TextEditingController(
    text: widget.current['selected_product_code'],
  );
  late final reason = TextEditingController(
    text: widget.mock
        ? 'Operational requirement reviewed before commitment.'
        : '',
  );
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    product.dispose();
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      20,
      0,
      20,
      MediaQuery.viewInsetsOf(context).bottom + 24,
    ),
    child: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Change who delivers',
            style: SettingsStyle(context).t(20, w: FontWeight.w700),
          ),
          const SizedBox(height: 20),
          GrowField(
            label: 'Delivered by',
            value: authorityWord(authority),
            onTap: () async {
              final pick = await growPick(context, 'Delivered by', {
                for (final value in executionAuthorities)
                  value: authorityWord(value),
              }, selected: authority);
              if (pick != null && pick.isNotEmpty && pick != authority) {
                setState(() {
                  authority = pick;
                  product.clear();
                });
              }
            },
          ),
          const SizedBox(height: 18),
          TextFormField(
            controller: product,
            decoration: const InputDecoration(
              labelText: 'Service code (optional)',
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final code
                  in widget.decisions
                      .where((e) => e['candidate_authority'] == authority)
                      .map((e) => e['candidate_product_code'])
                      .whereType<String>()
                      .where((code) => code.isNotEmpty)
                      .toSet())
                ActionChip(
                  label: Text(code),
                  onPressed: () => product.text = code,
                ),
            ],
          ),
          const SizedBox(height: 18),
          TextFormField(
            controller: reason,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Why'),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Say why you’re changing it'
                : null,
          ),
          const SizedBox(height: 22),
          SettingsAction(
            'Continue',
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, <String, dynamic>{
                  'authority': authority,
                  'product_code': product.text.trim(),
                  'reason': reason.text.trim(),
                });
              }
            },
          ),
        ],
      ),
    ),
  );
}
