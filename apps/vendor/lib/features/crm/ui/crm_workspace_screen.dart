import 'crm_insights_screen.dart';
import 'crm_exports_screen.dart';
import 'campaign_workspace_screen.dart';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../production/ui/production_form_screen.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/crm_workspace_controller.dart' hide crmBase;
import 'crm_design.dart';
import 'crm_editors.dart';
import 'crm_words.dart';

class CrmHub extends StatelessWidget {
  const CrmHub({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  Widget build(BuildContext context) {
    void open(Widget screen) =>
        Navigator.push(context, setupRoute<void>(screen));
    void area(CrmArea a) => open(CrmWorkspaceScreen(runtime: runtime, area: a));
    return GrowPage(
      children: [
        const GrowTitle(
          'Customers',
          subtitle:
              'Everyone who has ordered from you, and ways to bring them back.',
        ),
        SettingsGroup(
          title: 'Your customers',
          children: [
            SettingsRow(
              'All customers',
              icon: Icons.people_alt_outlined,
              subtitle: 'Orders, spend and notes for each one',
              onTap: () => area(CrmArea.customers),
            ),
            SettingsRow(
              'Business customers',
              icon: Icons.apartment_rounded,
              subtitle: 'Offices, schools and companies',
              onTap: () => area(CrmArea.corporates),
            ),
            SettingsRow(
              'Insights',
              icon: Icons.insights_rounded,
              subtitle: 'Who orders most and who has stopped',
              onTap: () => open(CrmInsightsScreen(runtime: runtime)),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Bring them back',
          children: [
            SettingsRow(
              'Messages & campaigns',
              icon: Icons.campaign_outlined,
              subtitle: 'Send an offer or update to a group',
              onTap: () => open(CampaignWorkspaceScreen(runtime: runtime)),
            ),
            SettingsRow(
              'Loyalty rewards',
              icon: Icons.card_giftcard_rounded,
              subtitle: 'Points that repeat customers can spend',
              onTap: () => area(CrmArea.program),
            ),
            SettingsRow(
              'Reward levels',
              icon: Icons.workspace_premium_outlined,
              subtitle: 'Bigger rewards for your best customers',
              onTap: () => area(CrmArea.tiers),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Stay organised',
          children: [
            SettingsRow(
              'Follow-ups',
              icon: Icons.task_alt_rounded,
              subtitle: 'Reminders to contact a customer',
              onTap: () => area(CrmArea.tasks),
            ),
            SettingsRow(
              'Contact notes',
              icon: Icons.forum_outlined,
              subtitle: 'Calls and visits your team logged',
              onTap: () => area(CrmArea.interactions),
            ),
            SettingsRow(
              'Groups',
              icon: Icons.groups_outlined,
              subtitle: 'Customers to message or reward together',
              onTap: () => area(CrmArea.segments),
            ),
            SettingsRow(
              'Labels',
              icon: Icons.sell_outlined,
              subtitle: 'Tags like VIP to sort customers',
              onTap: () => area(CrmArea.tags),
            ),
            SettingsRow(
              'Download customer list',
              icon: Icons.download_outlined,
              subtitle: 'A spreadsheet of your customers',
              onTap: () => open(CrmExportsScreen(runtime: runtime)),
            ),
          ],
        ),
      ],
    );
  }
}

extension on CrmArea {
  /// "note", "follow-up": one item in this area.
  String get one => switch (this) {
    CrmArea.customers => 'customer',
    CrmArea.tags => 'label',
    CrmArea.segments => 'group',
    CrmArea.interactions || CrmArea.corporateInteractions => 'note',
    CrmArea.tasks || CrmArea.corporateTasks => 'follow-up',
    CrmArea.corporates => 'business customer',
    CrmArea.contacts => 'contact',
    CrmArea.locations => 'location',
    CrmArea.costCenters => 'cost centre',
    CrmArea.memberships => 'membership',
    _ => 'item',
  };

  String get blurb => switch (this) {
    CrmArea.customers => 'Everyone who has ordered from you.',
    CrmArea.corporates => 'Companies and organisations that order from you.',
    CrmArea.tags => 'Short labels to sort customers, like VIP.',
    CrmArea.segments => 'Customers you message or reward together.',
    CrmArea.tasks ||
    CrmArea.corporateTasks => 'Reminders for your team to contact a customer.',
    CrmArea.interactions || CrmArea.corporateInteractions =>
      'Calls, visits and messages your team has logged.',
    CrmArea.contacts => 'The people you deal with at this company.',
    CrmArea.locations => 'Offices and sites you deliver to.',
    CrmArea.costCenters => 'Departments that pay for their own orders.',
    CrmArea.memberships => 'Who belongs to which location and department.',
    CrmArea.entries => 'Every point added or taken away.',
    CrmArea.members => 'Customers in this group right now.',
    CrmArea.revisions => 'Every saved version of this note.',
    CrmArea.history => 'Every change to this follow-up.',
    _ => '',
  };

  String get formBlurb => switch (this) {
    CrmArea.interactions || CrmArea.corporateInteractions =>
      'Log a call, visit or message so the whole team knows.',
    CrmArea.tasks || CrmArea.corporateTasks =>
      'A reminder for someone on your team to contact this customer.',
    CrmArea.tags => 'A short tag like VIP or Office lunch.',
    CrmArea.segments => 'Customers to message or reward together.',
    CrmArea.corporates => 'A company or organisation that orders from you.',
    CrmArea.contacts => 'Someone you deal with at this company.',
    CrmArea.locations => 'An office or site you deliver to.',
    CrmArea.costCenters => 'A department that pays for its own orders.',
    CrmArea.memberships => 'Link a contact to a location and cost centre.',
    CrmArea.program => 'How customers earn and spend points.',
    _ => '',
  };

  IconData get emptyIcon => switch (this) {
    CrmArea.customers => Icons.people_outline_rounded,
    CrmArea.corporates => Icons.apartment_rounded,
    CrmArea.tags => Icons.sell_outlined,
    CrmArea.segments || CrmArea.members => Icons.groups_outlined,
    CrmArea.tasks || CrmArea.corporateTasks => Icons.task_alt_rounded,
    CrmArea.interactions ||
    CrmArea.corporateInteractions => Icons.forum_outlined,
    CrmArea.contacts => Icons.person_outline_rounded,
    CrmArea.locations => Icons.location_on_outlined,
    CrmArea.costCenters => Icons.account_tree_outlined,
    CrmArea.memberships => Icons.badge_outlined,
    _ => Icons.history_rounded,
  };

  (String, String) get empty => switch (this) {
    CrmArea.customers => (
      'No customers yet',
      'Customers show up here after their first order with you.',
    ),
    CrmArea.corporates => (
      'No business customers yet',
      'Add companies that order from you, like offices or schools.',
    ),
    CrmArea.tags => (
      'No labels yet',
      'Labels like VIP or Office lunch help you sort customers.',
    ),
    CrmArea.segments => (
      'No groups yet',
      'Make a group to message or reward a set of customers together.',
    ),
    CrmArea.tasks || CrmArea.corporateTasks => (
      'No follow-ups',
      'Add a reminder to call or check in with a customer.',
    ),
    CrmArea.interactions || CrmArea.corporateInteractions => (
      'No notes yet',
      'Log calls, visits and messages so the whole team knows what was said.',
    ),
    CrmArea.contacts => (
      'No contacts yet',
      'Add the people you deal with at this company.',
    ),
    CrmArea.locations => (
      'No locations yet',
      'Add the offices or sites you deliver to.',
    ),
    CrmArea.costCenters => (
      'No cost centres yet',
      'Add departments that pay for their own orders.',
    ),
    CrmArea.memberships => (
      'No memberships yet',
      'Link a contact to a location and cost centre.',
    ),
    CrmArea.entries => (
      'No points yet',
      'Points this customer earns or spends will show here.',
    ),
    CrmArea.members => (
      'No one in this group yet',
      'Customers will show here once they are added or match the rules.',
    ),
    CrmArea.revisions => ('No changes', 'This note has not been changed.'),
    CrmArea.history => (
      'No history yet',
      'Changes to this follow-up will show here.',
    ),
    _ => ('Nothing here yet', 'What you add will show here.'),
  };
}

class CrmWorkspaceScreen extends StatefulWidget {
  const CrmWorkspaceScreen({
    super.key,
    required this.runtime,
    required this.area,
    this.id,
    this.profileId,
    this.corporateId,
    this.segmentId,
    this.activityId,
    this.who,
    this.startNew = false,
  });
  final VendorRuntime runtime;
  final CrmArea area;
  final String? id, profileId, corporateId, segmentId, activityId;

  /// The customer or company this page belongs to, for the subtitle.
  final String? who;

  /// Opens the "new" form straight away (Add note from a customer page).
  final bool startNew;
  @override
  State<CrmWorkspaceScreen> createState() => _CrmWorkspaceScreenState();
}

class _CrmWorkspaceScreenState extends State<CrmWorkspaceScreen> {
  CrmArea get area => widget.area;
  String get collection => area.corporateChild
      ? '$crmBase/corporate-customers/{corporateId}/${area.collection}'
      : area.profileChild
      ? '$crmBase/customers/{profileId}/${area.collection}'
      : area == CrmArea.members
      ? '$crmBase/segments/{segmentId}/members'
      : area == CrmArea.revisions
      ? '$crmBase/interactions/{interactionId}/revisions'
      : area == CrmArea.history
      ? '$crmBase/tasks/{taskId}/history'
      : widget.profileId != null &&
            [CrmArea.interactions, CrmArea.tasks].contains(area)
      ? '$crmBase/customers/{profileId}/${area.collection}'
      : '$crmBase/${area.collection}';
  String get detail =>
      widget.profileId != null &&
          [CrmArea.interactions, CrmArea.tasks].contains(area)
      ? '$crmBase/${area.collection}/{${area.idKey}}'
      : '$collection/{${area.idKey}}';
  String get path =>
      widget.id != null && area != CrmArea.memberships ? detail : collection;
  Map<String, String> get params => {
    if (widget.id != null) area.idKey: widget.id!,
    if (widget.profileId != null) 'profileId': widget.profileId!,
    if (widget.corporateId != null) 'corporateId': widget.corporateId!,
    if (widget.segmentId != null) 'segmentId': widget.segmentId!,
    if (widget.activityId != null)
      (area == CrmArea.history ? 'taskId' : 'interactionId'):
          widget.activityId!,
  };
  late final c = CrmWorkspaceController(
    widget.runtime,
    path,
    parameters: params,
  );
  JsonObject? get r => area == CrmArea.memberships && widget.id != null
      ? c.rows.where((r) => r['membership_ref'] == widget.id).firstOrNull
      : area == CrmArea.corporates && c.record?['corporate_customer'] is Map
      ? jsonObject(c.record!['corporate_customer'])
      : c.record;
  bool preparing = false;
  String? activeRoute;
  int offset = 0;
  String status = '';
  bool get mock => widget.runtime.mode == VendorDataMode.mock;
  bool get isDetail => widget.id != null || area.singleton;
  JsonObject? get profile => area == CrmArea.customers && r?['profile'] is Map
      ? jsonObject(r!['profile'])
      : null;

  /// Staff names by id, for "Logged by" and "Assigned to".
  Map<String, String> people = {};

  /// Contact, location and cost centre names, for memberships.
  Map<String, String> names = {};

  @override
  void initState() {
    super.initState();
    load().then((_) async {
      if (!mounted) return;
      if (widget.startNew && !isDetail) await edit();
    });
    if ([
      CrmArea.tasks,
      CrmArea.corporateTasks,
      CrmArea.interactions,
      CrmArea.corporateInteractions,
      CrmArea.history,
      CrmArea.revisions,
      CrmArea.corporates,
      CrmArea.customers,
    ].contains(area)) {
      loadPeople();
    }
    if (area == CrmArea.memberships) loadNames();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> loadPeople() async {
    try {
      final rows = await staffRows();
      if (!mounted) return;
      setState(
        () => people = {
          for (final s in rows)
            '${s['id']}':
                '${s['display_name'] ?? s['full_name'] ?? s['email'] ?? 'Team member'}',
        },
      );
    } catch (_) {
      // Names are a nicety; the page still works without them.
    }
  }

  /// The team list. It is not paged, so it is read once without paging.
  Future<List<JsonObject>> staffRows() async {
    const path = '/api/v1/vendor/staff';
    final dc = SettingsController(widget.runtime.backend, SettingsKind.staff);
    try {
      final data = (await dc.read(path)).data;
      return SettingsController.objects(
        data,
        data is Map && data['staff'] is List ? 'staff' : null,
      );
    } finally {
      dc.dispose();
    }
  }

  Future<void> loadNames() async {
    try {
      final all = <String, String>{};
      for (final key in ['contact_ref', 'location_ref', 'cost_center_ref']) {
        all.addAll(await choices(key));
      }
      if (mounted) setState(() => names = all);
    } catch (_) {}
  }

  String person(Object? ref) =>
      ref == null ? '' : people['$ref'] ?? 'A team member';

  Future<void> load({bool more = false}) async {
    if (!more) offset = 0;
    final operation = c.api(path).operation('GET', path);
    final queryNames = operation.parameters
        .where((p) => p['in'] == 'query')
        .map((p) => p['name'])
        .toSet();
    c.readQuery = {
      if (queryNames.contains('limit')) 'limit': '50',
      if (queryNames.contains('offset')) 'offset': '$offset',
      if (status.isNotEmpty && queryNames.contains('status')) 'status': status,
    };
    await c.load(append: more);
  }

  Future<void> open(
    CrmArea next, {
    String? id,
    String? profileId,
    String? corporateId,
    String? segmentId,
    String? activityId,
    String? who,
    bool startNew = false,
  }) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        CrmWorkspaceScreen(
          runtime: widget.runtime,
          area: next,
          id: id,
          profileId: profileId ?? widget.profileId,
          corporateId: corporateId ?? widget.corporateId,
          segmentId: segmentId ?? widget.segmentId,
          activityId: activityId,
          who: who ?? widget.who,
          startNew: startNew,
        ),
      ),
    );
    if (mounted) await load();
  }

  Future<List<JsonObject>> discover(
    String route, {
    Map<String, String> parameters = const {},
  }) async {
    final rows = <JsonObject>[];
    var offset = 0;
    while (true) {
      final op = c.api(route).operation('GET', route);
      final queryNames = op.parameters
          .where((p) => p['in'] == 'query')
          .map((p) => p['name'])
          .toSet();
      final response = await c.fetch(
        route,
        params: parameters,
        query: {
          if (queryNames.contains('limit')) 'limit': '100',
          if (queryNames.contains('offset')) 'offset': '$offset',
        },
      );
      final object = response is Map ? jsonObject(response) : null;
      final key = object == null
          ? null
          : [
              'items',
              'corporate_customers',
              'contacts',
              'locations',
              'cost_centers',
              'interactions',
              'tasks',
              'memberships',
            ].where((key) => object[key] is List).firstOrNull;
      final next = c.collection(key == null ? response : object![key]);
      for (final row in next) {
        c.validate(row);
      }
      rows.addAll(next);
      final more =
          object?['has_more'] == true ||
          (object?['pagination'] is Map &&
              (object!['pagination'] as Map)['has_more'] == true);
      if (!more || next.isEmpty || !queryNames.contains('offset')) break;
      offset += next.length;
    }
    return rows;
  }

  Future<Map<String, String>> choices(String key) async {
    if (['branch_ref', 'branch_refs'].contains(key)) {
      final dc = SettingsController(
        widget.runtime.backend,
        SettingsKind.branches,
      );
      try {
        final rows = await dc.all(
          '${SettingsController.business}/branches',
          dc.scope,
        );
        return {
          for (final b in rows)
            '${b['id']}': '${b['display_name'] ?? b['name'] ?? 'Branch'}',
        };
      } finally {
        dc.dispose();
      }
    }
    if (['assigned_staff_ref', 'account_manager_staff_ref'].contains(key)) {
      final rows = await staffRows();
      {
        return {
          for (final s in rows.where(
            (s) => s['status'] == 'ACTIVE' || s['status'] == 'active',
          ))
            '${s['id']}':
                '${s['display_name'] ?? s['full_name'] ?? s['email'] ?? 'Team member'}',
        };
      }
    }
    if (key == 'customer_profile_ref' || key == 'profile_refs') {
      final rows = await discover('$crmBase/customers');
      return {
        for (final row in rows)
          if (row['profile'] is Map)
            ...(() {
              final p = jsonObject(row['profile']);
              return p['privacy_state'] == 'ACTIVE' &&
                      p['status'] == 'ACTIVE' &&
                      p['merge_state'] != 'MERGED_SOURCE'
                  ? {
                      '${p['profile_ref']}':
                          '${p['display_label'] ?? 'Customer'}',
                    }
                  : <String, String>{};
            })(),
      };
    }
    final kind = switch (key) {
      'contact_ref' => 'contacts',
      'location_ref' => 'locations',
      'cost_center_ref' => 'cost-centers',
      'source_interaction_ref' => 'interactions',
      'tag_ref' => 'tags',
      _ => null,
    };
    if (kind == null) return {};
    final corporate = widget.corporateId != null;
    final rows = await discover(
      corporate && kind != 'tags'
          ? '$crmBase/corporate-customers/{corporateId}/$kind'
          : '$crmBase/$kind',
      parameters: params,
    );
    final refKey = switch (key) {
      'source_interaction_ref' => 'interaction_ref',
      _ => key,
    };
    return {
      for (final row in rows.where(
        (r) =>
            r['status'] != 'ARCHIVED' &&
            r['privacy_suppressed'] != true &&
            r['actionable'] != false,
      ))
        '${row[refKey]}':
            '${row['display_label'] ?? row['name'] ?? row['subject'] ?? 'Untitled'}',
    };
  }

  Future<JsonObject?> change(
    String method,
    String route,
    JsonObject body, {
    int? headerVersion,
    String done = 'Saved',
  }) async {
    setState(() => activeRoute = route);
    final saved = await c.save(
      method: method,
      route: route,
      body: body,
      params: params,
      headerVersion: headerVersion,
    );
    if (!mounted) return saved;
    if (saved == null) {
      await settingsFeedback(
        context,
        title: c.pending != null ? 'Not confirmed yet' : 'Couldn’t save',
        message: c.pending != null
            ? 'We couldn’t confirm the change. Tap Try again at the top of the page.'
            : c.error ?? 'Please try again.',
        warning: c.pending != null,
      );
      return null;
    }
    final applied = saved['applied'], skipped = saved['skipped'];
    await settingsFeedback(
      context,
      title: applied is num
          ? [
              if (applied > 0) '$done · ${growCount(applied, 'customer')}',
              if (skipped is num && skipped > 0)
                '${growNumber(skipped)} already done',
              if (applied == 0 && (skipped is! num || skipped == 0))
                'Nothing to change',
            ].join(' · ')
          : done,
      message: '',
      success: true,
    );
    await load();
    return saved;
  }

  // ---------------------------------------------------------------------
  // Forms
  // ---------------------------------------------------------------------

  /// Sensible starting values for a new record (never fake text).
  Map<String, Object?> get starting => switch (area) {
    CrmArea.interactions || CrmArea.corporateInteractions => {
      'type': 'PHONE_CALL',
      'direction': 'OUTBOUND',
      'outcome': 'NONE',
      'visibility': 'BUSINESS',
      'occurred_at': DateTime.now().toUtc().toIso8601String(),
    },
    CrmArea.tasks || CrmArea.corporateTasks => {
      'priority': 'NORMAL',
      'visibility': 'BUSINESS',
      'due_at': () {
        final t = DateTime.now().add(const Duration(days: 1));
        return DateTime(t.year, t.month, t.day, 10).toUtc().toIso8601String();
      }(),
    },
    CrmArea.corporates => {
      'organization_type': 'COMPANY',
      'scope_mode': 'BUSINESS',
    },
    CrmArea.memberships => {'membership_role': 'MEMBER'},
    CrmArea.segments => {'segment_type': 'STATIC'},
    _ => {},
  };

  Future<void> edit({String? action}) async {
    if (preparing || !c.writable) return;
    setState(() => preparing = true);
    try {
      final create = widget.id == null && !area.singleton;
      final route = action != null
          ? '$detail/$action'
          : create
          ? (area == CrmArea.tasks || area == CrmArea.interactions
                ? '$crmBase/${area.collection}'
                : collection)
          : area.singleton
          ? collection
          : detail;
      final method = create || action != null ? 'POST' : 'PATCH';
      if (area == CrmArea.tiers) {
        await editTiers();
        return;
      }
      final schema = c.api(route).operation(method, route).requestSchema;
      if (schema == null) return;
      final properties = Map<String, dynamic>.from(
        schema['properties'] as Map? ?? {},
      );
      final body = <String, dynamic>{};
      final fields = <PurchaseField>[];
      final initial = create
          ? (mock ? {...crmDefaults(area), ...starting} : starting)
          : r ?? {};
      if (!create && properties.containsKey('expected_version')) {
        body['expected_version'] = r?['version'];
      }
      final correct = action == 'correct';
      for (final e in properties.entries) {
        final key = e.key;
        if (key == 'expected_version') continue;
        if (action == 'reassign' && key != 'assigned_staff_ref') continue;
        if (key.startsWith('related_') || key == 'step_up_grant_id') continue;
        if (key.startsWith('clear_')) continue;
        if (key == 'status') {
          // Status changes through its own buttons, never in a form.
          if (create && area != CrmArea.program) body['status'] = 'ACTIVE';
          continue;
        }
        if (key == 'timezone' || key == 'country_code') {
          if (create) {
            body[key] = key == 'timezone' ? 'Africa/Lagos' : 'NG';
          }
          continue;
        }
        if (!create &&
            [
              'scope_mode',
              'branch_refs',
              'customer_profile_ref',
              'contact_ref',
              'source_interaction_ref',
            ].contains(key) &&
            action != 'reassign') {
          continue;
        }
        if (key == 'rule' ||
            key == 'scope' ||
            key == 'source_interaction_ref') {
          continue;
        }
        if (key == 'customer_profile_ref' && widget.profileId != null) {
          body[key] = widget.profileId;
          continue;
        }
        if (key == 'branch_refs') {
          // Asked for after the form, only if they pick "Selected branches".
          continue;
        }
        if ([
          'branch_ref',
          'assigned_staff_ref',
          'account_manager_staff_ref',
          'customer_profile_ref',
          'contact_ref',
          'location_ref',
          'cost_center_ref',
        ].contains(key)) {
          final options = await choices(key);
          if (!mounted) return;
          final required =
              key == 'customer_profile_ref' ||
              key == 'contact_ref' && area == CrmArea.memberships;
          if (initial[key] != null &&
              initial[key] != '' &&
              !options.containsKey(initial[key])) {
            options['${initial[key]}'] = 'Current choice';
          }
          fields.add(
            PurchaseField(
              key,
              crmFieldLabel(key, area),
              kind: 'select',
              required: required,
              options: options,
              hint: crmFieldHint(key, area),
              initial:
                  initial[key] ??
                  (mock && required ? options.keys.firstOrNull : null),
            ),
          );
          continue;
        }
        final spec = jsonObject(e.value);
        final enums = crmChoices(key, area);
        final required =
            create &&
                [
                  'name',
                  'organization_name',
                  'organization_type',
                  'title',
                  'type',
                  'direction',
                  'outcome',
                  'visibility',
                  'occurred_at',
                  'relationship_role',
                  'location_code',
                  'location_type',
                  'code',
                  'membership_role',
                  'subject',
                ].contains(key) ||
            ['reason', 'correction_reason'].contains(key);
        final kind = enums.isNotEmpty
            ? 'select'
            : spec['type'] == 'boolean'
            ? 'bool'
            : spec['type'] == 'integer'
            ? 'number'
            : key.endsWith('_at')
            ? 'date'
            : ['note', 'description', 'correction_reason'].contains(key)
            ? 'notes'
            : 'text';
        fields.add(
          PurchaseField(
            key,
            crmFieldLabel(key, area),
            kind: kind,
            required: required,
            options: enums,
            hint: crmFieldHint(key, area),
            initial: initial[key],
            min: ['redemption_increment_points', 'expiry_days'].contains(key)
                ? 1
                : 0,
          ),
        );
      }
      final scoped = create && [CrmArea.tags, CrmArea.segments].contains(area);
      Map<String, String> branches = const {};
      if (scoped) {
        branches = await choices('branch_ref');
        if (!mounted) return;
        if (branches.length > 1) {
          fields.addAll([
            const PurchaseField(
              '_scope',
              'Used by',
              kind: 'select',
              required: true,
              initial: 'BUSINESS',
              options: {'BUSINESS': 'All branches', 'BRANCH': 'One branch'},
            ),
            PurchaseField(
              '_branch',
              'Which branch',
              kind: 'select',
              options: branches,
              hint: 'Only needed for one branch.',
            ),
          ]);
        }
      }
      if (!mounted) return;
      final title = correct
          ? 'Correct note'
          : action == 'reassign'
          ? 'Hand to someone else'
          : create
          ? (area == CrmArea.interactions ||
                    area == CrmArea.corporateInteractions
                ? 'Add a note'
                : 'New ${area.one}')
          : area == CrmArea.program
          ? 'Reward settings'
          : 'Edit ${area.one}';
      final submitted = await productionForm(
        context,
        title,
        fields,
        subtitle: correct
            ? 'Fix what was written. The original stays in the note’s history.'
            : create
            ? area.formBlurb
            : null,
        submitLabel: create
            ? (area == CrmArea.interactions ||
                      area == CrmArea.corporateInteractions
                  ? 'Save note'
                  : 'Create ${area.one}')
            : 'Save changes',
        validate: scoped
            ? (b) => b['_scope'] == 'BRANCH' && b['_branch'] == null
                  ? 'Choose which branch.'
                  : null
            : null,
      );
      if (submitted == null || !mounted) return;
      if (scoped) {
        final one = submitted.remove('_scope') == 'BRANCH';
        final branch = submitted.remove('_branch');
        body['scope'] = {
          'type': one ? 'BRANCH' : 'BUSINESS',
          if (one) 'branch_ref': branch,
        };
      }
      body.addAll(submitted);
      body.removeWhere((key, value) => value == null);
      if (area == CrmArea.corporates &&
          create &&
          body['scope_mode'] == 'BRANCH_SET') {
        final branchOptions = await choices('branch_refs');
        if (!mounted) return;
        final refs = await crmChoose(
          context,
          'Which branches serve them',
          branchOptions,
          multiple: true,
        );
        if (refs == null || refs.isEmpty || !mounted) return;
        body['branch_refs'] = refs;
      }
      if (create &&
          area == CrmArea.segments &&
          body['segment_type'] == 'DYNAMIC') {
        final rule = await buildRule('${(body['scope'] as Map)['type']}');
        if (rule == null) return;
        body['rule'] = rule;
        if (!await previewRule(body['scope'], rule)) return;
      }
      if (area == CrmArea.program && body['expiry_policy'] == 'NEVER') {
        body.remove('expiry_days');
        body['clear_expiry_days'] = true;
      }
      await change(
        method,
        route,
        body,
        done: correct
            ? 'Note corrected'
            : action == 'reassign'
            ? 'Handed over'
            : create
            ? (area == CrmArea.interactions ||
                      area == CrmArea.corporateInteractions
                  ? 'Note saved'
                  : '${area.one[0].toUpperCase()}${area.one.substring(1)} created')
            : 'Changes saved',
      );
    } catch (e) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Couldn’t open the form',
          message: e is FormatException
              ? e.message
              : 'Check your connection, then try again. Nothing was saved.',
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<JsonObject?> buildRule(String scope) async {
    final registry = jsonObject(await c.fetch('$crmBase/segment-fields'));
    final tags = await choices('tag_ref');
    if (!mounted) return null;
    return Navigator.push<JsonObject>(
      context,
      setupRoute<JsonObject>(
        CrmRuleScreen(registry: registry, tags: tags, scope: scope),
      ),
    );
  }

  Future<bool> previewRule(Object? scope, JsonObject rule) async {
    final result = await c.save(
      method: 'POST',
      route: '$crmBase/segments/preview',
      body: {'scope': scope, 'rule': rule, 'sample_limit': 10},
    );
    if (!mounted) return false;
    if (result == null) {
      await settingsFeedback(
        context,
        title: 'Couldn’t check the rules',
        message: c.error ?? 'Look over the rules and try again.',
        warning: true,
      );
      return false;
    }
    final count = result['match_count'];
    final samples = [
      for (final s
          in (result['sample'] ?? result['samples'] ?? result['items']) is List
              ? (result['sample'] ?? result['samples'] ?? result['items'])
                    as List
              : const [])
        if (s is Map) '${s['display_label'] ?? 'Customer'}',
    ];
    return await settingsSheet<bool>(
          context,
          Builder(
            builder: (context) {
              final st = SettingsStyle(context);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    count is num
                        ? growCount(count, 'customer')
                        : 'Rules checked',
                    style: st.t(28, w: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'match these rules right now.',
                    style: st.t(15, c: st.muted),
                  ),
                  if (samples.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    for (final name in samples.take(5))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            GrowAvatar(name, size: 32),
                            const SizedBox(width: 12),
                            Expanded(child: Text(name, style: st.t(15))),
                          ],
                        ),
                      ),
                  ],
                ],
              );
            },
          ),
          footer: SettingsAction(
            'Use these rules',
            onPressed: () => Navigator.pop(context, true),
          ),
        ) ==
        true;
  }

  Future<void> editBranchScope() async {
    if (preparing || !c.writable) return;
    setState(() => preparing = true);
    try {
      final actual = jsonObject(
        await c.fetch('$detail/branches', params: params),
      );
      if (!mounted) return;
      final mode = await growPick(context, 'Which branches serve them', const {
        'BUSINESS': 'All branches',
        'BRANCH_SET': 'Selected branches',
      }, selected: '${actual['scope_mode']}');
      if (mode == null || mode.isEmpty || !mounted) return;
      final branchOptions = mode == 'BUSINESS'
          ? const <String, String>{}
          : await choices('branch_refs');
      if (!mounted) return;
      final refs = mode == 'BUSINESS'
          ? <String>[]
          : await crmChoose(
              context,
              'Choose branches',
              branchOptions,
              multiple: true,
              initial: List<String>.from(actual['branch_refs'] as List? ?? []),
            );
      if (refs == null || !mounted) return;
      await change('PUT', '$detail/branches', {
        'scope_mode': mode,
        'branch_refs': refs,
        'expected_version': actual['version'],
      }, done: 'Branches updated');
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> editTiers() async {
    final tiers = c.collection(r?['tiers']);
    final result = await Navigator.push<List<JsonObject>>(
      context,
      setupRoute<List<JsonObject>>(
        CrmTiersScreen(initial: tiers, startAdding: tiers.isEmpty),
      ),
    );
    if (result == null || !mounted) return;
    for (final tier in result) {
      tier['tier_key'] = '${tier['tier_key']}'.trim().toUpperCase();
    }
    final thresholds = result.map((t) => t['minimum_lifetime_points']).toSet(),
        keys = result.map((t) => t['tier_key']).toSet();
    if (result.length > 8 ||
        thresholds.length != result.length ||
        keys.length != result.length) {
      await settingsFeedback(
        context,
        title: 'Check your levels',
        message:
            'Use up to 8 levels. Each needs its own name and its own number of points.',
        warning: true,
      );
      return;
    }
    await change('PUT', collection, {
      'tiers': result,
      if ((r?['version'] as int? ?? 0) > 0) 'expected_version': r!['version'],
    }, done: 'Levels saved');
  }

  Future<void> transition(String action, {String? confirm}) async {
    final version = (profile ?? r)?['version'];
    final danger = ['archive', 'cancel', 'deactivate'].contains(action);
    if (danger || confirm != null) {
      final (title, message) = switch (action) {
        'archive' => (
          'Archive this ${area.one}?',
          area == CrmArea.customers
              ? 'They’ll be hidden from your lists. Their orders stay, and you can restore them later.'
              : 'It will be hidden from your lists. You can still find it under Archived.',
        ),
        'cancel' => (
          'Cancel this follow-up?',
          'It will be closed without being done.',
        ),
        'deactivate' => (
          'Mark as inactive?',
          'They stay in your records but won’t show as an active account.',
        ),
        _ => (confirm ?? 'Continue?', ''),
      };
      if (!await confirmSettings(context, title, message, danger: danger) ||
          !mounted) {
        return;
      }
    }
    await change(
      'POST',
      '$detail/$action',
      area == CrmArea.customers ? {} : {'expected_version': version},
      headerVersion: area == CrmArea.customers ? version : null,
      done: switch (action) {
        'archive' => 'Archived',
        'restore' => 'Restored',
        'start' => 'Started',
        'complete' => 'Marked as done',
        'cancel' => 'Cancelled',
        'activate' => 'Now active',
        'hold' => 'On hold',
        'deactivate' => 'Marked inactive',
        _ => 'Saved',
      },
    );
  }

  Future<void> bulk(String action) async {
    if (preparing || !c.writable) return;
    setState(() => preparing = true);
    try {
      final options = await choices('profile_refs');
      if (!mounted) return;
      final adding = action == 'assign' || action == 'add';
      final selected = await crmChoose(
        context,
        adding ? 'Add customers' : 'Remove customers',
        options,
        multiple: true,
        people: true,
        subtitle: area == CrmArea.tags
            ? (adding
                  ? 'They’ll get the “${r?['name'] ?? 'this'}” label.'
                  : 'The label comes off these customers.')
            : null,
      );
      if (selected == null || selected.isEmpty || !mounted) return;
      final route = area == CrmArea.tags
          ? '$crmBase/tags/bulk-$action'
          : area == CrmArea.segments
          ? '$detail/${r!['segment_type'] == 'DYNAMIC' ? 'exclusions' : 'members'}/bulk-$action'
          : '$crmBase/segments/{segmentId}/members/bulk-$action';
      await change('POST', route, {
        'profile_refs': selected,
        if (area == CrmArea.tags) 'tag_ref': widget.id,
      }, done: adding ? 'Added' : 'Removed');
    } catch (_) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Couldn’t load customers',
          message: 'Pull down to refresh, then try again.',
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  /// Add or take off labels on one customer.
  Future<void> editLabels(List<JsonObject> current) async {
    if (preparing || !c.writable || widget.id == null) return;
    setState(() => preparing = true);
    try {
      final all = await choices('tag_ref');
      if (!mounted) return;
      final had = {for (final t in current) '${t['tag_ref']}'};
      final chosen = await crmChoose(
        context,
        'Labels',
        all,
        multiple: true,
        optional: true,
        initial: had.toList(),
        action: 'Save labels',
        subtitle: all.isEmpty
            ? 'Create labels from Customers › Labels first.'
            : 'Tick the labels this customer should have.',
      );
      if (chosen == null || !mounted) return;
      final now = chosen.toSet();
      var ok = true;
      for (final add in now.difference(had)) {
        ok &=
            await c.save(
              method: 'POST',
              route: '$crmBase/tags/bulk-assign',
              body: {
                'tag_ref': add,
                'profile_refs': [widget.id],
              },
            ) !=
            null;
      }
      for (final remove in had.difference(now)) {
        ok &=
            await c.save(
              method: 'POST',
              route: '$crmBase/tags/bulk-remove',
              body: {
                'tag_ref': remove,
                'profile_refs': [widget.id],
              },
            ) !=
            null;
      }
      if (!mounted) return;
      await settingsFeedback(
        context,
        title: ok ? 'Labels updated' : 'Some labels didn’t save',
        message: ok ? '' : c.error ?? 'Please try again.',
        success: ok,
      );
      await load();
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> adjust() async {
    final name = '${r?['points_name_plural'] ?? 'points'}';
    final result = await productionForm(
      context,
      'Add or remove $name',
      [
        const PurchaseField(
          'direction',
          'What to do',
          kind: 'select',
          required: true,
          initial: 'CREDIT',
          options: {'CREDIT': 'Add points', 'DEBIT': 'Take points away'},
        ),
        PurchaseField(
          'points',
          'How many',
          kind: 'number',
          required: true,
          min: 1,
          hint: r?['available_points'] is num
              ? 'They have ${growNumber(r!['available_points'])} now.'
              : null,
        ),
        const PurchaseField(
          'reason',
          'Reason',
          kind: 'notes',
          required: true,
          hint: 'For example: Sorry for the late delivery.',
        ),
      ],
      subtitle: 'The balance changes straight away.',
      submitLabel: 'Update balance',
    );
    if (result == null || !mounted) return;
    await change(
      'POST',
      '$collection/adjustments',
      result,
      done: result['direction'] == 'DEBIT'
          ? 'Points taken away'
          : 'Points added',
    );
  }

  Future<void> reverseEntry(JsonObject entry) async {
    final b = await productionForm(
      context,
      'Undo this entry',
      [
        const PurchaseField(
          'reason',
          'Reason',
          required: true,
          kind: 'notes',
          hint: 'For example: Added by mistake.',
        ),
      ],
      subtitle:
          'This adds a correction that cancels it out. The original stays in the history.',
      submitLabel: 'Undo entry',
    );
    if (b == null || !mounted) return;
    final route = '$crmBase/loyalty/entries/{entryId}/reverse';
    final result = await c.save(
      method: 'POST',
      route: route,
      body: b,
      params: {'entryId': entry['entry_ref']},
    );
    if (mounted) {
      await settingsFeedback(
        context,
        title: result == null ? 'Couldn’t undo it' : 'Entry undone',
        message: result == null ? c.error ?? 'Please try again.' : '',
        success: result != null,
      );
      if (result != null) await load();
    }
  }

  Future<void> setProgram(String next) async {
    await change(
      'PATCH',
      collection,
      {'expected_version': r?['version'], 'status': next},
      done: switch (next) {
        'ACTIVE' => 'Rewards are on',
        'PAUSED' => 'Rewards paused',
        _ => 'Rewards are off',
      },
    );
  }

  // ---------------------------------------------------------------------
  // Lists
  // ---------------------------------------------------------------------

  String get listTitle => switch (area) {
    CrmArea.interactions || CrmArea.corporateInteractions => 'Contact notes',
    _ => area.title,
  };

  List<Widget> listPage() {
    final st = SettingsStyle(context);
    final (emptyTitle, emptyText) = area.empty;
    final canAdd = area.creatable && c.writable;
    final filters = switch (area) {
      CrmArea.tasks => const {
        '': 'All',
        'OPEN': 'To do',
        'IN_PROGRESS': 'In progress',
        'COMPLETED': 'Done',
        'CANCELLED': 'Cancelled',
      },
      CrmArea.customers ||
      CrmArea.corporates ||
      CrmArea.tags ||
      CrmArea.segments => const {
        '': 'All',
        'ACTIVE': 'Active',
        'ARCHIVED': 'Archived',
      },
      _ => const <String, String>{},
    };
    final subtitle = widget.who != null && widget.profileId != null
        ? '${area.blurb.replaceAll('.', '')} with ${widget.who}.'
        : area.blurb;
    return [
      GrowTitle(listTitle, subtitle: subtitle),
      if (c.rows.isNotEmpty && canAdd)
        Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: SettingsAction(
            area == CrmArea.interactions ||
                    area == CrmArea.corporateInteractions
                ? 'Add a note'
                : 'New ${area.one}',
            busy: preparing,
            onPressed: () => edit(),
          ),
        ),
      if (filters.isNotEmpty && (c.rows.isNotEmpty || status.isNotEmpty))
        GrowFilters(
          filters,
          selected: status,
          onSelect: (v) {
            setState(() => status = v);
            load();
          },
        ),
      if (c.rows.isEmpty)
        status.isNotEmpty
            ? GrowEmpty(
                icon: Icons.filter_alt_off_outlined,
                title: 'Nothing here',
                message: 'No ${area.one}s match this filter.',
                action: 'Show all',
                onAction: () {
                  setState(() => status = '');
                  load();
                },
              )
            : GrowEmpty(
                icon: area.emptyIcon,
                title: emptyTitle,
                message: emptyText,
                action: area.creatable
                    ? (area == CrmArea.interactions ||
                              area == CrmArea.corporateInteractions
                          ? 'Add a note'
                          : 'Add a ${area.one}')
                    : null,
                onAction: canAdd ? () => edit() : null,
              )
      else if (area == CrmArea.revisions)
        for (final row in c.rows) revisionCard(row)
      else
        SettingsGroup(children: [for (final row in c.rows) listRow(row)]),
      if (c.hasMore)
        SettingsAction(
          'Show more',
          secondary: true,
          busy: c.loading,
          onPressed: () {
            offset += 50;
            load(more: true);
          },
        ),
      if (area == CrmArea.entries && c.rows.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4, left: 4),
          child: Text(
            'Tap a staff change to undo it.',
            style: st.t(13, c: st.muted),
          ),
        ),
    ];
  }

  Widget listRow(JsonObject row) {
    final st = SettingsStyle(context);
    switch (area) {
      case CrmArea.customers:
        final p = jsonObject(row['profile']);
        final name = crmRecordTitle(area, p);
        final money = jsonObject(row['commercial'] ?? {});
        final orders = money['completed_order_count'];
        final spent = growMoney(
          money['net_spend_minor'] ?? money['gross_spend_minor'],
          money['currency'],
        );
        final private =
            p['privacy_state'] != null && p['privacy_state'] != 'ACTIVE';
        return SettingsRow(
          name,
          leading: GrowAvatar(name, photo: '${p['photo_url'] ?? ''}'),
          subtitle: private
              ? 'Details hidden for privacy'
              : [
                  if (orders is num) growCount(orders, 'order'),
                  if (spent.isNotEmpty) spent,
                ].join(' · '),
          oneLine: true,
          trailingWidget: p['status'] == 'ARCHIVED'
              ? const GrowTag('Archived')
              : null,
          onTap: () => open(area, id: '${p['profile_ref']}', who: name),
        );
      case CrmArea.corporates:
        final name = crmRecordTitle(area, row);
        final (word, level) = crmStatus(row['status'], area);
        return SettingsRow(
          name,
          leading: GrowAvatar(name),
          subtitle: crmChoice(row['organization_type']),
          oneLine: true,
          trailingWidget: level > 0 ? GrowTag(word, level: level) : null,
          onTap: () => open(area, id: '${row['corporate_ref']}', who: name),
        );
      case CrmArea.tags:
        return SettingsRow(
          '${row['name'] ?? 'Label'}',
          subtitle: [
            growCount(row['member_count'] ?? 0, 'customer'),
            if (row['scope_type'] == 'BRANCH') 'One branch',
          ].join(' · '),
          oneLine: true,
          trailingWidget: row['status'] == 'ARCHIVED'
              ? const GrowTag('Archived')
              : null,
          onTap: () => open(area, id: '${row['tag_ref']}'),
        );
      case CrmArea.segments:
        final (word, level) = crmStatus(row['status'], area);
        return SettingsRow(
          '${row['name'] ?? 'Group'}',
          subtitle: [
            crmChoice(row['segment_type']),
            growCount(row['member_count'] ?? 0, 'customer'),
          ].join(' · '),
          oneLine: true,
          trailingWidget: level > 0 ? GrowTag(word, level: level) : null,
          onTap: () => open(area, id: '${row['segment_ref']}'),
        );
      case CrmArea.tasks || CrmArea.corporateTasks:
        final openTask = ['OPEN', 'IN_PROGRESS'].contains(row['status']);
        final (due, tone) = growDue(row['due_at'], open: openTask);
        final urgent = ['HIGH', 'URGENT'].contains(row['priority']);
        return SettingsRow(
          '${row['title'] ?? 'Follow-up'}',
          subtitle: [
            due,
            if (row['assigned_staff_ref'] != null)
              person(row['assigned_staff_ref']),
          ].join(' · '),
          oneLine: true,
          trailingWidget: !openTask
              ? GrowTag(crmStatus(row['status'], area).$1, level: 0)
              : tone == GrowTone.danger
              ? const GrowTag('Overdue', level: 2)
              : urgent
              ? GrowTag(crmChoice(row['priority']), level: 1)
              : null,
          onTap: () => open(area, id: '${row['task_ref']}'),
        );
      case CrmArea.interactions || CrmArea.corporateInteractions:
        return SettingsRow(
          '${row['subject'] ?? crmChoice(row['type'])}',
          subtitle: [
            crmChoice(row['type']),
            growWhen(row['occurred_at']),
          ].where((s) => s.isNotEmpty).join(' · '),
          oneLine: true,
          trailingWidget: row['outcome'] == 'FOLLOW_UP_REQUIRED'
              ? const GrowTag('Needs follow-up')
              : null,
          onTap: () => open(area, id: '${row['interaction_ref']}'),
        );
      case CrmArea.contacts:
        final name = '${row['display_label'] ?? 'Contact'}';
        return SettingsRow(
          name,
          leading: GrowAvatar(name),
          subtitle: [
            crmChoice(row['relationship_role']),
            if (row['is_primary_contact'] == true &&
                row['relationship_role'] != 'PRIMARY_CONTACT')
              'Main contact',
          ].join(' · '),
          oneLine: true,
          trailingWidget: row['status'] == 'ARCHIVED'
              ? const GrowTag('Archived')
              : null,
          onTap: () => open(area, id: '${row['contact_ref']}'),
        );
      case CrmArea.locations:
        return SettingsRow(
          '${row['name'] ?? 'Location'}',
          subtitle: [
            crmChoice(row['location_type']),
            if (row['city'] != null) '${row['city']}',
          ].join(' · '),
          oneLine: true,
          trailingWidget: row['status'] == 'ARCHIVED'
              ? const GrowTag('Archived')
              : null,
          onTap: () => open(area, id: '${row['location_ref']}'),
        );
      case CrmArea.costCenters:
        return SettingsRow(
          '${row['name'] ?? 'Cost centre'}',
          subtitle: '${row['code'] ?? ''}',
          trailingWidget: row['status'] == 'ARCHIVED'
              ? const GrowTag('Archived')
              : null,
          onTap: () => open(area, id: '${row['cost_center_ref']}'),
        );
      case CrmArea.memberships:
        return SettingsRow(
          names['${row['contact_ref']}'] ?? 'Contact',
          leading: GrowAvatar(names['${row['contact_ref']}'] ?? 'Contact'),
          subtitle: [
            crmChoice(row['membership_role']),
            if (names['${row['location_ref']}'] != null)
              names['${row['location_ref']}']!,
          ].join(' · '),
          oneLine: true,
          trailingWidget: row['status'] == 'ARCHIVED'
              ? const GrowTag('Archived')
              : null,
          onTap: () => open(area, id: '${row['membership_ref']}'),
        );
      case CrmArea.entries:
        final delta = row['delta_points'] as num? ?? 0;
        final undoable =
            [
              'ADJUSTMENT_CREDIT',
              'ADJUSTMENT_DEBIT',
            ].contains(row['entry_type']) &&
            row['reversed_by_entry_ref'] == null;
        return InkWell(
          onTap: undoable && c.writable ? () => reverseEntry(row) : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        crmEntryType(row['entry_type']),
                        style: st.t(15, w: FontWeight.w500),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          growWhen(row['created_at']),
                          if (row['reversed_by_entry_ref'] != null) 'Undone',
                        ].join(' · '),
                        style: st.t(13, c: st.muted),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${delta >= 0 ? '+' : '−'}${growNumber(delta.abs())}',
                      style: st.t(
                        16,
                        w: FontWeight.w700,
                        c: delta >= 0 ? st.teal : st.red,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Balance ${growNumber(row['balance_after'])}',
                      style: st.t(13, c: st.muted),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      case CrmArea.members:
        final name = '${row['display_label'] ?? 'Customer'}';
        return SettingsRow(
          name,
          leading: GrowAvatar(name),
          subtitle: [
            row['membership_source'] == 'RULE' ||
                    row['membership_source'] == 'DYNAMIC'
                ? 'Matched the rules'
                : 'Added by hand',
            if (row['matched_at'] != null) growDate(row['matched_at']),
          ].join(' · '),
          oneLine: true,
          onTap: row['profile_ref'] == null
              ? null
              : () => open(
                  CrmArea.customers,
                  id: '${row['profile_ref']}',
                  who: name,
                ),
        );
      case CrmArea.history:
        return SettingsRow(
          crmTaskAction(row['action']),
          subtitle: [
            growWhen(row['occurred_at']),
            if (row['changed_by_staff_ref'] != null)
              person(row['changed_by_staff_ref']),
          ].join(' · '),
        );
      default:
        return SettingsRow(crmRecordTitle(area, row));
    }
  }

  Widget revisionCard(JsonObject row) {
    final st = SettingsStyle(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: st.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Version ${row['version'] ?? ''} · ${growWhen(row['created_at'])}',
            style: st.t(13, c: st.muted),
          ),
          const SizedBox(height: 8),
          if (row['subject'] != null)
            Text('${row['subject']}', style: st.t(16, w: FontWeight.w600)),
          if (row['note'] != null) ...[
            const SizedBox(height: 6),
            Text('${row['note']}', style: st.t(15).copyWith(height: 1.5)),
          ],
          if (row['outcome'] != null) ...[
            const SizedBox(height: 10),
            Text(
              'Outcome: ${crmChoice(row['outcome'])}',
              style: st.t(14, c: st.muted),
            ),
          ],
          if (row['correction_reason'] != null) ...[
            const SizedBox(height: 10),
            Text(
              'Why it changed: ${row['correction_reason']}',
              style: st.t(14, c: st.muted),
            ),
          ],
          if (row['changed_by_staff_ref'] != null) ...[
            const SizedBox(height: 10),
            Text(
              'By ${person(row['changed_by_staff_ref'])}',
              style: st.t(13, c: st.muted),
            ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Detail pages
  // ---------------------------------------------------------------------

  List<Widget> detailPage() {
    final row = r;
    if (row == null) {
      return [
        const GrowEmpty(
          icon: Icons.cloud_off_rounded,
          title: 'Couldn’t load this page',
          message: 'Pull down to try again.',
        ),
      ];
    }
    return switch (area) {
      CrmArea.customers => customerPage(row),
      CrmArea.loyalty => pointsPage(row),
      CrmArea.consent => consentPage(row),
      CrmArea.privacy => privacyPage(row),
      CrmArea.intelligence => insightPage(row),
      CrmArea.program => programPage(row),
      CrmArea.tiers => tiersPage(row),
      CrmArea.interactions || CrmArea.corporateInteractions => notePage(row),
      CrmArea.tasks || CrmArea.corporateTasks => taskPage(row),
      CrmArea.tags => tagPage(row),
      CrmArea.segments => segmentPage(row),
      CrmArea.corporates => corporatePage(row),
      CrmArea.contacts => contactPage(row),
      CrmArea.locations => locationPage(row),
      CrmArea.costCenters => costCentrePage(row),
      CrmArea.memberships => membershipPage(row),
      _ => [GrowTitle(area.title)],
    };
  }

  Widget archiveRow(JsonObject row, {String? label}) {
    final archived = row['status'] == 'ARCHIVED';
    if (archived) return const SizedBox.shrink();
    return SettingsGroup(
      children: [
        SettingsRow(
          label ?? 'Archive ${area.one}',
          danger: true,
          onTap: c.writable && row['privacy_suppressed'] != true
              ? () => transition('archive')
              : null,
        ),
      ],
    );
  }

  List<Widget> customerPage(JsonObject row) {
    final st = SettingsStyle(context);
    final p = profile!;
    final name = crmRecordTitle(area, p);
    final money = jsonObject(row['commercial'] ?? {});
    final loyalty = jsonObject(row['loyalty'] ?? {});
    final tier = jsonObject(row['loyalty_tier'] ?? {});
    final signals = jsonObject(row['relationship_signals'] ?? {});
    final recovery = jsonObject(row['service_recovery'] ?? {});
    final consent = jsonObject(row['consent'] ?? {});
    final privacy = jsonObject(row['privacy'] ?? {});
    final intel = jsonObject(row['intelligence'] ?? {});
    final tags = c.collection(row['tags']);
    final groups = c.collection(row['segments']);
    final tasks = c.collection(jsonObject(row['open_tasks'] ?? {})['items']);
    final notes = c.collection(
      jsonObject(row['recent_interactions'] ?? {})['items'],
    );
    final private =
        p['privacy_state'] != null && p['privacy_state'] != 'ACTIVE';
    final archived = p['status'] == 'ARCHIVED';
    final actionable =
        !private && !archived && p['merge_state'] != 'MERGED_SOURCE';
    final orders = money['completed_order_count'];
    final currency = money['currency'];
    final since = growDate(
      money['first_completed_order_at'] ?? p['created_at'],
    );
    final last = money['last_completed_order_at'];
    final marks = <(String, GrowTone?)>[
      if (signals['high_value'] == true) ('Top spender', null),
      if (signals['repeat'] == true) ('Regular', null),
      if (signals['corporate'] == true) ('Business', null),
      if (signals['at_risk'] == true) ('May stop ordering', GrowTone.attention),
      if (signals['lapsed'] == true)
        ('Hasn’t ordered lately', GrowTone.attention),
    ];
    final marketing = jsonObject(consent['marketing'] ?? {});
    final allowed = marketing.values
        .map(jsonObject)
        .where((m) => m['eligible'] == true)
        .map((m) => crmChannel(m['channel']))
        .toList();
    final points = loyalty['available_points'];
    final pointsName = '${loyalty['points_name_plural'] ?? 'points'}';
    final churn = jsonObject(intel['churn'] ?? {});
    return [
      // Who they are.
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 22),
        child: Column(
          children: [
            GrowAvatar(name, photo: '${p['photo_url'] ?? ''}', size: 84),
            const SizedBox(height: 14),
            Text(
              name,
              textAlign: TextAlign.center,
              style: st.t(24, w: FontWeight.w700).copyWith(letterSpacing: -.3),
            ),
            const SizedBox(height: 4),
            Text(
              [
                if (tier['display_name'] != null &&
                    '${tier['display_name']}'.isNotEmpty)
                  '${tier['display_name']} member',
                if (since.isNotEmpty) 'Customer since $since',
              ].join(' · '),
              textAlign: TextAlign.center,
              style: st.t(14, c: st.muted),
            ),
            if (archived || private) ...[
              const SizedBox(height: 10),
              GrowTag(archived ? 'Archived' : 'Privacy protected'),
            ],
          ],
        ),
      ),
      if (private)
        const GrowNotice(
          'This customer asked for privacy, so some details are hidden and they can’t be added to campaigns.',
          tone: GrowTone.attention,
        ),
      // Their numbers.
      if (orders is num || money['net_spend_minor'] is num)
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: GrowStats(
            [
              (
                growMoney(
                  money['net_spend_minor'] ?? money['gross_spend_minor'] ?? 0,
                  currency,
                ),
                'Spent',
              ),
              (growNumber(orders ?? 0), orders == 1 ? 'Order' : 'Orders'),
              if (money['average_order_value_minor'] is num)
                (
                  growMoney(money['average_order_value_minor'], currency),
                  'Average order',
                ),
            ],
            footer: last == null
                ? null
                : 'Last order ${growAgo(last).toLowerCase()}',
          ),
        ),
      // Quick things to do.
      if (actionable)
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Row(
            children: [
              GrowShortcut(
                Icons.edit_note_rounded,
                'Add note',
                onTap: () => open(
                  CrmArea.interactions,
                  profileId: widget.id,
                  who: name,
                  startNew: true,
                ),
              ),
              GrowShortcut(
                Icons.alarm_add_rounded,
                'Follow-up',
                onTap: () => open(
                  CrmArea.tasks,
                  profileId: widget.id,
                  who: name,
                  startNew: true,
                ),
              ),
              GrowShortcut(
                Icons.sell_outlined,
                'Labels',
                onTap: c.writable ? () => editLabels(tags) : null,
              ),
              GrowShortcut(
                Icons.card_giftcard_rounded,
                'Points',
                onTap: () =>
                    open(CrmArea.loyalty, profileId: widget.id, who: name),
              ),
            ],
          ),
        ),
      if (marks.isNotEmpty || tags.isNotEmpty || groups.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in marks) GrowTags([m.$1], tone: m.$2),
              for (final t in tags) GrowTags(['${t['name'] ?? ''}']),
              for (final g in groups)
                GrowTags(['${g['name'] ?? ''}'], tone: GrowTone.info),
            ],
          ),
        ),
      if ((recovery['unresolved_complaint_count'] as num? ?? 0) > 0)
        GrowNotice(
          '${growCount(recovery['unresolved_complaint_count'], 'complaint')} still open. Sort it out before sending offers.',
          tone: GrowTone.attention,
        ),
      if (points is num && loyalty['program_status'] == 'ACTIVE')
        SettingsGroup(
          children: [
            SettingsRow(
              '${growNumber(points)} $pointsName',
              subtitle:
                  tier['points_to_next_tier'] is num &&
                      tier['next_tier_key'] != null
                  ? '${growNumber(tier['points_to_next_tier'])} more to the next level'
                  : 'Available to spend',
              onTap: () =>
                  open(CrmArea.loyalty, profileId: widget.id, who: name),
            ),
          ],
        ),
      GrowSectionTitle(
        'Follow-ups',
        action: tasks.isEmpty ? null : 'See all',
        onAction: () => open(CrmArea.tasks, profileId: widget.id, who: name),
      ),
      if (tasks.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: SettingsGroup(
            children: [
              SettingsRow(
                'Nothing to follow up',
                subtitle: actionable ? 'Tap to add a reminder' : null,
                onTap: actionable
                    ? () => open(
                        CrmArea.tasks,
                        profileId: widget.id,
                        who: name,
                        startNew: true,
                      )
                    : null,
              ),
            ],
          ),
        )
      else
        SettingsGroup(
          children: [
            for (final t in tasks.take(3))
              Builder(
                builder: (context) {
                  final (due, tone) = growDue(t['due_at']);
                  return SettingsRow(
                    '${t['title'] ?? 'Follow-up'}',
                    subtitle: due,
                    oneLine: true,
                    trailingWidget: tone == GrowTone.danger
                        ? const GrowTag('Overdue', level: 2)
                        : null,
                    onTap: () => open(
                      CrmArea.tasks,
                      id: '${t['task_ref']}',
                      profileId: widget.id,
                    ),
                  );
                },
              ),
          ],
        ),
      GrowSectionTitle(
        'Recent notes',
        action: notes.isEmpty ? null : 'See all',
        onAction: () =>
            open(CrmArea.interactions, profileId: widget.id, who: name),
      ),
      if (notes.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: SettingsGroup(
            children: [
              SettingsRow(
                'No notes yet',
                subtitle: actionable ? 'Log a call or visit' : null,
                onTap: actionable
                    ? () => open(
                        CrmArea.interactions,
                        profileId: widget.id,
                        who: name,
                        startNew: true,
                      )
                    : null,
              ),
            ],
          ),
        )
      else
        SettingsGroup(
          children: [
            for (final n in notes.take(3))
              SettingsRow(
                '${n['subject'] ?? crmChoice(n['type'])}',
                subtitle: [
                  crmChoice(n['type']),
                  growWhen(n['occurred_at']),
                ].join(' · '),
                oneLine: true,
                onTap: () => open(
                  CrmArea.interactions,
                  id: '${n['interaction_ref']}',
                  profileId: widget.id,
                ),
              ),
          ],
        ),
      SettingsGroup(
        title: 'More about them',
        children: [
          SettingsRow(
            'Marketing permission',
            trailing: allowed.isEmpty
                ? 'Not allowed yet'
                : allowed.length == 1
                ? allowed.single
                : '${allowed.length} ways',
            onTap: () => open(CrmArea.consent, profileId: widget.id, who: name),
          ),
          SettingsRow(
            'Insights',
            trailing: switch ('${churn['risk_band'] ?? ''}') {
              'HIGH' => 'May stop ordering',
              'MEDIUM' => 'Worth a nudge',
              'LOW' => 'Ordering well',
              _ => null,
            },
            onTap: () =>
                open(CrmArea.intelligence, profileId: widget.id, who: name),
          ),
          SettingsRow(
            'Privacy',
            trailing: privacy['state'] == 'ACTIVE' || privacy['state'] == null
                ? 'No limits'
                : 'Limited',
            onTap: () => open(CrmArea.privacy, profileId: widget.id, who: name),
          ),
        ],
      ),
      SettingsGroup(
        children: [
          SettingsRow(
            archived ? 'Restore customer' : 'Archive customer',
            subtitle: archived
                ? 'Show them in your lists again'
                : 'Hide them from your lists. Their orders stay.',
            danger: !archived,
            onTap: c.writable && !private && p['merge_state'] != 'MERGED_SOURCE'
                ? () => transition(archived ? 'restore' : 'archive')
                : null,
          ),
        ],
      ),
    ];
  }

  List<Widget> pointsPage(JsonObject row) {
    final st = SettingsStyle(context);
    final name = '${row['points_name_plural'] ?? 'points'}';
    final on = row['program_status'] == 'ACTIVE';
    final points = row['available_points'] ?? 0;
    final canAdjust =
        c.writable &&
        on &&
        !['MERGED', 'REDACTED'].contains(row['account_status']);
    return [
      GrowTitle(
        'Points',
        subtitle: widget.who == null ? null : 'For ${widget.who}.',
      ),
      if (!on) ...[
        GrowEmpty(
          icon: Icons.card_giftcard_rounded,
          title: row['program_status'] == 'PAUSED'
              ? 'Rewards are paused'
              : 'Loyalty rewards are off',
          message:
              'Turn on rewards so customers earn points every time they order.',
          action: 'Set up rewards',
          onAction: () => open(CrmArea.program),
        ),
        const SizedBox(height: 24),
      ] else ...[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
          margin: const EdgeInsets.only(bottom: 24),
          decoration: BoxDecoration(
            color: st.tint,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Available', style: st.t(14, c: st.muted)),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    growNumber(points),
                    style: st
                        .t(40, w: FontWeight.w700, c: st.teal)
                        .copyWith(letterSpacing: -1),
                  ),
                  const SizedBox(width: 8),
                  Text(name, style: st.t(16, c: st.teal)),
                ],
              ),
              if (row['enrollment'] == 'NOT_ENROLLED') ...[
                const SizedBox(height: 8),
                Text(
                  'They start collecting with their next order.',
                  style: st.t(14),
                ),
              ],
              if ((row['points_expiring_next'] as num? ?? 0) > 0 &&
                  row['next_expiry_at'] != null) ...[
                const SizedBox(height: 8),
                Text(
                  '${growNumber(row['points_expiring_next'])} expire on ${growDate(row['next_expiry_at'])}',
                  style: st.t(14, c: st.amber),
                ),
              ],
            ],
          ),
        ),
        GrowFacts([
          ('Earned all time', growNumber(row['lifetime_credited_points'] ?? 0)),
          ('Spent or removed', growNumber(row['lifetime_debited_points'] ?? 0)),
          if ((row['pending_expiry_points'] as num? ?? 0) > 0)
            ('Expiring soon', growNumber(row['pending_expiry_points'])),
        ]),
      ],
      SettingsGroup(
        children: [
          SettingsRow(
            'Points history',
            subtitle: 'Everything earned, spent and changed',
            onTap: () => open(CrmArea.entries),
          ),
        ],
      ),
      if (on)
        SettingsAction(
          'Add or remove points',
          secondary: true,
          onPressed: canAdjust ? adjust : null,
        ),
    ];
  }

  List<Widget> consentPage(JsonObject row) {
    final st = SettingsStyle(context);
    final marketing = jsonObject(row['marketing'] ?? {});
    const order = ['EMAIL', 'SMS', 'PUSH', 'IN_APP'];
    final channels = marketing.values.map(jsonObject).toList()
      ..sort(
        (a, b) => order
            .indexOf('${a['channel']}')
            .compareTo(order.indexOf('${b['channel']}')),
      );
    final any = channels.any((m) => m['eligible'] == true);
    return [
      GrowTitle(
        'Marketing permission',
        subtitle:
            'Whether you can send ${widget.who ?? 'this customer'} offers. Customers choose this themselves in the Karryam app.',
      ),
      if (row['integration_available'] == false)
        const GrowNotice(
          'We can’t check their choices right now. Try again in a little while.',
          tone: GrowTone.attention,
        )
      else if (!any)
        const GrowNotice(
          'You can’t send them offers yet. You can still reply about their orders.',
        ),
      if (channels.isNotEmpty)
        SettingsGroup(
          children: [
            for (final m in channels)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            crmChannel(m['channel']),
                            style: st.t(15, w: FontWeight.w500),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            crmConsentReason(m['reason']),
                            style: st.t(13, c: st.muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      m['eligible'] == true ? 'Allowed' : 'Not allowed',
                      style: st.t(
                        14,
                        w: FontWeight.w600,
                        c: m['eligible'] == true ? st.teal : st.muted,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
    ];
  }

  List<Widget> privacyPage(JsonObject row) {
    final st = SettingsStyle(context);
    final state = '${row['state'] ?? 'ACTIVE'}';
    final (headline, body) = switch (state) {
      'REDACTED' => (
        'Details removed',
        'This customer asked for their details to be deleted${row['redacted_at'] == null ? '' : ' on ${growDate(row['redacted_at'])}'}. Their past orders stay in your totals without their name.',
      ),
      'RESTRICTED' => (
        'Limited use',
        'This customer limited how their details are used. You can serve their orders, but not market to them.',
      ),
      _ => (
        'No limits',
        'You can see their details and include them in campaigns, as long as they allow marketing.',
      ),
    };
    final areas = [
      for (final d in row['covered_domains'] as List? ?? const [])
        crmPrivacyArea(d),
    ];
    return [
      GrowTitle(
        'Privacy',
        subtitle: 'How ${widget.who ?? 'this customer'}’s details can be used.',
      ),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        margin: const EdgeInsets.only(bottom: 24),
        decoration: st.box(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              headline,
              style: st.t(
                20,
                w: FontWeight.w700,
                c: state == 'ACTIVE' ? st.ink : st.amber,
              ),
            ),
            const SizedBox(height: 6),
            Text(body, style: st.t(15, c: st.muted).copyWith(height: 1.45)),
          ],
        ),
      ),
      GrowFacts([
        (
          'Marketing',
          row['marketing_suppressed'] == true
              ? 'Turned off by customer'
              : 'Up to the customer',
        ),
        ('Details', row['redacted'] == true ? 'Removed' : 'Kept'),
      ]),
      if (areas.isNotEmpty) ...[
        const GrowSectionTitle('This applies to'),
        GrowTags(areas),
      ],
      if (row['integration_available'] == false) ...[
        const SizedBox(height: 20),
        const GrowNotice(
          'We can’t check for new privacy requests right now.',
          tone: GrowTone.attention,
        ),
      ],
    ];
  }

  Widget _scoreBars(String label, int? score) {
    final st = SettingsStyle(context);
    final v = (score ?? 0).clamp(0, 5);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: st.t(14, c: st.muted)),
          ),
          Expanded(
            child: Row(
              children: [
                for (var i = 0; i < 5; i++)
                  Expanded(
                    child: Container(
                      height: 8,
                      margin: EdgeInsets.only(right: i == 4 ? 0 : 4),
                      decoration: BoxDecoration(
                        color: i < v ? st.teal : st.line,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> insightPage(JsonObject row) {
    final st = SettingsStyle(context);
    final rfm = jsonObject(row['rfm'] ?? {});
    final churn = jsonObject(row['churn'] ?? {});
    List<String> reasons(JsonObject s) => [
      for (final code in s['reason_codes'] as List? ?? const [])
        ?crmInsightReason(code),
    ];
    Widget card(String title, List<Widget> children) => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      margin: const EdgeInsets.only(bottom: 20),
      decoration: st.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: st.t(17, w: FontWeight.w700)),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
    Widget waiting(JsonObject s) => Text(
      reasons(s).firstOrNull ?? 'Not enough orders yet to work this out.',
      style: st.t(15, c: st.muted),
    );
    final band = '${churn['risk_band'] ?? ''}';
    final updated = [rfm['computed_at'], churn['computed_at']]
        .where((d) => d != null)
        .map(growTime)
        .whereType<DateTime>()
        .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    return [
      GrowTitle(
        'Insights',
        subtitle:
            'What ${widget.who ?? 'their'}${widget.who == null ? '' : '’s'} ordering pattern tells you.',
      ),
      card('How much they value you', [
        if (row['rfm_state'] == 'CURRENT' || row['rfm_state'] == 'STALE') ...[
          _scoreBars('Recent orders', rfm['recency_score'] as int?),
          _scoreBars('How often', rfm['frequency_score'] as int?),
          _scoreBars('How much', rfm['monetary_score'] as int?),
          if (reasons(rfm).isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              reasons(rfm).join(' · '),
              style: st.t(14, c: st.muted).copyWith(height: 1.4),
            ),
          ],
        ] else
          waiting(rfm),
      ]),
      card('Chance they stop ordering', [
        if (row['churn_state'] == 'CURRENT' ||
            row['churn_state'] == 'STALE') ...[
          Text(
            switch (band) {
              'HIGH' => 'High',
              'MEDIUM' => 'Medium',
              _ => 'Low',
            },
            style: st.t(
              28,
              w: FontWeight.w700,
              c: band == 'HIGH'
                  ? st.red
                  : band == 'MEDIUM'
                  ? st.amber
                  : st.teal,
            ),
          ),
          const SizedBox(height: 6),
          Text(switch (band) {
            'HIGH' =>
              'A personal message or small offer could bring them back.',
            'MEDIUM' => 'Worth a friendly nudge soon.',
            _ => 'They’re ordering as usual.',
          }, style: st.t(15).copyWith(height: 1.4)),
          if (reasons(churn).isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              reasons(churn).join(' · '),
              style: st.t(14, c: st.muted).copyWith(height: 1.4),
            ),
          ],
        ] else
          waiting(churn),
      ]),
      if (updated != null)
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            'Updated ${growAgo(updated).toLowerCase()}',
            style: st.t(13, c: st.muted),
          ),
        ),
    ];
  }

  List<Widget> programPage(JsonObject row) {
    final st = SettingsStyle(context);
    final status = '${row['status'] ?? 'DISABLED'}';
    final on = status == 'ACTIVE';
    final one = '${row['points_name_singular'] ?? 'point'}';
    final many = '${row['points_name_plural'] ?? 'points'}';
    void toggle(bool v) => v
        ? setProgram('ACTIVE')
        : confirmSettings(
            context,
            'Pause rewards?',
            'Customers keep the $many they have, but won’t earn new ones until you turn rewards back on.',
          ).then((yes) {
            if (yes && mounted) setProgram('PAUSED');
          });
    return [
      const GrowTitle(
        'Loyalty rewards',
        subtitle:
            'Customers earn points when they order and spend them with you next time.',
      ),
      Container(
        margin: const EdgeInsets.only(bottom: 28),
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
                    on
                        ? 'Rewards are on'
                        : status == 'PAUSED'
                        ? 'Rewards are paused'
                        : 'Rewards are off',
                    style: st.t(17, w: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    on
                        ? 'Customers are collecting $many.'
                        : status == 'PAUSED'
                        ? 'Customers keep their $many but don’t earn new ones.'
                        : 'Turn on to start rewarding repeat customers.',
                    style: st.t(14, c: on ? st.ink : st.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch.adaptive(value: on, onChanged: c.writable ? toggle : null),
          ],
        ),
      ),
      SettingsGroup(
        title: 'How it works',
        children: [
          SettingsRow(
            'Points are called',
            trailing: one == 'point' ? 'Points' : '$one / $many',
          ),
          SettingsRow(
            'Points expire',
            trailing:
                row['expiry_policy'] == 'FIXED_DAYS' &&
                    row['expiry_days'] != null
                ? 'After ${row['expiry_days']} days'
                : 'Never',
          ),
          SettingsRow(
            'Fewest to spend',
            trailing: growNumber(row['minimum_redemption_points'] ?? 0),
          ),
          SettingsRow(
            'Spent in steps of',
            trailing: growNumber(row['redemption_increment_points'] ?? 1),
          ),
          SettingsRow(
            'Most staff can add',
            trailing: growNumber(row['manual_adjustment_limit'] ?? 0),
          ),
          SettingsRow(
            'Change these',
            onTap: c.writable && !preparing ? () => edit() : null,
          ),
        ],
      ),
      SettingsGroup(
        title: 'Your best customers',
        children: [
          SettingsRow(
            'Reward levels',
            subtitle: 'Silver, Gold and more as they collect points',
            onTap: () => open(CrmArea.tiers),
          ),
        ],
      ),
    ];
  }

  List<Widget> tiersPage(JsonObject row) {
    final st = SettingsStyle(context);
    final tiers = c.collection(row['tiers'])
      ..sort(
        (a, b) => ((a['minimum_lifetime_points'] as num?) ?? 0).compareTo(
          (b['minimum_lifetime_points'] as num?) ?? 0,
        ),
      );
    return [
      const GrowTitle(
        'Reward levels',
        subtitle: 'Customers move up as they collect more points over time.',
      ),
      if (tiers.isEmpty)
        GrowEmpty(
          icon: Icons.workspace_premium_outlined,
          title: 'No reward levels yet',
          message:
              'Add levels like Silver and Gold so your best customers feel special.',
          action: 'Add levels',
          onAction: c.writable ? () => edit() : null,
        )
      else ...[
        SettingsGroup(
          children: [
            for (final e in tiers.indexed)
              SettingsRow(
                '${e.$2['display_name']}',
                subtitle:
                    e.$1 == 0 && (e.$2['minimum_lifetime_points'] ?? 0) == 0
                    ? 'Everyone starts here'
                    : 'From ${growNumber(e.$2['minimum_lifetime_points'])} points',
                leading: Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: st.tint,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${e.$1 + 1}',
                    style: st.t(15, w: FontWeight.w700, c: st.teal),
                  ),
                ),
              ),
          ],
        ),
        SettingsAction(
          'Edit levels',
          secondary: true,
          onPressed: c.writable ? () => edit() : null,
        ),
      ],
    ];
  }

  List<Widget> notePage(JsonObject row) {
    final st = SettingsStyle(context);
    return [
      GrowTitle(
        '${row['subject'] ?? crmChoice(row['type'])}',
        subtitle: [
          crmChoice(row['type']),
          if (row['direction'] != null && row['direction'] != 'NOT_APPLICABLE')
            crmChoice(row['direction']),
          growWhen(row['occurred_at']),
        ].where((s) => s.isNotEmpty).join(' · '),
      ),
      if (row['outcome'] == 'FOLLOW_UP_REQUIRED')
        GrowNotice(
          'This needs a follow-up.',
          tone: GrowTone.attention,
          action: area == CrmArea.interactions && c.writable
              ? 'Add a follow-up'
              : null,
          onAction: () => open(
            CrmArea.tasks,
            profileId: '${row['customer_profile_ref'] ?? widget.profileId}',
            startNew: true,
          ),
        ),
      if ('${row['note'] ?? ''}'.isNotEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          margin: const EdgeInsets.only(bottom: 24),
          decoration: st.box(),
          child: Text('${row['note']}', style: st.t(15).copyWith(height: 1.55)),
        ),
      GrowFacts([
        ('Outcome', crmChoice(row['outcome'])),
        ('Logged by', person(row['recorded_by_staff_ref'])),
        ('Who can see it', crmChoice(row['visibility'], key: 'visibility')),
        if (row['updated_at'] != null && row['updated_at'] != row['created_at'])
          ('Last changed', growWhen(row['updated_at'])),
      ]),
      if (area == CrmArea.interactions)
        SettingsGroup(
          children: [
            SettingsRow(
              'Note history',
              subtitle: 'Every saved version',
              onTap: () => open(CrmArea.revisions, activityId: widget.id),
            ),
          ],
        ),
      SettingsAction(
        'Correct this note',
        secondary: true,
        busy: preparing,
        onPressed: c.writable ? () => edit(action: 'correct') : null,
      ),
    ];
  }

  List<Widget> taskPage(JsonObject row) {
    final st = SettingsStyle(context);
    final openTask = ['OPEN', 'IN_PROGRESS'].contains(row['status']);
    final (due, tone) = growDue(row['due_at'], open: openTask);
    final (word, _) = crmStatus(row['status'], area);
    return [
      GrowTitle(
        '${row['title'] ?? 'Follow-up'}',
        trailing: GrowTag(word, level: row['status'] == 'IN_PROGRESS' ? 1 : 0),
      ),
      if (openTask && tone != null) GrowNotice(due, tone: tone),
      if ('${row['description'] ?? ''}'.isNotEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          margin: const EdgeInsets.only(bottom: 24),
          decoration: st.box(),
          child: Text(
            '${row['description']}',
            style: st.t(15).copyWith(height: 1.55),
          ),
        ),
      GrowFacts([
        if (tone == null) ('Due', due),
        (
          'Assigned to',
          row['assigned_staff_ref'] == null
              ? 'No one yet'
              : person(row['assigned_staff_ref']),
        ),
        ('Priority', crmChoice(row['priority'])),
        ('Created by', person(row['created_by_staff_ref'])),
        if (row['completed_at'] != null)
          ('Done', growWhen(row['completed_at'])),
        if (row['cancelled_at'] != null)
          ('Cancelled', growWhen(row['cancelled_at'])),
      ]),
      if (openTask) ...[
        SettingsAction(
          'Mark as done',
          busy: c.busy && activeRoute == '$detail/complete',
          onPressed: c.writable ? () => transition('complete') : null,
        ),
        const SizedBox(height: 12),
        if (row['status'] == 'OPEN') ...[
          SettingsAction(
            'Start working on it',
            secondary: true,
            busy: c.busy && activeRoute == '$detail/start',
            onPressed: c.writable ? () => transition('start') : null,
          ),
          const SizedBox(height: 24),
        ] else
          const SizedBox(height: 12),
        SettingsGroup(
          children: [
            SettingsRow(
              'Hand to someone else',
              onTap: c.writable ? () => edit(action: 'reassign') : null,
            ),
            SettingsRow(
              'Edit details',
              onTap: c.writable ? () => edit() : null,
            ),
            if (area == CrmArea.tasks)
              SettingsRow(
                'History',
                onTap: () => open(CrmArea.history, activityId: widget.id),
              ),
          ],
        ),
        SettingsGroup(
          children: [
            SettingsRow(
              'Cancel follow-up',
              danger: true,
              onTap: c.writable ? () => transition('cancel') : null,
            ),
          ],
        ),
      ] else if (area == CrmArea.tasks)
        SettingsGroup(
          children: [
            SettingsRow(
              'History',
              onTap: () => open(CrmArea.history, activityId: widget.id),
            ),
          ],
        ),
    ];
  }

  List<Widget> tagPage(JsonObject row) {
    final active = row['status'] != 'ARCHIVED';
    return [
      GrowTitle(
        '${row['name'] ?? 'Label'}',
        subtitle: '${row['description'] ?? ''}'.isEmpty
            ? null
            : '${row['description']}',
        trailing: active ? null : const GrowTag('Archived'),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats([
          (growNumber(row['member_count'] ?? 0), 'Customers'),
          (
            row['scope_type'] == 'BRANCH' ? 'One' : 'All',
            row['scope_type'] == 'BRANCH' ? 'Branch' : 'Branches',
          ),
        ]),
      ),
      if (active) ...[
        SettingsAction(
          'Add customers',
          busy: preparing,
          onPressed: c.writable ? () => bulk('assign') : null,
        ),
        const SizedBox(height: 12),
        SettingsAction(
          'Remove customers',
          secondary: true,
          onPressed: c.writable ? () => bulk('remove') : null,
        ),
        const SizedBox(height: 24),
        SettingsGroup(
          children: [
            SettingsRow(
              'Edit name or description',
              onTap: c.writable ? () => edit() : null,
            ),
          ],
        ),
        archiveRow(row, label: 'Archive label'),
      ],
    ];
  }

  List<Widget> segmentPage(JsonObject row) {
    final st = SettingsStyle(context);
    final active = row['status'] != 'ARCHIVED';
    final dynamic_ = row['segment_type'] == 'DYNAMIC';
    final busy = ['QUEUED', 'RUNNING'].contains(row['evaluation_status']);
    return [
      GrowTitle(
        '${row['name'] ?? 'Group'}',
        subtitle: '${row['description'] ?? ''}'.isEmpty
            ? null
            : '${row['description']}',
        trailing: row['status'] == 'DRAFT'
            ? const GrowTag('Not live yet')
            : active
            ? null
            : const GrowTag('Archived'),
      ),
      if (row['status'] == 'DRAFT')
        GrowNotice(
          'This group isn’t live yet, so you can’t use it in campaigns.',
          tone: GrowTone.attention,
          action: c.writable ? 'Make it live' : null,
          onAction: () => transition('activate', confirm: 'Make it live'),
        ),
      if (row['last_evaluation_error_code'] != null)
        const GrowNotice(
          'The last update didn’t finish. Try updating the members again.',
          tone: GrowTone.danger,
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats(
          [
            (growNumber(row['member_count'] ?? 0), 'Customers'),
            (dynamic_ ? 'Automatic' : 'By hand', 'How they join'),
          ],
          footer: busy
              ? 'Updating members…'
              : row['last_evaluated_at'] != null
              ? 'Members updated ${growAgo(row['last_evaluated_at']).toLowerCase()}'
              : null,
        ),
      ),
      if (dynamic_ && '${row['rule_explanation'] ?? ''}'.isNotEmpty) ...[
        const GrowSectionTitle('Who’s in it'),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          margin: const EdgeInsets.only(bottom: 24),
          decoration: st.box(),
          child: Text(
            '${row['rule_explanation']}',
            style: st.t(15).copyWith(height: 1.5),
          ),
        ),
      ],
      SettingsGroup(
        children: [
          SettingsRow(
            'See who’s in it',
            trailing: growNumber(row['member_count'] ?? 0),
            onTap: () => open(CrmArea.members, segmentId: widget.id),
          ),
        ],
      ),
      if (active) ...[
        if (!dynamic_) ...[
          SettingsAction(
            'Add customers',
            busy: preparing,
            onPressed: c.writable ? () => bulk('add') : null,
          ),
          const SizedBox(height: 12),
          SettingsAction(
            'Remove customers',
            secondary: true,
            onPressed: c.writable ? () => bulk('remove') : null,
          ),
          const SizedBox(height: 24),
        ],
        SettingsGroup(
          children: [
            if (dynamic_) ...[
              SettingsRow(
                'Change the rules',
                onTap: c.writable
                    ? () async {
                        final rule = await buildRule('${row['scope_type']}');
                        if (rule == null || !mounted) return;
                        if (await previewRule({
                              'type': row['scope_type'],
                              if (row['branch_ref'] != null)
                                'branch_ref': row['branch_ref'],
                            }, rule) &&
                            mounted) {
                          await change('PATCH', detail, {
                            'rule': rule,
                            'expected_version': row['version'],
                            'change_reason': 'Vendor updated the group rules.',
                          }, done: 'Rules updated');
                        }
                      }
                    : null,
              ),
              SettingsRow(
                'Update members now',
                subtitle: busy ? 'Already updating' : null,
                onTap: c.writable && !busy
                    ? () => change(
                        'POST',
                        '$detail/materialize',
                        {},
                        done: 'Updating members',
                      )
                    : null,
              ),
              SettingsRow(
                'Leave someone out',
                onTap: c.writable ? () => bulk('add') : null,
              ),
            ],
            SettingsRow(
              'Edit name or description',
              onTap: c.writable ? () => edit() : null,
            ),
          ],
        ),
        archiveRow(row, label: 'Archive group'),
      ],
    ];
  }

  List<Widget> corporatePage(JsonObject row) {
    final summary = jsonObject(c.record?['summary'] ?? {});
    final money = jsonObject(summary['commercial'] ?? {});
    final recent = c.collection(c.record?['recent_interactions']);
    final name = crmRecordTitle(area, row);
    final (word, level) = crmStatus(row['status'], area);
    final st = SettingsStyle(context);
    final status = '${row['status']}';
    final overdue = summary['overdue_task_count'] as num? ?? 0;
    void child(CrmArea a) => open(a, corporateId: widget.id, who: name);
    return [
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 22),
        child: Row(
          children: [
            GrowAvatar(name, size: 64),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: st
                        .t(24, w: FontWeight.w700)
                        .copyWith(letterSpacing: -.3),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      crmChoice(row['organization_type']),
                      if (row['account_manager_staff_ref'] != null)
                        'Managed by ${person(row['account_manager_staff_ref'])}',
                    ].join(' · '),
                    style: st.t(14, c: st.muted),
                  ),
                ],
              ),
            ),
            if (level > 0) GrowTag(word, level: level),
          ],
        ),
      ),
      if (overdue > 0)
        GrowNotice(
          '${growCount(overdue, 'follow-up')} overdue.',
          tone: GrowTone.danger,
          action: 'See follow-ups',
          onAction: () => child(CrmArea.corporateTasks),
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats([
          if (money['net_spend_minor'] is num ||
              money['gross_spend_minor'] is num)
            (
              growMoney(
                money['net_spend_minor'] ?? money['gross_spend_minor'],
                money['currency'],
              ),
              'Spent',
            ),
          if (money['completed_order_count'] is num)
            (growNumber(money['completed_order_count']), 'Orders'),
          (growNumber(summary['contact_count'] ?? 0), 'Contacts'),
          if (money['completed_order_count'] is! num)
            (growNumber(summary['open_task_count'] ?? 0), 'Follow-ups'),
        ]),
      ),
      SettingsGroup(
        title: 'Their account',
        children: [
          SettingsRow(
            'Contacts',
            icon: Icons.person_outline_rounded,
            trailing: growNumber(summary['contact_count'] ?? 0),
            onTap: () => child(CrmArea.contacts),
          ),
          SettingsRow(
            'Locations',
            icon: Icons.location_on_outlined,
            trailing: growNumber(summary['location_count'] ?? 0),
            onTap: () => child(CrmArea.locations),
          ),
          SettingsRow(
            'Cost centres',
            icon: Icons.account_tree_outlined,
            trailing: growNumber(summary['cost_center_count'] ?? 0),
            onTap: () => child(CrmArea.costCenters),
          ),
          SettingsRow(
            'Memberships',
            icon: Icons.badge_outlined,
            trailing: growNumber(summary['membership_count'] ?? 0),
            onTap: () => child(CrmArea.memberships),
          ),
        ],
      ),
      SettingsGroup(
        title: 'Working with them',
        children: [
          SettingsRow(
            'Follow-ups',
            icon: Icons.task_alt_rounded,
            trailing: growNumber(summary['open_task_count'] ?? 0),
            onTap: () => child(CrmArea.corporateTasks),
          ),
          SettingsRow(
            'Contact notes',
            icon: Icons.forum_outlined,
            subtitle: recent.isEmpty
                ? null
                : 'Last: ${recent.first['subject'] ?? crmChoice(recent.first['type'])}',
            onTap: () => child(CrmArea.corporateInteractions),
          ),
          SettingsRow(
            'Branches that serve them',
            icon: Icons.storefront_outlined,
            trailing: row['scope_mode'] == 'BRANCH_SET'
                ? growCount(
                    (row['branch_refs'] as List? ?? const []).length,
                    'branch',
                    'branches',
                  )
                : 'All',
            onTap: c.writable ? editBranchScope : null,
          ),
        ],
      ),
      GrowFacts(title: 'Details', [
        ('Customer code', '${row['corporate_customer_code'] ?? ''}'),
        if (row['relationship_started_at'] != null)
          ('Customer since', growDate(row['relationship_started_at'])),
        ('Your reference', '${row['external_organization_ref'] ?? ''}'),
      ]),
      if (status != 'ARCHIVED')
        SettingsAction(
          'Edit details',
          secondary: true,
          busy: preparing,
          onPressed: c.writable ? () => edit() : null,
        ),
      const SizedBox(height: 24),
      SettingsGroup(
        children: [
          if (['PROSPECT', 'ON_HOLD', 'INACTIVE'].contains(status))
            SettingsRow(
              'Make active',
              onTap: c.writable
                  ? () => transition('activate', confirm: 'Make active')
                  : null,
            ),
          if (status == 'ACTIVE')
            SettingsRow(
              'Put on hold',
              subtitle: 'Pause the account for now',
              onTap: c.writable
                  ? () => transition('hold', confirm: 'Put on hold')
                  : null,
            ),
          if (['ACTIVE', 'ON_HOLD'].contains(status))
            SettingsRow(
              'Mark as inactive',
              onTap: c.writable ? () => transition('deactivate') : null,
            ),
          if (status != 'ARCHIVED')
            SettingsRow(
              'Archive business customer',
              danger: true,
              onTap: c.writable ? () => transition('archive') : null,
            ),
        ],
      ),
    ];
  }

  List<Widget> contactPage(JsonObject row) {
    final st = SettingsStyle(context);
    final name = '${row['display_label'] ?? 'Contact'}';
    final active = row['status'] != 'ARCHIVED';
    return [
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 22),
        child: Column(
          children: [
            GrowAvatar(name, size: 72),
            const SizedBox(height: 12),
            Text(name, style: st.t(22, w: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              [
                crmChoice(row['relationship_role']),
                if (widget.who != null) widget.who!,
              ].join(' · '),
              style: st.t(14, c: st.muted),
            ),
            if (row['is_primary_contact'] == true) ...[
              const SizedBox(height: 10),
              const GrowTag('Main contact', level: 0),
            ],
          ],
        ),
      ),
      if (row['privacy_suppressed'] == true)
        const GrowNotice(
          'This person asked for privacy, so their details are hidden.',
          tone: GrowTone.attention,
        ),
      GrowFacts([
        ('Added', growDate(row['created_at'])),
        if (!active) ('Archived', growDate(row['archived_at'])),
      ]),
      if (active && row['actionable'] != false) ...[
        if (row['customer_profile_ref'] != null)
          SettingsGroup(
            children: [
              SettingsRow(
                'Open their customer page',
                onTap: () => open(
                  CrmArea.customers,
                  id: '${row['customer_profile_ref']}',
                  who: name,
                ),
              ),
            ],
          ),
        SettingsAction(
          'Edit details',
          secondary: true,
          busy: preparing,
          onPressed: c.writable ? () => edit() : null,
        ),
        const SizedBox(height: 24),
        archiveRow(row, label: 'Archive contact'),
      ],
    ];
  }

  List<Widget> locationPage(JsonObject row) {
    final active = row['status'] != 'ARCHIVED';
    final address = [
      row['address_line1'] ?? row['address_line'],
      row['address_line2'],
      [row['city'], row['state_region']].where((x) => x != null).join(', '),
      row['postal_code'],
    ].where((x) => x != null && '$x'.trim().isNotEmpty).join('\n');
    return [
      GrowTitle(
        '${row['name'] ?? 'Location'}',
        subtitle: [
          crmChoice(row['location_type']),
          if (widget.who != null) widget.who!,
        ].join(' · '),
        trailing: active ? null : const GrowTag('Archived'),
      ),
      GrowFacts([
        if (address.isNotEmpty) ('Address', address),
        ('Short code', '${row['location_code'] ?? ''}'),
        ('Your reference', '${row['external_location_ref'] ?? ''}'),
      ]),
      if (active) ...[
        SettingsAction(
          'Edit details',
          secondary: true,
          busy: preparing,
          onPressed: c.writable ? () => edit() : null,
        ),
        const SizedBox(height: 24),
        archiveRow(row, label: 'Archive location'),
      ],
    ];
  }

  List<Widget> costCentrePage(JsonObject row) {
    final active = row['status'] != 'ARCHIVED';
    return [
      GrowTitle(
        '${row['name'] ?? 'Cost centre'}',
        subtitle: widget.who,
        trailing: active ? null : const GrowTag('Archived'),
      ),
      GrowFacts([
        ('Code', '${row['code'] ?? ''}'),
        ('Your reference', '${row['external_reference'] ?? ''}'),
        ('Added', growDate(row['created_at'])),
      ]),
      if (active) ...[
        SettingsAction(
          'Edit details',
          secondary: true,
          busy: preparing,
          onPressed: c.writable ? () => edit() : null,
        ),
        const SizedBox(height: 24),
        archiveRow(row, label: 'Archive cost centre'),
      ],
    ];
  }

  List<Widget> membershipPage(JsonObject row) {
    final active = row['status'] != 'ARCHIVED';
    final who = names['${row['contact_ref']}'] ?? 'Contact';
    return [
      GrowTitle(
        who,
        subtitle: crmChoice(row['membership_role']),
        trailing: active ? null : const GrowTag('Archived'),
      ),
      GrowFacts([
        ('Location', names['${row['location_ref']}'] ?? ''),
        ('Cost centre', names['${row['cost_center_ref']}'] ?? ''),
        ('Added', growDate(row['created_at'])),
      ]),
      if (active) ...[
        SettingsAction(
          'Edit details',
          secondary: true,
          busy: preparing,
          onPressed: c.writable ? () => edit() : null,
        ),
        const SizedBox(height: 24),
        archiveRow(row, label: 'Archive membership'),
      ],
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
              if (saved != null) await load();
            },
          ),
        if (c.error != null && c.pending == null)
          GrowNotice(
            c.error!,
            tone: GrowTone.danger,
            action: c.loading || c.busy ? null : 'Try again',
            onAction: load,
          ),
        if (c.loading && c.rows.isEmpty && c.record == null)
          PremiumSkeleton(detail: isDetail)
        else if (!c.stale || c.rows.isNotEmpty || c.record != null)
          ...(isDetail ? detailPage() : listPage()),
      ],
    ),
  );
}
