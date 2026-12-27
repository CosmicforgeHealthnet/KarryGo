import '../../operational_cost/ui/cost_workspace_screen.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../settings/state/settings_controller.dart';
import '../state/production_batches_workspace_controller.dart';

class ProductionBatchesScreen extends StatefulWidget {
  const ProductionBatchesScreen({
    super.key,
    required this.runtime,
    this.id,
    this.recipe,
    this.evidence,
  });
  final VendorRuntime runtime;
  final String? id, evidence;
  final JsonObject? recipe;
  @override
  State<ProductionBatchesScreen> createState() =>
      _ProductionBatchesScreenState();
}

class _ProductionBatchesScreenState extends State<ProductionBatchesScreen> {
  bool get policy => widget.recipe != null;
  String get base => '/api/v1/vendor/production-batches';
  String get detail => '$base/{batchId}';
  String get path => policy
      ? '/api/v1/vendor/production-stock-policies/branches/{branchId}'
      : widget.evidence != null
      ? '$detail/${widget.evidence}'
      : widget.id == null
      ? base
      : detail;
  Map<String, String> get params => {
    if (widget.id != null) 'batchId': widget.id!,
    if (policy) 'branchId': '${widget.recipe!['branch_id']}',
  };
  late final c = ProductionBatchesWorkspaceController(
    widget.runtime,
    path,
    parameters: params,
    branchId: policy ? '${widget.recipe!['branch_id']}' : null,
    wrapper: widget.evidence == 'inventory' ? 'reservations' : null,
  );
  JsonObject? get batch =>
      c.record?['batch'] is Map ? jsonObject(c.record!['batch']) : null;
  final recipeNames = <String, String>{};
  final materialNames = <String, String>{};
  String status = '';
  String? activeRoute;
  bool allowed(String action) => c.allowed('POST', '$detail/$action');
  bool preparing = false, discovering = false;
  String? loadError;
  @override
  void initState() {
    super.initState();
    if (policy) {
      c.readQuery = {
        for (final key in ['target_type', 'target_ref', 'target_variant_ref'])
          key: '${widget.recipe![key] ?? ''}',
      };
    }
    unawaited(load());
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> load({bool more = false}) async {
    setState(() => preparing = true);
    loadError = null;
    try {
      if (policy) {
        final r = (await widget.runtime.backend.recipesApi.request(
          'GET',
          '/api/v1/vendor/recipes/{recipeId}',
          pathParameters: {'recipeId': '${widget.recipe!['id']}'},
        )).object;
        c.validate(r);
        if (r['id'] != widget.recipe!['id'] ||
            r['branch_id'] != widget.recipe!['branch_id']) {
          throw const FormatException('Recipe scope mismatch');
        }
      }
      await c.load(append: more, status: status);
      if (policy && c.record != null) {
        for (final key in ['target_type', 'target_ref', 'target_variant_ref']) {
          if ('${c.record![key] ?? ''}' != '${widget.recipe![key] ?? ''}') {
            throw const FormatException('Policy target mismatch');
          }
        }
      }
      if (batch != null && batch!['id'] != widget.id) {
        throw const FormatException('Batch scope mismatch');
      }
      if (widget.evidence == null) {
        await Future.wait([
          (() async {
            try {
              for (final r in await recipes()) {
                recipeNames['${r['id']}'] = '${r['name']}';
              }
            } catch (_) {}
          })(),
          for (final kind in ['ingredients', 'packaging-materials'])
            (() async {
              try {
                final response = await widget
                    .runtime
                    .backend
                    .productionMasterApi
                    .request(
                      'GET',
                      '/api/v1/vendor/$kind',
                      query: {'limit': '200'},
                    );
                for (final r in c.collection(response.data)) {
                  c.validate(r);
                  materialNames['${r['id']}'] = '${r['name']}';
                }
              } catch (_) {}
            })(),
        ]);
      }
    } catch (_) {
      loadError = 'load';
      c.stale = true;
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<List<JsonObject>> recipes() async {
    final rows = <JsonObject>[];
    while (true) {
      final response = await widget.runtime.backend.recipesApi.request(
        'GET',
        '/api/v1/vendor/recipes',
        query: {'status': 'ACTIVE', 'limit': '200', 'offset': '${rows.length}'},
      );
      final next = c.collection(response.data);
      for (final r in next) {
        c.validate(r);
      }
      rows.addAll(next);
      if (next.length < 200) return rows;
    }
  }

  Future<void> open({String? id, JsonObject? recipe, String? evidence}) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        ProductionBatchesScreen(
          runtime: widget.runtime,
          id: id,
          recipe: recipe,
          evidence: evidence,
        ),
      ),
    );
    if (mounted) await load();
  }

  Future<void> chooseRecipe({required bool stockPolicy}) async {
    setState(() => discovering = true);
    try {
      final rows = await recipes();
      if (!mounted) return;
      if (rows.isEmpty) {
        await settingsFeedback(
          context,
          title: 'Add a recipe first',
          message:
              'Batches are cooked from a recipe. Add one in Kitchen tools › Recipes.',
          warning: true,
        );
        return;
      }
      final picked = await growPick(
        context,
        stockPolicy ? 'Which dish?' : 'Which recipe?',
        purchaseChoices(rows),
      );
      if (picked == null || picked.isEmpty || !mounted) return;
      final r = rows.firstWhere((r) => r['id'] == picked);
      if (stockPolicy) {
        await open(recipe: r);
        return;
      }
      final versions = c
          .collection(
            (await widget.runtime.backend.recipesApi.request(
              'GET',
              '/api/v1/vendor/recipes/{recipeId}/versions',
              pathParameters: {'recipeId': '${r['id']}'},
            )).data,
          )
          .where((v) => v['status'] == 'ACTIVE')
          .toList();
      if (!mounted) return;
      if (versions.isEmpty) {
        await settingsFeedback(
          context,
          title: 'Turn on a version first',
          message:
              'Open this recipe, check its draft and turn it on, then plan a batch.',
          warning: true,
        );
        return;
      }
      final version = versions.first;
      c.validate(version);
      if (version['recipe_id'] != r['id']) {
        throw const FormatException('Version scope mismatch');
      }
      final body = await purchaseForm(
        context,
        '${r['name']}',
        [
          PurchaseField(
            'planned_output_numerator',
            'How much to make (${'${version['output_unit_code'] ?? 'units'}'.toLowerCase()})',
            kind: 'number',
            required: true,
            min: 1,
            initial: widget.runtime.mode == VendorDataMode.mock
                ? version['expected_output_numerator']
                : null,
          ),
          PurchaseField(
            'planned_output_denominator',
            'Divided by',
            kind: 'number',
            required: true,
            min: 1,
            initial: 1,
            hint: 'Leave as 1.',
          ),
        ],
        subtitle: 'Plan a batch. You set aside stock on the next screen.',
        submitLabel: 'Create batch',
      );
      if (body == null || !mounted) return;
      body.addAll({
        'branch_id': r['branch_id'],
        'recipe_id': r['id'],
        'recipe_version_id': version['id'],
      });
      final result = await save('POST', base, body, parameters: {});
      if (result != null && mounted) await open(id: '${result['id']}');
    } catch (_) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Couldn’t load the recipe',
          message: 'Pull down to refresh, then try again.',
          warning: true,
        );
      }
    } finally {
      if (mounted) setState(() => discovering = false);
    }
  }

  Future<JsonObject?> save(
    String method,
    String route,
    JsonObject body, {
    Map<String, String>? parameters,
    int? version,
    bool confirm = false,
    bool danger = false,
  }) async {
    if (confirm &&
        (!await confirmSettings(
              context,
              switch (route.split('/').last) {
                'plan' => 'Plan this batch?',
                'start' => 'Start cooking?',
                'complete' => 'Mark as done?',
                'cancel' => 'Cancel this batch?',
                'waste' => 'Record this waste?',
                'inventory-adjustments' => 'Set aside more stock?',
                'actual-consumption' => 'Record what you used?',
                _ => 'Save stock settings?',
              },
              switch (route.split('/').last) {
                'plan' => 'We set aside the stock this batch needs.',
                'start' => 'The kitchen starts on it now.',
                'complete' =>
                  'What you made is recorded, and stock is updated.',
                'cancel' => 'Set-aside stock goes back to your shelves.',
                _ => 'Your stock is updated straight away.',
              },
              danger: danger,
            ) ||
            !mounted)) {
      return null;
    }
    activeRoute = route;
    final result = await c.save(
      method: method,
      route: route,
      body: body,
      params: parameters ?? params,
      headerVersion: version,
    );
    if (!mounted) return result;
    setState(() => activeRoute = null);
    await settingsFeedback(
      context,
      title: result == null ? 'Couldn’t save' : 'Saved',
      message: c.error ?? '',
      success: result != null,
      warning: result == null,
    );
    if (result != null && mounted) await load();
    return result;
  }

  Future<void> preview() async {
    final result = await c.save(
      method: 'POST',
      route: '$detail/preview',
      body: {},
      params: params,
    );
    if (!mounted) return;
    if (result == null) {
      await settingsFeedback(
        context,
        title: 'Couldn’t check',
        message: c.error ?? 'Please try again.',
        warning: true,
      );
      return;
    }
    await settingsSheet<void>(
      context,
      Builder(
        builder: (context) {
          final st = SettingsStyle(context);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('This batch needs', style: st.t(20, w: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                'Tracked items are set aside when you plan it.',
                style: st.t(14, c: st.muted),
              ),
              const SizedBox(height: 16),
              SettingsGroup(
                children: [
                  for (final r in c.collection(result['requirements']))
                    SettingsRow(
                      materialNames['${r['reference_id']}'] ?? 'Item',
                      subtitle: r['inventory_controlled'] == true
                          ? 'Sets aside ${r['reservation_quantity']} from stock'
                          : 'Not tracked',
                      trailing: qty(
                        r['quantity_numerator'],
                        r['quantity_denominator'],
                        r['unit_code'],
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
      footer: SettingsAction('Done', onPressed: () => Navigator.pop(context)),
    );
  }

  Map<String, ({String kind, JsonObject row})> references({
    bool topUp = false,
  }) => {
    for (final packaging in [false, true])
      for (final row in c.collection(
        c.record![packaging ? 'packaging' : 'components'],
      ))
        if (!topUp ||
            row['inventory_controlled'] == true &&
                (!packaging ||
                    row['production_consumption_point'] == 'PRODUCTION'))
          '${row[packaging ? 'packaging_material_id' : 'ingredient_id']}': (
            kind: packaging ? 'PACKAGING' : 'INGREDIENT',
            row: row,
          ),
  };
  Future<void> record(String action) async {
    final refs = references(topUp: action == 'inventory-adjustments');
    if (refs.isEmpty) {
      await settingsFeedback(
        context,
        title: 'Nothing to record',
        message: 'None of this batch’s items can be recorded here.',
        warning: true,
      );
      return;
    }
    final pickedRef = await growPick(context, 'Which item?', {
      for (final entry in refs.entries)
        entry.key: materialNames[entry.key] ?? 'Item',
    });
    if (pickedRef == null || pickedRef.isEmpty || !mounted) return;
    final selected = {'reference_id': pickedRef};
    final target = refs[pickedRef]!;
    final row = target.row;
    final mock = widget.runtime.mode == VendorDataMode.mock;
    final body = await purchaseForm(
      context,
      materialNames[pickedRef] ?? 'Item',
      [
        if (action == 'inventory-adjustments')
          PurchaseField(
            'quantity',
            'How much more to set aside',
            kind: 'number',
            required: true,
            min: 1,
            initial: mock ? 1 : null,
          )
        else ...[
          PurchaseField(
            'quantity_numerator',
            action == 'waste' ? 'How much was wasted' : 'How much you used',
            kind: 'number',
            required: true,
            min: action == 'waste' ? 1 : 0,
            initial: mock
                ? (action == 'waste' ? 1 : row['planned_quantity_numerator'])
                : null,
          ),
          PurchaseField(
            'quantity_denominator',
            'Divided by',
            kind: 'number',
            required: true,
            min: 1,
            initial: row['inventory_controlled'] == true
                ? 1
                : (mock ? row['planned_quantity_denominator'] : 1),
          ),
        ],
        if (action == 'waste')
          PurchaseField(
            'reason_code',
            'Why was it wasted?',
            kind: 'select',
            required: true,
            options: const {
              'PREPARATION_LOSS': 'Lost while preparing',
              'SPOILED': 'Went off',
              'SPILLED': 'Spilled',
              'BURNT': 'Burnt',
              'QUALITY_REJECT': 'Not good enough',
              'OTHER': 'Other',
            },
            initial: mock ? 'PREPARATION_LOSS' : null,
          ),
      ],
      subtitle: action == 'waste'
          ? 'Record food that was thrown away.'
          : action == 'inventory-adjustments'
          ? 'Take a little more out of stock for this batch.'
          : 'How much of it went into the batch.',
      submitLabel: 'Save',
      validate: (body) {
        if (row['inventory_controlled'] == true &&
            action != 'inventory-adjustments' &&
            body['quantity_denominator'] != 1) {
          return 'Use a whole number for items you track in stock.';
        }
        return null;
      },
    );
    if (body == null || !mounted) return;
    body.addAll({
      'kind': target.kind,
      'reference_id': selected['reference_id'],
    });
    await save(
      'POST',
      '$detail/$action',
      action == 'inventory-adjustments'
          ? {
              'lines': [body],
            }
          : body,
      version: batch!['version'] as int,
      confirm: true,
    );
  }

  bool get needsActual =>
      [
        ...c.collection(c.record?['components']),
        ...c.collection(c.record?['packaging']),
      ].any(
        (r) =>
            r['inventory_controlled'] == true &&
            r['optional'] != true &&
            (r['production_consumption_point'] == null ||
                r['production_consumption_point'] == 'PRODUCTION') &&
            r['actual_recorded'] != true,
      );
  Future<void> complete() async {
    final b = batch!;
    final body = await purchaseForm(
      context,
      'Mark as done',
      [
        PurchaseField(
          'actual_output_numerator',
          'How much was made',
          kind: 'number',
          required: true,
          min: 1,
          initial: widget.runtime.mode == VendorDataMode.mock
              ? b['planned_output_numerator']
              : null,
        ),
        PurchaseField(
          'actual_output_denominator',
          'Divided by',
          kind: 'number',
          required: true,
          min: 1,
          initial: 1,
          hint: 'Leave as 1.',
        ),
      ],
      submitLabel: 'Done',
      validate: (body) {
        if (b['operating_model'] == 'BATCH_STOCK') {
          final n =
              BigInt.from(body['actual_output_numerator']) *
              BigInt.from(b['output_inventory_numerator']);
          final d =
              BigInt.from(body['actual_output_denominator']) *
              BigInt.from(b['output_inventory_denominator']);
          if (n % d != BigInt.zero) {
            return 'That doesn’t make a whole number of stock units. Check the amount.';
          }
        }
        return null;
      },
    );
    if (body == null || !mounted) return;
    await save(
      'POST',
      '$detail/complete',
      body,
      version: b['version'] as int,
      confirm: true,
    );
  }

  Future<void> cancel() async {
    final body = await purchaseForm(
      context,
      'Cancel batch',
      [PurchaseField('reason', 'Why', kind: 'notes', required: true)],
      submitLabel: 'Continue',
      validate: (body) => '${body['reason']}'.length > 1000
          ? 'Keep it under 1,000 letters.'
          : null,
    );
    if (body == null || !mounted) return;
    await save(
      'POST',
      '$detail/cancel',
      body,
      version: batch!['version'] as int,
      confirm: true,
      danger: true,
    );
  }

  Future<void> editPolicy() async {
    final row = c.record!, r = widget.recipe!;
    Map<String, String> choices = {};
    setState(() => discovering = true);
    try {
      int offset = 0;
      while (true) {
        final response = await widget.runtime.backend.inventoryApi.request(
          'GET',
          '/api/v1/vendor/inventory/branches/{branchId}/balances',
          pathParameters: {'branchId': '${r['branch_id']}'},
          query: {'limit': '200', 'offset': '$offset'},
        );
        final rows = SettingsController.objects(response.data);
        for (final item in rows) {
          c.validate(item);
          choices['${item['inventory_item_id']}'] =
              '${item['name'] ?? ''}'.isNotEmpty
              ? '${item['name']}'
              : 'Stock item ${choices.length + 1}';
        }
        offset += rows.length;
        if (rows.length < 200) break;
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => discovering = false);
    }
    if (!mounted) return;
    if ('${row['prepared_inventory_item_id'] ?? ''}'.isNotEmpty) {
      choices.putIfAbsent(
        '${row['prepared_inventory_item_id']}',
        () => 'Current stock item',
      );
    }
    final body = await purchaseForm(
      context,
      'Fresh or in batches',
      [
        PurchaseField(
          'operating_model',
          'How you make it',
          kind: 'select',
          required: true,
          options: const {
            'ON_DEMAND': 'Fresh, when ordered',
            'BATCH_STOCK': 'In batches, kept in stock',
          },
          initial: row['operating_model'],
        ),
        PurchaseField(
          'prepared_inventory_item_id',
          'Keep it in stock as',
          kind: 'select',
          options: choices,
          initial: row['prepared_inventory_item_id'],
        ),
        PurchaseField(
          'output_inventory_numerator',
          'Stock units for each one made',
          kind: 'number',
          required: true,
          min: 1,
          initial: row['output_inventory_numerator'],
        ),
        PurchaseField(
          'output_inventory_denominator',
          'Divided by',
          kind: 'number',
          required: true,
          min: 1,
          initial: row['output_inventory_denominator'],
        ),
      ],
      submitLabel: 'Save',
      validate: (body) =>
          body['operating_model'] == 'BATCH_STOCK' &&
              body['prepared_inventory_item_id'] == null
          ? 'Choose the stock item to keep it as.'
          : null,
    );
    if (body == null || !mounted) return;
    body['prepared_inventory_item_id'] = body['operating_model'] == 'ON_DEMAND'
        ? ''
        : body['prepared_inventory_item_id'];
    body.addAll({
      for (final key in ['target_type', 'target_ref', 'target_variant_ref'])
        key: r[key] ?? '',
    });
    await save(
      'PUT',
      path,
      body,
      version: row['version'] as int,
      confirm: true,
    );
  }

  String qty(Object? n, Object? d, [Object? unit]) {
    final a = n is num ? n : 0;
    final b = d is num && d != 0 ? d : 1;
    final v = a / b;
    final t = v == v.roundToDouble()
        ? growNumber(v)
        : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
    final u = '${unit ?? ''}'.toLowerCase().replaceAll('_', ' ');
    return '$t ${u == 'serving' ? 'servings' : u}'.trim();
  }

  (String, int) state(Object? s) => switch ('$s') {
    'DRAFT' => ('Draft', 1),
    'PLANNED' => ('Planned', 0),
    'IN_PROGRESS' => ('Cooking', 1),
    'COMPLETED' => ('Done', 0),
    'CANCELLED' => ('Cancelled', 1),
    'FAILED' => ('Failed', 2),
    'ACTIVE' => ('Active', 0),
    'RELEASED' => ('Released', 0),
    'CONSUMED' => ('Used', 0),
    _ => (dashboardLabel(s), 1),
  };

  Widget materialRows(bool packaging) {
    final rows = c.collection(
      c.record![packaging ? 'packaging' : 'components'],
    );
    final id = packaging ? 'packaging_material_id' : 'ingredient_id';
    return SettingsGroup(
      title: packaging ? 'Packaging' : 'Ingredients',
      children: [
        for (final r in rows)
          SettingsRow(
            materialNames['${r[id]}'] ??
                (packaging ? 'Packaging item' : 'Ingredient'),
            subtitle: [
              'Needs ${qty(r['planned_quantity_numerator'], r['planned_quantity_denominator'], r['unit_code'])}',
              if (r['actual_recorded'] == true)
                'Used ${qty(r['actual_used_numerator'], r['actual_used_denominator'])}',
              if ((r['actual_waste_numerator'] as num? ?? 0) > 0)
                'Wasted ${qty(r['actual_waste_numerator'], r['actual_waste_denominator'])}',
            ].join(' · '),
            trailingWidget:
                r['inventory_controlled'] == true &&
                    r['actual_recorded'] != true &&
                    batch?['status'] == 'IN_PROGRESS'
                ? const GrowTag('Record use')
                : null,
          ),
      ],
    );
  }

  List<Widget> policyPage(JsonObject row) => [
    GrowTitle(
      '${widget.recipe!['name']}',
      subtitle: 'How this dish is prepared and stocked.',
    ),
    GrowFacts([
      (
        'How you make it',
        row['operating_model'] == 'BATCH_STOCK'
            ? 'In batches, kept in stock'
            : 'Fresh, when ordered',
      ),
      if (row['operating_model'] == 'BATCH_STOCK')
        (
          'Each batch adds',
          '${qty(row['output_inventory_numerator'], row['output_inventory_denominator'])} to stock',
        ),
      if ('${row['prepared_inventory_item_id'] ?? ''}'.isNotEmpty)
        ('Stocked as', 'Linked stock item'),
    ]),
    GrowNotice(
      row['operating_model'] == 'ON_DEMAND'
          ? 'Finishing a batch doesn’t add anything to stock.'
          : 'Finishing a batch adds what was made to your stock.',
    ),
    SettingsAction(
      'Change',
      secondary: true,
      busy: discovering || c.busy,
      onPressed: c.writable && !discovering ? editPolicy : null,
    ),
  ];

  List<Widget> evidencePage() {
    if (widget.evidence == 'output') {
      final r = c.record;
      return [
        const GrowTitle(
          'Made and stocked',
          subtitle: 'What this batch added to your stock.',
        ),
        if (r == null)
          const GrowEmpty(
            icon: Icons.outbox_outlined,
            title: 'Nothing added yet',
            message: 'Stock is added when the batch is marked as done.',
          )
        else
          GrowStats(
            [(growNumber(r['quantity']), 'Added to stock')],
            footer: '${r['inventory_lot_id'] ?? ''}'.isEmpty
                ? null
                : 'Kept as its own lot',
          ),
      ];
    }
    return [
      const GrowTitle(
        'Set-aside stock',
        subtitle: 'Stock kept aside so this batch can be cooked.',
      ),
      if (!c.stale && c.rows.isEmpty)
        const GrowEmpty(
          icon: Icons.inventory_2_outlined,
          title: 'Nothing set aside',
          message: 'Stock is set aside when you plan the batch.',
        )
      else
        SettingsGroup(
          children: [
            for (final (i, r) in c.rows.indexed)
              Builder(
                builder: (context) {
                  final (w, l) = state(r['status']);
                  return SettingsRow(
                    r['kind'] == 'PACKAGING' ? 'Packaging' : 'Ingredients',
                    subtitle: 'Set aside ${i + 1}',
                    trailingWidget: GrowTag(w, level: l),
                  );
                },
              ),
          ],
        ),
    ];
  }

  List<Widget> listPage() {
    final canAdd = c.writable && !discovering;
    return [
      const GrowTitle(
        'Bulk food preparation',
        subtitle: 'Cook big batches ahead of orders, from your recipes.',
      ),
      if (c.rows.isNotEmpty || status.isNotEmpty) ...[
        SettingsAction(
          'Plan a batch',
          busy: discovering,
          onPressed: canAdd ? () => chooseRecipe(stockPolicy: false) : null,
        ),
        const SizedBox(height: 20),
        GrowFilters(
          const {
            '': 'All',
            'PLANNED': 'Planned',
            'IN_PROGRESS': 'Cooking',
            'COMPLETED': 'Done',
            'CANCELLED': 'Cancelled',
          },
          selected: status,
          onSelect: (s) {
            if (c.busy) return;
            setState(() => status = s);
            unawaited(load());
          },
        ),
      ],
      if (!c.stale && c.rows.isEmpty)
        status.isEmpty
            ? GrowEmpty(
                icon: Icons.soup_kitchen_outlined,
                title: 'No batches yet',
                message:
                    'Pick a recipe and how much to make. We set aside the ingredients for you.',
                action: 'Plan a batch',
                onAction: canAdd
                    ? () => chooseRecipe(stockPolicy: false)
                    : null,
              )
            : const GrowEmpty(
                icon: Icons.filter_alt_off_outlined,
                title: 'Nothing here',
                message: 'No batches match this filter.',
              )
      else if (c.rows.isNotEmpty)
        SettingsGroup(
          children: [
            for (final r in c.rows)
              Builder(
                builder: (context) {
                  final (w, l) = state(r['status']);
                  return SettingsRow(
                    recipeNames['${r['recipe_id']}'] ?? 'Batch',
                    subtitle: [
                      qty(
                        r['planned_output_numerator'],
                        r['planned_output_denominator'],
                        r['output_unit_code'],
                      ),
                      if (r['created_at'] != null) growDate(r['created_at']),
                    ].join(' · '),
                    trailingWidget: GrowTag(w, level: l),
                    onTap: () => open(id: '${r['id']}'),
                  );
                },
              ),
          ],
        ),
      if (c.hasMore)
        SettingsAction(
          'Show more',
          secondary: true,
          onPressed: c.busy ? null : () => load(more: true),
        ),
      const SizedBox(height: 8),
      SettingsGroup(
        children: [
          SettingsRow(
            'Fresh or in batches',
            icon: Icons.tune_rounded,
            subtitle: 'Choose how each dish is made and stocked',
            onTap: () => chooseRecipe(stockPolicy: true),
          ),
        ],
      ),
    ];
  }

  List<Widget> batchPage(JsonObject b) {
    final s = '${b['status']}';
    final (w, l) = state(s);
    final open = ['DRAFT', 'PLANNED', 'IN_PROGRESS'].contains(s);
    return [
      GrowTitle(
        recipeNames['${b['recipe_id']}'] ?? 'Batch',
        subtitle: 'Recipe version ${b['recipe_version_number']}',
        trailing: GrowTag(w, level: l),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats(
          [
            (
              qty(
                b['planned_output_numerator'],
                b['planned_output_denominator'],
                b['output_unit_code'],
              ),
              'To make',
            ),
            if (s == 'COMPLETED')
              (
                qty(
                  b['actual_output_numerator'],
                  b['actual_output_denominator'],
                  b['output_unit_code'],
                ),
                'Made',
              ),
          ],
          footer: b['operating_model'] == 'BATCH_STOCK'
              ? 'Goes into stock when done'
              : 'Made fresh, not stocked',
        ),
      ),
      if (s == 'IN_PROGRESS' && needsActual)
        const GrowNotice(
          'Record how much of each tracked item you used before marking it done.',
          tone: GrowTone.attention,
        ),
      if (c.collection(c.record!['components']).isNotEmpty) materialRows(false),
      if (c.collection(c.record!['packaging']).isNotEmpty) materialRows(true),
      if (s == 'DRAFT') ...[
        SettingsAction(
          'Plan it and set aside stock',
          busy: c.busy && activeRoute == '$detail/plan',
          onPressed: allowed('plan')
              ? () => save(
                  'POST',
                  '$detail/plan',
                  {},
                  version: b['version'] as int,
                  confirm: true,
                )
              : null,
        ),
        const SizedBox(height: 12),
        SettingsAction(
          'See what it needs',
          secondary: true,
          onPressed: allowed('preview') ? preview : null,
        ),
        const SizedBox(height: 24),
      ],
      if (s == 'PLANNED') ...[
        SettingsAction(
          'Start cooking',
          busy: c.busy && activeRoute == '$detail/start',
          onPressed: allowed('start')
              ? () => save(
                  'POST',
                  '$detail/start',
                  {},
                  version: b['version'] as int,
                  confirm: true,
                )
              : null,
        ),
        const SizedBox(height: 24),
      ],
      if (s == 'IN_PROGRESS') ...[
        SettingsAction(
          'Mark as done',
          busy: c.busy && activeRoute == '$detail/complete',
          onPressed: allowed('complete') && !needsActual ? complete : null,
        ),
        const SizedBox(height: 24),
      ],
      SettingsGroup(
        children: [
          if (s == 'IN_PROGRESS') ...[
            SettingsRow(
              'Record what you used',
              onTap: allowed('actual-consumption')
                  ? () => record('actual-consumption')
                  : null,
            ),
            SettingsRow(
              'Record waste',
              onTap: allowed('waste') ? () => record('waste') : null,
            ),
          ],
          if (['PLANNED', 'IN_PROGRESS'].contains(s))
            SettingsRow(
              'Set aside more stock',
              onTap: allowed('inventory-adjustments')
                  ? () => record('inventory-adjustments')
                  : null,
            ),
          SettingsRow(
            'Cost of this batch',
            onTap: () => Navigator.push(
              context,
              setupRoute<void>(
                CostWorkspaceScreen(
                  runtime: widget.runtime,
                  view: 'batch',
                  id: widget.id,
                ),
              ),
            ),
          ),
          SettingsRow(
            'Set-aside stock',
            onTap: () => this.open(id: widget.id, evidence: 'inventory'),
          ),
          if (s == 'COMPLETED' && b['operating_model'] == 'BATCH_STOCK')
            SettingsRow(
              'Made and stocked',
              onTap: () => this.open(id: widget.id, evidence: 'output'),
            ),
        ],
      ),
      if (open)
        SettingsGroup(
          children: [
            SettingsRow(
              'Cancel batch',
              danger: true,
              onTap: allowed('cancel') ? cancel : null,
            ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, _) => GrowPage(
      onRefresh: load,
      children: [
        if (preparing || c.loading)
          const PremiumSkeleton(detail: true)
        else ...[
          if (loadError != null)
            GrowNotice(
              'Couldn’t load this. Pull down to try again.',
              tone: GrowTone.danger,
            ),
          if (c.error != null && loadError == null)
            GrowNotice(c.error!, tone: GrowTone.danger),
          if (c.pending != null)
            GrowNotice(
              'Your last change hasn’t been confirmed yet.',
              tone: GrowTone.attention,
              action: c.blocked || c.busy ? null : 'Try again',
              onAction: () async {
                final result = await c.save();
                if (!mounted) return;
                await settingsFeedback(
                  this.context,
                  title: result == null ? 'Still not confirmed' : 'Confirmed',
                  message: c.error ?? '',
                  success: result != null,
                  warning: result == null,
                );
                if (result != null && mounted) await load();
              },
            ),
          if (policy && c.record != null)
            ...policyPage(c.record!)
          else if (widget.evidence != null)
            ...evidencePage()
          else if (widget.id == null)
            ...listPage()
          else if (batch case final b?)
            ...batchPage(b),
        ],
      ],
    ),
  );
}
