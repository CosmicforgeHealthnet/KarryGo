import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';

class RecipeRequirementsScreen extends StatefulWidget {
  const RecipeRequirementsScreen({
    super.key,
    required this.runtime,
    required this.packaging,
    required this.initial,
  });
  final VendorRuntime runtime;
  final bool packaging;
  final List<JsonObject> initial;
  @override
  State<RecipeRequirementsScreen> createState() =>
      _RecipeRequirementsScreenState();
}

class _RecipeRequirementsScreenState extends State<RecipeRequirementsScreen> {
  String get refKey =>
      widget.packaging ? 'packaging_material_id' : 'ingredient_id';
  late final rows = [
    for (final row in widget.initial)
      <String, dynamic>{
        for (final key in [
          refKey,
          'quantity_numerator',
          'quantity_denominator',
          'unit_code',
          'sequence',
          if (!widget.packaging) ...[
            'optional',
            'expected_waste_bps',
            'preparation_note',
          ],
        ])
          if (row[key] != null) key: row[key],
      },
  ];
  List<JsonObject> masters = [];
  bool loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final response = await widget.runtime.backend.productionMasterApi.request(
        'GET',
        '/api/v1/vendor/${widget.packaging ? 'packaging-materials' : 'ingredients'}',
        query: {'status': 'ACTIVE', 'limit': '200'},
      );
      final result = (response.data as List? ?? []).map(jsonObject).toList();
      if (result.any(
        (r) => r['business_id'] != widget.runtime.backend.scope.vendorId,
      )) {
        throw const FormatException('Invalid material scope');
      }
      if (mounted) setState(() => masters = result);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'load');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> edit([int? index]) async {
    final r = index == null ? <String, dynamic>{} : rows[index];
    final options = {
      for (final m in masters) '${m['id']}': '${m['name']}',
      for (final existing in rows)
        if (!masters.any((m) => m['id'] == existing[refKey]))
          '${existing[refKey]}': 'Archived material',
    };
    final mock = widget.runtime.mode == VendorDataMode.mock && index == null;
    final body = await purchaseForm(
      context,
      index == null
          ? 'Add ${widget.packaging ? 'packaging' : 'an ingredient'}'
          : 'Edit ${widget.packaging ? 'packaging' : 'ingredient'}',
      [
        PurchaseField(
          refKey,
          widget.packaging ? 'Packaging item' : 'Ingredient',
          kind: 'select',
          required: true,
          options: options,
          initial:
              r[refKey] ??
              (mock && masters.isNotEmpty ? masters.first['id'] : null),
        ),
        PurchaseField(
          'quantity_numerator',
          'How much',
          kind: 'number',
          required: true,
          min: 1,
          initial:
              r['quantity_numerator'] ??
              (mock ? (widget.packaging ? 1 : 250) : null),
        ),
        PurchaseField(
          'quantity_denominator',
          'Divided by',
          kind: 'number',
          required: true,
          min: 1,
          initial: r['quantity_denominator'] ?? 1,
          hint: 'Leave as 1. Use 2 for half, 4 for a quarter.',
        ),
        PurchaseField(
          'unit_code',
          'Unit',
          hint:
              'E.g. g, kg, ml, piece. Leave empty to use the item’s usual unit.',
          initial:
              r['unit_code'] ??
              (mock && masters.isNotEmpty
                  ? masters.first['default_unit_code']
                  : null),
        ),
        if (!widget.packaging) ...[
          PurchaseField(
            'expected_waste_bps',
            'Expected waste',
            kind: 'percent',
            required: true,
            max: 9999,
            initial: r['expected_waste_bps'] ?? 0,
          ),
          PurchaseField(
            'optional',
            'Optional',
            hint: 'The dish can be made without it.',
            kind: 'bool',
            initial: r['optional'],
          ),
          PurchaseField(
            'preparation_note',
            'How to prepare it',
            kind: 'notes',
            initial: r['preparation_note'],
          ),
        ],
      ],
      submitLabel: index == null ? 'Add' : 'Save',
      validate: (body) {
        if (rows.indexed.any(
          (entry) => entry.$1 != index && entry.$2[refKey] == body[refKey],
        )) {
          return 'That’s already in the list.';
        }
        if ('${body['unit_code'] ?? ''}'.length > 80 ||
            '${body['preparation_note'] ?? ''}'.length > 1000) {
          return 'Shorten the unit or the note.';
        }
        return null;
      },
    );
    if (body == null || !mounted) return;
    body.removeWhere((key, value) => value == null);
    final unit = '${body['unit_code'] ?? ''}'.trim();
    body['unit_code'] =
        (unit.isEmpty
                ? '${masters.where((m) => m['id'] == body[refKey]).firstOrNull?['default_unit_code'] ?? ''}'
                : unit)
            .toUpperCase();
    body['sequence'] = r['sequence'] ?? rows.length;
    setState(() {
      if (index == null) {
        rows.add(body);
      } else {
        rows[index] = body;
      }
    });
  }

  String _qty(JsonObject r) {
    final n = r['quantity_numerator'] as num? ?? 0;
    final d = r['quantity_denominator'] as num? ?? 1;
    final v = n / (d == 0 ? 1 : d);
    final text = v == v.roundToDouble()
        ? growNumber(v)
        : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
    return '$text ${'${r['unit_code'] ?? ''}'.toLowerCase()}'.trim();
  }

  @override
  Widget build(BuildContext context) {
    final what = widget.packaging ? 'packaging' : 'ingredient';
    final canAdd =
        error == null &&
        masters.isNotEmpty &&
        rows.length < (widget.packaging ? 100 : 500);
    return GrowPage(
      onRefresh: load,
      bottom: SettingsAction(
        'Save list',
        onPressed: loading || error != null
            ? null
            : () => Navigator.pop(context, rows),
      ),
      children: [
        GrowTitle(
          widget.packaging ? 'Packaging' : 'Ingredients',
          subtitle: widget.packaging
              ? 'Boxes, bags and containers one batch uses.'
              : 'Everything that goes into one batch.',
        ),
        if (loading)
          const PremiumSkeleton(detail: true)
        else ...[
          if (error != null)
            GrowNotice(
              'Couldn’t load your ${widget.packaging ? 'packaging items' : 'ingredients'}.',
              tone: GrowTone.danger,
              action: 'Try again',
              onAction: load,
            ),
          if (masters.isEmpty && error == null)
            GrowNotice(
              'Add ${widget.packaging ? 'packaging items' : 'ingredients'} in Kitchen tools › Ingredients & supplies first.',
              tone: GrowTone.attention,
            ),
          if (rows.isEmpty)
            GrowEmpty(
              icon: widget.packaging
                  ? Icons.takeout_dining_outlined
                  : Icons.eco_outlined,
              title: widget.packaging
                  ? 'No packaging yet'
                  : 'No ingredients yet',
              message: 'Add what one batch needs, with how much of each.',
              action: 'Add $what',
              onAction: canAdd ? () => edit() : null,
            )
          else ...[
            SettingsGroup(
              children: [
                for (final entry in rows.indexed)
                  SettingsRow(
                    masters
                            .where((m) => m['id'] == entry.$2[refKey])
                            .firstOrNull?['name']
                            ?.toString() ??
                        'No longer in your list',
                    subtitle: [
                      _qty(entry.$2),
                      if (entry.$2['optional'] == true) 'Optional',
                    ].join(' · '),
                    trailingWidget: IconButton(
                      tooltip: 'Remove',
                      onPressed: () => setState(() => rows.removeAt(entry.$1)),
                      icon: Icon(
                        Icons.close_rounded,
                        color: SettingsStyle(context).muted,
                      ),
                    ),
                    onTap: error == null ? () => edit(entry.$1) : null,
                  ),
              ],
            ),
            SettingsAction(
              'Add $what',
              secondary: true,
              onPressed: canAdd ? () => edit() : null,
            ),
          ],
        ],
      ],
    );
  }
}
