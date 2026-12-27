import 'package:flutter/material.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../production/ui/production_form_screen.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import 'crm_design.dart';

Future<List<String>?> crmChoose(
  BuildContext context,
  String title,
  Map<String, String> options, {
  bool multiple = false,
  List<String> initial = const [],
  bool optional = false,
  String? subtitle,
  String? action,
  bool people = false,
}) => Navigator.push<List<String>>(
  context,
  setupRoute<List<String>>(
    CrmChoiceScreen(
      title: title,
      options: options,
      multiple: multiple,
      initial: initial,
      optional: optional,
      subtitle: subtitle,
      action: action,
      people: people,
    ),
  ),
);

/// Pick one or many from a list, with search. People show their initials.
class CrmChoiceScreen extends StatefulWidget {
  const CrmChoiceScreen({
    super.key,
    required this.title,
    required this.options,
    this.multiple = false,
    this.initial = const [],
    this.optional = false,
    this.subtitle,
    this.action,
    this.people = false,
  });
  final String title;
  final String? subtitle, action;
  final Map<String, String> options;
  final bool multiple, optional, people;
  final List<String> initial;
  @override
  State<CrmChoiceScreen> createState() => _CrmChoiceScreenState();
}

class _CrmChoiceScreenState extends State<CrmChoiceScreen> {
  late final selected = widget.initial
      .where(widget.options.containsKey)
      .toSet();
  String search = '';
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final shown = widget.options.entries
        .where((e) => e.value.toLowerCase().contains(search))
        .toList();
    final label =
        widget.action ??
        (widget.multiple && selected.isNotEmpty
            ? 'Continue with ${selected.length}'
            : 'Continue');
    return GrowPage(
      bottom: SettingsAction(
        label,
        onPressed: selected.isNotEmpty || widget.optional
            ? () => Navigator.pop(context, selected.toList())
            : null,
      ),
      children: [
        GrowTitle(widget.title, subtitle: widget.subtitle),
        if (widget.options.length > 6)
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: TextField(
              style: st.t(16),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Search',
              ),
              onChanged: (v) => setState(() => search = v.toLowerCase()),
            ),
          ),
        if (widget.options.isEmpty)
          const GrowEmpty(
            icon: Icons.inbox_outlined,
            title: 'Nothing to choose yet',
            message: 'When there is something to pick, it will show here.',
          )
        else if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              'No matches for "$search".',
              textAlign: TextAlign.center,
              style: st.t(14, c: st.muted),
            ),
          )
        else
          SettingsGroup(
            children: [
              for (final e in shown)
                SettingsRow(
                  e.value,
                  leading: widget.people ? GrowAvatar(e.value) : null,
                  trailingWidget: SettingsTick(selected.contains(e.key)),
                  onTap: () => setState(() {
                    if (selected.contains(e.key)) {
                      selected.remove(e.key);
                    } else {
                      if (!widget.multiple) selected.clear();
                      selected.add(e.key);
                    }
                  }),
                ),
            ],
          ),
      ],
    );
  }
}

/// Words for rule comparisons.
String crmOperator(Object? op) => switch ('$op') {
  'EQ' => 'is',
  'NEQ' || 'NE' => 'is not',
  'GT' => 'is more than',
  'GTE' => 'is at least',
  'LT' => 'is less than',
  'LTE' => 'is at most',
  'IN' => 'is one of',
  'NOT_IN' => 'is not one of',
  'BETWEEN' => 'is between',
  'EXISTS' => 'is set',
  'NOT_EXISTS' => 'is not set',
  'WITHIN_LAST' => 'is in the last',
  'NOT_WITHIN_LAST' => 'is not in the last',
  'CONTAINS' => 'includes',
  'HAS' || 'HAS_TAG' => 'has',
  'NOT_HAS' => 'does not have',
  _ => crmLabel(op).toLowerCase(),
};

/// Build the rules for an automatic group, one plain sentence per rule.
class CrmRuleScreen extends StatefulWidget {
  const CrmRuleScreen({
    super.key,
    required this.registry,
    required this.tags,
    required this.scope,
  });
  final JsonObject registry;
  final Map<String, String> tags;
  final String scope;
  @override
  State<CrmRuleScreen> createState() => _CrmRuleScreenState();
}

class _CrmRuleScreenState extends State<CrmRuleScreen> {
  final conditions = <JsonObject>[];
  String group = 'AND';
  late final fields = (widget.registry['fields'] as List? ?? const [])
      .map(jsonObject)
      .where(
        (f) =>
            f['available'] == true &&
            (f['scopes'] as List? ?? const []).contains(widget.scope) &&
            !(widget.scope == 'BUSINESS' && f['branch_only'] == true),
      )
      .toList();

  String _value(JsonObject c) {
    final v = c['value'];
    if (v == null) return '';
    if (v is Map) {
      final n = v['amount'];
      final unit = '${v['unit'] ?? ''}'.toLowerCase();
      return '$n ${n == 1 ? unit : '${unit}s'}';
    }
    if (v is List) {
      return v
          .map((x) => widget.tags[x] ?? crmLabel(x))
          .join(c['operator'] == 'BETWEEN' ? ' and ' : ', ');
    }
    if (v is bool) return v ? 'yes' : 'no';
    return widget.tags['$v'] ?? crmLabel(v);
  }

  String sentence(JsonObject c) {
    final f = fields.where((f) => f['key'] == c['field']).firstOrNull;
    final name = '${f?['label'] ?? crmLabel(c['field'])}';
    return '$name ${crmOperator(c['operator'])} ${_value(c)}'.trim();
  }

  Future<void> add() async {
    final selected = await crmChoose(
      context,
      'Choose what to check',
      {for (final f in fields) '${f['key']}': '${f['label']}'},
      subtitle: 'Customers join the group when this matches.',
    );
    if (selected == null || selected.isEmpty || !mounted) return;
    final f = fields.firstWhere((f) => f['key'] == selected.single);
    final ops = List<String>.from(f['operators'] as List? ?? const []);
    final operator = ops.length == 1
        ? ops.single
        : await growPick(context, '${f['label']}', {
            for (final o in ops) o: crmOperator(o),
          });
    if (operator == null || operator.isEmpty || !mounted) return;
    Object? value;
    if (!['EXISTS', 'NOT_EXISTS'].contains(operator)) {
      if (f['type'] == 'TAG_REFERENCE') {
        final chosen = await crmChoose(context, 'Choose a label', widget.tags);
        if (chosen == null || chosen.isEmpty) return;
        value = chosen.single;
      } else if (operator.contains('WITHIN_LAST')) {
        final period = await productionForm(context, 'How long', [
          const PurchaseField(
            'amount',
            'Number',
            kind: 'number',
            required: true,
            min: 1,
          ),
          const PurchaseField(
            'unit',
            'Period',
            kind: 'select',
            required: true,
            initial: 'DAY',
            options: {
              'DAY': 'Days',
              'WEEK': 'Weeks',
              'MONTH': 'Months',
              'YEAR': 'Years',
            },
          ),
        ], submitLabel: 'Add rule');
        if (period == null) return;
        value = period;
      } else {
        final multi = ['IN', 'NOT_IN', 'BETWEEN'].contains(operator);
        final enums = List<String>.from(
          f['enum_values'] as List? ?? f['values'] as List? ?? [],
        );
        if (enums.isNotEmpty && multi && operator != 'BETWEEN') {
          final chosen = await crmChoose(
            context,
            'Choose values',
            crmOptions(enums),
            multiple: true,
          );
          if (chosen == null) return;
          value = chosen;
        } else {
          final kind = enums.isNotEmpty || f['type'] == 'BOOLEAN'
              ? 'select'
              : f['type'] == 'INTEGER' || f['type'] == 'MONEY_MINOR'
              ? 'number'
              : f['type'] == 'TIMESTAMP'
              ? 'date'
              : 'text';
          final result = await productionForm(context, '${f['label']}', [
            for (final key
                in operator == 'BETWEEN' ? ['from', 'to'] : ['value'])
              PurchaseField(
                key,
                operator == 'BETWEEN'
                    ? (key == 'from' ? 'From' : 'To')
                    : 'Value',
                kind: kind,
                required: true,
                options: enums.isNotEmpty
                    ? crmOptions(enums)
                    : f['type'] == 'BOOLEAN'
                    ? const {'true': 'Yes', 'false': 'No'}
                    : const {},
              ),
          ], submitLabel: 'Add rule');
          if (result == null) return;
          value = operator == 'BETWEEN'
              ? [result['from'], result['to']]
              : result['value'];
          if (f['type'] == 'BOOLEAN') value = value == 'true';
          if (multi && operator != 'BETWEEN') value = [value];
        }
      }
    }
    if (mounted) {
      setState(
        () => conditions.add({
          'field': f['key'],
          'operator': operator,
          'value': ?value,
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final max =
        ((widget.registry['limits'] as Map?)?['max_nodes'] as int? ?? 50) - 1;
    return GrowPage(
      bottom: SettingsAction(
        'Preview who matches',
        onPressed: conditions.isEmpty
            ? null
            : () => Navigator.pop(context, {
                'schema_version': widget.registry['schema_version'],
                'root': conditions.length == 1
                    ? conditions.single
                    : {'op': group, 'children': conditions},
              }),
      ),
      children: [
        const GrowTitle(
          'Who joins this group',
          subtitle:
              'Add rules. Customers who match join automatically, and leave when they stop matching.',
        ),
        if (conditions.length > 1)
          GrowFilters(
            const {'AND': 'Match every rule', 'OR': 'Match any rule'},
            selected: group,
            onSelect: (v) => setState(() => group = v),
          ),
        if (conditions.isEmpty)
          GrowEmpty(
            icon: Icons.rule_rounded,
            title: 'No rules yet',
            message:
                'For example: "Orders is at least 5" or "Last order is in the last 30 days".',
            action: 'Add a rule',
            onAction: add,
          )
        else ...[
          SettingsGroup(
            children: [
              for (final entry in conditions.indexed)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          sentence(entry.$2),
                          style: st.t(15).copyWith(height: 1.4),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove rule',
                        onPressed: () =>
                            setState(() => conditions.removeAt(entry.$1)),
                        icon: Icon(Icons.close_rounded, color: st.muted),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (conditions.length < max)
            SettingsAction('Add another rule', secondary: true, onPressed: add),
        ],
      ],
    );
  }
}

/// The reward level ladder: name and points needed, lowest first.
class CrmTiersScreen extends StatefulWidget {
  const CrmTiersScreen({
    super.key,
    required this.initial,
    this.startAdding = false,
  });
  final List<JsonObject> initial;

  /// Opens the "new level" form straight away (no empty page first).
  final bool startAdding;
  @override
  State<CrmTiersScreen> createState() => _CrmTiersScreenState();
}

class _CrmTiersScreenState extends State<CrmTiersScreen> {
  late final tiers = widget.initial.map((r) => JsonObject.from(r)).toList();

  @override
  void initState() {
    super.initState();
    if (widget.startAdding) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await edit();
        // Backing out of the very first level leaves nothing to save.
        if (mounted && tiers.isEmpty) Navigator.pop(context);
      });
    }
  }

  void _sort() => tiers.sort(
    (a, b) => ((a['minimum_lifetime_points'] as num?) ?? 0).compareTo(
      (b['minimum_lifetime_points'] as num?) ?? 0,
    ),
  );

  Future<void> edit([int? index]) async {
    final r = index == null ? null : tiers[index];
    final result = await productionForm(
      context,
      index == null ? 'New level' : 'Edit level',
      [
        PurchaseField(
          'display_name',
          'Level name',
          required: true,
          initial: r?['display_name'],
          hint: 'For example Silver, Gold or VIP.',
        ),
        PurchaseField(
          'minimum_lifetime_points',
          'Points needed',
          kind: 'number',
          required: true,
          initial: r?['minimum_lifetime_points'],
          hint: 'Total points a customer has ever earned.',
        ),
      ],
      submitLabel: index == null ? 'Add level' : 'Save level',
    );
    if (result != null && mounted) {
      final name = '${result['display_name']}'.trim();
      final key =
          r?['tier_key'] ??
          name
              .toUpperCase()
              .replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
              .replaceAll(RegExp(r'^_+|_+$'), '');
      setState(() {
        final tier = {
          'tier_key': key,
          'display_name': name,
          'minimum_lifetime_points': result['minimum_lifetime_points'],
        };
        if (index == null) {
          tiers.add(tier);
        } else {
          tiers[index] = tier;
        }
        _sort();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return GrowPage(
      bottom: SettingsAction(
        'Save levels',
        onPressed: () => Navigator.pop(context, tiers),
      ),
      children: [
        const GrowTitle(
          'Reward levels',
          subtitle:
              'Customers move up a level as they earn more points. Up to 8 levels.',
        ),
        if (tiers.isEmpty)
          GrowEmpty(
            icon: Icons.workspace_premium_outlined,
            title: 'No levels yet',
            message:
                'Start with two, like Silver at 100 points and Gold at 500.',
            action: 'Add a level',
            onAction: () => edit(),
          )
        else ...[
          SettingsGroup(
            children: [
              for (final e in tiers.indexed)
                SettingsRow(
                  '${e.$2['display_name']}',
                  subtitle:
                      'From ${growNumber(e.$2['minimum_lifetime_points'])} points',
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
                  trailingWidget: IconButton(
                    tooltip: 'Remove level',
                    onPressed: () => setState(() => tiers.removeAt(e.$1)),
                    icon: Icon(Icons.close_rounded, color: st.muted),
                  ),
                  onTap: () => edit(e.$1),
                ),
            ],
          ),
          if (tiers.length < 8)
            SettingsAction(
              'Add a level',
              secondary: true,
              onPressed: () => edit(),
            ),
        ],
      ],
    );
  }
}
