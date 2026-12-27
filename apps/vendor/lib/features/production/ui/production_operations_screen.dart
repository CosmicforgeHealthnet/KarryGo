import 'dart:convert';
import 'production_form_screen.dart';
import 'production_capacity_controls_screen.dart';
import 'production_reservation_screen.dart';
import '../state/production_transitions.dart';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/network/vendor_command.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../orders/ui/order_detail_screen.dart' show shortOrderId;
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/production_operations_controller.dart';

class ProductionOperationsScreen extends StatefulWidget {
  const ProductionOperationsScreen({
    super.key,
    required this.runtime,
    this.jobId,
  });
  final VendorRuntime runtime;
  final String? jobId;
  @override
  State<ProductionOperationsScreen> createState() =>
      _ProductionOperationsScreenState();
}

class _ProductionOperationsScreenState
    extends State<ProductionOperationsScreen> {
  late final c = ProductionOperationsController(
    widget.runtime,
    widget.jobId == null ? batchesBase : '$batchesBase/{jobId}',
    parameters: {if (widget.jobId != null) 'jobId': widget.jobId!},
  );
  List<JsonObject> steps = [], events = [];
  String status = 'ACTIVE';
  String? evidenceError;
  bool evidenceLoading = false, preparingJob = false;
  @override
  void initState() {
    super.initState();
    c.addListener(changed);
    load();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    c.removeListener(changed);
    c.dispose();
    super.dispose();
  }

  Future<void> load({bool append = false}) async {
    await c.load(append: append, status: status);
    if (widget.jobId == null || c.stale || !mounted) return;
    setState(() {
      evidenceLoading = true;
      evidenceError = null;
    });
    try {
      final results = await Future.wait([
        c.fetch('$batchesBase/{jobId}/steps', params: c.parameters),
        c.fetch('$batchesBase/{jobId}/events', params: c.parameters),
      ]);
      final nextSteps = c.collection(results[0]);
      for (final step in nextSteps) {
        c.validate(step);
      }
      if (mounted) {
        setState(() {
          steps = nextSteps;
          events = c.collection(results[1]);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => evidenceError =
              'Station steps and history could not be loaded. Refresh before editing.',
        );
      }
    } finally {
      if (mounted) setState(() => evidenceLoading = false);
    }
  }

  Future<void> submit(
    String route,
    JsonObject body, {
    Map<String, String> params = const {},
    int? version,
  }) async {
    final result = await c.save(
      method: 'POST',
      route: route,
      body: body,
      params: params,
      headerVersion: version,
    );
    if (!mounted) return;
    if (result != null) {
      await settingsFeedback(
        context,
        title: 'Saved',
        message: '',
        success: true,
      );
      await load();
    }
  }

  Future<void> createJob() async {
    if (preparingJob) return;
    setState(() => preparingJob = true);
    final discovery = SettingsController(
      widget.runtime.backend,
      SettingsKind.branches,
    );
    try {
      final branches = await discovery.all(
        '${SettingsController.business}/branches',
        discovery.scope,
      );
      if (!mounted) return;
      final scope = await purchaseForm(
        context,
        'New job',
        [
          PurchaseField(
            'branch_id',
            'Which branch',
            kind: 'select',
            required: true,
            options: {
              for (final b in branches)
                '${b['id']}': '${b['display_name'] ?? b['name'] ?? 'Branch'}',
            },
            initial:
                widget.runtime.mode == VendorDataMode.mock &&
                    branches.isNotEmpty
                ? branches.first['id']
                : null,
          ),
          PurchaseField(
            'capability',
            'Which kitchen',
            kind: 'select',
            required: true,
            options: productionCapabilities,
            initial: widget.runtime.mode == VendorDataMode.mock
                ? 'RESTAURANT'
                : null,
          ),
        ],
        subtitle: 'Something the kitchen needs to make.',
        submitLabel: 'Next',
      );
      if (scope == null) return;
      final lines = c
          .collection(await c.fetch('$productionBase/lines'))
          .where(
            (r) =>
                r['branch_id'] == scope['branch_id'] &&
                r['capability'] == scope['capability'] &&
                r['status'] == 'ACTIVE',
          );
      final reservationChoices = <String, String>{};
      try {
        final raw = await c.storage.read(
          '${c.recoveryKey}.reservation-references',
        );
        final refs = raw == null
            ? <String>[]
            : List<String>.from(jsonDecode(raw));
        for (final ref in refs) {
          try {
            final r = jsonObject(
              await c.fetch(
                '$productionBase/reservations/{reservationId}',
                params: {'reservationId': ref},
              ),
            );
            if (r['branch_id'] == scope['branch_id'] &&
                r['capability'] == scope['capability'] &&
                r['consuming_capacity'] == true) {
              reservationChoices[ref] =
                  '${growWhen(r['window_start'])} · ${dashboardLabel('${r['status']}')}';
            }
          } catch (_) {}
        }
      } catch (_) {}
      if (!mounted) return;
      final mock = widget.runtime.mode == VendorDataMode.mock;
      final body = await productionForm(
        context,
        'What are you making?',
        [
          PurchaseField(
            'title',
            'Name',
            required: true,
            initial: mock ? 'Lunch preparation' : null,
          ),
          PurchaseField(
            'planned_quantity',
            'How many',
            kind: 'number',
            required: true,
            min: 1,
            initial: mock ? 24 : null,
          ),
          const PurchaseField(
            'priority',
            'Priority',
            kind: 'select',
            required: true,
            initial: 'NORMAL',
            options: {'NORMAL': 'Normal', 'HIGH': 'High', 'URGENT': 'Urgent'},
          ),
          PurchaseField(
            'production_line_id',
            'Kitchen line',
            kind: 'select',
            options: {
              for (final line in lines) '${line['id']}': '${line['name']}',
            },
          ),
          PurchaseField(
            'reservation_id',
            'Booked kitchen time',
            kind: 'select',
            options: reservationChoices,
          ),
          PurchaseField(
            'scheduled_start',
            'Start',
            kind: 'date',
            initial: mock
                ? DateTime.now()
                      .toUtc()
                      .add(const Duration(hours: 2))
                      .toIso8601String()
                : null,
          ),
          PurchaseField(
            'scheduled_end',
            'Finish',
            kind: 'date',
            initial: mock
                ? DateTime.now()
                      .toUtc()
                      .add(const Duration(hours: 3))
                      .toIso8601String()
                : null,
          ),
          const PurchaseField(
            'expected_ready_window_start',
            'Ready from',
            kind: 'date',
          ),
          const PurchaseField(
            'expected_ready_window_end',
            'Ready by',
            kind: 'date',
          ),
        ],
        submitLabel: 'Create job',
        validate: (b) =>
            windowError(b) ??
            ((b['expected_ready_window_start'] == null) !=
                    (b['expected_ready_window_end'] == null)
                ? 'Choose both “Ready from” and “Ready by”.'
                : b['expected_ready_window_start'] != null &&
                      DateTime.parse(b['expected_ready_window_end']).isBefore(
                        DateTime.parse(b['expected_ready_window_start']),
                      )
                ? '“Ready by” must be after “Ready from”.'
                : null),
      );
      if (body != null) {
        await submit(batchesBase, {...body, ...scope, 'source_type': 'MANUAL'});
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => c.error = 'Couldn’t load what a new job needs. Try again.',
        );
      }
    } finally {
      discovery.dispose();
      if (mounted) setState(() => preparingJob = false);
    }
  }

  String? windowError(JsonObject b) {
    final start = b['scheduled_start'], end = b['scheduled_end'];
    if ((start == null) != (end == null)) {
      return 'Choose both a start and a finish.';
    }
    if (start != null &&
        !DateTime.parse('$end').isAfter(DateTime.parse('$start'))) {
      return 'Finish must be after start.';
    }
    return null;
  }

  String jobActionRoute(String target) =>
      '$batchesBase/{jobId}/${switch (target) {
        'IN_PROGRESS' => 'start',
        'READY' => 'ready',
        'COMPLETED' => 'complete',
        _ => '{status}',
      }}';

  Future<void> transition(String target, {JsonObject? step}) async {
    final job = c.record!;
    final body = await productionForm(
      context,
      step == null ? jobAction(target, job['status']) : '${step['name']}',
      [
        if (target == 'BLOCKED')
          const PurchaseField(
            'blocked_reason',
            'What’s stopping it?',
            required: true,
            kind: 'notes',
          ),
        if (['READY', 'COMPLETED'].contains(target) && step == null) ...[
          PurchaseField(
            'produced_quantity',
            'How many were made',
            kind: 'number',
            required: true,
            max: job['planned_quantity'] as int,
          ),
          PurchaseField(
            'waste_quantity',
            'How many were wasted',
            kind: 'number',
            required: true,
            initial: 0,
            max: job['planned_quantity'] as int,
          ),
        ],
        if (target == 'READY' && step == null) ...[
          PurchaseField(
            'packaging_profile',
            'How it’s packed',
            kind: 'object',
            required: true,
            initial: widget.runtime.mode == VendorDataMode.mock
                ? {'note': 'Food-safe sealed containers'}
                : null,
          ),
          PurchaseField(
            'packaging_evidence',
            'Packing checks',
            kind: 'object',
            required: true,
            initial: widget.runtime.mode == VendorDataMode.mock
                ? {'note': 'Packaging checked before handoff'}
                : null,
          ),
        ],
        const PurchaseField('note', 'Note', kind: 'notes'),
      ],
      submitLabel: step == null
          ? jobAction(target, job['status'])
          : stepAction(target),
      validate: (b) =>
          step == null &&
              ['READY', 'COMPLETED'].contains(target) &&
              (b['produced_quantity'] as int) + (b['waste_quantity'] as int) >
                  (job['planned_quantity'] as int)
          ? 'Made and wasted can’t add up to more than ${job['planned_quantity']}.'
          : null,
    );
    if (body == null) return;
    if (!mounted) return;
    if (['CANCELLED', 'SKIPPED'].contains(target) &&
        !await confirmSettings(
          context,
          step == null ? 'Cancel this job?' : '${stepAction(target)}?',
          step == null
              ? 'The kitchen will stop working on it.'
              : 'This step won’t be done.',
          danger: true,
        )) {
      return;
    }
    await submit(
      step == null
          ? jobActionRoute(target)
          : '$batchesBase/{jobId}/steps/{stepId}/{status}',
      {...body, if (step != null) 'expected_version': step['version']},
      params: {
        ...c.parameters,
        'status': target,
        if (step != null) 'stepId': '${step['id']}',
      },
      version: job['version'] as int,
    );
  }

  Future<void> reportDelay() async {
    final body = await purchaseForm(
      context,
      'Report a delay',
      [
        const PurchaseField(
          'reason_code',
          'Why',
          kind: 'select',
          required: true,
          options: {
            'STAFF_SHORTAGE': 'Staff shortage',
            'EQUIPMENT_FAILURE': 'Equipment failure',
            'INGREDIENT_SHORTAGE': 'Ingredient shortage',
            'QUALITY_REWORK': 'Quality rework',
            'CAPACITY_CONFLICT': 'Kitchen too busy',
            'LOGISTICS_CONSTRAINT': 'Delivery problem',
            'OTHER': 'Other',
          },
        ),
        const PurchaseField('note', 'Note', kind: 'notes'),
        const PurchaseField(
          'new_window_start',
          'Now ready from',
          kind: 'date',
          required: true,
        ),
        const PurchaseField(
          'new_window_end',
          'Now ready by',
          kind: 'date',
          required: true,
        ),
      ],
      submitLabel: 'Save new time',
      validate: (b) => '${b['note']}'.length > 280
          ? 'Keep the note under 280 letters.'
          : !DateTime.parse(
              b['new_window_end'],
            ).isAfter(DateTime.parse(b['new_window_start']))
          ? '“Ready by” must be after “Ready from”.'
          : null,
    );
    if (body != null) {
      await submit(
        '$batchesBase/{jobId}/delay',
        {...body, 'expected_version': c.record!['version']},
        params: c.parameters,
        version: c.record!['version'] as int,
      );
    }
  }

  Future<void> addStep() async {
    final body = await purchaseForm(context, 'Add a step', [
      const PurchaseField(
        'name',
        'Step',
        required: true,
        hint: 'E.g. Prep, Cook, Pack.',
      ),
      PurchaseField(
        'sequence_no',
        'Order',
        kind: 'number',
        required: true,
        initial: steps.length,
      ),
      const PurchaseField(
        'phase',
        'Stage',
        kind: 'number',
        required: true,
        initial: 0,
      ),
      const PurchaseField(
        'required',
        'Must be done before it’s ready',
        kind: 'bool',
        initial: true,
      ),
    ], submitLabel: 'Add step');
    if (body != null) {
      await submit(
        '$batchesBase/{jobId}/steps',
        {...body, 'expected_job_version': c.record!['version']},
        params: c.parameters,
        version: c.record!['version'] as int,
      );
    }
  }

  void openJob(JsonObject row) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        ProductionOperationsScreen(
          runtime: widget.runtime,
          jobId: '${row['id']}',
        ),
      ),
    );
    await load();
  }

  String jobTitle(JsonObject r) {
    final t = '${r['title'] ?? 'Job'}';
    final m = RegExp(r'^(Order)\s+(\S{12,})$').firstMatch(t);
    return m == null ? t : 'Order #${shortOrderId(m.group(2)!)}';
  }

  (String, int) jobState(Object? s) => switch ('$s') {
    'PLANNED' => ('Planned', 0),
    'QUEUED' => ('Waiting', 1),
    'IN_PROGRESS' => ('Cooking', 1),
    'BLOCKED' => ('Stuck', 2),
    'READY' => ('Ready', 0),
    'COMPLETED' => ('Done', 0),
    'CANCELLED' => ('Cancelled', 1),
    'PENDING' => ('Not started', 1),
    'SKIPPED' => ('Skipped', 1),
    _ => (dashboardLabel(s), 1),
  };

  String jobAction(String target, Object? from) => switch (target) {
    'QUEUED' => 'Add to the queue',
    'IN_PROGRESS' => from == 'BLOCKED' ? 'Carry on' : 'Start cooking',
    'BLOCKED' => 'Mark as stuck',
    'READY' => 'Mark as ready',
    'COMPLETED' => 'Mark as done',
    'CANCELLED' => 'Cancel job',
    _ => dashboardLabel(target),
  };

  String stepAction(String target) => switch (target) {
    'READY' => 'Ready to start',
    'IN_PROGRESS' => 'Start',
    'BLOCKED' => 'Stuck',
    'COMPLETED' => 'Done',
    'SKIPPED' => 'Skip',
    'CANCELLED' => 'Cancel step',
    _ => dashboardLabel(target),
  };

  Future<void> stepMenu(JsonObject step) async {
    final targets = stationTransitions[step['status']] ?? const <String>[];
    if (targets.isEmpty) return;
    final pick = await growPick(context, '${step['name']}', {
      for (final t in targets) t: stepAction(t),
    });
    if (pick == null || pick.isEmpty || !mounted) return;
    await transition(pick, step: step);
  }

  bool get stepsDone => steps.every(
    (step) =>
        step['required'] != true ||
        ['COMPLETED', 'SKIPPED'].contains(step['status']),
  );

  List<Widget> listPage() {
    final canAdd = c.allowed('POST', batchesBase) && !preparingJob;
    return [
      const GrowTitle(
        'Kitchen preparation',
        subtitle: 'What the kitchen is making, most urgent first.',
      ),
      if (c.rows.isNotEmpty || status != 'ACTIVE') ...[
        SettingsAction(
          'New job',
          onPressed: canAdd ? createJob : null,
          busy: c.busy || preparingJob,
        ),
        const SizedBox(height: 20),
        GrowFilters(
          const {
            'ACTIVE': 'Active',
            'READY': 'Ready',
            'BLOCKED': 'Stuck',
            'COMPLETED': 'Done',
            'ALL': 'All',
          },
          selected: status,
          onSelect: (v) {
            if (c.loading) return;
            setState(() => status = v);
            load();
          },
        ),
      ],
      if (c.rows.isEmpty && !c.stale)
        status == 'ACTIVE'
            ? GrowEmpty(
                icon: Icons.soup_kitchen_outlined,
                title: 'Nothing cooking right now',
                message:
                    'Jobs from orders show up here. You can also add one yourself.',
                action: 'New job',
                onAction: canAdd ? createJob : null,
              )
            : const GrowEmpty(
                icon: Icons.filter_alt_off_outlined,
                title: 'Nothing here',
                message: 'No jobs match this filter.',
              )
      else if (c.rows.isNotEmpty)
        SettingsGroup(
          children: [
            for (final r in c.rows)
              Builder(
                builder: (context) {
                  final (word, level) = jobState(r['status']);
                  final open = ![
                    'COMPLETED',
                    'CANCELLED',
                  ].contains(r['status']);
                  final (due, tone) = growDue(
                    r['promised_ready_at'] ?? r['expected_ready_window_end'],
                    open: open,
                  );
                  return SettingsRow(
                    jobTitle(r),
                    subtitle: [
                      '${r['planned_quantity']} to make',
                      if (r['promised_ready_at'] != null ||
                          r['expected_ready_window_end'] != null)
                        due,
                      if ((r['step_count'] as num? ?? 0) > 0)
                        '${r['completed_step_count'] ?? 0} of ${r['step_count']} steps',
                    ].join(' · '),
                    oneLine: true,
                    trailingWidget: tone == GrowTone.danger && open
                        ? const GrowTag('Late', level: 2)
                        : ['HIGH', 'URGENT'].contains(r['priority']) && open
                        ? GrowTag(dashboardLabel('${r['priority']}'))
                        : GrowTag(word, level: level),
                    onTap: () => openJob(r),
                  );
                },
              ),
          ],
        ),
      if (c.hasMore)
        SettingsAction(
          'Show more',
          secondary: true,
          onPressed: c.loading ? null : () => load(append: true),
        ),
      const SizedBox(height: 8),
      SettingsGroup(
        children: [
          SettingsRow(
            'Capacity',
            icon: Icons.donut_large_rounded,
            subtitle: 'How much your kitchen can make',
            onTap: () => Navigator.push(
              context,
              setupRoute<void>(
                ProductionCapacityScreen(runtime: widget.runtime),
              ),
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> jobPage(JsonObject job) {
    final s = '${job['status']}';
    final (word, level) = jobState(s);
    final targets = jobTransitions[s] ?? const <String>[];
    final forward = targets.where((t) => t != 'CANCELLED').toList();
    final open = !['COMPLETED', 'CANCELLED'].contains(s);
    bool allowed(String t) =>
        c.allowed('POST', jobActionRoute(t)) &&
        (t != 'READY' ||
            !evidenceLoading && evidenceError == null && stepsDone);
    return [
      GrowTitle(
        jobTitle(job),
        subtitle: [
          if (['HIGH', 'URGENT'].contains(job['priority']))
            '${dashboardLabel('${job['priority']}')} priority',
          if (job['expected_ready_window_end'] != null)
            'Ready by ${growWhen(job['expected_ready_window_end']).toLowerCase()}',
        ].join(' · '),
        trailing: GrowTag(word, level: level),
      ),
      if ('${job['blocked_reason'] ?? ''}'.isNotEmpty)
        GrowNotice(
          '${job['blocked_reason']}',
          title: 'Stuck',
          tone: GrowTone.danger,
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats([
          (growNumber(job['planned_quantity'] ?? 0), 'To make'),
          (growNumber(job['produced_quantity'] ?? 0), 'Made'),
          (growNumber(job['waste_quantity'] ?? 0), 'Wasted'),
        ]),
      ),
      if (s == 'IN_PROGRESS' && !stepsDone)
        const GrowNotice(
          'Finish the required steps below before marking it ready.',
          tone: GrowTone.attention,
        ),
      for (final (i, t) in forward.indexed) ...[
        SettingsAction(
          jobAction(t, s),
          secondary: i > 0 || t == 'BLOCKED',
          onPressed: allowed(t) ? () => transition(t) : null,
        ),
        const SizedBox(height: 12),
      ],
      const SizedBox(height: 12),
      GrowFacts([
        if (job['scheduled_start'] != null)
          ('Starts', growWhen(job['scheduled_start'])),
        if (job['scheduled_end'] != null)
          ('Finishes', growWhen(job['scheduled_end'])),
        if (job['expected_ready_window_start'] != null)
          ('Ready from', growWhen(job['expected_ready_window_start'])),
      ]),
      GrowSectionTitle(
        'Steps',
        action:
            open &&
                c.allowed('POST', '$batchesBase/{jobId}/steps') &&
                !evidenceLoading &&
                evidenceError == null
            ? 'Add a step'
            : null,
        onAction: addStep,
      ),
      if (evidenceLoading) const PremiumSkeleton(rows: 2),
      if (evidenceError != null)
        GrowNotice(
          'Couldn’t load the steps. Pull down to try again.',
          tone: GrowTone.danger,
        ),
      if (!evidenceLoading && evidenceError == null)
        SettingsGroup(
          children: [
            if (steps.isEmpty)
              const SettingsRow(
                'No steps',
                subtitle: 'Add steps like Prep, Cook and Pack if it helps',
              ),
            for (final step in steps)
              Builder(
                builder: (context) {
                  final (w, l) = jobState(step['status']);
                  return SettingsRow(
                    '${step['name']}',
                    subtitle: [
                      if (step['required'] == true) 'Must be done',
                      if ('${step['blocked_reason'] ?? ''}'.isNotEmpty)
                        '${step['blocked_reason']}',
                    ].join(' · '),
                    trailingWidget: GrowTag(
                      w,
                      level: step['status'] == 'COMPLETED' ? 0 : l,
                    ),
                    onTap:
                        c.allowed(
                              'POST',
                              '$batchesBase/{jobId}/steps/{stepId}/{status}',
                            ) &&
                            (stationTransitions[step['status']] ?? const [])
                                .isNotEmpty
                        ? () => stepMenu(step)
                        : null,
                  );
                },
              ),
          ],
        ),
      SettingsGroup(
        children: [
          if (open)
            SettingsRow(
              'Report a delay',
              subtitle: 'Give a new ready time',
              onTap: c.allowed('POST', '$batchesBase/{jobId}/delay')
                  ? reportDelay
                  : null,
            ),
          if (job['reservation_id'] != null)
            SettingsRow(
              'Booked kitchen time',
              onTap: () => Navigator.push(
                context,
                setupRoute<void>(
                  ProductionReservationScreen(
                    runtime: widget.runtime,
                    reservationId: '${job['reservation_id']}',
                  ),
                ),
              ),
            ),
        ],
      ),
      if (events.isNotEmpty)
        SettingsGroup(
          title: 'What happened',
          children: [
            for (final event in events)
              SettingsRow(
                event['to_status'] != null
                    ? jobState(event['to_status']).$1
                    : dashboardLabel('${event['event_type']}'),
                subtitle: [
                  growWhen(event['occurred_at'] ?? event['created_at']),
                  if ('${event['note'] ?? ''}'.isNotEmpty) '${event['note']}',
                ].where((x) => x.isNotEmpty).join(' · '),
              ),
          ],
        ),
      if (targets.contains('CANCELLED'))
        SettingsGroup(
          children: [
            SettingsRow(
              'Cancel job',
              danger: true,
              onTap: allowed('CANCELLED')
                  ? () => transition('CANCELLED')
                  : null,
            ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final job = c.record;
    final detail = widget.jobId != null;
    return GrowPage(
      onRefresh: load,
      children: [
        if (c.error != null) GrowNotice(c.error!, tone: GrowTone.danger),
        if (c.pending != null)
          GrowNotice(
            'Your last change hasn’t been confirmed yet.',
            tone: GrowTone.attention,
            action: c.loading || c.busy ? null : 'Try again',
            onAction: () async {
              await c.save();
              await load();
            },
          ),
        if (c.loading && (detail ? job == null : c.rows.isEmpty))
          const PremiumSkeleton(detail: true)
        else if (!detail)
          ...listPage()
        else if (job != null && !c.stale)
          ...jobPage(job),
      ],
    );
  }
}

class ProductionCapacityScreen extends StatefulWidget {
  const ProductionCapacityScreen({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  State<ProductionCapacityScreen> createState() =>
      _ProductionCapacityScreenState();
}

class _ProductionCapacityScreenState extends State<ProductionCapacityScreen> {
  late final c = ProductionOperationsController(
    widget.runtime,
    '$productionBase/pools',
  );
  Object? utilization;
  String? error;
  bool checking = false;
  String? activePool;
  @override
  void initState() {
    super.initState();
    c.addListener(changed);
    c.load();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    c.removeListener(changed);
    c.dispose();
    super.dispose();
  }

  Future<void> inspect(JsonObject pool) async {
    final body = await purchaseForm(
      context,
      'Is there room?',
      [
        const PurchaseField(
          'window_start',
          'From',
          kind: 'date',
          required: true,
        ),
        const PurchaseField('window_end', 'To', kind: 'date', required: true),
        const PurchaseField(
          'quantity',
          'How many you need to make',
          kind: 'number',
          required: true,
          min: 1,
        ),
      ],
      subtitle: 'Check if ${pool['name']} can take more work.',
      submitLabel: 'Check',
      validate: (b) =>
          DateTime.parse(
            b['window_end'],
          ).isAfter(DateTime.parse(b['window_start']))
          ? null
          : '“To” must be after “From”.',
    );
    if (body == null || !mounted) return;
    setState(() {
      checking = true;
      activePool = pool['id'];
      error = null;
      utilization = null;
    });
    try {
      final result = await widget.runtime.backend.productionApi.request(
        'POST',
        '$productionBase/capacity/preview',
        body: VendorPayload({
          'branch_id': pool['branch_id'],
          'capability': pool['capability'],
          'window_start': body['window_start'],
          'window_end': body['window_end'],
          'source_type': 'MANUAL',
          'allocations': [
            {'capacity_pool_id': pool['id'], 'quantity': body['quantity']},
          ],
        }),
        command: VendorCommand.create(),
      );
      final report = await c.fetch(
        '$productionBase/capacity/utilization',
        query: {
          'branch_id': '${pool['branch_id']}',
          'capability': '${pool['capability']}',
          'start': '${body['window_start']}',
          'end': '${body['window_end']}',
        },
      );
      if (!mounted) return;
      setState(() => utilization = report);
      final preview = result.object;
      await settingsFeedback(
        context,
        title: preview['available'] == true
            ? 'There’s room'
            : 'Not enough room',
        message: preview['available'] == true
            ? ''
            : '${preview['blocking_reason'] ?? 'The kitchen is already full for that time.'}',
        success: preview['available'] == true,
        warning: preview['available'] != true,
      );
    } catch (_) {
      if (mounted) setState(() => error = 'Couldn’t check. Try again.');
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return GrowPage(
      onRefresh: () => c.load(),
      children: [
        const GrowTitle(
          'Capacity',
          subtitle: 'How much your kitchen can make, and when it’s free.',
        ),
        if (c.error != null) GrowNotice(c.error!, tone: GrowTone.danger),
        if (error != null) GrowNotice(error!, tone: GrowTone.danger),
        if (c.loading)
          const PremiumSkeleton(detail: true)
        else if (c.rows.isEmpty && !c.stale)
          GrowEmpty(
            icon: Icons.donut_large_rounded,
            title: 'Capacity isn’t set up',
            message:
                'Tell us how much each part of your kitchen can make, so jobs don’t overload it.',
            action: 'Set up capacity',
            onAction: () async {
              await Navigator.push(
                context,
                setupRoute<void>(
                  ProductionControlsHub(runtime: widget.runtime),
                ),
              );
              await c.load();
            },
          )
        else
          SettingsGroup(
            title: 'Your kitchen',
            children: [
              for (final pool in c.rows)
                SettingsRow(
                  '${pool['name']}',
                  subtitle:
                      'Up to ${pool['default_capacity']} ${dashboardLabel('${pool['unit_type']}').toLowerCase()}',
                  trailingWidget: checking && activePool == pool['id']
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : pool['status'] == 'ACTIVE'
                      ? Text(
                          'Check',
                          style: st.t(14, w: FontWeight.w600, c: st.teal),
                        )
                      : const GrowTag('Off'),
                  onTap: checking || c.stale || pool['status'] != 'ACTIVE'
                      ? null
                      : () => inspect(pool),
                ),
            ],
          ),
        if (utilization is List && (utilization as List).isNotEmpty) ...[
          const GrowSectionTitle('In that time'),
          SettingsGroup(
            children: [
              for (final row in c.collection(utilization))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${row['code']}',
                        style: st.t(15, w: FontWeight.w500),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${row['confirmed']} booked · ${row['held']} on hold · ${row['remaining']} free',
                        style: st.t(13, c: st.muted),
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          minHeight: 8,
                          value:
                              ((row['utilization_basis_points'] as num) / 10000)
                                  .clamp(0, 1)
                                  .toDouble(),
                          color: st.teal,
                          backgroundColor: st.line,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
        SettingsGroup(
          children: [
            SettingsRow(
              'Set up capacity',
              subtitle: 'Lines, opening slots, closed days and alerts',
              onTap: () async {
                await Navigator.push(
                  context,
                  setupRoute<void>(
                    ProductionControlsHub(runtime: widget.runtime),
                  ),
                );
                await c.load();
              },
            ),
            SettingsRow(
              'Booked kitchen time',
              subtitle: 'Time you’ve set aside for jobs',
              onTap: () => Navigator.push(
                context,
                setupRoute<void>(
                  ProductionReservationScreen(runtime: widget.runtime),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
