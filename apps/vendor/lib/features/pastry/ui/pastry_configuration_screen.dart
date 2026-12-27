import '../../media/ui/vendor_media_screen.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../crm/ui/crm_design.dart' show crmLabel;
import '../../crm/ui/crm_editors.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../production/ui/production_form_screen.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/pastry_workspace_controller.dart';

const pastryMilestones = [
  'DESIGN_APPROVED',
  'BASE_PREPARED',
  'DECORATION',
  'CHILLING',
  'PACKED',
  'READY',
];
const pastryRisks = [
  'LATE_START',
  'CAPACITY_AT_RISK',
  'CUSTOMER_CHANGE_PENDING',
  'MATERIAL_DEPENDENCY',
  'QUALITY_REVIEW_REQUIRED',
];
List<PurchaseField> pastryHandlingFields(JsonObject old) => [
  PurchaseField(
    'temperature_class',
    'Temperature',
    kind: 'select',
    initial: old['temperature_class'],
    options: const {
      'AMBIENT': 'Room temperature',
      'CHILLED': 'Chilled',
      'FROZEN': 'Frozen',
    },
  ),
  PurchaseField(
    'spill_risk',
    'Spill risk',
    kind: 'select',
    initial: old['spill_risk'],
    options: const {'LOW': 'Low', 'MEDIUM': 'Medium', 'HIGH': 'High'},
  ),
  PurchaseField(
    'weight_grams',
    'Weight (grams)',
    kind: 'number',
    initial: old['weight_grams'],
    max: 1000000,
  ),
  PurchaseField(
    'package_size',
    'Package size',
    kind: 'select',
    initial: old['package_size'],
    options: const {
      'SMALL': 'Small',
      'MEDIUM': 'Medium',
      'LARGE': 'Large',
      'OVERSIZE': 'Oversize',
    },
  ),
  for (final f in {
    'fragile': 'Fragile',
    'upright_required': 'Keep upright',
    'cold_chain_required': 'Must stay cold all the way',
  }.entries)
    PurchaseField(f.key, f.value, kind: 'bool', initial: old[f.key] ?? false),
];
Future<JsonObject?> pastryConfiguration(
  BuildContext context,
  VendorRuntime runtime,
) => Navigator.push<JsonObject>(
  context,
  setupRoute<JsonObject>(PastryConfigurationScreen(runtime: runtime)),
);

class PastryConfigurationScreen extends StatefulWidget {
  const PastryConfigurationScreen({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  State<PastryConfigurationScreen> createState() =>
      _PastryConfigurationScreenState();
}

class _PastryConfigurationScreenState extends State<PastryConfigurationScreen> {
  late JsonObject change = widget.runtime.mode == VendorDataMode.mock
      ? {
          'minutes_before_required_at': 1440,
          'disallowed_after_milestone': 'DECORATION',
        }
      : {};
  late JsonObject cancellation = widget.runtime.mode == VendorDataMode.mock
      ? {
          'review_minutes_before_required_at': 1440,
          'restrict_minutes_before_required_at': 240,
          'review_after_milestone': 'BASE_PREPARED',
          'restrict_after_milestone': 'DECORATION',
        }
      : {};
  late JsonObject handling = widget.runtime.mode == VendorDataMode.mock
      ? {
          'temperature_class': 'CHILLED',
          'spill_risk': 'LOW',
          'package_size': 'MEDIUM',
          'fragile': true,
          'upright_required': true,
          'cold_chain_required': false,
        }
      : {};
  final flags = <String>[];
  Future<void> policy(bool cancel) async {
    final old = cancel ? cancellation : change;
    final keys = cancel
        ? {
            'review_minutes_before_required_at':
                'Needs a manager’s OK this many hours before',
            'restrict_minutes_before_required_at':
                'Can’t cancel this many hours before',
          }
        : {'minutes_before_required_at': 'Stop changes this many hours before'};
    final milestones = cancel
        ? {
            'review_after_milestone': 'Or once this step starts',
            'restrict_after_milestone': 'Can’t cancel once this step starts',
          }
        : {'disallowed_after_milestone': 'Or once this step starts'};
    final picked = await productionForm(
      context,
      cancel ? 'Cancelling' : 'Design changes',
      [
        for (final e in keys.entries)
          PurchaseField(
            e.key,
            e.value,
            kind: 'number',
            initial: old[e.key] is num
                ? ((old[e.key] as num) / 60).round()
                : null,
            max: 2160,
          ),
        for (final e in milestones.entries)
          PurchaseField(
            e.key,
            e.value,
            kind: 'select',
            initial: old[e.key],
            options: {for (final m in pastryMilestones) m: crmLabel(m)},
          ),
      ],
      subtitle: cancel
          ? 'When customers can still cancel.'
          : 'When customers can still change the design.',
      submitLabel: 'Save',
    );
    if (picked == null || !mounted) return;
    final values = {
      for (final e in picked.entries)
        e.key: keys.containsKey(e.key) && e.value is int
            ? (e.value as int) * 60
            : e.value,
    };
    setState(() {
      if (cancel) {
        cancellation = values;
      } else {
        change = values;
      }
    });
  }

  Future<void> delivery() async {
    final values = await productionForm(
      context,
      'Delivery handling',
      pastryHandlingFields(handling),
    );
    if (values != null && mounted) setState(() => handling = values);
  }

  String hours(Object? minutes) =>
      minutes is num ? '${(minutes / 60).round()} hours before' : '';

  @override
  Widget build(BuildContext context) => GrowPage(
    bottom: SettingsAction(
      'Use these rules',
      onPressed: () => Navigator.pop(context, {
        'change_policy': change,
        'cancellation_policy': cancellation,
        'logistics': handling,
        'risk_flags': flags,
      }),
    ),
    children: [
      const GrowTitle(
        'Rules for this order',
        subtitle:
            'When the design can change, when it can be cancelled, and how to deliver it.',
      ),
      SettingsGroup(
        children: [
          SettingsRow(
            'Design changes',
            subtitle: change.isEmpty
                ? 'Usual rules'
                : [
                    hours(change['minutes_before_required_at']),
                    if (change['disallowed_after_milestone'] != null)
                      'or from ${crmLabel(change['disallowed_after_milestone']).toLowerCase()}',
                  ].where((x) => x.isNotEmpty).join(' '),
            onTap: () => policy(false),
          ),
          SettingsRow(
            'Cancelling',
            subtitle: cancellation.isEmpty
                ? 'Usual rules'
                : 'Can’t cancel ${hours(cancellation['restrict_minutes_before_required_at'])}',
            onTap: () => policy(true),
          ),
          SettingsRow(
            'Delivery handling',
            subtitle: handling.isEmpty
                ? 'Nothing special'
                : [
                    if (handling['temperature_class'] != null)
                      crmLabel(handling['temperature_class']),
                    if (handling['fragile'] == true) 'Fragile',
                    if (handling['upright_required'] == true) 'Keep upright',
                  ].join(' · '),
            onTap: delivery,
          ),
        ],
      ),
      const GrowSectionTitle('Anything to watch out for?'),
      Wrap(
        runSpacing: 8,
        children: [
          for (final flag in pastryRisks)
            SettingsChip(
              switch (flag) {
                'LATE_START' => 'Starting late',
                'CAPACITY_AT_RISK' => 'Kitchen is busy',
                'CUSTOMER_CHANGE_PENDING' => 'Customer may change it',
                'MATERIAL_DEPENDENCY' => 'Waiting on ingredients',
                _ => 'Needs a quality check',
              },
              selected: flags.contains(flag),
              onTap: () => setState(() {
                flags.contains(flag) ? flags.remove(flag) : flags.add(flag);
              }),
            ),
        ],
      ),
    ],
  );
}

Future<List<String>?> pastryListEditor(
  BuildContext context,
  String title,
  List<String> initial, {
  int max = 20,
  int itemMax = 200,
}) async {
  final values = await productionForm(
    context,
    title,
    [
      PurchaseField(
        'entries',
        'One per line',
        kind: 'notes',
        initial: initial.join('\n'),
      ),
    ],
    validate: (v) {
      final list = '${v['entries'] ?? ''}'
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (list.length > max) return 'Add up to $max.';
      if (list.any((s) => s.length > itemMax)) {
        return 'Keep each one under $itemMax letters.';
      }
      if (list.toSet().length != list.length) {
        return 'Some are listed twice.';
      }
      return null;
    },
  );
  return values == null
      ? null
      : '${values['entries'] ?? ''}'
            .split('\n')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
}

Future<JsonObject?> pastryDesign(
  BuildContext context,
  VendorRuntime runtime,
  JsonObject initial, {
  required String requestId,
}) => Navigator.push<JsonObject>(
  context,
  setupRoute<JsonObject>(
    PastryDesignScreen(
      runtime: runtime,
      initial: initial,
      requestId: requestId,
    ),
  ),
);

class PastryDesignScreen extends StatefulWidget {
  const PastryDesignScreen({
    super.key,
    required this.runtime,
    required this.initial,
    required this.requestId,
  });
  final VendorRuntime runtime;
  final JsonObject initial;
  final String requestId;
  @override
  State<PastryDesignScreen> createState() => _PastryDesignScreenState();
}

class _PastryDesignScreenState extends State<PastryDesignScreen> {
  late final design = <String, dynamic>{
    if (widget.runtime.mode == VendorDataMode.mock) ...{
      'occasion': 'Anniversary',
      'servings': 24,
      'theme': 'Elegant celebration',
      'inscription': 'Happy anniversary',
      'notes': 'Clean buttercream finish.',
      'colours': ['Ivory', 'Gold'],
    },
    ...widget.initial,
  };
  bool reading = false;
  bool get mock => widget.runtime.mode == VendorDataMode.mock;
  bool compatible(String key) =>
      design[key] == null ||
      design[key] is List && (design[key] as List).every((v) => v is String);
  Future<void> media() async {
    final result = await vendorMedia(
      context,
      runtime: widget.runtime,
      targetType: 'PASTRY_REQUEST',
      targetRef: widget.requestId,
      entries: [
        for (final ref in design['reference_media'] as List? ?? [])
          {'media_ref': ref},
      ],
    );
    if (result != null && mounted) {
      setState(
        () => design['reference_media'] = [
          for (final e in result) e['media_ref'],
        ],
      );
    }
  }

  Future<void> details() async {
    final values = await productionForm(
      context,
      'The cake',
      [
        for (final e in {
          'occasion': 'Occasion',
          'theme': 'Theme or style',
          'inscription': 'Words on the cake',
          'notes': 'Other details',
        }.entries)
          PurchaseField(
            e.key,
            e.value,
            kind: e.key == 'notes' ? 'notes' : 'text',
            initial:
                design[e.key] ??
                (mock
                    ? {
                        'occasion': 'Anniversary',
                        'theme': 'Elegant celebration',
                        'inscription': 'Happy anniversary',
                        'notes': 'Clean buttercream finish.',
                      }[e.key]
                    : null),
          ),
        PurchaseField(
          'servings',
          'Servings',
          kind: 'number',
          required: true,
          min: 1,
          max: 10000,
          initial: design['servings'] ?? (mock ? 24 : null),
        ),
        PurchaseField(
          'required_at',
          'Needed by',
          kind: 'date',
          initial: design['required_at'],
        ),
      ],
      submitLabel: 'Save',
      validate: (v) => '${v['notes'] ?? ''}'.length > 4000
          ? 'Keep the details under 4,000 letters.'
          : null,
    );
    if (values != null && mounted) setState(() => design.addAll(values));
  }

  Future<void> list(
    String key,
    String title, {
    int max = 20,
    int itemMax = 200,
  }) async {
    if (!compatible(key)) return;
    final values = await pastryListEditor(
      context,
      title,
      List<String>.from(design[key] ?? []),
      max: max,
      itemMax: itemMax,
    );
    if (values != null && mounted) setState(() => design[key] = values);
  }

  Future<void> selections() async {
    if (reading || !compatible('selected_options')) return;
    setState(() => reading = true);
    try {
      final c = PastryWorkspaceController(
        widget.runtime,
        '$pastryBase/option-groups',
      );
      final choices = <String, String>{};
      try {
        final groups = c.collection(await c.fetch('$pastryBase/option-groups'));
        for (final group in groups.where((g) => g['status'] == 'ACTIVE')) {
          final options = c.collection(
            await c.fetch(
              '$pastryBase/option-groups/{groupId}/options',
              params: {'groupId': '${group['id']}'},
            ),
          );
          for (final option in options.where((o) => o['status'] == 'ACTIVE')) {
            choices['${option['id']}'] = '${group['name']} / ${option['name']}';
          }
        }
      } finally {
        c.dispose();
      }
      if (!mounted) return;
      final saved = List<String>.from(design['selected_options'] ?? []);
      for (final id in saved) {
        choices.putIfAbsent(id, () => 'A choice no longer offered');
      }
      final selected = await crmChoose(
        context,
        'Choices',
        choices,
        multiple: true,
        optional: true,
        initial: saved,
        subtitle: 'Flavours, sizes and finishes for this cake.',
        action: 'Save choices',
      );
      if (selected != null && mounted) {
        setState(() => design['selected_options'] = selected);
      }
    } catch (_) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Couldn’t load the choices',
          message: 'Try again in a moment.',
          warning: true,
        );
      }
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  Widget saved(Object? value) {
    if (value is Map) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final e in jsonObject(value).entries) ...[
            Text(
              crmLabel(e.key),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            saved(e.value),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    if (value is List) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final v in value) saved(v)],
      );
    }
    return Text(value == null ? 'Not specified' : '$value');
  }

  Future<void> requirements(String key) async {
    if (reading || design[key] is! Map) return;
    final updated = await Navigator.push<JsonObject>(
      context,
      setupRoute<JsonObject>(
        PastrySavedRequirementsScreen(
          title: crmLabel(key),
          initial: jsonObject(design[key]),
        ),
      ),
    );
    if (updated != null && mounted) setState(() => design[key] = updated);
  }

  Future<void> finish() async {
    if (reading) return;
    if (design['servings'] is! int ||
        design['servings'] < 1 ||
        design['servings'] > 10000) {
      await details();
      if (!mounted) return;
      if (design['servings'] is! int ||
          design['servings'] < 1 ||
          design['servings'] > 10000) {
        return;
      }
    }
    if (mounted) Navigator.pop(context, design);
  }

  @override
  Widget build(BuildContext context) {
    final colours = compatible('colours')
        ? (design['colours'] as List? ?? const []).join(', ')
        : 'Saved';
    final options = compatible('selected_options')
        ? (design['selected_options'] as List? ?? const []).length
        : null;
    final photos = compatible('reference_media')
        ? (design['reference_media'] as List? ?? const []).length
        : null;
    return GrowPage(
      bottom: SettingsAction(
        'Save design',
        onPressed: reading ? null : finish,
        busy: reading,
      ),
      children: [
        const GrowTitle(
          'The design',
          subtitle: 'What the customer wants, all in one place.',
        ),
        SettingsGroup(
          children: [
            SettingsRow(
              'The cake',
              icon: Icons.cake_outlined,
              subtitle: design['servings'] == null
                  ? 'Occasion, servings and words on it'
                  : [
                      '${design['servings']} servings',
                      '${design['theme'] ?? design['occasion'] ?? ''}',
                    ].where((x) => x.isNotEmpty).join(' · '),
              onTap: reading ? null : details,
            ),
            SettingsRow(
              'Colours',
              icon: Icons.palette_outlined,
              subtitle: colours.isEmpty ? 'None yet' : colours,
              onTap: reading || !compatible('colours')
                  ? null
                  : () => list('colours', 'Colours'),
            ),
            SettingsRow(
              'Choices',
              icon: Icons.auto_awesome_outlined,
              subtitle: options == null
                  ? 'Saved'
                  : options == 0
                  ? 'None picked'
                  : '$options picked',
              onTap: reading || !compatible('selected_options')
                  ? null
                  : selections,
            ),
            SettingsRow(
              'Photos for reference',
              icon: Icons.photo_library_outlined,
              subtitle: photos == null
                  ? 'Saved'
                  : photos == 0
                  ? 'None added'
                  : growCount(photos, 'photo'),
              onTap: reading || !compatible('reference_media') ? null : media,
            ),
          ],
        ),
        for (final key in ['production_requirements', 'logistics_requirements'])
          if (design[key] is Map)
            SettingsGroup(
              children: [
                SettingsRow(
                  key == 'production_requirements'
                      ? 'Kitchen notes'
                      : 'Delivery notes',
                  subtitle: '${(design[key] as Map).length} saved',
                  onTap: reading ? null : () => requirements(key),
                ),
              ],
            ),
      ],
    );
  }
}

class PastrySavedRequirementsScreen extends StatefulWidget {
  const PastrySavedRequirementsScreen({
    super.key,
    required this.title,
    required this.initial,
    this.description = 'Change the details saved with this design.',
    this.saveLabel = 'Save',
  });
  final String title, description, saveLabel;
  final JsonObject initial;
  @override
  State<PastrySavedRequirementsScreen> createState() =>
      _PastrySavedRequirementsScreenState();
}

class _PastrySavedRequirementsScreenState
    extends State<PastrySavedRequirementsScreen> {
  late final values = jsonObject(jsonDecode(jsonEncode(widget.initial)));
  Future<void> edit(String key) async {
    final old = values[key];
    Object? next;
    if (old is Map) {
      next = await Navigator.push<JsonObject>(
        context,
        setupRoute<JsonObject>(
          PastrySavedRequirementsScreen(
            title: crmLabel(key),
            initial: jsonObject(old),
            description: widget.description,
            saveLabel: widget.saveLabel,
          ),
        ),
      );
    } else if (old is String || old is bool || old is num) {
      final result = await productionForm(
        context,
        crmLabel(key),
        [
          PurchaseField(
            'value',
            crmLabel(key),
            kind: old is bool ? 'bool' : 'text',
            initial: old,
            required: old is num,
          ),
        ],
        validate: (result) {
          if (old is num) {
            final number = num.tryParse('${result['value']}');
            if (number == null ||
                !number.isFinite ||
                old is int && number != number.roundToDouble()) {
              return 'Enter a ${old is int ? 'whole number' : 'number'}.';
            }
          }
          return null;
        },
      );
      if (result == null) return;
      next = old is num
          ? old is int
                ? num.parse('${result['value']}').toInt()
                : num.parse('${result['value']}').toDouble()
          : old is String
          ? result['value'] ?? ''
          : result['value'];
    }
    if (next != null && mounted) setState(() => values[key] = next);
  }

  @override
  Widget build(BuildContext context) => GrowPage(
    bottom: SettingsAction(
      widget.saveLabel,
      onPressed: () => Navigator.pop(context, values),
    ),
    children: [
      GrowTitle(widget.title, subtitle: widget.description),
      if (values.isEmpty)
        const GrowEmpty(
          icon: Icons.notes_rounded,
          title: 'Nothing saved',
          message: 'There are no details here yet.',
        )
      else
        SettingsGroup(
          children: [
            for (final entry in values.entries)
              SettingsRow(
                crmLabel(entry.key),
                subtitle: entry.value is Map
                    ? '${(entry.value as Map).length} details'
                    : entry.value is List
                    ? growCount((entry.value as List).length, 'item')
                    : entry.value == null
                    ? 'Not set'
                    : entry.value is bool
                    ? (entry.value == true ? 'Yes' : 'No')
                    : '${entry.value}',
                onTap:
                    entry.value is Map ||
                        entry.value is String ||
                        entry.value is bool ||
                        entry.value is num
                    ? () => edit(entry.key)
                    : null,
              ),
          ],
        ),
    ],
  );
}
