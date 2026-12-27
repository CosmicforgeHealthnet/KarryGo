import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/network/vendor_feature_api.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/recipes_workspace_controller.dart';
import 'recipe_requirements_screen.dart';

class RecipesWorkspaceScreen extends StatefulWidget {
  const RecipesWorkspaceScreen({
    super.key,
    required this.runtime,
    this.recipeId,
    this.versionId,
    this.branchId,
    this.view = 'recipes',
  });
  final VendorRuntime runtime;
  final String? recipeId, versionId, branchId;
  final String view;
  @override
  State<RecipesWorkspaceScreen> createState() => _RecipesWorkspaceScreenState();
}

class _RecipesWorkspaceScreenState extends State<RecipesWorkspaceScreen> {
  String get base => '/api/v1/vendor/recipes';
  String get recipePath => '$base/{recipeId}';
  String get versionPath => '$recipePath/versions/{versionId}';
  bool get cost => widget.view.startsWith('cost');
  String get path => switch (widget.view) {
    'cost-history' => '/api/v1/vendor/recipe-cost/recipes/{recipeId}/history',
    'cost-current' => '/api/v1/vendor/recipe-cost/recipes/{recipeId}',
    'cost-latest' => '/api/v1/vendor/recipe-cost/versions/{versionId}/latest',
    'cost-preview' => '/api/v1/vendor/recipe-cost/versions/{versionId}',
    _ =>
      widget.versionId != null
          ? versionPath
          : widget.recipeId != null
          ? recipePath
          : base,
  };
  Map<String, String> get params => {
    if (widget.recipeId != null) 'recipeId': widget.recipeId!,
    if (widget.versionId != null) 'versionId': widget.versionId!,
  };
  late final c = RecipesWorkspaceController(
    widget.runtime,
    path,
    parameters: params,
    branchId: widget.branchId,
    wrapper: widget.view == 'cost-history' ? 'snapshots' : null,
  );
  List<JsonObject> versions = [];
  final materialNames = <String, String>{};
  bool preparing = false, discovering = false;
  String status = '', search = '';
  Timer? searchTimer;
  JsonObject? get v => widget.versionId == null
      ? null
      : c.record?['version'] is Map
      ? jsonObject(c.record!['version'])
      : null;
  JsonObject? recipe;
  String? loadError;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void dispose() {
    searchTimer?.cancel();
    c.dispose();
    super.dispose();
  }

  Future<void> load({bool more = false}) async {
    setState(() => preparing = true);
    loadError = null;
    try {
      if (widget.recipeId != null && !cost) {
        final parent = jsonObject(await c.fetch(recipePath, params: params));
        c.validate(parent);
        if (parent['id'] != widget.recipeId) {
          throw const FormatException('Recipe mismatch');
        }
        recipe = parent;
      }
      await c.load(append: more, status: status);
      if (widget.recipeId != null &&
          widget.versionId == null &&
          !cost &&
          !c.stale) {
        versions = c.collection(
          await c.fetch('$recipePath/versions', params: params),
        );
        for (final row in versions) {
          c.validate(row);
          if (row['recipe_id'] != widget.recipeId) {
            throw const FormatException('Recipe version mismatch');
          }
        }
      }
      if (v != null) {
        for (final key in ['components', 'packaging_requirements']) {
          for (final line in c.collection(c.record![key])) {
            c.validate(line);
            if (line['recipe_version_id'] != widget.versionId) {
              throw const FormatException('Requirement version mismatch');
            }
          }
        }
      }
      if (v != null || cost) {
        await Future.wait([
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
                for (final row in c.collection(response.data)) {
                  c.validate(row);
                  materialNames['${row['id']}'] = '${row['name']}';
                }
              } catch (_) {}
            })(),
        ]);
      }
      if (v != null &&
          (v!['recipe_id'] != widget.recipeId ||
              v!['id'] != widget.versionId)) {
        throw const FormatException('Version mismatch');
      }
    } catch (_) {
      loadError =
          'Recipe details could not be loaded. Refresh before making changes.';
      c.stale = true;
      versions = [];
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> open({
    String? recipeId,
    String? versionId,
    String? branchId,
    String view = 'recipes',
  }) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        RecipesWorkspaceScreen(
          runtime: widget.runtime,
          recipeId: recipeId ?? widget.recipeId,
          versionId: versionId,
          branchId:
              branchId ?? widget.branchId ?? recipe?['branch_id'] as String?,
          view: view,
        ),
      ),
    );
    if (mounted) await load();
  }

  Future<JsonObject?> command(
    String method,
    String route,
    JsonObject body, {
    Map<String, String>? parameters,
    int? version,
    bool confirm = false,
    bool danger = false,
    Map<String, String> query = const {},
  }) async {
    final what = route.endsWith('/archive')
        ? (
            'Archive this recipe?',
            'It moves to Archived. You can still see it there.',
          )
        : route.endsWith('/retire')
        ? (
            'Retire this version?',
            'It stops being used. You can turn on another version.',
          )
        : route.endsWith('/activate')
        ? (
            'Turn on this version?',
            'It becomes the recipe your kitchen uses and costs from.',
          )
        : route.endsWith('/snapshots')
        ? (
            'Save this cost?',
            'We keep a record of it so you can compare later.',
          )
        : ('Remove everything?', 'This clears the list for this version.');
    if (confirm &&
        (!await confirmSettings(context, what.$1, what.$2, danger: danger) ||
            !mounted)) {
      return null;
    }
    final result = await c.save(
      method: method,
      route: route,
      body: body,
      params: parameters ?? params,
      headerVersion: version,
      query: query,
    );
    if (!mounted) return result;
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

  List<JsonObject> objects(Object? data, String key) {
    if (data is Map) data = data[key] ?? data['items'];
    return c.collection(data);
  }

  Future<List<JsonObject>> catalogueList(
    VendorFeatureApi api,
    String route,
    String key, {
    Map<String, String> params = const {},
    Map<String, String> query = const {},
  }) async {
    final result = <JsonObject>[];
    final fields = api
        .operation('GET', route)
        .parametersIn('query')
        .map((p) => p['name'])
        .toSet();
    while (true) {
      final response = await api.request(
        'GET',
        route,
        pathParameters: params,
        query: {
          for (final e in query.entries)
            if (fields.contains(e.key)) e.key: e.value,
          if (fields.contains('limit')) 'limit': '100',
          if (fields.contains('offset')) 'offset': '${result.length}',
        },
      );
      final next = objects(response.data, key);
      result.addAll(next);
      if (!fields.contains('offset') || next.length < 100) return result;
    }
  }

  Future<void> createRecipe() async {
    final kind = await growPick(context, 'What is the recipe for?', const {
      'FOOD_ITEM': 'A dish on your menu',
      'PASTRY_PRODUCT': 'A pastry or cake',
      'CLOUD_KITCHEN_PACKAGE': 'A cloud kitchen package',
    });
    if (kind == null || kind.isEmpty || !mounted) return;
    final type = {'target_type': kind};
    setState(() => discovering = true);
    // Loading every dish can take a moment, so say so instead of looking stuck.
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
    var loaderOpen = true;
    void closeLoader() {
      if (loaderOpen && mounted) {
        loaderOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    try {
      final app = widget.runtime.backend;
      final targets = <JsonObject>[];
      if (type['target_type'] == 'FOOD_ITEM') {
        final menus = await catalogueList(
          app.foodCatalogueApi,
          '/api/v1/vendor/food/menus',
          'menus',
        );
        for (final menu in menus) {
          final sections = await catalogueList(
            app.foodCatalogueApi,
            '/api/v1/vendor/food/menus/{menuId}/sections',
            'sections',
            params: {'menuId': '${menu['id']}'},
          );
          for (final section in sections) {
            targets.addAll(
              await catalogueList(
                app.foodCatalogueApi,
                '/api/v1/vendor/food/menus/{menuId}/sections/{sectionId}/items',
                'items',
                params: {
                  'menuId': '${menu['id']}',
                  'sectionId': '${section['id']}',
                },
              ),
            );
          }
        }
      } else if (type['target_type'] == 'PASTRY_PRODUCT') {
        targets.addAll(
          await catalogueList(
            app.pastryApi,
            '/api/v1/vendor/pastry/products',
            'products',
          ),
        );
      } else {
        targets.addAll(
          await catalogueList(
            app.cloudKitchenApi,
            '/api/v1/vendor/cloud-kitchen/bulk-packages',
            'packages',
          ),
        );
      }
      final active = targets
          .where((r) => r['status'] != 'ARCHIVED' && r['status'] != 'INACTIVE')
          .toList();
      closeLoader();
      if (!mounted) return;
      if (active.isEmpty) {
        await settingsFeedback(
          context,
          title: switch (type['target_type']) {
            'PASTRY_PRODUCT' => 'No pastry products yet',
            'CLOUD_KITCHEN_PACKAGE' => 'No cloud kitchen packages yet',
            _ => 'No dishes on your menu yet',
          },
          message:
              'Add it to your catalogue first, then come back to add its recipe.',
          warning: true,
        );
        return;
      }
      final mock = widget.runtime.mode == VendorDataMode.mock;
      final body = await purchaseForm(
        context,
        'New recipe',
        [
          PurchaseField(
            'target_ref',
            'Dish or product',
            kind: 'select',
            required: true,
            options: purchaseChoices(active),
            initial: mock ? active.first['id'] : null,
          ),
          PurchaseField(
            'name',
            'Recipe name',
            required: true,
            initial: mock ? 'Kitchen preparation' : null,
            hint: 'E.g. “Party jollof, 10 portions”.',
          ),
          const PurchaseField(
            'internal_description',
            'Notes for your team',
            kind: 'notes',
          ),
        ],
        subtitle: 'Link it to what you sell. You add ingredients next.',
        submitLabel: 'Create recipe',
        validate: (body) =>
            '${body['name']}'.length > 200 ||
                '${body['internal_description'] ?? ''}'.length > 4000
            ? 'Shorten the name or description.'
            : null,
      );
      if (body == null || !mounted) return;
      body['target_type'] = type['target_type'];
      if (type['target_type'] == 'FOOD_ITEM') {
        final variants = await catalogueList(
          app.foodCatalogueApi,
          '/api/v1/vendor/food/items/{itemId}/variants',
          'variants',
          params: {'itemId': '${body['target_ref']}'},
        );
        if (variants.isNotEmpty && mounted) {
          final selected = await growPick(context, 'Which size or option?', {
            '': 'The standard dish',
            ...purchaseChoices(variants),
          }, selected: '');
          if (selected == null) return;
          body['target_variant_ref'] = selected;
        }
      }
      if (!mounted) return;
      final result = await command('POST', base, body);
      if (result != null && mounted) {
        await open(
          recipeId: '${result['id']}',
          branchId: '${result['branch_id']}',
        );
      }
    } catch (_) {
      closeLoader();
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Couldn’t load your catalogue',
          message: 'Check your connection, then try again.',
          warning: true,
        );
      }
    } finally {
      closeLoader();
      if (mounted) setState(() => discovering = false);
    }
  }

  Future<void> versionForm({bool edit = false}) async {
    final row = edit ? v! : <String, dynamic>{};
    final mock = widget.runtime.mode == VendorDataMode.mock && !edit;
    final body = await purchaseForm(
      context,
      edit ? 'What it makes' : 'New version',
      [
        PurchaseField(
          'expected_output_numerator',
          'Makes how many',
          kind: 'number',
          required: true,
          min: 1,
          initial: row['expected_output_numerator'] ?? (mock ? 1 : null),
        ),
        PurchaseField(
          'output_unit_code',
          'Of what',
          required: true,
          initial: row['output_unit_code'] ?? (mock ? 'SERVING' : 'SERVING'),
          hint: 'E.g. serving, plate, tray, litre.',
        ),
        PurchaseField(
          'serving_count',
          'Servings',
          kind: 'number',
          initial: row['serving_count'] ?? (mock ? 1 : null),
        ),
        PurchaseField(
          'expected_waste_bps',
          'Expected waste',
          kind: 'percent',
          required: true,
          max: 9999,
          initial: row['expected_waste_bps'] ?? 0,
          hint: 'What usually gets lost while cooking.',
        ),
        PurchaseField(
          'internal_notes',
          'Notes for the kitchen',
          kind: 'notes',
          initial: row['internal_notes'],
        ),
        PurchaseField(
          'expected_output_denominator',
          'Divided by',
          kind: 'number',
          required: true,
          min: 1,
          initial: row['expected_output_denominator'] ?? 1,
          hint: 'Leave as 1 unless it makes a fraction.',
        ),
      ],
      subtitle: edit
          ? null
          : 'Say how much one batch makes. You add ingredients next.',
      submitLabel: edit ? 'Save' : 'Create version',
      validate: (body) =>
          '${body['output_unit_code']}'.length > 80 ||
              '${body['internal_notes'] ?? ''}'.length > 4000
          ? 'Shorten the unit or notes.'
          : null,
    );
    if (body == null || !mounted) return;
    body.removeWhere((key, value) => value == null);
    body['output_unit_code'] = '${body['output_unit_code']}'.toUpperCase();
    final result = await command(
      edit ? 'PUT' : 'POST',
      edit ? versionPath : '$recipePath/versions',
      body,
      version: edit ? row['version'] as int : null,
    );
    if (!edit && result != null && mounted) {
      await open(versionId: '${result['id']}');
    }
  }

  Future<void> requirements(bool packaging) async {
    final rows = c.collection(
      c.record![packaging ? 'packaging_requirements' : 'components'],
    );
    final result = await Navigator.push<List<JsonObject>>(
      context,
      setupRoute<List<JsonObject>>(
        RecipeRequirementsScreen(
          runtime: widget.runtime,
          packaging: packaging,
          initial: rows,
        ),
      ),
    );
    if (result == null || !mounted) return;
    await command(
      'PUT',
      '$versionPath/${packaging ? 'packaging' : 'components'}',
      {packaging ? 'requirements' : 'components': result},
      version: v!['version'] as int,
      confirm: result.isEmpty,
      danger: result.isEmpty,
    );
  }

  Future<JsonObject?> validation() async {
    final result = await c.save(
      method: 'POST',
      route: '$versionPath/validate',
      body: {},
      params: params,
    );
    if (!mounted) return null;
    if (result == null) {
      await settingsFeedback(
        context,
        title: 'Couldn’t check it',
        message: c.error ?? 'Please try again.',
        warning: true,
      );
      return null;
    }
    final issues = c.collection(result['issues']);
    await settingsSheet<void>(
      context,
      Builder(
        builder: (context) {
          final st = SettingsStyle(context);
          final ok = result['valid'] == true;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                ok ? 'All good' : 'A few things to fix',
                style: st.t(20, w: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                ok
                    ? 'This version is ready to turn on.'
                    : 'Fix these, then check again.',
                style: st.t(14, c: st.muted),
              ),
              const SizedBox(height: 16),
              for (final issue in issues)
                GrowNotice('${issue['message']}', tone: GrowTone.attention),
            ],
          );
        },
      ),
      footer: SettingsAction('Done', onPressed: () => Navigator.pop(context)),
    );
    return result;
  }

  Future<void> lifecycle(String action) async {
    if (action == 'activate') {
      final result = await validation();
      if (result?['valid'] != true || !mounted) return;
    }
    await command(
      'POST',
      '$versionPath/$action',
      {},
      version: v!['version'] as int,
      confirm: true,
      danger: action == 'retire',
    );
  }

  Future<void> scale() async {
    final body = await purchaseForm(context, 'Bigger or smaller batch', [
      PurchaseField(
        'output_numerator',
        'How many do you want to make',
        kind: 'number',
        required: true,
        min: 1,
        initial: v!['expected_output_numerator'],
      ),
      PurchaseField(
        'output_denominator',
        'Divided by',
        kind: 'number',
        required: true,
        min: 1,
        initial: v!['expected_output_denominator'],
      ),
      PurchaseField(
        'output_unit_code',
        'Of what',
        kind: 'select',
        required: true,
        options: {'${v!['output_unit_code']}': '${v!['output_unit_code']}'},
        initial: v!['output_unit_code'],
      ),
    ], submitLabel: 'Work it out');
    if (body == null || !mounted) return;
    final result = await c.save(
      method: 'POST',
      route: '$versionPath/scale',
      body: body,
      params: params,
    );
    if (!mounted) return;
    if (result == null) {
      await settingsFeedback(
        context,
        title: 'Couldn’t work it out',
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
              Text('You’ll need', style: st.t(20, w: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                'For ${qty(body['output_numerator'], body['output_denominator'])} ${unit(body['output_unit_code'])}. Your recipe stays the same.',
                style: st.t(14, c: st.muted),
              ),
              const SizedBox(height: 16),
              SettingsGroup(
                children: [
                  for (final r in c.collection(result['requirements']))
                    SettingsRow(
                      materialNames['${r['reference_id']}'] ??
                          (r['kind'] == 'PACKAGING'
                              ? 'Packaging'
                              : 'Ingredient'),
                      trailing:
                          '${qty(r['quantity_numerator'], r['quantity_denominator'])} ${unit(r['unit_code'])}'
                              .trim(),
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

  String qty(Object? n, Object? d) {
    final a = n is num ? n : num.tryParse('$n') ?? 0;
    final b = d is num && d != 0 ? d : num.tryParse('$d') ?? 1;
    final v = a / (b == 0 ? 1 : b);
    return v == v.roundToDouble()
        ? growNumber(v)
        : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  }

  String unit(Object? code) {
    final u = '${code ?? ''}'.toLowerCase().replaceAll('_', ' ');
    return switch (u) {
      'serving' => 'servings',
      'portion' => 'portions',
      'piece' || 'pc' || 'pcs' => 'pieces',
      'each' || 'ea' => '',
      _ => u,
    };
  }

  (String, int) state(Object? s) => switch ('$s') {
    'ACTIVE' => ('In use', 0),
    'DRAFT' => ('Draft', 1),
    'RETIRED' => ('Retired', 1),
    'ARCHIVED' => ('Archived', 1),
    _ => (dashboardLabel(s), 1),
  };

  String money(Object? minor, Object? currency) =>
      minor == null ? '–' : growMoney(minor, currency ?? 'NGN');

  Widget costCard(JsonObject r) {
    final st = SettingsStyle(context);
    final cur = r['currency'] ?? 'NGN';
    final lines = c.collection(r['components']);
    final complete = '${r['completeness']}' == 'COMPLETE';
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!complete)
            const GrowNotice(
              'Some ingredients have no price yet, so this total is lower than the real cost.',
              tone: GrowTone.attention,
            ),
          GrowStats(
            [
              (money(r['total_cost_minor'], cur), 'Total cost'),
              if (r['cost_per_serving_minor'] != null)
                (money(r['cost_per_serving_minor'], cur), 'Per serving'),
              if (r['cost_per_serving_minor'] == null &&
                  r['cost_per_unit_minor'] != null)
                (money(r['cost_per_unit_minor'], cur), 'Per unit'),
            ],
            footer: r['calculated_at'] == null
                ? null
                : 'Worked out ${growWhen(r['calculated_at']).toLowerCase()}',
          ),
          const SizedBox(height: 20),
          GrowFacts(title: 'Where the cost comes from', [
            ('Ingredients', money(r['ingredient_cost_minor'], cur)),
            ('Packaging', money(r['packaging_cost_minor'], cur)),
            ('Expected waste', money(r['waste_cost_minor'], cur)),
          ]),
          if (lines.isNotEmpty)
            SettingsGroup(
              title: 'Each item',
              children: [
                for (final line in lines)
                  SettingsRow(
                    materialNames['${line['subject_ref']}'] ??
                        (line['subject_type'] == 'PACKAGING_MATERIAL'
                            ? 'Packaging'
                            : 'Ingredient'),
                    subtitle: line['incomplete_reason'] != null
                        ? 'No price yet'
                        : null,
                    trailing: line['component_cost_minor'] == null
                        ? '–'
                        : money(
                            line['component_cost_minor'],
                            line['currency'] ?? cur,
                          ),
                  ),
              ],
            ),
          if (lines.isEmpty && r['total_cost_minor'] == null)
            Text(
              'Add ingredients with prices to see the cost.',
              style: st.t(14, c: st.muted),
            ),
        ],
      ),
    );
  }

  List<Widget> listPage() {
    return [
      const GrowTitle(
        'Recipes',
        subtitle:
            'What goes into each dish, so you know what to buy and what it costs.',
      ),
      if (c.rows.isNotEmpty || status.isNotEmpty || search.isNotEmpty) ...[
        SettingsAction(
          'New recipe',
          busy: discovering || c.busy,
          onPressed: c.writable && !discovering ? createRecipe : null,
        ),
        const SizedBox(height: 20),
        TextField(
          decoration: const InputDecoration(
            hintText: 'Search recipes',
            prefixIcon: Icon(Icons.search_rounded),
          ),
          onChanged: (value) {
            setState(() => search = value.trim());
            searchTimer?.cancel();
            searchTimer = Timer(const Duration(milliseconds: 400), () {
              c.searchQuery = search;
              unawaited(load());
            });
          },
        ),
        const SizedBox(height: 16),
        GrowFilters(
          const {'': 'All', 'ACTIVE': 'Active', 'ARCHIVED': 'Archived'},
          selected: status,
          onSelect: (s) {
            setState(() => status = s);
            unawaited(load());
          },
        ),
      ],
      if (!c.stale && c.rows.isEmpty)
        status.isEmpty && search.isEmpty
            ? GrowEmpty(
                icon: Icons.menu_book_outlined,
                title: 'No recipes yet',
                message:
                    'Pick a dish from your menu and list what goes into it. We’ll work out the cost for you.',
                action: 'Add a recipe',
                onAction: c.writable && !discovering ? createRecipe : null,
              )
            : const GrowEmpty(
                icon: Icons.search_off_rounded,
                title: 'No matches',
                message: 'Try another search or filter.',
              )
      else if (c.rows.isNotEmpty)
        SettingsGroup(
          children: [
            for (final r in c.rows)
              SettingsRow(
                '${r['name']}',
                subtitle: switch ('${r['target_type']}') {
                  'PASTRY_PRODUCT' => 'Pastry product',
                  'CLOUD_KITCHEN_PACKAGE' => 'Cloud kitchen package',
                  _ => 'Menu dish',
                },
                trailingWidget: r['status'] == 'ARCHIVED'
                    ? const GrowTag('Archived')
                    : null,
                onTap: () =>
                    open(recipeId: '${r['id']}', branchId: '${r['branch_id']}'),
              ),
          ],
        ),
    ];
  }

  List<Widget> recipePage(JsonObject row) {
    final active = versions.where((r) => r['status'] == 'ACTIVE').firstOrNull;
    final drafts = versions.where((r) => r['status'] == 'DRAFT').toList();
    final archived = row['status'] == 'ARCHIVED';
    return [
      GrowTitle(
        '${row['name']}',
        subtitle: '${row['internal_description'] ?? ''}'.isEmpty
            ? null
            : '${row['internal_description']}',
        trailing: archived ? const GrowTag('Archived') : null,
      ),
      if (active == null && !archived)
        GrowNotice(
          drafts.isEmpty
              ? 'Start a version and list its ingredients. Turn it on when it’s right.'
              : 'Your draft isn’t in use yet. Open it, check it and turn it on.',
          tone: GrowTone.attention,
        ),
      if (active != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: GrowStats([
            (
              '${qty(active['expected_output_numerator'], active['expected_output_denominator'])} ${unit(active['output_unit_code'])}'
                  .trim(),
              'Makes',
            ),
            (
              '${((active['expected_waste_bps'] as num? ?? 0) / 100).toStringAsFixed(0)}%',
              'Expected waste',
            ),
          ], footer: 'Version ${active['version_number']} is in use'),
        ),
      if (versions.isNotEmpty)
        SettingsGroup(
          title: 'Versions',
          children: [
            for (final r in versions)
              Builder(
                builder: (context) {
                  final (word, level) = state(r['status']);
                  return SettingsRow(
                    'Version ${r['version_number']}',
                    subtitle: r['created_at'] == null
                        ? null
                        : 'Made ${growDate(r['created_at'])}',
                    trailingWidget: GrowTag(word, level: level),
                    onTap: () => open(versionId: '${r['id']}'),
                  );
                },
              ),
          ],
        ),
      if (!archived)
        SettingsAction(
          versions.isEmpty ? 'Start the first version' : 'New version',
          secondary: versions.isNotEmpty,
          busy: c.busy,
          onPressed: c.writable ? () => versionForm() : null,
        ),
      const SizedBox(height: 24),
      SettingsGroup(
        title: 'Cost',
        children: [
          if (active != null)
            SettingsRow(
              'What it costs now',
              onTap: () =>
                  open(branchId: '${row['branch_id']}', view: 'cost-current'),
            ),
          SettingsRow(
            'Saved costs',
            subtitle: 'Costs you saved over time',
            onTap: () => open(view: 'cost-history'),
          ),
        ],
      ),
      if (!archived)
        SettingsGroup(
          children: [
            SettingsRow(
              'Archive recipe',
              subtitle: active != null
                  ? 'Retire the version in use first'
                  : null,
              danger: true,
              onTap: c.writable && active == null
                  ? () => command(
                      'POST',
                      '$recipePath/archive',
                      {},
                      version: row['version'] as int,
                      confirm: true,
                      danger: true,
                    )
                  : null,
            ),
          ],
        ),
    ];
  }

  List<Widget> versionPage(JsonObject ver) {
    final st = SettingsStyle(context);
    final draft = ver['status'] == 'DRAFT';
    final (word, level) = state(ver['status']);
    final editable = c.writable && recipe?['status'] != 'ARCHIVED';
    Widget lines(bool packaging) {
      final rows = c.collection(
        c.record![packaging ? 'packaging_requirements' : 'components'],
      );
      final id = packaging ? 'packaging_material_id' : 'ingredient_id';
      return SettingsGroup(
        title: packaging ? 'Packaging' : 'Ingredients',
        children: [
          if (rows.isEmpty)
            SettingsRow(
              packaging ? 'No packaging added' : 'No ingredients added',
              subtitle: draft ? 'Tap to add' : null,
              onTap: draft && editable ? () => requirements(packaging) : null,
            ),
          for (final line in rows)
            SettingsRow(
              materialNames['${line[id]}'] ??
                  (packaging ? 'Packaging item' : 'Ingredient'),
              trailing:
                  '${qty(line['quantity_numerator'], line['quantity_denominator'])} ${unit(line['unit_code'])}'
                      .trim(),
              subtitle:
                  line['normalization_status'] != null &&
                      line['normalization_status'] != 'NORMALIZED'
                  ? 'Unit needs checking'
                  : null,
            ),
          if (rows.isNotEmpty && draft)
            SettingsRow(
              packaging ? 'Edit packaging' : 'Edit ingredients',
              onTap: editable ? () => requirements(packaging) : null,
            ),
        ],
      );
    }

    return [
      GrowTitle(
        'Version ${ver['version_number']}',
        subtitle: '${recipe?['name'] ?? ''}',
        trailing: GrowTag(word, level: level),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats([
          (
            '${qty(ver['expected_output_numerator'], ver['expected_output_denominator'])} ${unit(ver['output_unit_code'])}'
                .trim(),
            'Makes',
          ),
          if (ver['serving_count'] != null)
            (growNumber(ver['serving_count']), 'Servings'),
          (
            '${((ver['expected_waste_bps'] as num? ?? 0) / 100).toStringAsFixed(0)}%',
            'Waste',
          ),
        ]),
      ),
      if ('${ver['internal_notes'] ?? ''}'.isNotEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          margin: const EdgeInsets.only(bottom: 24),
          decoration: st.box(),
          child: Text(
            '${ver['internal_notes']}',
            style: st.t(15).copyWith(height: 1.5),
          ),
        ),
      lines(false),
      lines(true),
      if (draft) ...[
        SettingsAction(
          'Check and turn on',
          busy: c.busy,
          onPressed: editable ? () => lifecycle('activate') : null,
        ),
        const SizedBox(height: 24),
      ],
      SettingsGroup(
        children: [
          SettingsRow(
            'See the cost',
            onTap: () => open(
              versionId: widget.versionId,
              branchId: '${recipe!['branch_id']}',
              view: 'cost-preview',
            ),
          ),
          if (c.writable)
            SettingsRow(
              'Make a bigger or smaller batch',
              subtitle: 'See how much of each you need',
              onTap: scale,
            ),
          if (draft) ...[
            SettingsRow(
              'Edit what it makes',
              onTap: editable ? () => versionForm(edit: true) : null,
            ),
            SettingsRow(
              'Check for problems',
              onTap: c.writable ? validation : null,
            ),
          ],
        ],
      ),
      if (ver['status'] == 'ACTIVE')
        SettingsGroup(
          children: [
            SettingsRow(
              'Retire this version',
              subtitle: 'Stop using it',
              danger: true,
              onTap: c.writable ? () => lifecycle('retire') : null,
            ),
          ],
        ),
    ];
  }

  List<Widget> costPage() => [
    GrowTitle(
      switch (widget.view) {
        'cost-history' => 'Saved costs',
        'cost-latest' => 'Last saved cost',
        'cost-preview' => 'Cost of this version',
        _ => 'What it costs now',
      },
      subtitle: switch (widget.view) {
        'cost-history' => 'Costs you saved, newest first.',
        'cost-preview' => 'Based on today’s ingredient prices.',
        _ => null,
      },
    ),
    if (c.record != null) costCard(c.record!),
    for (final r in c.rows) costCard(r),
    if (!c.stale && c.record == null && c.rows.isEmpty)
      const GrowEmpty(
        icon: Icons.receipt_long_outlined,
        title: 'No saved costs yet',
        message: 'Open a version, see its cost and save it to keep a record.',
      ),
    if (widget.view == 'cost-preview') ...[
      SettingsAction(
        'Save this cost',
        busy: c.busy,
        onPressed: c.writable
            ? () => command(
                'POST',
                '/api/v1/vendor/recipe-cost/versions/{versionId}/snapshots',
                {},
                parameters: {'versionId': widget.versionId!},
                query: {'branch_id': widget.branchId!},
                confirm: true,
              )
            : null,
      ),
      const SizedBox(height: 12),
      SettingsGroup(
        children: [
          SettingsRow(
            'Last saved cost',
            onTap: () => open(versionId: widget.versionId, view: 'cost-latest'),
          ),
        ],
      ),
    ],
  ];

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
              'Couldn’t load this recipe. Pull down to try again.',
              tone: GrowTone.danger,
              action: 'Try again',
              onAction: load,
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
          if (cost)
            ...costPage()
          else if (widget.recipeId == null)
            ...listPage()
          else if (widget.versionId == null && c.record != null)
            ...recipePage(c.record!)
          else if (v != null)
            ...versionPage(v!),
          if (c.hasMore)
            SettingsAction(
              'Show more',
              secondary: true,
              onPressed: c.busy ? null : () => load(more: true),
            ),
        ],
      ],
    ),
  );
}
