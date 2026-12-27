import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../production/ui/production_form_screen.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../settings/state/settings_controller.dart';
import '../state/crm_workspace_controller.dart';
import 'crm_design.dart' hide crmBase;
import 'crm_editors.dart';
import 'crm_words.dart';
import 'crm_workspace_screen.dart';

const campaignBase = '$crmBase/campaigns';
const campaignChannels = ['EMAIL', 'PUSH', 'IN_APP', 'SMS'];
const campaignObjectives = [
  'GENERAL_MARKETING',
  'RETENTION',
  'REACTIVATION',
  'LOYALTY',
  'ANNOUNCEMENT',
];
const campaignStates = [
  'DRAFT',
  'PREPARING',
  'PREPARED',
  'PREPARATION_FAILED',
  'ARCHIVED',
];

String campaignGoal(Object? o) => switch ('$o') {
  'GENERAL_MARKETING' => 'Promote something',
  'RETENTION' => 'Keep customers coming',
  'REACTIVATION' => 'Win back quiet customers',
  'LOYALTY' => 'Reward loyal customers',
  'ANNOUNCEMENT' => 'Share news',
  _ => crmLabel(o),
};

/// Status words and how much attention they need (0 calm, 1 amber, 2 red).
(String, int) campaignState(Object? s) => switch ('$s') {
  'DRAFT' => ('Draft', 1),
  'PREPARING' || 'BUILDING' => ('Getting ready', 1),
  'PREPARED' || 'CURRENT' => ('Ready to send', 0),
  'PREPARATION_FAILED' || 'FAILED' => ('Didn’t work', 2),
  'ARCHIVED' => ('Archived', 1),
  'SCHEDULED' => ('Scheduled', 0),
  'QUEUED' => ('Waiting', 1),
  'RUNNING' => ('Sending', 1),
  'PAUSED' => ('Paused', 1),
  'COMPLETED' => ('Sent', 0),
  'COMPLETED_WITH_FAILURES' => ('Sent, some failed', 1),
  'CANCELLED' => ('Cancelled', 1),
  'DELIVERED' => ('Delivered', 0),
  'HANDED_OFF' || 'ACCEPTED' => ('On its way', 0),
  'SUPPRESSED' => ('Not sent', 1),
  'DEFERRED_QUIET_HOURS' => ('Waiting for quiet hours to end', 1),
  'FAILED_TRANSIENT' => ('Retrying', 1),
  'FAILED_PERMANENT' => ('Failed', 2),
  'PENDING' => ('Waiting', 1),
  'SUPERSEDED' => ('Replaced', 1),
  _ => (crmLabel(s), 1),
};

String campaignReason(Object? code) => switch ('$code') {
  '' || 'null' => '',
  'ELIGIBLE' => 'Will get it',
  'CONTROL' || 'CONTROL_GROUP' => 'Held back to compare results',
  'SEGMENT_EXCLUDED' => 'In a group you left out',
  'PRIVACY_SUPPRESSED' || 'PRIVACY_RESTRICTED' => 'Privacy limits',
  'SERVICE_RECOVERY' || 'SERVICE_RECOVERY_ACTIVE' => 'Has an open complaint',
  'CONSENT_DENIED' ||
  'CONSENT_UNKNOWN' ||
  'CONSENT_INELIGIBLE' => 'Hasn’t agreed to marketing',
  'FREQUENCY_CAPPED' || 'FREQUENCY_CAP' => 'Messaged recently enough',
  'QUIET_HOURS' => 'Quiet hours',
  _ =>
    crmConsentReason(code) == 'Not available'
        ? crmLabel(code)
        : crmConsentReason(code),
};

class CampaignWorkspaceScreen extends StatefulWidget {
  const CampaignWorkspaceScreen({
    super.key,
    required this.runtime,
    this.campaignId,
    this.section,
    this.snapshotId,
    this.runId,
    this.deliveryId,
  });
  final VendorRuntime runtime;
  final String? campaignId, section, snapshotId, runId, deliveryId;
  @override
  State<CampaignWorkspaceScreen> createState() =>
      _CampaignWorkspaceScreenState();
}

class _CampaignWorkspaceScreenState extends State<CampaignWorkspaceScreen> {
  String get campaignPath => '$campaignBase/{campaignId}';
  String get runPath => '$campaignPath/runs/{runId}';
  String get snapshotPath => '$campaignPath/snapshots/{snapshotId}';
  String get path => widget.campaignId == null
      ? campaignBase
      : widget.section == 'history'
      ? '$runPath/deliveries/{deliveryId}/history'
      : widget.section == 'targets'
      ? '$snapshotPath/targets'
      : widget.section == 'deliveries'
      ? '$runPath/deliveries'
      : widget.deliveryId != null
      ? '$runPath/deliveries/{deliveryId}'
      : widget.runId != null
      ? runPath
      : widget.snapshotId != null
      ? snapshotPath
      : widget.section != null
      ? '$campaignPath/${widget.section}'
      : campaignPath;
  Map<String, String> get params => {
    if (widget.campaignId != null) 'campaignId': widget.campaignId!,
    if (widget.snapshotId != null) 'snapshotId': widget.snapshotId!,
    if (widget.runId != null) 'runId': widget.runId!,
    if (widget.deliveryId != null) 'deliveryId': widget.deliveryId!,
  };
  bool get listing => widget.campaignId == null || widget.section != null;
  bool get campaignDetail =>
      !listing && widget.runId == null && widget.snapshotId == null;
  bool get mock => widget.runtime.mode == VendorDataMode.mock;
  late final c = CrmWorkspaceController(
    widget.runtime,
    path,
    parameters: params,
  );
  JsonObject? get campaign =>
      c.record?['campaign'] is Map ? jsonObject(c.record!['campaign']) : null;
  JsonObject get definition => jsonObject(c.record?['definition'] ?? {});
  bool preparing = false;
  String? action;
  String status = '';
  final segmentNames = <String, String>{};
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> load({bool append = false}) async {
    c.readQuery = listing
        ? {
            'limit': '50',
            'offset': append ? '${c.rows.length}' : '0',
            if (widget.campaignId == null && status.isNotEmpty)
              'status': status,
          }
        : {};
    await c.load(append: append);
    if (campaignDetail && c.record != null) {
      for (final ref in [
        definition['source_segment_ref'],
        ...definition['exclusion_segment_refs'] as List? ?? [],
      ]) {
        if (ref == null || segmentNames.containsKey('$ref')) continue;
        try {
          final segment = jsonObject(
            await c.fetch(
              '$crmBase/segments/{segmentId}',
              params: {'segmentId': '$ref'},
            ),
          );
          segmentNames['$ref'] = '${segment['name'] ?? 'A group'}';
        } catch (_) {
          segmentNames['$ref'] = 'A group';
        }
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> open({
    String? campaignId,
    String? section,
    String? snapshotId,
    String? runId,
    String? deliveryId,
  }) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        CampaignWorkspaceScreen(
          runtime: widget.runtime,
          campaignId: campaignId ?? widget.campaignId,
          section: section,
          snapshotId: snapshotId,
          runId: runId,
          deliveryId: deliveryId,
        ),
      ),
    );
    if (mounted) await load();
  }

  Future<void> feedback(
    String message, {
    bool success = false,
    bool warning = false,
    String? title,
  }) => settingsFeedback(
    context,
    title: title ?? (success ? message : 'Please check'),
    message: success ? '' : message,
    success: success,
    warning: warning,
  );

  Future<JsonObject?> change(
    String method,
    String route,
    JsonObject body, {
    String message = 'Saved',
  }) async {
    setState(() => action = route);
    final saved = await c.save(
      method: method,
      route: route,
      body: body,
      params: params,
    );
    if (!mounted) return saved;
    if (saved == null) {
      await feedback(
        c.pending != null
            ? 'We couldn’t confirm it. Tap Try again at the top.'
            : c.error ?? 'Please try again.',
        warning: c.pending != null,
        title: c.pending != null ? 'Not confirmed yet' : 'Couldn’t save',
      );
    } else {
      await feedback(message, success: true);
      if (mounted) await load();
    }
    if (mounted) setState(() => action = null);
    return saved;
  }

  Future<List<JsonObject>> discover(
    String route,
    String key, {
    Map<String, String> query = const {},
  }) async {
    final all = <JsonObject>[];
    for (var offset = 0; ; offset += 100) {
      final data = jsonObject(
        await c.fetch(
          route,
          query: {...query, 'limit': '100', 'offset': '$offset'},
        ),
      );
      final page = c.collection(data[key]);
      all.addAll(page);
      if (data['has_more'] != true &&
          jsonObject(data['pagination'] ?? {})['has_more'] != true) {
        break;
      }
      if (page.isEmpty) {
        throw const FormatException('Incomplete selection list');
      }
    }
    return all;
  }

  Future<void> edit() async {
    if (preparing || !c.writable) return;
    setState(() {
      preparing = true;
      action = 'edit';
    });
    try {
      final source = definition;
      final segments = await discover('$crmBase/segments', 'items');
      final available = {
        for (final r in segments.where((s) => s['status'] == 'ACTIVE'))
          '${r['segment_ref']}': '${r['name']}',
      };
      if (!mounted) return;
      if (available.isEmpty) {
        final go = await confirmSettings(
          context,
          'Make a group first',
          'A campaign goes to a group of customers. Create a group, make it live, then come back.',
        );
        if (go && mounted) {
          await Navigator.push(
            context,
            setupRoute<void>(
              CrmWorkspaceScreen(
                runtime: widget.runtime,
                area: CrmArea.segments,
              ),
            ),
          );
        }
        return;
      }
      final freq = jsonObject(source['frequency_policy'] ?? {});
      final quiet = jsonObject(source['quiet_hours_policy'] ?? {});
      final had = List<String>.from(
        source['channels'] as List? ?? const ['IN_APP', 'PUSH'],
      );
      final windowDays = freq['window_minutes'] is num
          ? ((freq['window_minutes'] as num) / 1440).ceil()
          : null;
      final fields = [
        PurchaseField(
          'name',
          'Campaign name',
          required: true,
          initial: source['name'],
          hint: 'Only your team sees this, e.g. “Weekend jollof offer”.',
        ),
        PurchaseField(
          'objective',
          'Goal',
          kind: 'select',
          required: true,
          options: {for (final o in campaignObjectives) o: campaignGoal(o)},
          initial: source['objective'] ?? 'GENERAL_MARKETING',
        ),
        PurchaseField(
          'source_segment_ref',
          'Send to',
          kind: 'select',
          required: true,
          options: available,
          initial:
              source['source_segment_ref'] ??
              (mock || available.length == 1 ? available.keys.first : null),
          hint: 'The group of customers who get it.',
        ),
        for (final ch in campaignChannels)
          PurchaseField(
            'ch_$ch',
            'Send by ${crmChannel(ch).toLowerCase()}',
            kind: 'bool',
            initial: had.contains(ch),
          ),
        PurchaseField(
          'quiet_hours_enabled',
          'Don’t send at night',
          kind: 'bool',
          initial: quiet['enabled'] ?? true,
          hint: 'Messages wait until morning.',
        ),
        PurchaseField(
          'quiet_hours_start',
          'Quiet from',
          kind: 'clock',
          initial: quiet['start'] ?? '21:00',
        ),
        PurchaseField(
          'quiet_hours_end',
          'Quiet until',
          kind: 'clock',
          initial: quiet['end'] ?? '08:00',
        ),
        PurchaseField(
          'frequency_cap_count',
          'Most messages per customer',
          kind: 'number',
          min: 1,
          max: 1000,
          initial: freq['cap'],
          hint: 'Stops you messaging the same person too often.',
        ),
        PurchaseField(
          'window_days',
          'In how many days',
          kind: 'number',
          min: 1,
          max: 365,
          initial: windowDays,
        ),
        PurchaseField(
          'service_recovery_suppression_enabled',
          'Skip customers with an open complaint',
          kind: 'bool',
          initial: source['service_recovery_suppression_enabled'] ?? true,
        ),
        PurchaseField(
          'experiment_enabled',
          'Test two versions',
          kind: 'bool',
          initial: source['experiment_enabled'],
          hint: 'Split the group to see which message works best.',
        ),
      ];
      final body = await productionForm(
        context,
        campaign == null ? 'New campaign' : 'Edit campaign',
        fields,
        subtitle: campaign == null
            ? 'Send an offer or news to a group of customers. Nothing goes out until you press Send.'
            : null,
        submitLabel: campaign == null ? 'Create campaign' : 'Save changes',
        validate: (b) {
          if ('${b['name']}'.trim().length < 2 || '${b['name']}'.length > 120) {
            return 'Give the campaign a name (2 to 120 letters).';
          }
          if (!campaignChannels.any((ch) => b['ch_$ch'] == true)) {
            return 'Choose at least one way to send it.';
          }
          if ((b['frequency_cap_count'] == null) !=
              (b['window_days'] == null)) {
            return 'Fill in both message limit boxes, or leave both empty.';
          }
          if (b['quiet_hours_enabled'] == true &&
              (b['quiet_hours_start'] == null ||
                  b['quiet_hours_end'] == null)) {
            return 'Choose when quiet hours start and end.';
          }
          return null;
        },
      );
      if (body == null || !mounted) return;
      body['channels'] = [
        for (final ch in campaignChannels)
          if (body.remove('ch_$ch') == true) ch,
      ];
      final days = body.remove('window_days');
      body['frequency_cap_window_minutes'] = days is int ? days * 1440 : null;
      body['quiet_hours_timezone'] = quiet['timezone'] ?? 'Africa/Lagos';
      if (campaign != null) {
        body['scope_type'] = source['scope_type'];
        if (source['branch_ref'] != null) {
          body['branch_ref'] = source['branch_ref'];
        }
        body['change_reason'] = 'Updated from the vendor app';
      } else {
        body['scope_type'] = 'BUSINESS';
        final branch = c.app.scope.branchId;
        if (branch != null) {
          body['scope_type'] = 'BRANCH';
          body['branch_ref'] = branch;
        } else {
          final settings = SettingsController(c.app, SettingsKind.branches);
          try {
            final branches = await settings.all(
              '/api/v1/vendor/businesses/{businessId}/branches',
              {'businessId': c.app.scope.vendorId!},
            );
            if (branches.length > 1 && mounted) {
              final pick = await growPick(context, 'Send from', {
                'BUSINESS': 'All branches',
                for (final b in branches)
                  '${b['id']}': '${b['display_name'] ?? b['name'] ?? 'Branch'}',
              }, selected: 'BUSINESS');
              if (pick == null) return;
              if (pick != 'BUSINESS' && pick.isNotEmpty) {
                body['scope_type'] = 'BRANCH';
                body['branch_ref'] = pick;
              }
            }
          } finally {
            settings.dispose();
          }
        }
      }
      if (!mounted) return;
      final others = {
        for (final e in available.entries)
          if (e.key != body['source_segment_ref']) e.key: e.value,
      };
      var exclusions = List<String>.from(
        source['exclusion_segment_refs'] as List? ?? [],
      );
      if (others.isNotEmpty) {
        final picked = await crmChoose(
          context,
          'Leave anyone out?',
          others,
          multiple: true,
          optional: true,
          initial: exclusions,
          subtitle:
              'Customers in these groups won’t get it. Pick none to send to everyone.',
          action: 'Continue',
        );
        if (picked == null || !mounted) return;
        if (picked.length > 10) {
          await feedback('Choose up to 10 groups to leave out.');
          return;
        }
        exclusions = picked;
      }
      body['exclusion_segment_refs'] = exclusions;
      if (body['experiment_enabled'] == true) {
        final variants = await Navigator.push<List<JsonObject>>(
          context,
          setupRoute<List<JsonObject>>(
            CampaignVariantsScreen(
              initial: c.collection(source['experiment_variants']),
              mock: mock,
            ),
          ),
        );
        if (variants == null || !mounted) return;
        body['experiment_variants'] = variants;
      } else {
        body['experiment_variants'] = <JsonObject>[];
      }
      body.removeWhere((k, v) => v == null);
      if (campaign != null) body['expected_version'] = campaign!['version'];
      final saved = await change(
        campaign == null ? 'POST' : 'PATCH',
        campaign == null ? campaignBase : campaignPath,
        body,
        message: campaign == null ? 'Campaign created' : 'Changes saved',
      );
      if (saved != null && widget.campaignId == null && mounted) {
        await open(
          campaignId: '${jsonObject(saved['campaign'])['campaign_ref']}',
        );
      }
    } catch (e) {
      if (mounted) {
        await feedback('Couldn’t load your groups. Pull down and try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          preparing = false;
          action = null;
        });
      }
    }
  }

  Future<void> preview() async {
    if (preparing || !c.writable) return;
    setState(() {
      preparing = true;
      action = 'preview';
    });
    try {
      final result = (await c.app.crmApi.request(
        'POST',
        '$campaignPath/preview',
        pathParameters: params,
        body: VendorPayload({'sample_limit': 25}),
      )).object;
      if (!mounted) return;
      await Navigator.push(
        context,
        setupRoute<void>(
          CampaignEvidenceScreen(title: 'Who will get it', data: result),
        ),
      );
    } catch (e) {
      if (mounted) {
        await feedback('Couldn’t check who will get it. Please try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          preparing = false;
          action = null;
        });
      }
    }
  }

  Future<void> prepare() async {
    final saved = await change(
      'POST',
      '$campaignPath/prepare',
      {},
      message: 'Getting the audience ready',
    );
    if (saved != null && mounted) {
      await open(snapshotId: '${saved['snapshot_ref']}');
    }
  }

  Future<void> createRun() async {
    if (preparing || !c.writable) return;
    setState(() => preparing = true);
    try {
      final actual = jsonObject(await c.fetch(campaignPath, params: params));
      final current = jsonObject(actual['campaign']);
      if (!mounted) return;
      if (current['status'] != 'PREPARED' ||
          current['current_snapshot_ref'] == null) {
        await feedback('Get the audience ready first, then send.');
        return;
      }
      final form = await productionForm(
        context,
        'Write your message',
        [
          const PurchaseField(
            'title',
            'Headline',
            required: true,
            hint: 'Short and clear, e.g. “20% off this weekend”.',
          ),
          const PurchaseField(
            'body',
            'Message',
            kind: 'notes',
            required: true,
            hint: 'Plain text. Up to 4,000 letters.',
          ),
          const PurchaseField(
            'mode',
            'When to send',
            kind: 'select',
            required: true,
            options: {'SEND_NOW': 'Now', 'SCHEDULED': 'Later'},
            initial: 'SEND_NOW',
          ),
          PurchaseField(
            'scheduled_for',
            'Send on',
            kind: 'date',
            hint: 'Only needed for later.',
            initial: mock
                ? DateTime.now()
                      .add(const Duration(days: 1))
                      .toUtc()
                      .toIso8601String()
                : null,
          ),
        ],
        subtitle:
            'We check each customer’s permission again just before sending.',
        submitLabel: 'Review and send',
        validate: (b) {
          if ('${b['title'] ?? ''}'.length > 200 ||
              '${b['body'] ?? ''}'.length > 4000) {
            return 'The message is too long.';
          }
          if (RegExp(
            r'[<>]',
          ).hasMatch('${b['title'] ?? ''}${b['body'] ?? ''}')) {
            return 'Use plain text only.';
          }
          if (b['mode'] == 'SCHEDULED' &&
              (DateTime.tryParse(
                    '${b['scheduled_for']}',
                  )?.isAfter(DateTime.now()) !=
                  true)) {
            return 'Choose a time in the future.';
          }
          return null;
        },
      );
      if (form == null || !mounted) return;
      if (form['mode'] == 'SEND_NOW') form.remove('scheduled_for');
      form['locale'] = 'en-NG';
      form.removeWhere((k, v) => v == null);
      form['snapshot_ref'] = current['current_snapshot_ref'];
      form['expected_version'] = current['version'];
      final later = form['mode'] == 'SCHEDULED';
      if (await confirmSettings(
        context,
        later ? 'Schedule this campaign?' : 'Send this campaign now?',
        '“${form['title']}” goes to the customers in your audience who allow marketing.${later ? ' It will send on ${growWhen(form['scheduled_for'])}.' : ''}',
      )) {
        final saved = await change(
          'POST',
          '$campaignPath/runs',
          form,
          message: later ? 'Scheduled' : 'Sending now',
        );
        if (saved != null && mounted) await open(runId: '${saved['run_ref']}');
      }
    } catch (e) {
      if (mounted) {
        await feedback(
          'Couldn’t check the audience. Pull down, then try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          preparing = false;
          action = null;
        });
      }
    }
  }

  Future<void> mutate(String verb) async {
    final row = campaign ?? c.record;
    if (row == null) return;
    final run = widget.runId != null;
    final (title, text) = switch (verb) {
      'archive' => (
        'Archive this campaign?',
        'It moves to Archived. Past sends and results stay.',
      ),
      'cancel' => (
        'Stop this send?',
        'Messages already sent can’t be taken back. The rest won’t go out.',
      ),
      'pause' => ('Pause sending?', 'You can carry on later.'),
      _ => ('Carry on sending?', 'The remaining messages will go out.'),
    };
    if (await confirmSettings(
      context,
      title,
      text,
      danger: verb == 'archive' || verb == 'cancel',
    )) {
      await change(
        'POST',
        '${run ? runPath : campaignPath}/$verb',
        {'expected_version': row['version']},
        message: switch (verb) {
          'archive' => 'Archived',
          'cancel' => 'Stopped',
          'pause' => 'Paused',
          _ => 'Sending again',
        },
      );
    }
  }

  // ---------------------------------------------------------------------
  // Pages
  // ---------------------------------------------------------------------

  (String, String) get sectionTitle => switch (widget.section) {
    'runs' => ('Past sends', 'Each time this campaign went out.'),
    'snapshots' => (
      'Audience lists',
      'Who was in the audience each time you got it ready.',
    ),
    'targets' => ('Who’s in it', 'Everyone in this audience list.'),
    'deliveries' => ('Messages', 'Each message in this send.'),
    'history' => ('What happened', 'Each step for this message.'),
    _ => (
      'Messages & campaigns',
      'Send an offer or news to a group of customers.',
    ),
  };

  Widget row(JsonObject r) {
    final (word, level) = campaignState(r['status']);
    switch (widget.section) {
      case 'runs':
        return SettingsRow(
          r['mode'] == 'SCHEDULED' && r['scheduled_for'] != null
              ? 'For ${growWhen(r['scheduled_for'])}'
              : 'Sent ${growWhen(r['started_at'] ?? r['created_at'])}',
          subtitle:
              '${growNumber(r['delivered_count'] ?? 0)} delivered of ${growNumber(r['total_deliveries'] ?? 0)}',
          trailingWidget: GrowTag(word, level: level),
          onTap: () => open(runId: '${r['run_ref']}'),
        );
      case 'snapshots':
        return SettingsRow(
          growCount(r['target_count'] ?? 0, 'customer'),
          subtitle: growWhen(r['completed_at'] ?? r['created_at']),
          trailingWidget: level > 0 ? GrowTag(word, level: level) : null,
          onTap: () => open(snapshotId: '${r['snapshot_ref']}'),
        );
      case 'targets':
        final name = '${r['display_label'] ?? 'Customer'}';
        return SettingsRow(
          name,
          leading: GrowAvatar(name),
          subtitle: r['is_control'] == true
              ? 'Held back to compare results'
              : r['suppression_reason_code'] != null
              ? campaignReason(r['suppression_reason_code'])
              : r['experiment_variant_key'] != null
              ? 'Version ${r['experiment_variant_key']}'
              : 'Will get it',
          oneLine: true,
        );
      case 'deliveries':
        return SettingsRow(
          crmChannel(r['channel']),
          subtitle: [
            if ('${r['suppression_reason'] ?? ''}'.isNotEmpty)
              campaignReason(r['suppression_reason'])
            else
              growWhen(
                r['completed_at'] ?? r['handed_off_at'] ?? r['created_at'],
              ),
          ].join(),
          trailingWidget: GrowTag(word, level: level),
          onTap: () =>
              open(runId: widget.runId, deliveryId: '${r['delivery_ref']}'),
        );
      case 'history':
        return SettingsRow(
          campaignState(r['to_status']).$1,
          subtitle: [
            growWhen(r['occurred_at']),
            if (r['reason_code'] != null) campaignReason(r['reason_code']),
          ].where((s) => s.isNotEmpty).join(' · '),
        );
      default:
        return SettingsRow(
          '${r['name'] ?? 'Campaign'}',
          subtitle: [
            campaignGoal(r['objective']),
            growDate(r['updated_at'] ?? r['created_at']),
          ].join(' · '),
          oneLine: true,
          trailingWidget: GrowTag(word, level: level),
          onTap: () => open(campaignId: '${r['campaign_ref']}'),
        );
    }
  }

  List<Widget> listPage() {
    final (title, blurb) = sectionTitle;
    final top = widget.campaignId == null;
    return [
      GrowTitle(title, subtitle: blurb),
      if (top && (c.rows.isNotEmpty || status.isNotEmpty)) ...[
        SettingsAction(
          'New campaign',
          busy: preparing,
          onPressed: c.writable && !preparing ? edit : null,
        ),
        const SizedBox(height: 20),
        GrowFilters(
          {
            '': 'All',
            'DRAFT': 'Drafts',
            'PREPARED': 'Ready to send',
            'ARCHIVED': 'Archived',
          },
          selected: status,
          onSelect: (v) {
            setState(() => status = v);
            load();
          },
        ),
      ],
      if (c.data != null && c.rows.isEmpty)
        top && status.isEmpty
            ? GrowEmpty(
                icon: Icons.campaign_outlined,
                title: 'No campaigns yet',
                message:
                    'Send a weekend offer, news about a new dish, or a thank-you to your regulars.',
                action: 'Start a campaign',
                onAction: c.writable && !preparing ? edit : null,
              )
            : GrowEmpty(
                icon: Icons.inbox_outlined,
                title: 'Nothing here yet',
                message: top
                    ? 'No campaigns match this filter.'
                    : 'It will show here once there is something.',
              )
      else if (c.rows.isNotEmpty)
        SettingsGroup(children: [for (final r in c.rows) row(r)]),
      if (c.hasMore)
        SettingsAction(
          'Show more',
          secondary: true,
          busy: c.loading,
          onPressed: c.loading ? null : () => load(append: true),
        ),
      if (top)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SettingsGroup(
            children: [
              SettingsRow(
                'Groups',
                subtitle: 'Who your campaigns go to',
                onTap: () => Navigator.push(
                  context,
                  setupRoute<void>(
                    CrmWorkspaceScreen(
                      runtime: widget.runtime,
                      area: CrmArea.segments,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
  }

  Widget step(
    int n,
    String title,
    String text, {
    required bool done,
    bool now = false,
  }) {
    final st = SettingsStyle(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: done
                  ? const Color(0xFF00A3A3)
                  : now
                  ? st.tint
                  : st.canvas,
              shape: BoxShape.circle,
              border: done || now ? null : Border.all(color: st.line),
            ),
            child: done
                ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
                : Text(
                    '$n',
                    style: st.t(
                      13,
                      w: FontWeight.w700,
                      c: now ? st.teal : st.muted,
                    ),
                  ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: st.t(
                    15,
                    w: FontWeight.w600,
                    c: done || now ? st.ink : st.muted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(text, style: st.t(13, c: st.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> campaignPage() {
    final row = campaign ?? {};
    final s = '${row['status']}';
    final (word, level) = campaignState(s);
    final archived = s == 'ARCHIVED';
    final quiet = jsonObject(definition['quiet_hours_policy'] ?? {});
    final freq = jsonObject(definition['frequency_policy'] ?? {});
    final channels = [
      for (final ch in definition['channels'] as List? ?? const [])
        crmChannel(ch),
    ];
    final excluded = [
      for (final ref
          in definition['exclusion_segment_refs'] as List? ?? const [])
        segmentNames['$ref'] ?? '…',
    ];
    final ready = s == 'PREPARED' && row['current_snapshot_ref'] != null;
    return [
      GrowTitle(
        '${row['name'] ?? 'Campaign'}',
        subtitle: campaignGoal(row['objective']),
        trailing: GrowTag(word, level: level),
      ),
      if (s == 'PREPARATION_FAILED')
        const GrowNotice(
          'Getting the audience ready didn’t work. Try again.',
          tone: GrowTone.danger,
        ),
      if (s == 'PREPARING')
        const GrowNotice(
          'We’re getting your audience ready. Pull down in a moment.',
          tone: GrowTone.attention,
        ),
      if (!archived) ...[
        SettingsGroup(
          children: [
            step(1, 'Set up', 'Who it goes to and how', done: true),
            step(
              2,
              'Get the audience ready',
              'We work out who can get it right now',
              done: ready,
              now: !ready,
            ),
            step(
              3,
              'Write and send',
              'Send now or pick a time',
              done: false,
              now: ready,
            ),
          ],
        ),
        if (ready)
          SettingsAction(
            'Write and send',
            busy: action == '$campaignPath/runs' || preparing && action == null,
            onPressed: c.writable && !preparing ? createRun : null,
          )
        else if (s != 'PREPARING')
          SettingsAction(
            'Get the audience ready',
            busy: action == '$campaignPath/prepare',
            onPressed: c.writable && !preparing ? prepare : null,
          ),
        const SizedBox(height: 12),
        SettingsAction(
          'Preview who will get it',
          secondary: true,
          busy: action == 'preview',
          onPressed: c.writable && !preparing ? preview : null,
        ),
        const SizedBox(height: 24),
      ],
      GrowFacts(title: 'Details', [
        ('Sent to', segmentNames['${definition['source_segment_ref']}'] ?? '…'),
        if (excluded.isNotEmpty) ('Left out', excluded.join(', ')),
        ('Sent by', channels.join(', ')),
        (
          'Quiet hours',
          quiet['enabled'] == true
              ? '${quiet['start'] ?? ''} to ${quiet['end'] ?? ''}'
              : 'Off',
        ),
        if (freq['cap'] != null && freq['window_minutes'] is num)
          (
            'Message limit',
            '${freq['cap']} every ${((freq['window_minutes'] as num) / 1440).ceil()} days',
          ),
        (
          'Open complaints',
          definition['service_recovery_suppression_enabled'] == false
              ? 'Still sent'
              : 'Skipped',
        ),
        if (definition['experiment_enabled'] == true)
          (
            'Versions',
            growCount(
              (definition['experiment_variants'] as List? ?? const []).length,
              'version',
            ),
          ),
      ]),
      SettingsGroup(
        children: [
          SettingsRow(
            'Past sends',
            subtitle: 'Delivery and results',
            onTap: () => open(section: 'runs'),
          ),
          SettingsRow(
            'Audience lists',
            subtitle: 'Who was in each audience',
            onTap: () => open(section: 'snapshots'),
          ),
          if (!archived)
            SettingsRow(
              'Edit campaign',
              onTap: c.writable && !preparing ? edit : null,
            ),
        ],
      ),
      if (!archived)
        SettingsGroup(
          children: [
            SettingsRow(
              'Archive campaign',
              danger: true,
              onTap: c.writable ? () => mutate('archive') : null,
            ),
          ],
        ),
    ];
  }

  List<Widget> snapshotPage(JsonObject r) {
    final (word, level) = campaignState(r['status']);
    final left = [
      ('Started with', r['source_count']),
      ('In a group you left out', r['segment_exclusion_count']),
      ('Privacy limits', r['privacy_suppressed_count']),
      ('Open complaints', r['service_recovery_suppressed_count']),
      ('Haven’t agreed to marketing', r['consent_suppressed_count']),
      ('Held back to compare', r['control_count']),
    ];
    return [
      GrowTitle(
        'Audience list',
        subtitle:
            'Made ${growWhen(r['completed_at'] ?? r['created_at']).toLowerCase()}',
        trailing: GrowTag(word, level: level),
      ),
      if (r['error_code'] != null || r['dead_lettered'] == true)
        const GrowNotice(
          'This audience didn’t finish. Go back and get it ready again.',
          tone: GrowTone.danger,
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats([
          (growNumber(r['target_count'] ?? 0), 'Will get it'),
          (growNumber(r['source_count'] ?? 0), 'In the group'),
        ]),
      ),
      GrowFacts(title: 'How we got there', [
        for (final l in left)
          if (l.$2 is num && (l.$2 as num) > 0) (l.$1, growNumber(l.$2)),
      ]),
      SettingsGroup(
        children: [
          SettingsRow(
            'See who’s in it',
            onTap: () =>
                open(section: 'targets', snapshotId: widget.snapshotId),
          ),
        ],
      ),
      const Padding(
        padding: EdgeInsets.only(left: 4),
        child: _Muted(
          'We check permission and quiet hours again just before each message goes out.',
        ),
      ),
    ];
  }

  List<Widget> runPage(JsonObject r) {
    final s = '${r['status']}';
    final (word, level) = campaignState(s);
    final finished = [
      'COMPLETED',
      'COMPLETED_WITH_FAILURES',
      'CANCELLED',
      'FAILED',
    ].contains(s);
    return [
      GrowTitle(
        r['mode'] == 'SCHEDULED' && !finished && r['scheduled_for'] != null
            ? 'Scheduled send'
            : 'Send',
        subtitle: r['mode'] == 'SCHEDULED' && r['scheduled_for'] != null
            ? 'For ${growWhen(r['scheduled_for']).toLowerCase()}'
            : 'Started ${growWhen(r['started_at'] ?? r['created_at']).toLowerCase()}',
        trailing: GrowTag(word, level: level),
      ),
      if (mock)
        const GrowNotice('This is practice mode. No real messages are sent.'),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats(
          [
            (growNumber(r['delivered_count'] ?? 0), 'Delivered'),
            (growNumber(r['handed_off_count'] ?? 0), 'On their way'),
            (growNumber(r['failed_count'] ?? 0), 'Failed'),
          ],
          footer: (r['suppressed_count'] as num? ?? 0) > 0
              ? '${growNumber(r['suppressed_count'])} not sent because of permission, quiet hours or limits'
              : null,
        ),
      ),
      GrowFacts([
        ('Messages', growNumber(r['total_deliveries'] ?? 0)),
        if (r['completed_at'] != null)
          ('Finished', growWhen(r['completed_at'])),
        if (r['cancelled_at'] != null) ('Stopped', growWhen(r['cancelled_at'])),
      ]),
      SettingsGroup(
        children: [
          SettingsRow(
            'Each message',
            onTap: () => open(section: 'deliveries', runId: widget.runId),
          ),
        ],
      ),
      if (['RUNNING', 'QUEUED', 'SCHEDULED'].contains(s))
        SettingsAction(
          'Pause sending',
          secondary: true,
          busy: action == '$runPath/pause',
          onPressed: c.writable ? () => mutate('pause') : null,
        ),
      if (s == 'PAUSED')
        SettingsAction(
          'Carry on sending',
          busy: action == '$runPath/resume',
          onPressed: c.writable ? () => mutate('resume') : null,
        ),
      if (!finished) ...[
        const SizedBox(height: 24),
        SettingsGroup(
          children: [
            SettingsRow(
              'Stop this send',
              danger: true,
              onTap: c.writable ? () => mutate('cancel') : null,
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> deliveryPage(JsonObject r) {
    final (word, level) = campaignState(r['status']);
    return [
      GrowTitle(
        crmChannel(r['channel']),
        subtitle: r['is_control'] == true
            ? 'Held back to compare results'
            : r['variant_key'] != null
            ? 'Version ${r['variant_key']}'
            : null,
        trailing: GrowTag(word, level: level),
      ),
      if ('${r['suppression_reason'] ?? ''}'.isNotEmpty)
        GrowNotice(
          'Not sent: ${campaignReason(r['suppression_reason']).toLowerCase()}.',
          tone: GrowTone.attention,
        ),
      GrowFacts([
        (
          'Allowed marketing',
          r['consent_eligible_at_handoff'] == true
              ? 'Yes'
              : r['consent_eligible_at_handoff'] == false
              ? 'No'
              : '',
        ),
        if (r['handed_off_at'] != null) ('Sent', growWhen(r['handed_off_at'])),
        if (r['completed_at'] != null)
          ('Finished', growWhen(r['completed_at'])),
        if ((r['attempt_count'] as num? ?? 0) > 1)
          ('Tries', growNumber(r['attempt_count'])),
        if (r['next_attempt_at'] != null)
          ('Next try', growWhen(r['next_attempt_at'])),
      ]),
      SettingsGroup(
        children: [
          SettingsRow(
            'What happened',
            onTap: () => open(
              section: 'history',
              runId: widget.runId,
              deliveryId: widget.deliveryId,
            ),
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) => GrowPage(
      onRefresh: load,
      children: [
        if (c.pending != null)
          GrowNotice(
            'Your last change hasn’t been confirmed yet.',
            tone: GrowTone.attention,
            action: c.busy ? null : 'Try again',
            onAction: () async {
              final saved = await c.save();
              if (!mounted) return;
              await feedback(
                saved == null ? c.error ?? 'Still not confirmed.' : 'Confirmed',
                success: saved != null,
              );
              if (mounted) await load();
            },
          ),
        if (c.error != null && c.pending == null)
          GrowNotice(
            c.error!,
            tone: GrowTone.danger,
            action: c.loading ? null : 'Try again',
            onAction: load,
          ),
        if (c.loading && c.data == null)
          const PremiumSkeleton(detail: true)
        else if (listing)
          ...listPage()
        else if (c.record != null)
          ...(campaignDetail && widget.deliveryId == null
              ? campaignPage()
              : widget.deliveryId != null
              ? deliveryPage(c.record!)
              : widget.runId != null
              ? runPage(c.record!)
              : snapshotPage(c.record!)),
      ],
    ),
  );
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Text(text, style: st.t(13, c: st.muted).copyWith(height: 1.4));
  }
}

/// "Who will get it": the audience preview before anything is sent.
class CampaignEvidenceScreen extends StatelessWidget {
  const CampaignEvidenceScreen({
    super.key,
    required this.title,
    required this.data,
  });
  final String title;
  final JsonObject data;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final channels = [
      for (final ch in data['channels'] as List? ?? const [])
        if (ch is Map) jsonObject(ch),
    ];
    final sample = [
      for (final s in data['sample'] as List? ?? const [])
        if (s is Map) jsonObject(s),
    ];
    final warnings = [
      for (final w in data['warnings'] as List? ?? const [])
        w is Map ? '${w['message'] ?? crmLabel(w['code'])}' : crmLabel(w),
    ];
    final left = [
      ('In a group you left out', data['segment_exclusion_count']),
      ('Privacy limits', data['privacy_suppressed_count']),
      ('Open complaints', data['service_recovery_suppressed_count']),
      ('Haven’t agreed to marketing', data['consent_suppressed_count']),
      ('Held back to compare', data['control_count']),
    ];
    return GrowPage(
      children: [
        GrowTitle(title, subtitle: 'A preview only. Nothing has been sent.'),
        for (final w in warnings) GrowNotice(w, tone: GrowTone.attention),
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: GrowStats([
            (growNumber(data['target_count'] ?? 0), 'Will get it'),
            (growNumber(data['source_count'] ?? 0), 'In the group'),
          ]),
        ),
        if (channels.isNotEmpty)
          GrowFacts(title: 'By how it’s sent', [
            for (final ch in channels)
              (
                crmChannel(ch['channel']),
                '${growNumber(ch['consent_eligible_count'] ?? 0)} allowed',
              ),
          ]),
        GrowFacts(title: 'Left out', [
          for (final l in left)
            if (l.$2 is num && (l.$2 as num) > 0) (l.$1, growNumber(l.$2)),
        ]),
        if (sample.isNotEmpty) ...[
          const GrowSectionTitle('Some of the people'),
          SettingsGroup(
            children: [
              for (final s in sample.take(10))
                SettingsRow(
                  '${s['display_label'] ?? 'Customer'}',
                  leading: GrowAvatar('${s['display_label'] ?? 'Customer'}'),
                  subtitle: s['is_control'] == true
                      ? 'Held back to compare results'
                      : campaignReason(s['reason_code']),
                  oneLine: true,
                ),
            ],
          ),
        ],
        Text(
          'Permission is checked again for each person just before sending.',
          style: st.t(13, c: st.muted),
        ),
      ],
    );
  }
}

/// Split the audience into versions, in percentages.
class CampaignVariantsScreen extends StatefulWidget {
  const CampaignVariantsScreen({
    super.key,
    required this.initial,
    required this.mock,
  });
  final List<JsonObject> initial;
  final bool mock;
  @override
  State<CampaignVariantsScreen> createState() => _CampaignVariantsScreenState();
}

class _CampaignVariantsScreenState extends State<CampaignVariantsScreen> {
  late final variants = widget.initial.isNotEmpty
      ? widget.initial.map((v) => Map<String, dynamic>.from(v)).toList()
      : [
          {
            'variant_key': 'A',
            'display_name': 'Version A',
            'allocation_bps': 4500,
            'is_control': false,
          },
          {
            'variant_key': 'B',
            'display_name': 'Version B',
            'allocation_bps': 4500,
            'is_control': false,
          },
          {
            'variant_key': 'CONTROL',
            'display_name': 'Held back',
            'allocation_bps': 1000,
            'is_control': true,
          },
        ];
  String? error;

  int get total => variants.fold<int>(
    0,
    (s, v) => s + ((v['allocation_bps'] as num?)?.toInt() ?? 0),
  );

  Future<void> edit([int? index]) async {
    final v = index == null ? <String, dynamic>{} : variants[index];
    final next = String.fromCharCode(
      65 + variants.where((v) => v['is_control'] != true).length,
    );
    final result = await productionForm(
      context,
      index == null ? 'Add a version' : 'Edit version',
      [
        PurchaseField(
          'display_name',
          'Name',
          required: true,
          initial: v['display_name'] ?? 'Version $next',
        ),
        PurchaseField(
          'percent',
          'Share of the audience (%)',
          kind: 'number',
          required: true,
          min: 1,
          max: 100,
          initial: v['allocation_bps'] is num
              ? ((v['allocation_bps'] as num) / 100).round()
              : null,
        ),
        PurchaseField(
          'is_control',
          'Hold back (send nothing)',
          kind: 'bool',
          initial: v['is_control'],
          hint: 'Lets you compare against people who got no message.',
        ),
      ],
      submitLabel: index == null ? 'Add version' : 'Save version',
      validate: (b) => '${b['display_name']}'.length > 80
          ? 'Keep the name under 80 letters.'
          : null,
    );
    if (result != null && mounted) {
      final control = result['is_control'] == true;
      setState(() {
        final item = {
          'variant_key':
              v['variant_key'] ??
              (control
                  ? 'CONTROL'
                  : '${result['display_name']}'
                        .toUpperCase()
                        .replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
                        .replaceAll(RegExp(r'^_+|_+$'), '')
                        .padRight(1, next)),
          'display_name': '${result['display_name']}'.trim(),
          'allocation_bps': (result['percent'] as int) * 100,
          'is_control': control,
        };
        final key = '${item['variant_key']}';
        if (key.length > 32) item['variant_key'] = key.substring(0, 32);
        if (index == null) {
          variants.add(item);
        } else {
          variants[index] = item;
        }
        error = null;
      });
    }
  }

  void save() {
    final controls = variants.where((v) => v['is_control'] == true).toList();
    final treatments = variants.where((v) => v['is_control'] != true).length;
    String? problem;
    if (treatments < 1 || treatments > 5) {
      problem = 'Use between 1 and 5 versions that get a message.';
    } else if (controls.length > 1) {
      problem = 'Only one group can be held back.';
    } else if (controls.any((v) => (v['allocation_bps'] as int) > 5000)) {
      problem = 'Hold back 50% or less.';
    } else if (total != 10000) {
      problem =
          'The shares must add up to 100%. Right now they add up to ${total ~/ 100}%.';
    } else if (variants.map((v) => v['variant_key']).toSet().length !=
        variants.length) {
      problem = 'Give each version a different name.';
    }
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    Navigator.pop(context, variants);
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return GrowPage(
      bottom: SettingsAction(
        'Use these versions',
        onPressed: variants.isEmpty ? null : save,
      ),
      children: [
        const GrowTitle(
          'Test versions',
          subtitle:
              'Split the audience so each part gets a different message. The shares add up to 100%.',
        ),
        if (error != null) GrowNotice(error!, tone: GrowTone.danger),
        SettingsGroup(
          children: [
            for (var i = 0; i < variants.length; i++)
              SettingsRow(
                '${variants[i]['display_name']}',
                subtitle: variants[i]['is_control'] == true
                    ? 'Held back, gets nothing'
                    : 'Gets a message',
                trailingWidget: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${((variants[i]['allocation_bps'] as num) / 100).round()}%',
                      style: st.t(15, w: FontWeight.w600),
                    ),
                    IconButton(
                      tooltip: 'Remove',
                      onPressed: () => setState(() => variants.removeAt(i)),
                      icon: Icon(Icons.close_rounded, color: st.muted),
                    ),
                  ],
                ),
                onTap: () => edit(i),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 16),
          child: Text(
            'Total: ${total ~/ 100}%',
            style: st.t(
              14,
              w: FontWeight.w600,
              c: total == 10000 ? st.teal : st.amber,
            ),
          ),
        ),
        if (variants.length < 6)
          SettingsAction('Add a version', secondary: true, onPressed: edit),
      ],
    );
  }
}
