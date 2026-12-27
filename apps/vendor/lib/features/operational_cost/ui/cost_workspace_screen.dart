import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../production/ui/production_form_screen.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/cost_workspace_controller.dart';

const policiesPath = '/api/v1/vendor/cost/policies';
const batchCostPath = '/api/v1/vendor/production-cost/batches/{batchId}';
const costStrategies = {
  'LATEST_ACCEPTED_PURCHASE_COST': 'Last price you paid',
  'WEIGHTED_AVERAGE_PURCHASE_COST': 'Average of recent prices',
  'MANUAL_CONFIGURED_COST': 'A price you set',
};

class CostWorkspaceScreen extends StatefulWidget {
  const CostWorkspaceScreen({
    super.key,
    required this.runtime,
    this.view = 'hub',
    this.id,
    this.snapshot,
  });
  final VendorRuntime runtime;
  final String view;
  final String? id;
  final JsonObject? snapshot;
  @override
  State<CostWorkspaceScreen> createState() => _CostWorkspaceScreenState();
}

class _CostWorkspaceScreenState extends State<CostWorkspaceScreen> {
  String get path => switch (widget.view) {
    'policies' => widget.id == null ? policiesPath : '$policiesPath/{policyId}',
    'batch' => batchCostPath,
    'variance' => '$batchCostPath/variance',
    'components' => '/api/v1/vendor/cost/snapshots/{snapshotId}/components',
    'insights' => '/api/v1/vendor/cost/highest-cost-subjects',
    _ => '/api/v1/vendor/production-cost/history',
  };
  String get title => switch (widget.view) {
    'policies' => widget.id == null ? 'Cost policies' : 'Material cost policy',
    'batch' => 'Batch costs',
    'variance' => 'Cost variance',
    'components' => 'Cost breakdown',
    'insights' => 'Highest-cost materials',
    'history' => 'Cost history',
    _ => 'Production costs',
  };
  Map<String, String> get params => {
    if (widget.id != null)
      switch (widget.view) {
        'policies' => 'policyId',
        'components' => 'snapshotId',
        _ => 'batchId',
      }: widget.id!,
  };
  late final c = CostWorkspaceController(
    widget.runtime,
    path,
    parameters: params,
    wrapper: switch (widget.view) {
      'policies' => widget.id == null ? 'policies' : null,
      'components' => 'components',
      'insights' => 'subjects',
      'history' => 'snapshots',
      _ => null,
    },
    allowMissing: widget.view == 'batch',
  );
  final names = <String, String>{};
  bool preparing = false;
  int offset = 0;
  String? activeRoute;
  @override
  void initState() {
    super.initState();
    if (widget.view != 'hub') load();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> load({bool more = false}) async {
    if (widget.view == 'hub') return;
    if (!more) offset = 0;
    c.readQuery = {
      if (['history', 'policies'].contains(widget.view) &&
          widget.id == null) ...{
        'limit': '50',
        'offset': '$offset',
      },
    };
    await c.load(append: more);
    if (!mounted) return;
    try {
      for (final kind in ['ingredients', 'packaging-materials']) {
        final result = await widget.runtime.backend.productionMasterApi.request(
          'GET',
          '/api/v1/vendor/$kind',
          query: {'limit': '200'},
        );
        for (final r in c.collection(result.data)) {
          c.validate(r);
          names['${r['id']}'] = '${r['name']}';
        }
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> open(String view, {String? id, JsonObject? snapshot}) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        CostWorkspaceScreen(
          runtime: widget.runtime,
          view: view,
          id: id,
          snapshot: snapshot,
        ),
      ),
    );
    if (mounted && widget.view != 'hub') await load();
  }

  Future<void> change(
    String method,
    String route,
    JsonObject body, {
    int? version,
  }) async {
    setState(() => activeRoute = route);
    final result = await c.save(
      method: method,
      route: route,
      body: body,
      params: params,
      headerVersion: version,
    );
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: result == null ? 'Couldn’t save' : 'Saved',
      message: result == null ? c.error ?? 'Please try again.' : '',
      success: result != null,
      warning: result == null && c.pending != null,
    );
    if (result != null) await load();
  }

  Future<void> editPolicy() async {
    if (preparing || !c.writable) return;
    setState(() => preparing = true);
    try {
      final r = c.record;
      final edit = r != null;
      JsonObject scope = {
        'branch_id': r?['branch_id'] ?? '',
        'subject_type': r?['subject_type'] ?? 'INGREDIENT',
      };
      JsonObject? material;
      if (!edit) {
        final discovery = SettingsController(
          widget.runtime.backend,
          SettingsKind.branches,
        );
        final branches = await discovery.all(
          '${SettingsController.business}/branches',
          discovery.scope,
        );
        discovery.dispose();
        if (!mounted) return;
        final selected = await productionForm(
          context,
          'New cost rule',
          [
            PurchaseField(
              'branch_id',
              'Where it applies',
              kind: 'select',
              required: true,
              options: {
                'BUSINESS': 'All branches',
                for (final b in branches)
                  '${b['id']}': '${b['display_name'] ?? b['name'] ?? 'Branch'}',
              },
              initial: 'BUSINESS',
            ),
            const PurchaseField(
              'subject_type',
              'For',
              kind: 'select',
              required: true,
              options: {
                'INGREDIENT': 'An ingredient',
                'PACKAGING': 'Packaging',
              },
              initial: 'INGREDIENT',
            ),
          ],
          subtitle: 'Choose how one item is priced when we work out costs.',
          submitLabel: 'Next',
        );
        if (selected == null) return;
        scope = selected;
        if (scope['branch_id'] == 'BUSINESS') scope['branch_id'] = '';
        final kind = scope['subject_type'] == 'INGREDIENT'
            ? 'ingredients'
            : 'packaging-materials';
        final response = await widget.runtime.backend.productionMasterApi
            .request(
              'GET',
              '/api/v1/vendor/$kind',
              query: {'limit': '200', 'status': 'ACTIVE'},
            );
        final materials = c.collection(response.data);
        for (final row in materials) {
          c.validate(row);
        }
        if (!mounted) return;
        if (materials.isEmpty) {
          await settingsFeedback(
            context,
            title: 'Nothing to price yet',
            message:
                'Add ingredients or packaging in Ingredients & supplies first.',
            warning: true,
          );
          return;
        }
        final picked = await growPick(context, 'Which item', {
          for (final m in materials) '${m['id']}': '${m['name']}',
        });
        if (picked == null || picked.isEmpty) return;
        scope['subject_ref'] = picked;
        material = materials.firstWhere((m) => m['id'] == picked);
      } else {
        scope['subject_ref'] = r['subject_ref'];
      }
      if (!mounted) return;
      final method = await growPick(
        context,
        'How should it be priced?',
        costStrategies,
        selected: '${r?['strategy'] ?? 'LATEST_ACCEPTED_PURCHASE_COST'}',
      );
      if (method == null || method.isEmpty || !mounted) return;
      final strategy = {'strategy': method};
      final manual = method == 'MANUAL_CONFIGURED_COST';
      final weighted = method == 'WEIGHTED_AVERAGE_PURCHASE_COST';
      final body = await purchaseForm(
        context,
        costStrategies[method]!,
        [
          if (weighted)
            PurchaseField(
              'weighted_average_receipt_limit',
              'Average of the last how many deliveries',
              kind: 'number',
              required: true,
              max: 200,
              initial: r?['weighted_average_receipt_limit'] ?? 10,
            ),
          if (manual) ...[
            PurchaseField(
              'manual_unit_cost_minor',
              'Price',
              kind: 'money',
              required: true,
              initial:
                  r?['manual_unit_cost_minor'] ??
                  (widget.runtime.mode == VendorDataMode.mock ? 180 : null),
            ),
            PurchaseField(
              'manual_unit_code',
              'Per',
              required: true,
              initial: r?['manual_unit_code'] ?? material?['default_unit_code'],
              hint: 'E.g. kg, litre, piece.',
            ),
            PurchaseField(
              'manual_cost_reason',
              'Why this price',
              kind: 'notes',
              initial: r?['manual_cost_reason'] ?? '',
            ),
          ],
          const PurchaseField('reason', 'Note for your team', kind: 'notes'),
        ],
        subtitle: switch (method) {
          'LATEST_ACCEPTED_PURCHASE_COST' =>
            'We use the price from your latest accepted delivery.',
          'WEIGHTED_AVERAGE_PURCHASE_COST' =>
            'We average the prices from your recent deliveries.',
          _ => 'We always use the price you enter here.',
        },
        submitLabel: 'Save rule',
      );
      if (body != null) body['currency'] = r?['currency'] ?? 'NGN';
      if (body == null || !mounted) return;
      body['currency'] = '${body['currency']}'.trim().toUpperCase();
      body.addAll({
        ...scope,
        ...strategy,
        'weighted_average_receipt_limit':
            body['weighted_average_receipt_limit'] ?? 10,
        'manual_unit_cost_minor': body['manual_unit_cost_minor'],
        'manual_unit_code': body['manual_unit_code'] ?? '',
        'manual_cost_reason': body['manual_cost_reason'] ?? '',
      });
      await change(
        edit ? 'PUT' : 'POST',
        edit ? '$policiesPath/{policyId}' : policiesPath,
        body,
        version: edit ? r['version'] as int : null,
      );
    } catch (_) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Couldn’t load what this needs',
          message: 'Pull down to refresh and try again. Nothing was saved.',
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> pickBatch() async {
    if (preparing) return;
    setState(() => preparing = true);
    try {
      final result = await widget.runtime.backend.productionBatchesApi.request(
        'GET',
        '/api/v1/vendor/production-batches',
        query: {'limit': '100'},
      );
      final rows = c.collection(result.data);
      for (final row in rows) {
        c.validate(row);
      }
      if (!mounted) return;
      if (rows.isEmpty) {
        await settingsFeedback(
          context,
          title: 'No batches yet',
          message: 'Plan a batch in Bulk food preparation to see its cost.',
          warning: true,
        );
        return;
      }
      final picked = await growPick(context, 'Which batch', {
        for (final (i, b) in rows.indexed)
          '${b['id']}':
              '${b['name'] ?? b['batch_number'] ?? 'Batch ${rows.length - i}'} · ${growDate(b['planned_for'] ?? b['created_at'])} · ${dashboardLabel(b['status'])}',
      });
      if (picked != null && picked.isNotEmpty && mounted) {
        await open('batch', id: picked);
      }
    } catch (_) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Couldn’t load your batches',
          message: 'Check your connection, then try again.',
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  String money(Object? v, Object? cur) =>
      v == null ? '–' : growMoney(v, cur ?? 'NGN');

  String qty(Object? n, Object? d, [Object? unit]) {
    final a = n is num ? n : 0;
    final b = d is num && d != 0 ? d : 1;
    final v = a / b;
    final t = v == v.roundToDouble()
        ? growNumber(v)
        : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
    return '$t ${'${unit ?? ''}'.toLowerCase()}'.trim();
  }

  Widget snapshot(JsonObject r, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GrowSectionTitle(title),
        if (r['completeness'] != 'COMPLETE')
          const GrowNotice(
            'Some items have no price yet, so the real cost is higher.',
            tone: GrowTone.attention,
          ),
        GrowStats(
          [
            (money(r['total_cost_minor'], r['currency']), 'Total'),
            if (r['cost_per_unit_minor'] != null)
              (money(r['cost_per_unit_minor'], r['currency']), 'Each'),
          ],
          footer: r['calculated_at'] == null
              ? null
              : 'Worked out ${growWhen(r['calculated_at']).toLowerCase()}',
        ),
        const SizedBox(height: 16),
        SettingsGroup(
          children: [
            SettingsRow(
              'Ingredients',
              trailing: money(r['ingredient_cost_minor'], r['currency']),
            ),
            SettingsRow(
              'Packaging',
              trailing: money(r['packaging_cost_minor'], r['currency']),
            ),
            SettingsRow(
              'Waste',
              trailing: money(r['waste_cost_minor'], r['currency']),
            ),
            if (r['id'] != null && r['id'] != '')
              SettingsRow(
                'Item by item',
                onTap: () => open('components', id: '${r['id']}', snapshot: r),
              ),
          ],
        ),
      ],
    ),
  );

  List<Widget> contents() {
    if (widget.view == 'hub') {
      return [
        const GrowTitle(
          'Preparation costs',
          subtitle: 'What your dishes and batches cost to make.',
        ),
        SettingsGroup(
          children: [
            SettingsRow(
              'Cost of a batch',
              icon: Icons.calculate_outlined,
              subtitle: 'Planned vs what it really cost',
              onTap: preparing ? null : pickBatch,
            ),
            SettingsRow(
              'Saved costs',
              icon: Icons.history_rounded,
              subtitle: 'Costs you saved over time',
              onTap: () => open('history'),
            ),
            SettingsRow(
              'Most expensive items',
              icon: Icons.bar_chart_rounded,
              subtitle: 'What costs you the most',
              onTap: () => open('insights'),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Settings',
          children: [
            SettingsRow(
              'How items are priced',
              icon: Icons.tune_rounded,
              subtitle: 'Last price, average or your own',
              onTap: () => open('policies'),
            ),
          ],
        ),
        if (preparing) const PremiumSkeleton(rows: 1),
      ];
    }
    if (widget.view == 'policies' && widget.id != null && c.record != null) {
      final r = c.record!;
      final manual = r['strategy'] == 'MANUAL_CONFIGURED_COST';
      return [
        GrowTitle(
          names[r['subject_ref']] ?? 'Item',
          subtitle: r['subject_type'] == 'INGREDIENT'
              ? 'Ingredient'
              : 'Packaging',
          trailing: r['status'] == 'ACTIVE' ? null : const GrowTag('Archived'),
        ),
        GrowFacts([
          (
            'Priced by',
            costStrategies[r['strategy']] ?? dashboardLabel(r['strategy']),
          ),
          if (manual)
            (
              'Price',
              '${money(r['manual_unit_cost_minor'], r['currency'])} per ${'${r['manual_unit_code'] ?? ''}'.toLowerCase()}',
            ),
          if (r['strategy'] == 'WEIGHTED_AVERAGE_PURCHASE_COST')
            (
              'Averaged over',
              '${r['weighted_average_receipt_limit']} deliveries',
            ),
          (
            'Where',
            r['branch_id'] == null || r['branch_id'] == ''
                ? 'All branches'
                : 'One branch',
          ),
          if (manual && '${r['manual_cost_reason'] ?? ''}'.isNotEmpty)
            ('Why', '${r['manual_cost_reason']}'),
        ]),
        SettingsAction(
          'Change',
          secondary: true,
          busy: preparing,
          onPressed: c.allowed('PUT', '$policiesPath/{policyId}')
              ? editPolicy
              : null,
        ),
        const SizedBox(height: 24),
        if (r['status'] == 'ACTIVE')
          SettingsGroup(
            children: [
              SettingsRow(
                'Archive rule',
                danger: true,
                onTap: c.allowed('POST', '$policiesPath/{policyId}/archive')
                    ? () async {
                        if (!await confirmSettings(
                              context,
                              'Archive this rule?',
                              'New costs will use your default pricing. Saved costs stay the same.',
                              danger: true,
                            ) ||
                            !mounted) {
                          return;
                        }
                        await change(
                          'POST',
                          '$policiesPath/{policyId}/archive',
                          {'reason': 'Archived from the vendor app'},
                          version: r['version'],
                        );
                      }
                    : null,
              ),
            ],
          ),
      ];
    }
    if (widget.view == 'batch') {
      return [
        const GrowTitle(
          'Cost of this batch',
          subtitle:
              'Save the planned cost before cooking and the real cost after.',
        ),
        if (c.record == null ||
            c.record?['expected'] is! Map && c.record?['actual'] is! Map)
          const GrowEmpty(
            icon: Icons.calculate_outlined,
            title: 'No costs saved yet',
            message:
                'Save the planned cost now, then the real cost when it’s cooked.',
          ),
        if (c.record?['expected'] is Map)
          snapshot(jsonObject(c.record!['expected']), 'Planned'),
        if (c.record?['actual'] is Map)
          snapshot(jsonObject(c.record!['actual']), 'Real'),
        for (final (i, action) in ['expected', 'actual'].indexed) ...[
          SettingsAction(
            action == 'expected' ? 'Save planned cost' : 'Save real cost',
            secondary: i > 0,
            busy: c.busy && activeRoute == '$batchCostPath/$action',
            onPressed: c.allowed('POST', '$batchCostPath/$action')
                ? () => change('POST', '$batchCostPath/$action', {})
                : null,
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 12),
        SettingsGroup(
          children: [
            SettingsRow(
              'Compare planned and real',
              onTap: c.stale ? null : () => open('variance', id: widget.id),
            ),
          ],
        ),
      ];
    }
    if (widget.view == 'variance' && c.record != null) {
      final r = c.record!;
      final diff = r['variance_minor'] as num?;
      final st = SettingsStyle(context);
      return [
        const GrowTitle(
          'Planned vs real',
          subtitle: 'Where the batch cost more or less than planned.',
        ),
        if (r['completeness'] != 'COMPLETE')
          const GrowNotice(
            'Save both the planned and real cost to see the full picture.',
            tone: GrowTone.attention,
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: GrowStats([
            (money(r['expected_total_minor'], r['currency']), 'Planned'),
            (money(r['actual_total_minor'], r['currency']), 'Real'),
            (
              diff == null
                  ? '–'
                  : '${diff > 0 ? '+' : ''}${money(diff, r['currency'])}',
              'Difference',
            ),
          ]),
        ),
        if (c.collection(r['components']).isNotEmpty)
          SettingsGroup(
            title: 'Item by item',
            children: [
              for (final line in c.collection(r['components']))
                SettingsRow(
                  names[line['subject_ref']] ?? 'Item',
                  subtitle:
                      'Planned ${qty(line['expected_quantity_numerator'], line['expected_quantity_denominator'])} · used ${qty(line['actual_quantity_numerator'], line['actual_quantity_denominator'])}',
                  trailingWidget: Text(
                    line['variance_minor'] == null
                        ? '–'
                        : '${(line['variance_minor'] as num) > 0 ? '+' : ''}${money(line['variance_minor'], r['currency'])}',
                    style: st.t(
                      14,
                      w: FontWeight.w600,
                      c: (line['variance_minor'] as num? ?? 0) > 0
                          ? st.red
                          : st.teal,
                    ),
                  ),
                ),
            ],
          ),
      ];
    }
    final (title, sub) = switch (widget.view) {
      'policies' => ('How items are priced', 'Rules for pricing single items.'),
      'components' => ('Item by item', 'What each item added to the cost.'),
      'insights' => (
        'Most expensive items',
        'What costs you the most to make with.',
      ),
      _ => ('Saved costs', 'Costs you saved, newest first.'),
    };
    return [
      GrowTitle(title, subtitle: sub),
      if (widget.view == 'policies' && c.rows.isNotEmpty) ...[
        SettingsAction(
          'New pricing rule',
          busy: preparing,
          onPressed: c.allowed('POST', policiesPath) ? editPolicy : null,
        ),
        const SizedBox(height: 20),
      ],
      if (c.rows.isEmpty)
        widget.view == 'policies'
            ? GrowEmpty(
                icon: Icons.tune_rounded,
                title: 'Using the last price you paid',
                message:
                    'Add a rule if you want an item priced by an average, or by a price you set.',
                action: 'Add a pricing rule',
                onAction: c.allowed('POST', policiesPath) ? editPolicy : null,
              )
            : const GrowEmpty(
                icon: Icons.receipt_long_outlined,
                title: 'Nothing saved yet',
                message:
                    'Costs show here once you save them from a recipe or batch.',
              )
      else if (widget.view == 'history')
        for (final r in c.rows)
          snapshot(
            r,
            '${dashboardLabel(r['calculation_type'])} · ${growDate(r['calculated_at'])}',
          )
      else
        SettingsGroup(
          children: [
            for (final r in c.rows)
              switch (widget.view) {
                'policies' => SettingsRow(
                  names[r['subject_ref']] ?? 'Item',
                  subtitle:
                      costStrategies[r['strategy']] ??
                      dashboardLabel(r['strategy']),
                  trailingWidget: r['status'] == 'ACTIVE'
                      ? null
                      : const GrowTag('Archived'),
                  onTap: () => open('policies', id: '${r['id']}'),
                ),
                'components' => SettingsRow(
                  names[r['subject_ref']] ?? 'Item',
                  subtitle: [
                    qty(
                      r['quantity_numerator'],
                      r['quantity_denominator'],
                      r['quantity_unit_code'],
                    ),
                    if (r['unit_cost_minor'] != null)
                      '${money(r['unit_cost_minor'], r['currency'])} each',
                    if (r['incomplete_reason'] != null) 'No price yet',
                  ].join(' · '),
                  trailing: money(r['component_cost_minor'], r['currency']),
                ),
                _ => SettingsRow(
                  names[r['subject_ref']] ?? 'Item',
                  subtitle: 'Used ${growCount(r['observations'] ?? 0, 'time')}',
                  trailing: money(r['total_cost_minor'], r['currency']),
                ),
              },
          ],
        ),
      if (c.hasMore &&
          ['history', 'policies'].contains(widget.view) &&
          widget.id == null)
        SettingsAction(
          'Show more',
          secondary: true,
          onPressed: () {
            offset += 50;
            load(more: true);
          },
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, _) => GrowPage(
      onRefresh: load,
      children: [
        if (c.pending != null)
          GrowNotice(
            'Your last change hasn’t been confirmed yet.',
            tone: GrowTone.attention,
            action: c.busy ? null : 'Try again',
            onAction: () async {
              final result = await c.save();
              if (result != null) await load();
            },
          ),
        if (c.error != null)
          GrowNotice(
            c.error!,
            tone: GrowTone.danger,
            action: c.loading || c.busy ? null : 'Try again',
            onAction: load,
          ),
        if (c.loading)
          const PremiumSkeleton(detail: true)
        else if (widget.view == 'hub' || !c.stale)
          ...contents(),
      ],
    ),
  );
}
