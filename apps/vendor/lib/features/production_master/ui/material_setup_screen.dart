import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/production_materials_controller.dart';

const materialStandardUnits = {
  'G',
  'GRAM',
  'GRAMS',
  'KG',
  'KILOGRAM',
  'KILOGRAMS',
  'ML',
  'MILLILITRE',
  'MILLILITRES',
  'MILLILITER',
  'MILLILITERS',
  'L',
  'LITRE',
  'LITRES',
  'LITER',
  'LITERS',
  'EA',
  'EACH',
  'COUNT',
  'UNIT',
  'UNITS',
};
String? validateMaterialConversion(JsonObject body, JsonObject material) {
  final from = '${body['from_unit_code'] ?? ''}'.trim().toUpperCase();
  final to = '${body['to_unit_code'] ?? ''}'.trim().toUpperCase();
  if (from.isEmpty ||
      from == to ||
      to != '${material['default_unit_code']}'.toUpperCase()) {
    return 'Pick a buying unit that is different from the usual unit.';
  }
  if (body['measurement_family'] != material['measurement_family']) {
    return 'It must be measured the same way as the item.';
  }
  if (body['conversion_mode'] == 'EXACT_AUTHORITATIVE' &&
      (!materialStandardUnits.contains(from) ||
          !materialStandardUnits.contains(to)) &&
      '${body['source_context'] ?? ''}'.trim().isEmpty) {
    return 'Say where this comes from, e.g. “printed on the bag”.';
  }
  if ('${body['source_context'] ?? ''}'.length > 1000) {
    return 'Keep the note under 1,000 letters.';
  }
  return null;
}

class MaterialBranchesScreen extends StatefulWidget {
  const MaterialBranchesScreen({
    super.key,
    required this.runtime,
    required this.ingredient,
    required this.material,
  });
  final VendorRuntime runtime;
  final bool ingredient;
  final JsonObject material;
  @override
  State<MaterialBranchesScreen> createState() => _MaterialBranchesScreenState();
}

class _MaterialBranchesScreenState extends State<MaterialBranchesScreen> {
  List<JsonObject> branches = [];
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
    final app = widget.runtime.backend;
    final reader = SettingsController(app, SettingsKind.branches);
    try {
      final result = await reader.all(
        '${SettingsController.business}/branches',
        {'businessId': app.scope.vendorId!},
      );
      if (result.any(
        (r) =>
            r['business_id'] != null && r['business_id'] != app.scope.vendorId,
      )) {
        throw const FormatException('Invalid branch scope');
      }
      if (mounted) {
        setState(
          () => branches = result
              .where((r) => r['status'] != 'ARCHIVED')
              .toList(),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Branches could not be loaded. Refresh to try again.',
        );
      }
    } finally {
      reader.dispose();
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => GrowPage(
    onRefresh: load,
    children: [
      GrowTitle(
        'Branches',
        subtitle:
            'Choose a branch to set how ${widget.material['name']} is used and stocked there.',
      ),
      if (loading)
        const PremiumSkeleton(detail: true)
      else ...[
        if (error != null)
          GrowNotice(
            'Couldn’t load your branches.',
            tone: GrowTone.danger,
            action: 'Try again',
            onAction: load,
          ),
        if (error == null && branches.isEmpty)
          const GrowEmpty(
            icon: Icons.storefront_outlined,
            title: 'No branches yet',
            message: 'Add a branch in Account › Business first.',
          ),
        if (branches.isNotEmpty)
          SettingsGroup(
            children: [
              for (final branch in branches)
                SettingsRow(
                  '${branch['display_name'] ?? branch['name'] ?? 'Branch'}',
                  onTap: () => Navigator.push(
                    context,
                    setupRoute<void>(
                      MaterialSetupScreen(
                        runtime: widget.runtime,
                        ingredient: widget.ingredient,
                        material: widget.material,
                        branch: branch,
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    ],
  );
}

class MaterialSetupScreen extends StatefulWidget {
  const MaterialSetupScreen({
    super.key,
    required this.runtime,
    required this.ingredient,
    required this.material,
    this.branch,
  });
  final VendorRuntime runtime;
  final bool ingredient;
  final JsonObject material;
  final JsonObject? branch;
  @override
  State<MaterialSetupScreen> createState() => _MaterialSetupScreenState();
}

class _MaterialSetupScreenState extends State<MaterialSetupScreen> {
  bool get branchMode => widget.branch != null;
  String get idKey => widget.ingredient ? 'ingredientId' : 'packagingId';
  String get base =>
      '/api/v1/vendor/${widget.ingredient ? 'ingredients' : 'packaging-materials'}/{$idKey}';
  String get path =>
      branchMode ? '$base/branches/{branchId}' : '$base/conversions';
  Map<String, String> get params => {
    idKey: '${widget.material['id']}',
    if (branchMode) 'branchId': '${widget.branch!['id']}',
  };
  late final c = ProductionMaterialsController(
    widget.runtime,
    path,
    parameters: params,
    branchId: branchMode ? '${widget.branch!['id']}' : null,
    allowMissing: branchMode,
  );
  JsonObject? material;
  String? parentError, referenceNotice;
  bool preparing = true;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      preparing = true;
      parentError = null;
    });
    try {
      final r = jsonObject(await c.fetch(base, params: params));
      c.validate(r);
      if (r['id'] != widget.material['id']) {
        throw const FormatException('Material mismatch');
      }
      if (mounted) setState(() => material = r);
      await c.load();
      if (!branchMode &&
          c.rows.any((r) => r['owner_id'] != widget.material['id'])) {
        throw const FormatException('Conversion owner mismatch');
      }
      if (branchMode &&
          c.record != null &&
          c.record!['owner_id'] != widget.material['id']) {
        throw const FormatException('Mapping owner mismatch');
      }
    } catch (_) {
      c.stale = true;
      c.rows = [];
      c.record = null;
      if (mounted) {
        setState(
          () => parentError = 'Couldn’t load this. Pull down to try again.',
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  bool get editable =>
      !preparing &&
      parentError == null &&
      material?['status'] != 'ARCHIVED' &&
      c.writable;
  Future<void> feedback(JsonObject? result) async {
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: result == null ? 'Couldn’t save' : 'Saved',
      message: c.error ?? '',
      success: result != null,
      warning: result == null,
    );
    if (mounted && result != null) await load();
  }

  Future<void> conversion([JsonObject? row]) async {
    final r = row ?? <String, dynamic>{};
    final m = material!;
    final mock = widget.runtime.mode == VendorDataMode.mock && row == null;
    final unit = '${m['default_unit_code']}';
    final body = await purchaseForm(
      context,
      row == null ? 'Add a buying unit' : 'Edit buying unit',
      [
        PurchaseField(
          'from_unit_code',
          'You buy it by the',
          required: true,
          initial:
              r['from_unit_code'] ??
              (mock
                  ? (m['measurement_family'] == 'MASS' && unit == 'G'
                        ? 'KG'
                        : 'PACK')
                  : null),
          hint: 'E.g. bag, carton, crate, kg.',
        ),
        PurchaseField(
          'numerator',
          'Which holds this many ${unit.toLowerCase()}',
          kind: 'number',
          required: true,
          min: 1,
          max: 1000000000000,
          initial: r['numerator'] ?? (mock ? (unit == 'G' ? 1000 : 10) : null),
        ),
        PurchaseField(
          'conversion_mode',
          'Use it for',
          kind: 'select',
          required: true,
          options: const {
            'EXACT_AUTHORITATIVE': 'Stock and costs (exact)',
            'DISPLAY_ONLY': 'Showing only (rough guide)',
          },
          initial: r['conversion_mode'] ?? 'DISPLAY_ONLY',
        ),
        PurchaseField(
          'denominator',
          'Divided by',
          kind: 'number',
          required: true,
          min: 1,
          max: 1000000000000,
          initial: r['denominator'] ?? 1,
          hint: 'Leave as 1.',
        ),
        PurchaseField(
          'source_context',
          'Where this comes from',
          kind: 'notes',
          initial:
              r['source_context'] ??
              (mock ? 'Supplier specification for this material.' : null),
        ),
        PurchaseField(
          'status',
          'In use',
          kind: 'select',
          required: true,
          options: const {
            'ACTIVE': 'Yes',
            'INACTIVE': 'Not for now',
            'ARCHIVED': 'Remove it',
          },
          initial: r['status'] ?? 'ACTIVE',
        ),
      ],
      submitLabel: row == null ? 'Add' : 'Save',
      validate: (body) => validateMaterialConversion({
        ...body,
        'measurement_family': m['measurement_family'],
        'to_unit_code': unit,
      }, m),
    );
    if (body == null || !mounted) return;
    body.removeWhere((key, value) => value == null);
    body['from_unit_code'] = '${body['from_unit_code']}'.trim().toUpperCase();
    body['measurement_family'] = m['measurement_family'];
    body['to_unit_code'] = unit;
    if (body['status'] == 'ARCHIVED' &&
        !await confirmSettings(
          context,
          'Remove this buying unit?',
          'It won’t be used any more.',
          danger: true,
        )) {
      return;
    }
    if (!mounted) return;
    await feedback(
      await c.save(
        method: row == null ? 'POST' : 'PUT',
        route: row == null ? path : '$path/{conversionId}',
        body: body,
        params: {...params, if (row != null) 'conversionId': '${row['id']}'},
        headerVersion: row?['version'] as int?,
      ),
    );
  }

  Future<Map<String, String>> inventoryChoices() async {
    final app = widget.runtime.backend;
    final choices = <String, String>{};
    int offset = 0;
    while (true) {
      final response = await app.inventoryApi.request(
        'GET',
        '/api/v1/vendor/inventory/branches/{branchId}/balances',
        pathParameters: {'branchId': '${widget.branch!['id']}'},
        query: {'limit': '200', 'offset': '$offset'},
      );
      final rows = SettingsController.objects(response.data);
      for (final row in rows) {
        if (row['business_id'] != null &&
                row['business_id'] != app.scope.vendorId ||
            row['branch_id'] != null &&
                row['branch_id'] != widget.branch!['id']) {
          throw const FormatException('Inventory scope mismatch');
        }
        if (row['inventory_item_id'] is String) {
          choices[row['inventory_item_id']] = '${row['name'] ?? ''}'.isNotEmpty
              ? '${row['name']} (${row['on_hand'] ?? 0} on hand)'
              : 'Stock item ${choices.length + 1} (${row['on_hand'] ?? 0} on hand)';
        }
      }
      offset += rows.length;
      if (rows.length < 200) return choices;
    }
  }

  bool referencesLoading = false;
  Future<void> configure() async {
    setState(() {
      referencesLoading = true;
      referenceNotice = null;
    });
    final r = c.record ?? <String, dynamic>{};
    Map<String, String> choices = {};
    try {
      choices = await inventoryChoices();
    } catch (_) {
      referenceNotice =
          'Couldn’t load your stock list. You can still save without linking stock.';
    }
    if (!mounted) return;
    setState(() => referencesLoading = false);
    if ('${r['inventory_item_id'] ?? ''}'.isNotEmpty) {
      choices.putIfAbsent(
        '${r['inventory_item_id']}',
        () => 'Current stock item',
      );
    }
    final body = await purchaseForm(
      context,
      '${widget.branch!['display_name'] ?? widget.branch!['name'] ?? 'Branch'}',
      [
        PurchaseField(
          'enabled',
          'Used at this branch',
          kind: 'bool',
          initial: r['enabled'] ?? true,
        ),
        PurchaseField(
          'production_eligible',
          'Kitchen can cook with it',
          kind: 'bool',
          initial: r['production_eligible'] ?? true,
        ),
        PurchaseField(
          'inventory_control_mode_override',
          'Stock at this branch',
          kind: 'select',
          options: {
            '': material!['inventory_control_mode'] == 'INVENTORY_CONTROLLED'
                ? 'Same as the item (tracked)'
                : 'Same as the item (not tracked)',
            'UNTRACKED': 'Don’t track here',
            'INVENTORY_CONTROLLED': 'Track here',
          },
          initial: r['inventory_control_mode_override'] ?? '',
        ),
        PurchaseField(
          'inventory_item_id',
          'Link to stock item',
          kind: 'select',
          options: choices,
          initial: r['inventory_item_id'],
          hint: 'Leave empty and we’ll make one for you.',
        ),
      ],
      submitLabel: 'Save',
      validate: (body) {
        final mode = (body['inventory_control_mode_override'] ?? '') == ''
            ? material!['inventory_control_mode']
            : body['inventory_control_mode_override'];
        final item = '${body['inventory_item_id'] ?? ''}';
        if (mode == 'UNTRACKED' && item.isNotEmpty) {
          return 'Unlink the stock item if you’re not tracking stock here.';
        }
        return null;
      },
    );
    if (body == null || !mounted) return;
    body['inventory_item_id'] ??= '';
    body['inventory_control_mode_override'] ??= '';
    await feedback(
      await c.save(method: 'PUT', route: path, body: body, params: params),
    );
  }

  String _u(Object? v) => '${v ?? ''}'.toLowerCase();

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, _) {
      final name = '${material?['name'] ?? widget.material['name']}';
      final record = c.record;
      return GrowPage(
        onRefresh: load,
        children: [
          GrowTitle(
            branchMode
                ? '${widget.branch!['display_name'] ?? widget.branch!['name'] ?? 'Branch'}'
                : 'Buying units',
            subtitle: branchMode
                ? 'How $name is used and stocked here.'
                : 'How $name comes when you buy it, e.g. one bag is 50 kg.',
          ),
          if (preparing || c.loading)
            const PremiumSkeleton(detail: true)
          else ...[
            if (parentError != null)
              GrowNotice(parentError!, tone: GrowTone.danger),
            if (c.error != null && parentError == null)
              GrowNotice(c.error!, tone: GrowTone.danger),
            if (referenceNotice != null)
              GrowNotice(referenceNotice!, tone: GrowTone.attention),
            if (material?['status'] == 'ARCHIVED')
              const GrowNotice(
                'This item is archived, so you can look but not change it.',
              ),
            if (c.pending != null)
              GrowNotice(
                'Your last change hasn’t been confirmed yet.',
                tone: GrowTone.attention,
                action: c.blocked || c.busy ? null : 'Try again',
                onAction: () async => feedback(await c.save()),
              ),
            if (!branchMode) ...[
              if (!c.stale && c.rows.isEmpty)
                GrowEmpty(
                  icon: Icons.swap_horiz_rounded,
                  title: 'No buying units yet',
                  message:
                      'Add how it comes from your supplier, so stock and costs add up.',
                  action: 'Add a buying unit',
                  onAction: editable && c.allowed('POST', path)
                      ? () => conversion()
                      : null,
                )
              else ...[
                SettingsGroup(
                  children: [
                    for (final r in c.rows)
                      SettingsRow(
                        '1 ${_u(r['from_unit_code'])} = ${growNumber((r['numerator'] as num? ?? 0) / ((r['denominator'] as num?) ?? 1))} ${_u(r['to_unit_code'])}',
                        subtitle: r['conversion_mode'] == 'EXACT_AUTHORITATIVE'
                            ? 'Used for stock and costs'
                            : 'Rough guide only',
                        trailingWidget: r['status'] == 'ACTIVE'
                            ? null
                            : GrowTag(
                                r['status'] == 'ARCHIVED' ? 'Removed' : 'Off',
                              ),
                        onTap:
                            editable && c.allowed('PUT', '$path/{conversionId}')
                            ? () => conversion(r)
                            : null,
                      ),
                  ],
                ),
                SettingsAction(
                  'Add a buying unit',
                  secondary: true,
                  busy: c.busy,
                  onPressed: editable && c.allowed('POST', path)
                      ? () => conversion()
                      : null,
                ),
              ],
            ] else ...[
              if (record == null)
                const GrowNotice(
                  'Not set up here yet. It uses the item’s own settings.',
                )
              else
                GrowFacts([
                  ('Used here', record['enabled'] == true ? 'Yes' : 'No'),
                  (
                    'Kitchen can cook with it',
                    record['production_eligible'] == true ? 'Yes' : 'No',
                  ),
                  (
                    'Stock',
                    record['effective_inventory_control_mode'] ==
                            'INVENTORY_CONTROLLED'
                        ? 'Tracked'
                        : 'Not tracked',
                  ),
                  (
                    'Linked stock item',
                    '${record['inventory_item_id'] ?? ''}'.isEmpty
                        ? 'None'
                        : record['inventory_mapping_status'] == 'MAPPED' ||
                              record['inventory_mapping_status'] == null
                        ? 'Linked'
                        : dashboardLabel(record['inventory_mapping_status']),
                  ),
                ]),
              SettingsAction(
                record == null ? 'Set up for this branch' : 'Change setup',
                secondary: record != null,
                busy: referencesLoading || c.busy,
                onPressed:
                    editable && !referencesLoading && c.allowed('PUT', path)
                    ? configure
                    : null,
              ),
            ],
          ],
        ],
      );
    },
  );
}
