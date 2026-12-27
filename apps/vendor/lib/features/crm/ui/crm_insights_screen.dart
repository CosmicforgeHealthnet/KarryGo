import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/crm_workspace_controller.dart';
import '../state/crm_insights_controller.dart';
import 'crm_design.dart' show crmLabel;
import 'crm_words.dart';

class CrmInsightsScreen extends StatefulWidget {
  const CrmInsightsScreen({
    super.key,
    required this.runtime,
    this.model,
    this.branch,
  });
  final VendorRuntime runtime;
  final String? model, branch;
  @override
  State<CrmInsightsScreen> createState() => _CrmInsightsScreenState();
}

class _CrmInsightsScreenState extends State<CrmInsightsScreen> {
  late final c = CrmInsightsController(widget.runtime, model: widget.model);
  late String? branch = widget.branch ?? widget.runtime.backend.scope.branchId;
  String scopeLabel = 'All branches';
  int branchCount = 0;
  bool selecting = false;
  static const models = {
    'RFM_V1': 'Your best customers',
    'CHURN_V1': 'Who may stop ordering',
  };
  @override
  void initState() {
    super.initState();
    load();
    if (widget.model == null && widget.runtime.backend.scope.branchId == null) {
      countBranches();
    }
  }

  Future<void> countBranches() async {
    final settings = SettingsController(
      widget.runtime.backend,
      SettingsKind.branches,
    );
    try {
      await settings.load();
      if (mounted) setState(() => branchCount = settings.rows.length);
    } catch (_) {
    } finally {
      settings.dispose();
    }
  }

  Future<void> load() async {
    c.readQuery = {'branch_ref': ?branch};
    await c.load();
  }

  Future<void> selectScope() async {
    if (selecting || c.loading || c.busy || c.pending != null) return;
    setState(() => selecting = true);
    final settings = SettingsController(
      widget.runtime.backend,
      SettingsKind.branches,
    );
    try {
      await settings.load();
      while (settings.hasMore && settings.error == null) {
        await settings.load(more: true);
      }
      if (!mounted) return;
      if (settings.error != null) {
        await settingsFeedback(
          context,
          title: 'Couldn’t load your branches',
          message: settings.error!,
          warning: true,
        );
        return;
      }
      final current = widget.runtime.backend.scope.branchId;
      final options = <String, String>{
        if (current == null) 'business': 'All branches',
        for (final row in settings.rows)
          if (current == null || row['id'] == current)
            '${row['id']}': '${row['display_name'] ?? row['name'] ?? 'Branch'}',
      };
      final selected = await growPick(
        context,
        'Show insights for',
        options,
        selected: branch ?? 'business',
      );
      if (selected == null || selected.isEmpty || !mounted) return;
      branch = selected == 'business' ? null : selected;
      scopeLabel = options[selected]!;
      await load();
    } finally {
      settings.dispose();
      if (mounted) setState(() => selecting = false);
    }
  }

  Future<void> rebuild(String model, {bool retry = false}) async {
    if (c.busy || c.loading) return;
    if (!retry) {
      final confirmed = await confirmSettings(
        context,
        'Refresh insights?',
        'We’ll work them out again with your latest orders. You’ll still see the current ones while it runs.',
      );
      if (!confirmed || !mounted) return;
    }
    final result = await c.save(
      method: retry ? null : 'POST',
      route: retry ? null : '$crmBase/intelligence/rebuild',
      body: retry
          ? null
          : {
              'model_key': model,
              'scope_type': branch == null ? 'BUSINESS' : 'BRANCH',
              if (branch != null) 'branch_ref': branch,
            },
    );
    if (!mounted) return;
    if (result != null) {
      await settingsFeedback(
        context,
        title: 'Refreshing insights',
        message: '',
        success: true,
      );
      await load();
    }
  }

  String bucket(Object? key) {
    final k = '$key';
    return switch (k) {
      'LOW' => 'Low risk',
      'MEDIUM' => 'Medium risk',
      'HIGH' => 'High risk',
      'CRITICAL' => 'Very high risk',
      _ when int.tryParse(k) != null => 'Score $k',
      _ => crmInsightReason(k) ?? crmLabel(k),
    };
  }

  Color tone(Object? key) {
    final st = SettingsStyle(context);
    return switch ('$key') {
      'HIGH' || 'CRITICAL' || 'FAILED' => st.red,
      'MEDIUM' || 'STALE' => st.amber,
      _ => st.teal,
    };
  }

  (String, int) status(JsonObject row) => switch ('${row['status']}') {
    'CURRENT' => ('Up to date', 0),
    'QUEUED' || 'RUNNING' => ('Updating', 1),
    'STALE' => ('Needs a refresh', 1),
    'FAILED' => ('Didn’t finish', 2),
    _ => ('Not ready yet', 1),
  };

  String explain(JsonObject row) => switch ('${row['status']}') {
    'NOT_AVAILABLE' => 'Not worked out yet. Tap Refresh insights to start.',
    'QUEUED' ||
    'RUNNING' => 'We’re working this out now. Pull down in a minute to see it.',
    'STALE' => 'New orders came in since. Refresh to include them.',
    'FAILED' => 'The last update didn’t finish. Try again.',
    'CURRENT' =>
      row['available_count'] == 0
          ? 'None of your customers have enough orders yet.'
          : 'Based on orders up to ${growWhen(row['source_as_of']).toLowerCase()}.',
    _ => 'Pull down to check.',
  };

  Widget strip(List<(Object?, String)> items) {
    final st = SettingsStyle(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        color: st.canvas,
        borderRadius: BorderRadius.circular(16),
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) VerticalDivider(width: 1, color: st.line),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      growNumber(items[i].$1 ?? 0),
                      style: st
                          .t(22, w: FontWeight.w700)
                          .copyWith(letterSpacing: -.3),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      items[i].$2,
                      textAlign: TextAlign.center,
                      style: st.t(12, c: st.muted),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget availability(JsonObject row, {bool link = false}) {
    final st = SettingsStyle(context);
    final (word, level) = status(row);
    final model = '${row['model_key']}';
    final canRefresh =
        c.allowed('POST', '$crmBase/intelligence/rebuild') &&
        !['QUEUED', 'RUNNING'].contains(row['status']);
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      clipBehavior: Clip.antiAlias,
      decoration: st.box(),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 16, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          models[model] ?? 'Insights',
                          style: st.t(17, w: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          model == 'CHURN_V1'
                              ? 'Customers whose ordering has slowed down.'
                              : 'Who orders recently, often and the most.',
                          style: st.t(14, c: st.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  GrowTag(word, level: level),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
              child: strip([
                (row['profile_count'], 'Customers'),
                (row['available_count'], 'Worked out'),
                (row['unavailable_count'], 'Too new'),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
              child: Text(
                explain(row),
                style: st.t(13, c: st.muted).copyWith(height: 1.4),
              ),
            ),
            Divider(height: 1, color: st.line),
            if (link) ...[
              SettingsRow(
                'See the breakdown',
                onTap: () async {
                  await Navigator.push(
                    context,
                    setupRoute<void>(
                      CrmInsightsScreen(
                        runtime: widget.runtime,
                        model: model,
                        branch: branch,
                      ),
                    ),
                  );
                  if (mounted) await load();
                },
              ),
              Divider(height: 1, indent: 16, color: st.line),
            ],
            SettingsRow(
              'Refresh insights',
              subtitle: ['QUEUED', 'RUNNING'].contains(row['status'])
                  ? 'Already updating'
                  : null,
              trailingWidget: c.busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(Icons.refresh_rounded, size: 20, color: st.muted),
              onTap: canRefresh && !c.busy ? () => rebuild(model) : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget distribution(String title, Object? raw, {String? blurb}) {
    final st = SettingsStyle(context);
    final rows = raw is List ? raw.map(jsonObject).toList() : <JsonObject>[];
    final total = rows.fold<int>(
      0,
      (sum, r) => sum + ((r['count'] as num?)?.toInt() ?? 0),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GrowSectionTitle(title),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 4),
            decoration: st.box(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (blurb != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(blurb, style: st.t(13, c: st.muted)),
                  ),
                if (rows.isEmpty || total == 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(
                      'No customers to show here yet.',
                      style: st.t(14, c: st.muted),
                    ),
                  )
                else
                  for (final row in rows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  bucket(row['key']),
                                  style: st.t(15),
                                ),
                              ),
                              Text(
                                growNumber(row['count']),
                                style: st.t(15, w: FontWeight.w600),
                              ),
                              SizedBox(
                                width: 48,
                                child: Text(
                                  '${(((row['count'] as num?) ?? 0) * 100 / total).round()}%',
                                  textAlign: TextAlign.end,
                                  style: st.t(13, c: st.muted),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          TweenAnimationBuilder<double>(
                            tween: Tween(
                              begin: 0,
                              end: ((row['count'] as num?) ?? 0) / total,
                            ),
                            duration: const Duration(milliseconds: 450),
                            curve: Curves.easeOutCubic,
                            builder: (context, value, _) => ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: value,
                                minHeight: 10,
                                color: tone(row['key']),
                                backgroundColor: st.canvas,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) => GrowPage(
      onRefresh: load,
      children: [
        GrowTitle(
          widget.model == null ? 'Insights' : models[widget.model]!,
          subtitle: widget.model == null
              ? 'See who your best customers are and who may stop ordering.'
              : widget.model == 'CHURN_V1'
              ? 'How many customers may stop ordering, so you can win them back.'
              : 'How your customers compare on recent orders, how often and how much.',
        ),
        if (widget.model == null && branchCount > 1)
          SettingsGroup(
            children: [
              SettingsRow(
                'Showing',
                trailing: scopeLabel,
                onTap: c.loading || c.busy || selecting || c.pending != null
                    ? null
                    : selectScope,
              ),
            ],
          ),
        if (c.error != null)
          GrowNotice(
            c.error!,
            tone: GrowTone.danger,
            action: 'Try again',
            onAction: load,
          ),
        if (c.pending != null)
          GrowNotice(
            'Your last refresh hasn’t been confirmed yet.',
            tone: GrowTone.attention,
            action:
                c.pending!['path'] == '$crmBase/intelligence/rebuild' &&
                    !c.loading &&
                    !c.busy &&
                    !c.blocked
                ? 'Try again'
                : null,
            onAction: () => rebuild('', retry: true),
          ),
        if (c.loading) const PremiumSkeleton(rows: 2, detail: true),
        if (c.record != null && !c.loading && !c.stale) ...[
          if (widget.model == null)
            for (final row in (c.record!['models'] as List))
              availability(jsonObject(row), link: true)
          else ...[
            availability(jsonObject(c.record!['availability'])),
            if (widget.model == 'RFM_V1') ...[
              distribution(
                'Overall score',
                c.record!['composite_distribution'],
                blurb: '5 is your best customers.',
              ),
              distribution(
                'Ordered recently',
                c.record!['recency_distribution'],
              ),
              distribution('Order often', c.record!['frequency_distribution']),
              distribution('Spend most', c.record!['monetary_distribution']),
            ] else
              distribution('Risk of stopping', c.record!['band_distribution']),
            if ((c.record!['unavailable_reasons'] as List?)?.isNotEmpty == true)
              distribution(
                'Why some can’t be worked out',
                c.record!['unavailable_reasons'],
              ),
          ],
        ],
      ],
    ),
  );
}
