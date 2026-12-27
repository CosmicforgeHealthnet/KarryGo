import 'material_setup_screen.dart';
import '../../inventory/ui/branch_stock_screens.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/production_materials_controller.dart';

class ProductionMaterialsHub extends StatelessWidget {
  const ProductionMaterialsHub({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  Widget build(BuildContext context) {
    void go(Widget w) => Navigator.push(context, setupRoute<void>(w));
    return GrowPage(
      children: [
        const GrowTitle(
          'Ingredients & supplies',
          subtitle:
              'What your kitchen uses, and how much you have at each branch.',
        ),
        SettingsGroup(
          title: 'What you use',
          children: [
            SettingsRow(
              'Ingredients',
              icon: Icons.eco_outlined,
              subtitle: 'Rice, oil, pepper, flour…',
              onTap: () => go(
                ProductionMaterialsScreen(runtime: runtime, ingredient: true),
              ),
            ),
            SettingsRow(
              'Packaging',
              icon: Icons.takeout_dining_outlined,
              subtitle: 'Packs, bags, cups and labels',
              onTap: () => go(
                ProductionMaterialsScreen(runtime: runtime, ingredient: false),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Stock at your branches',
          children: [
            SettingsRow(
              'Count stock',
              icon: Icons.fact_check_outlined,
              subtitle: 'Record what is on your shelves',
              onTap: () => go(BranchStocktakeScreen(app: runtime.backend)),
            ),
            SettingsRow(
              'Move stock',
              icon: Icons.local_shipping_outlined,
              subtitle: 'Send items to another branch',
              onTap: () => go(BranchTransferScreen(app: runtime.backend)),
            ),
          ],
        ),
      ],
    );
  }
}

class ProductionMaterialsScreen extends StatefulWidget {
  const ProductionMaterialsScreen({
    super.key,
    required this.runtime,
    required this.ingredient,
    this.id,
  });
  final VendorRuntime runtime;
  final bool ingredient;
  final String? id;
  @override
  State<ProductionMaterialsScreen> createState() =>
      _ProductionMaterialsScreenState();
}

class _ProductionMaterialsScreenState extends State<ProductionMaterialsScreen> {
  String get kind => widget.ingredient ? 'ingredients' : 'packaging-materials';
  String get noun => widget.ingredient ? 'ingredient' : 'packaging item';
  String get idKey => widget.ingredient ? 'ingredientId' : 'packagingId';
  String get base => '/api/v1/vendor/$kind';
  Map<String, String> get params => {if (widget.id != null) idKey: widget.id!};
  late final c = ProductionMaterialsController(
    widget.runtime,
    widget.id == null ? base : '$base/{$idKey}',
    parameters: params,
  );
  String status = '', search = '';
  Timer? searchTimer;
  @override
  void initState() {
    super.initState();
    unawaited(c.load());
  }

  @override
  void dispose() {
    searchTimer?.cancel();
    c.dispose();
    super.dispose();
  }

  Future<void> open(JsonObject r) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        ProductionMaterialsScreen(
          runtime: widget.runtime,
          ingredient: widget.ingredient,
          id: '${r['id']}',
        ),
      ),
    );
    if (mounted) await c.load(status: status);
  }

  Future<void> feedback(JsonObject? result) async {
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: result == null ? 'Couldn’t save' : 'Saved',
      message: c.error ?? '',
      success: result != null,
      warning: result == null,
    );
    if (mounted && result != null) await c.load(status: status);
  }

  Future<void> edit() async {
    final r = c.record ?? <String, dynamic>{};
    final mock =
        widget.runtime.mode == VendorDataMode.mock && widget.id == null;
    PurchaseField field(
      String key,
      String label, {
      String type = 'text',
      bool required = false,
      Map<String, String> options = const {},
      Object? fallback,
    }) => PurchaseField(
      key,
      label,
      kind: type,
      required: required,
      options: options,
      initial: r[key] ?? fallback,
    );
    final body = await purchaseForm(
      context,
      widget.id == null ? 'Add $noun' : 'Edit $noun',
      [
        field(
          'name',
          'Name',
          required: true,
          fallback: mock
              ? (widget.ingredient ? 'Brown rice' : 'Food container')
              : null,
        ),
        field(
          'measurement_family',
          'Measured by',
          type: 'select',
          required: true,
          options: const {
            'MASS': 'Weight (g, kg)',
            'VOLUME': 'Liquid (ml, litres)',
            'COUNT': 'Count (pieces)',
          },
          fallback: widget.ingredient ? 'MASS' : 'COUNT',
        ),
        field(
          'default_unit_code',
          'Usual unit',
          required: true,
          fallback: mock || widget.id == null
              ? (widget.ingredient ? 'G' : 'PIECE')
              : null,
        ),
        field(
          'code',
          'Short code',
          required: true,
          fallback: mock
              ? 'MATERIAL-${DateTime.now().millisecondsSinceEpoch}'
              : null,
        ),
        field(
          'inventory_control_mode',
          'Stock',
          type: 'select',
          required: true,
          options: const {
            'UNTRACKED': 'Don’t track stock',
            'INVENTORY_CONTROLLED': 'Track how much I have',
          },
          fallback: 'UNTRACKED',
        ),
        if (widget.ingredient) ...[
          field('perishable', 'Goes off', type: 'bool'),
          field('requires_expiry', 'Track expiry dates', type: 'bool'),
        ],
        field(
          'status',
          'Ready to use',
          type: 'select',
          required: true,
          options: const {
            'ACTIVE': 'Yes, use it',
            'DRAFT': 'Not yet',
            'INACTIVE': 'No longer used',
          },
          fallback: 'ACTIVE',
        ),
        field('description', 'Notes', type: 'notes'),
      ],
      subtitle: widget.id == null
          ? (widget.ingredient
                ? 'Something your recipes use, like rice or oil.'
                : 'Something orders are packed in, like a food pack.')
          : null,
      submitLabel: widget.id == null ? 'Add' : 'Save',
      validate: (body) {
        if (body['requires_expiry'] == true && body['perishable'] != true) {
          return 'Turn on “Goes off” to track expiry dates.';
        }
        if ('${body['code']}'.length > 80 ||
            '${body['name']}'.length > 200 ||
            '${body['default_unit_code']}'.length > 80 ||
            '${body['description'] ?? ''}'.length > 4000) {
          return 'Some of the text is too long.';
        }
        return null;
      },
    );
    if (body == null || !mounted) return;
    body.removeWhere((key, value) => value == null);
    body['default_unit_code'] = '${body['default_unit_code']}'
        .trim()
        .toUpperCase();
    body['code'] = '${body['code']}'.trim().toUpperCase();
    final result = await c.save(
      method: widget.id == null ? 'POST' : 'PUT',
      route: widget.id == null ? base : '$base/{$idKey}',
      body: body,
      params: params,
      headerVersion: widget.id == null ? null : r['version'] as int,
    );
    await feedback(result);
    if (mounted && result != null && widget.id == null) await open(result);
  }

  Future<void> archive() async {
    if (!await confirmSettings(
          context,
          'Archive this $noun?',
          'It can’t be added to new recipes after this.',
          danger: true,
        ) ||
        !mounted) {
      return;
    }
    await feedback(
      await c.save(
        method: 'POST',
        route: '$base/{$idKey}/archive',
        body: {},
        params: params,
        headerVersion: c.record!['version'] as int,
      ),
    );
  }

  String unit(Object? u) => '${u ?? ''}'.toLowerCase();

  (String, int) state(Object? v) => switch ('$v') {
    'ACTIVE' => ('In use', 0),
    'DRAFT' => ('Not ready', 1),
    'INACTIVE' => ('Not used', 1),
    'ARCHIVED' => ('Archived', 1),
    _ => ('$v', 1),
  };

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, _) {
      final shown = c.rows
          .where(
            (r) => '${r['name']} ${r['code']}'.toLowerCase().contains(search),
          )
          .toList();
      final plural = widget.ingredient ? 'ingredients' : 'packaging items';
      return GrowPage(
        onRefresh: () => c.load(status: status),
        children: [
          if (c.loading)
            const PremiumSkeleton(detail: true)
          else ...[
            if (c.error != null) GrowNotice(c.error!, tone: GrowTone.danger),
            if (c.pending != null)
              GrowNotice(
                'Your last change hasn’t been confirmed yet.',
                tone: GrowTone.attention,
                action: c.blocked || c.busy ? null : 'Try again',
                onAction: () async => feedback(await c.save()),
              ),
            if (widget.id == null) ...[
              GrowTitle(
                widget.ingredient ? 'Ingredients' : 'Packaging',
                subtitle: widget.ingredient
                    ? 'Everything your recipes are made from.'
                    : 'What your orders are packed in.',
              ),
              if (c.rows.isNotEmpty ||
                  status.isNotEmpty ||
                  search.isNotEmpty) ...[
                SettingsAction(
                  'Add $noun',
                  busy: c.busy,
                  onPressed: c.allowed('POST', base) ? edit : null,
                ),
                const SizedBox(height: 20),
                TextField(
                  decoration: InputDecoration(
                    hintText: 'Search $plural',
                    prefixIcon: const Icon(Icons.search_rounded),
                  ),
                  onChanged: (v) {
                    setState(() => search = v.toLowerCase().trim());
                    searchTimer?.cancel();
                    searchTimer = Timer(const Duration(milliseconds: 400), () {
                      c.searchQuery = search;
                      unawaited(c.load(status: status));
                    });
                  },
                ),
                const SizedBox(height: 16),
                GrowFilters(
                  const {
                    '': 'All',
                    'ACTIVE': 'In use',
                    'DRAFT': 'Not ready',
                    'INACTIVE': 'Not used',
                    'ARCHIVED': 'Archived',
                  },
                  selected: status,
                  onSelect: (s) {
                    if (c.busy || c.pending != null) return;
                    setState(() => status = s);
                    unawaited(c.load(status: s));
                  },
                ),
              ],
              if (!c.stale && shown.isEmpty)
                search.isEmpty && status.isEmpty
                    ? GrowEmpty(
                        icon: widget.ingredient
                            ? Icons.eco_outlined
                            : Icons.takeout_dining_outlined,
                        title: 'No $plural yet',
                        message: widget.ingredient
                            ? 'Add what you cook with, so recipes can use them and you can track costs.'
                            : 'Add your packs, bags and cups so you know what each order uses.',
                        action: 'Add $noun',
                        onAction: c.allowed('POST', base) ? edit : null,
                      )
                    : const GrowEmpty(
                        icon: Icons.search_off_rounded,
                        title: 'No matches',
                        message: 'Try another search or filter.',
                      )
              else if (shown.isNotEmpty)
                SettingsGroup(
                  children: [
                    for (final r in shown)
                      Builder(
                        builder: (context) {
                          final (word, level) = state(r['status']);
                          return SettingsRow(
                            '${r['name']}',
                            subtitle: [
                              'Counted in ${unit(r['default_unit_code'])}',
                              if (r['inventory_control_mode'] ==
                                  'INVENTORY_CONTROLLED')
                                'Stock tracked',
                            ].join(' · '),
                            oneLine: true,
                            trailingWidget: level > 0
                                ? GrowTag(word, level: level)
                                : null,
                            onTap: () => open(r),
                          );
                        },
                      ),
                  ],
                ),
              if (c.rows.length == 200)
                const GrowNotice(
                  'Showing the first 200. Search to find the rest.',
                ),
            ] else if (c.record case final r?) ...[
              GrowTitle(
                '${r['name']}',
                subtitle: '${r['description'] ?? ''}'.isEmpty
                    ? null
                    : '${r['description']}',
                trailing: state(r['status']).$2 > 0
                    ? GrowTag(
                        state(r['status']).$1,
                        level: state(r['status']).$2,
                      )
                    : null,
              ),
              GrowFacts([
                (
                  'Measured by',
                  switch ('${r['measurement_family']}') {
                    'MASS' => 'Weight',
                    'VOLUME' => 'Liquid',
                    _ => 'Count',
                  },
                ),
                ('Usual unit', unit(r['default_unit_code'])),
                (
                  'Stock',
                  r['inventory_control_mode'] == 'INVENTORY_CONTROLLED'
                      ? 'Tracked'
                      : 'Not tracked',
                ),
                if (widget.ingredient) ...[
                  ('Goes off', r['perishable'] == true ? 'Yes' : 'No'),
                  (
                    'Expiry dates',
                    r['requires_expiry'] == true ? 'Tracked' : 'Not tracked',
                  ),
                ],
                ('Short code', '${r['code'] ?? ''}'),
              ]),
              SettingsGroup(
                children: [
                  SettingsRow(
                    'Buying units',
                    subtitle: 'E.g. one bag is 50 kg',
                    onTap: () => Navigator.push(
                      context,
                      setupRoute<void>(
                        MaterialSetupScreen(
                          runtime: widget.runtime,
                          ingredient: widget.ingredient,
                          material: r,
                        ),
                      ),
                    ),
                  ),
                  SettingsRow(
                    'Branches',
                    subtitle: 'Where it’s used and stocked',
                    onTap: () => Navigator.push(
                      context,
                      setupRoute<void>(
                        MaterialBranchesScreen(
                          runtime: widget.runtime,
                          ingredient: widget.ingredient,
                          material: r,
                        ),
                      ),
                    ),
                  ),
                  if (r['status'] != 'ARCHIVED')
                    SettingsRow(
                      'Edit details',
                      onTap: c.allowed('PUT', '$base/{$idKey}') ? edit : null,
                    ),
                ],
              ),
              if (r['status'] != 'ARCHIVED')
                SettingsGroup(
                  children: [
                    SettingsRow(
                      'Archive $noun',
                      danger: true,
                      onTap: c.allowed('POST', '$base/{$idKey}/archive')
                          ? archive
                          : null,
                    ),
                  ],
                ),
            ],
          ],
        ],
      );
    },
  );
}
