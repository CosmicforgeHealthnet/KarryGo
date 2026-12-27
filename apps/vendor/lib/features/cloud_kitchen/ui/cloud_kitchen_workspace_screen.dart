import '../../dashboard/ui/dashboard_format.dart' show dashboardMoney;
import '../../pastry/ui/pastry_configuration_screen.dart'
    show PastrySavedRequirementsScreen;
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../../core/network/vendor_feature_api.dart';
import '../../crm/ui/crm_editors.dart';
import '../../crm/ui/crm_design.dart' show crmLabel;
import '../../onboarding/ui/setup_design.dart';
import '../../production/ui/production_form_screen.dart';
import '../../production/ui/production_capacity_controls_screen.dart';
import '../../production/ui/production_operations_screen.dart';
import '../../production/ui/production_reservation_screen.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../support/ui/order_support_screen.dart' show supportDate;
import '../state/cloud_kitchen_workspace_controller.dart';

enum KitchenArea { packages, plans, settings, occurrences }

extension KitchenAreaInfo on KitchenArea {
  String get title => switch (this) {
    KitchenArea.packages => 'Bulk packages',
    KitchenArea.plans => 'Company plans',
    KitchenArea.settings => 'Kitchen settings',
    KitchenArea.occurrences => 'Upcoming dates',
  };
  String get collection => switch (this) {
    KitchenArea.packages => 'bulk-packages',
    KitchenArea.plans => 'corporate-plans',
    KitchenArea.settings => 'settings',
    KitchenArea.occurrences => 'corporate-plans/{planId}/occurrences',
  };
  IconData get icon => switch (this) {
    KitchenArea.packages => Icons.takeout_dining_outlined,
    KitchenArea.plans => Icons.event_repeat_rounded,
    KitchenArea.settings => Icons.tune_rounded,
    KitchenArea.occurrences => Icons.calendar_month_outlined,
  };
  String get idKey => this == KitchenArea.packages
      ? 'packageId'
      : this == KitchenArea.settings
      ? 'branchId'
      : 'planId';
}

class CloudKitchenHub extends StatelessWidget {
  const CloudKitchenHub({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  Widget build(BuildContext context) {
    void go(Widget w) => Navigator.push(context, setupRoute<void>(w));
    return GrowPage(
      children: [
        const GrowTitle(
          'Cloud kitchen',
          subtitle: 'Big orders, meal packs and regular meals for companies.',
        ),
        SettingsGroup(
          children: [
            SettingsRow(
              'Bulk packages',
              icon: Icons.takeout_dining_outlined,
              subtitle: 'Meal packs priced by quantity',
              onTap: () => go(
                CloudKitchenWorkspaceScreen(
                  runtime: runtime,
                  area: KitchenArea.packages,
                ),
              ),
            ),
            SettingsRow(
              'Company plans',
              icon: Icons.event_repeat_rounded,
              subtitle: 'Regular meals for offices and schools',
              onTap: () => go(
                CloudKitchenWorkspaceScreen(
                  runtime: runtime,
                  area: KitchenArea.plans,
                ),
              ),
            ),
            SettingsRow(
              'Kitchen settings',
              icon: Icons.tune_rounded,
              subtitle: 'Notice needed and booking rules',
              onTap: () => go(
                CloudKitchenWorkspaceScreen(
                  runtime: runtime,
                  area: KitchenArea.settings,
                ),
              ),
            ),
          ],
        ),
        SettingsGroup(
          children: [
            SettingsRow(
              'Kitchen preparation',
              icon: Icons.soup_kitchen_outlined,
              subtitle: 'What the kitchen is making',
              onTap: () => go(ProductionOperationsScreen(runtime: runtime)),
            ),
            SettingsRow(
              'Set up capacity',
              icon: Icons.donut_large_rounded,
              subtitle: 'How much your kitchen can make',
              onTap: () => go(ProductionControlsHub(runtime: runtime)),
            ),
          ],
        ),
      ],
    );
  }
}

class CloudKitchenWorkspaceScreen extends StatefulWidget {
  const CloudKitchenWorkspaceScreen({
    super.key,
    required this.runtime,
    required this.area,
    this.id,
    this.planId,
  });
  final VendorRuntime runtime;
  final KitchenArea area;
  final String? id, planId;
  @override
  State<CloudKitchenWorkspaceScreen> createState() =>
      _CloudKitchenWorkspaceScreenState();
}

class _CloudKitchenWorkspaceScreenState
    extends State<CloudKitchenWorkspaceScreen> {
  KitchenArea get area => widget.area;
  String? branchId;
  String get base => '$cloudKitchenBase/${area.collection}';
  String get detail => '$base/{${area.idKey}}';
  Map<String, String> get params => {
    if (widget.id != null) area.idKey: widget.id!,
    if (widget.planId != null) 'planId': widget.planId!,
    'branchId': ?branchId,
  };
  late final c = CloudKitchenWorkspaceController(
    widget.runtime,
    area == KitchenArea.settings
        ? '$base/{branchId}'
        : widget.id == null
        ? base
        : detail,
    parameters: {
      if (widget.id != null) area.idKey: widget.id!,
      if (widget.planId != null) 'planId': widget.planId!,
    },
  );
  List<JsonObject> branches = [], bands = [], components = [];
  final itemNames = <String, String>{};
  String? readError, currency;
  bool get decimalCurrency => const {
    'NGN',
    'USD',
    'GBP',
    'EUR',
    'GHS',
    'KES',
    'ZAR',
  }.contains(currency);
  String price(Object? value) => decimalCurrency
      ? dashboardMoney(value, currency)
      : '$currency $value minor units';
  bool preparing = false, evidenceReady = false, readingCloud = false;
  String? action;
  String filter = 'ACTIVE';
  bool get mock => widget.runtime.mode == VendorDataMode.mock;
  bool get single => widget.id != null || area == KitchenArea.settings;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<List<JsonObject>> list(
    VendorFeatureApi api,
    String path,
    String wrapper, {
    Map<String, String> parameters = const {},
    Map<String, String> query = const {},
  }) async {
    final fields = api
        .operation('GET', path)
        .parametersIn('query')
        .map((p) => p['name'])
        .toSet();
    final rows = <JsonObject>[];
    while (true) {
      final r = await api.request(
        'GET',
        path,
        pathParameters: parameters,
        query: {
          for (final e in query.entries)
            if (fields.contains(e.key)) e.key: e.value,
          if (fields.contains('limit')) 'limit': '200',
          if (fields.contains('offset')) 'offset': '${rows.length}',
        },
      );
      final value = r.data is List ? r.data : jsonObject(r.data)[wrapper];
      final next = c.collection(value);
      rows.addAll(next);
      if (!fields.contains('offset')) return rows;
      final data = r.data is Map ? jsonObject(r.data) : <String, dynamic>{};
      if (data['has_more'] != true &&
          jsonObject(data['pagination'] ?? {})['has_more'] != true &&
          next.length < 200) {
        return rows;
      }
      if (next.isEmpty) throw const FormatException('Incomplete selection');
    }
  }

  Future<void> load() async {
    if (readingCloud || !mounted) return;
    readingCloud = true;
    if (mounted) {
      setState(() {
        readError = null;
        evidenceReady = false;
      });
    }
    try {
      final settings = SettingsController(c.app, SettingsKind.branches);
      try {
        branches = await settings.all(
          '/api/v1/vendor/businesses/{businessId}/branches',
          settings.scope,
        );
      } finally {
        settings.dispose();
      }
      final eligible = <JsonObject>[];
      for (final b in branches) {
        final result = await c.app.businessApi.request(
          'GET',
          '/api/v1/vendor/businesses/{businessId}/branches/{branchId}/capabilities',
          pathParameters: {
            'businessId': c.app.scope.vendorId!,
            'branchId': '${b['id']}',
          },
        );
        final value = result.data is List
            ? result.data
            : jsonObject(result.data)['items'];
        if (c
            .collection(value)
            .any(
              (v) =>
                  v['capability_type'] == 'CLOUD_KITCHEN' &&
                  v['status'] == 'ACTIVE',
            )) {
          eligible.add(b);
        }
      }
      branches = eligible;
      if (area == KitchenArea.settings) {
        branchId ??= branches.firstOrNull?['id'] as String?;
        if (branchId == null) {
          if (mounted) {
            setState(
              () => readError =
                  'Enable cloud kitchen for a branch to configure its kitchen.',
            );
          }
          return;
        }
        c.parameters['branchId'] = branchId!;
      }
      await c.load();
      if (c.error != null || !mounted) return;
      if (area == KitchenArea.packages && single) {
        final results = await Future.wait([
          c.fetch('$detail/bands', params: params),
          c.fetch('$detail/components', params: params),
        ]);
        currency = await kitchenCurrency('${c.record!['branch_id']}');
        bands = c.collection(results[0]);
        components = c.collection(results[1]);
        for (final component in components) {
          try {
            final item = (await c.app.foodCatalogueApi.request(
              'GET',
              '/api/v1/vendor/food/items/{itemId}',
              pathParameters: {'itemId': '${component['item_ref']}'},
            )).object;
            itemNames['${component['item_ref']}'] = '${item['name']}';
          } catch (_) {
            itemNames['${component['item_ref']}'] = 'Item unavailable';
          }
        }
      }
      if (mounted) setState(() => evidenceReady = true);
    } catch (e) {
      if (mounted) {
        setState(
          () => readError =
              'Kitchen data could not be loaded. Refresh before making changes.',
        );
      }
    } finally {
      if (mounted) setState(() => readingCloud = false);
    }
  }

  Future<void> open(KitchenArea area, {String? id, String? planId}) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        CloudKitchenWorkspaceScreen(
          runtime: widget.runtime,
          area: area,
          id: id,
          planId: planId,
        ),
      ),
    );
    if (mounted) await load();
  }

  Future<void> feedback(
    String message, {
    bool success = false,
    bool warning = false,
  }) => settingsFeedback(
    context,
    title: success ? 'Saved' : 'Please check',
    message: success ? '' : message,
    success: success,
    warning: warning || !success,
  );

  Future<JsonObject?> change(
    String method,
    String route,
    JsonObject body, {
    Map<String, String> extra = const {},
  }) async {
    setState(() => action = route);
    final saved = await c.save(
      method: method,
      route: route,
      body: body,
      params: {...params, ...extra},
    );
    if (!mounted) return saved;
    await feedback(
      saved == null
          ? c.error ?? 'The change was not confirmed.'
          : 'Your kitchen records are up to date.',
      success: saved != null,
      warning: saved == null && c.pending != null,
    );
    if (saved != null && mounted) await load();
    if (mounted) setState(() => action = null);
    return saved;
  }

  Future<Map<String, String>> poolChoices(String branch) async {
    final pools = await list(
      c.app.productionApi,
      '/api/v1/vendor/production/pools',
      'items',
    );
    return {
      for (final p in pools.where(
        (p) =>
            p['branch_id'] == branch &&
            p['capability'] == 'CLOUD_KITCHEN' &&
            p['status'] == 'ACTIVE',
      ))
        '${p['id']}': '${p['name']}',
    };
  }

  Future<void> edit() async {
    if (preparing || !c.writable || !evidenceReady) return;
    setState(() => preparing = true);
    try {
      final old = c.record ?? <String, dynamic>{};
      String? branch = old['branch_id'] as String?;
      if (area == KitchenArea.settings) branch = branchId;
      if (branch == null) {
        if (branches.isEmpty) {
          await feedback(
            'Turn on cloud kitchen for a branch first.',
            warning: true,
          );
          return;
        }
        if (!mounted) return;
        final choice = await crmChoose(context, 'Choose kitchen', {
          for (final b in branches)
            '${b['id']}': '${b['display_name'] ?? b['name'] ?? 'Kitchen'}',
        }, initial: mock ? ['${branches.first['id']}'] : []);
        if (choice == null || !mounted) return;
        branch = choice.single;
      }
      final pools = await poolChoices(branch);
      if (!mounted) return;
      final packages = area == KitchenArea.plans
          ? await list(
              c.app.cloudKitchenApi,
              '$cloudKitchenBase/bulk-packages',
              'items',
            )
          : <JsonObject>[];
      if (!mounted) return;
      final activePackages = {
        for (final p in packages.where(
          (p) => p['branch_id'] == branch && p['status'] == 'ACTIVE',
        ))
          '${p['id']}': '${p['name']}',
      };
      if (area == KitchenArea.plans && activePackages.isEmpty) {
        await feedback(
          'Make a bulk package and turn it on first.',
          warning: true,
        );
        return;
      }
      final corporate = area == KitchenArea.plans
          ? await corporateChoices(branch, old)
          : <String, String>{};
      if (!mounted) return;
      if (area == KitchenArea.plans && corporate.isEmpty) {
        await feedback(
          'Add the company in Customers › Business customers first.',
          warning: true,
        );
        return;
      }
      final fields = <PurchaseField>[
        if (area != KitchenArea.settings) ...[
          PurchaseField(
            'name',
            area == KitchenArea.packages ? 'Package name' : 'Plan name',
            required: true,
            initial:
                old['name'] ??
                (mock
                    ? area == KitchenArea.packages
                          ? 'Office lunch package'
                          : 'Weekly office lunch'
                    : null),
          ),
          if (area == KitchenArea.packages) ...[
            PurchaseField(
              'description',
              'Description',
              kind: 'notes',
              initial:
                  old['description'] ??
                  (mock ? 'Fresh meals prepared for your team.' : null),
            ),
            PurchaseField(
              'status',
              'Availability',
              kind: 'select',
              required: true,
              options: const {'DRAFT': 'Draft', 'ACTIVE': 'Active'},
              initial: old['status'] ?? 'DRAFT',
            ),
            PurchaseField(
              'minimum_quantity',
              'Fewest per order',
              kind: 'number',
              required: true,
              min: 1,
              initial: old['minimum_quantity'] ?? (mock ? 20 : null),
            ),
            PurchaseField(
              'maximum_quantity',
              'Most per order',
              kind: 'number',
              min: 1,
              initial: old['maximum_quantity'],
            ),
            PurchaseField(
              'capacity_pool_id',
              'Kitchen limit',
              kind: 'select',
              options: pools,
              initial:
                  old['capacity_pool_id'] ??
                  (mock ? pools.keys.firstOrNull : null),
            ),
            PurchaseField(
              'production_class',
              'Kitchen station',
              initial: old['production_class'],
            ),
            PurchaseField(
              'lead_time_minutes',
              'Notice needed (minutes)',
              kind: 'number',
              initial: old['lead_time_minutes'] ?? (mock ? 60 : null),
            ),
            PurchaseField(
              'setup_buffer_minutes',
              'Minutes to set up',
              kind: 'number',
              required: true,
              max: 480,
              initial: old['setup_buffer_minutes'] ?? 0,
            ),
            PurchaseField(
              'cleanup_buffer_minutes',
              'Minutes to clean up',
              kind: 'number',
              required: true,
              max: 480,
              initial: old['cleanup_buffer_minutes'] ?? 0,
            ),
          ] else ...[
            PurchaseField(
              'corporate_profile_ref',
              'Company',
              kind: 'select',
              options: corporate,
              required: true,
              initial:
                  old['corporate_profile_ref'] ??
                  (mock ? corporate.keys.firstOrNull : null),
            ),
            PurchaseField(
              'package_id',
              'Package',
              kind: 'select',
              required: true,
              options: activePackages,
              initial:
                  old['package_id'] ??
                  (mock ? activePackages.keys.firstOrNull : null),
            ),
            PurchaseField(
              'recurrence_type',
              'Repeat',
              kind: 'select',
              required: true,
              options: const {
                'DAILY': 'Daily',
                'WEEKLY': 'Weekly',
                'SELECTED_WEEKDAYS': 'Selected weekdays',
              },
              initial: old['recurrence_type'] ?? 'WEEKLY',
            ),
            PurchaseField(
              'local_time',
              'Kitchen time',
              kind: 'clock',
              required: true,
              initial: old['local_time'] ?? (mock ? '12:00' : null),
            ),
            PurchaseField(
              'quantity',
              'Quantity',
              kind: 'number',
              required: true,
              min: 1,
              initial: old['quantity'] ?? (mock ? 25 : null),
            ),
            PurchaseField(
              'effective_from',
              'Starts on',
              kind: 'date',
              required: true,
              initial:
                  old['effective_from'] ??
                  (mock ? DateTime.now().toUtc().toIso8601String() : null),
            ),
            PurchaseField(
              'effective_until',
              'Ends on',
              kind: 'date',
              initial: old['effective_until'],
            ),
            PurchaseField(
              'production_minutes',
              'Cooking time (minutes)',
              kind: 'number',
              required: true,
              min: 1,
              max: 1440,
              initial: old['production_minutes'] ?? 60,
            ),
            PurchaseField(
              'lead_time_minutes',
              'Notice needed (minutes)',
              kind: 'number',
              max: 43200,
              initial: old['lead_time_minutes'],
            ),
            PurchaseField(
              'reservation_horizon_days',
              'Book kitchen time how many days ahead',
              kind: 'number',
              min: 1,
              max: 366,
              initial: old['reservation_horizon_days'],
            ),
          ],
        ] else ...[
          PurchaseField(
            'bulk_order_threshold',
            'Counts as a big order from (items)',
            kind: 'number',
            required: true,
            min: 1,
            max: 1000000,
            initial: old['bulk_order_threshold'],
          ),
          PurchaseField(
            'minimum_lead_time_minutes',
            'Notice needed (minutes)',
            kind: 'number',
            required: true,
            max: 43200,
            initial: old['minimum_lead_time_minutes'],
          ),
          PurchaseField(
            'default_capacity_pool_ref',
            'Usual kitchen limit',
            kind: 'select',
            options: pools,
            initial: old['default_capacity_pool_ref'],
          ),
          PurchaseField(
            'reservation_hold_duration_minutes',
            'Hold kitchen time for (minutes)',
            kind: 'number',
            required: true,
            min: 1,
            max: 1440,
            initial: old['reservation_hold_duration_minutes'],
          ),
          PurchaseField(
            'corporate_reservation_horizon_days',
            'Book company plans how many days ahead',
            kind: 'number',
            required: true,
            min: 1,
            max: 366,
            initial: old['corporate_reservation_horizon_days'],
          ),
        ],
      ];
      final body = await productionForm(
        context,
        area == KitchenArea.settings
            ? 'Kitchen settings'
            : single
            ? 'Edit ${area == KitchenArea.packages ? 'package' : 'plan'}'
            : 'New ${area == KitchenArea.packages ? 'package' : 'plan'}',
        fields,
        validate: (b) =>
            b['maximum_quantity'] != null &&
                (b['maximum_quantity'] as int) < (b['minimum_quantity'] as int)
            ? 'Maximum quantity must be at least the minimum.'
            : b['effective_until'] != null &&
                  DateTime.parse(
                    '${b['effective_until']}',
                  ).isBefore(DateTime.parse('${b['effective_from']}'))
            ? 'The end date must follow the start date.'
            : null,
      );
      if (body == null || !mounted) return;
      body['branch_id'] = branch;
      if (area == KitchenArea.plans) {
        body['timezone'] =
            '${branches.where((b) => b['id'] == branch).firstOrNull?['timezone'] ?? old['timezone'] ?? ''}';
        final weekdays = await crmChoose(
          context,
          'Which days',
          const {
            '1': 'Monday',
            '2': 'Tuesday',
            '3': 'Wednesday',
            '4': 'Thursday',
            '5': 'Friday',
            '6': 'Saturday',
            '7': 'Sunday',
          },
          multiple: true,
          optional: body['recurrence_type'] != 'SELECTED_WEEKDAYS',
          initial: [
            for (final d in old['weekdays'] as List? ?? (mock ? [1, 3, 5] : []))
              '$d',
          ],
        );
        if (weekdays == null || !mounted) return;
        body['weekdays'] = weekdays.map(int.parse).toList();
      }
      if (area == KitchenArea.packages) {
        body['logistics'] = old['logistics'] ?? <String, dynamic>{};
      }
      if (single) body['version'] = old['version'];
      if (await confirmSettings(
        context,
        'Save ${area == KitchenArea.settings
            ? 'settings'
            : area == KitchenArea.packages
            ? 'package'
            : 'plan'}?',
        area == KitchenArea.plans
            ? 'The plan remains in its current state. Activation is a separate action.'
            : 'Your saved configuration will be used for future production.',
      )) {
        final saved = await change(
          area == KitchenArea.settings
              ? 'PUT'
              : single
              ? 'PATCH'
              : 'POST',
          area == KitchenArea.settings
              ? '$base/{branchId}'
              : single
              ? detail
              : base,
          body,
        );
        if (saved != null && !single && mounted) {
          await open(area, id: '${saved['id']}');
        }
      }
    } catch (e) {
      if (mounted) {
        await feedback('Couldn’t load the choices. Pull down and try again.');
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<String> kitchenCurrency(String branch) async {
    final result = await c.app.cloudKitchenApi.request(
      'GET',
      '$cloudKitchenBase/context/{branchId}',
      pathParameters: {'branchId': branch},
    );
    final value = '${result.object['currency'] ?? ''}';
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(value)) {
      throw const FormatException('Kitchen currency unavailable');
    }
    return value;
  }

  Future<Map<String, String>> corporateChoices(
    String branch,
    JsonObject old,
  ) async {
    final choices = <String, String>{};
    var offset = 0;
    try {
      while (true) {
        final result = await c.app.cloudKitchenApi.request(
          'GET',
          '$cloudKitchenBase/corporate-references',
          query: {'branch_id': branch, 'limit': '200', 'offset': '$offset'},
        );
        final page = result.object;
        for (final row in c.collection(page['items'])) {
          choices['${row['reference']}'] = '${row['display_label']}';
        }
        if (page['has_more'] != true) break;
        final next = page['next_offset'];
        if (next is! int || next <= offset) {
          throw const FormatException('Incomplete corporate selection');
        }
        offset = next;
      }
    } catch (_) {
      if (old['corporate_profile_ref'] == null) rethrow;
    }
    final saved = old['corporate_profile_ref'];
    if (saved != null && '$saved'.isNotEmpty) {
      choices.putIfAbsent('$saved', () => 'Current saved customer (retain)');
    }
    return choices;
  }

  Future<void> editLogistics() async {
    if (preparing || !c.writable || !evidenceReady) return;
    setState(() => preparing = true);
    try {
      final row = c.record!;
      final saved = await Navigator.push<JsonObject>(
        context,
        setupRoute<JsonObject>(
          PastrySavedRequirementsScreen(
            title: 'Delivery handling',
            initial: jsonObject(row['logistics']),
            description: 'Edit the saved logistics details for this package.',
            saveLabel: 'Review logistics',
          ),
        ),
      );
      if (saved == null || !mounted) return;
      if (!await confirmSettings(
        context,
        'Save delivery handling?',
        'This applies to future cooking.',
      )) {
        return;
      }
      await change('PATCH', detail, {
        for (final key in [
          'name',
          'description',
          'status',
          'minimum_quantity',
          'maximum_quantity',
          'capacity_pool_id',
          'production_class',
          'lead_time_minutes',
          'setup_buffer_minutes',
          'cleanup_buffer_minutes',
          'version',
        ])
          key: row[key],
        'logistics': saved,
      });
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> band([JsonObject? row]) async {
    if (preparing || !c.writable || !evidenceReady) return;
    setState(() => preparing = true);
    try {
      final body = await productionForm(
        context,
        row == null ? 'New quantity band' : 'Edit quantity band',
        [
          PurchaseField(
            'min_quantity',
            'From',
            kind: 'number',
            required: true,
            min: 1,
            initial: row?['min_quantity'] ?? (mock ? 20 : null),
          ),
          PurchaseField(
            'max_quantity',
            'To',
            kind: 'number',
            min: 1,
            initial: row?['max_quantity'],
          ),
          PurchaseField(
            'unit_price_minor',
            decimalCurrency
                ? 'Unit price ($currency)'
                : 'Unit price ($currency, minor units)',
            kind: decimalCurrency ? 'money' : 'number',
            required: true,
            initial: row?['unit_price_minor'] ?? (mock ? 250000 : null),
          ),
          PurchaseField(
            'package_price_minor',
            decimalCurrency
                ? 'Package price ($currency)'
                : 'Package price ($currency, minor units)',
            kind: decimalCurrency ? 'money' : 'number',
            required: true,
            initial: row?['package_price_minor'] ?? 0,
          ),
          PurchaseField(
            'lead_time_minutes',
            'Notice needed (minutes)',
            kind: 'number',
            initial: row?['lead_time_minutes'],
          ),
          PurchaseField(
            'capacity_units_per_item',
            'Kitchen work for each one',
            kind: 'number',
            required: true,
            min: 1,
            max: 1000,
            initial: row?['capacity_units_per_item'] ?? 1,
          ),
        ],
        validate: (b) =>
            b['max_quantity'] != null &&
                (b['max_quantity'] as int) < (b['min_quantity'] as int)
            ? 'The upper quantity must be at least the lower quantity.'
            : null,
      );
      if (body == null || !mounted) return;
      if (row == null) {
        body['expected_version'] = c.record!['version'];
      } else {
        body['expected_package_version'] = c.record!['version'];
        body['expected_band_version'] = row['version'];
      }
      if (await confirmSettings(
        context,
        'Save this price?',
        'Quantities can’t overlap with another price.',
      )) {
        await change(
          row == null ? 'POST' : 'PATCH',
          row == null ? '$detail/bands' : '$detail/bands/{bandId}',
          body,
          extra: row == null ? {} : {'bandId': '${row['id']}'},
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> component() async {
    if (preparing || !c.writable || !evidenceReady) return;
    setState(() => preparing = true);
    try {
      final items = <JsonObject>[];
      final menus = await list(
        c.app.foodCatalogueApi,
        '/api/v1/vendor/food/menus',
        'menus',
        query: {'branch_id': '${c.record!['branch_id']}'},
      );
      for (final menu in menus.where(
        (m) =>
            m['status'] != 'ARCHIVED' &&
            m['branch_id'] == c.record!['branch_id'],
      )) {
        final sections = await list(
          c.app.foodCatalogueApi,
          '/api/v1/vendor/food/menus/{menuId}/sections',
          'sections',
          parameters: {'menuId': '${menu['id']}'},
        );
        for (final section in sections.where(
          (s) => s['status'] != 'ARCHIVED',
        )) {
          items.addAll(
            await list(
              c.app.foodCatalogueApi,
              '/api/v1/vendor/food/menus/{menuId}/sections/{sectionId}/items',
              'items',
              parameters: {
                'menuId': '${menu['id']}',
                'sectionId': '${section['id']}',
              },
            ),
          );
        }
      }
      if (!mounted) return;
      final selected = await crmChoose(
        context,
        'Choose a dish',
        {
          for (final i in items.where((i) => i['status'] != 'ARCHIVED'))
            '${i['id']}': '${i['name']}',
        },
        initial: mock && items.isNotEmpty ? ['${items.first['id']}'] : [],
      );
      if (selected == null || !mounted) return;
      final variants = await list(
        c.app.foodCatalogueApi,
        '/api/v1/vendor/food/items/{itemId}/variants',
        'variants',
        parameters: {'itemId': selected.single},
      );
      if (!mounted) return;
      final body = await productionForm(context, 'Add a dish', [
        PurchaseField(
          'default_quantity',
          'How many in each pack',
          kind: 'number',
          required: true,
          min: 1,
          initial: mock ? 1 : null,
        ),
        PurchaseField(
          'position',
          'Order in the list',
          kind: 'number',
          required: true,
          initial: components.length,
        ),
        if (variants.any((v) => v['status'] == 'ACTIVE'))
          PurchaseField(
            'variant_ref',
            'Size or option',
            kind: 'select',
            options: {
              for (final v in variants.where((v) => v['status'] == 'ACTIVE'))
                '${v['id']}': '${v['name']}',
            },
          ),
      ]);
      if (body == null || !mounted) return;
      body['item_ref'] = selected.single;
      body['expected_version'] = c.record!['version'];
      if (await confirmSettings(
        context,
        'Add this dish?',
        'The package is updated.',
      )) {
        await change('POST', '$detail/components', body);
      }
    } catch (e) {
      if (mounted) {
        await feedback('Catalogue items could not be loaded for this kitchen.');
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> transition(String verb, {JsonObject? row, String? child}) async {
    final label = verb == 'remove'
        ? 'Remove component'
        : verb == 'archive'
        ? 'Archive ${child == 'bands'
              ? 'band'
              : area == KitchenArea.packages
              ? 'package'
              : 'plan'}'
        : crmLabel(verb);
    if (await confirmSettings(
      context,
      '$label?',
      verb == 'suspend'
          ? 'Future production is paused. Existing occurrences need their own controls.'
          : 'This updates the saved configuration.',
      danger: ['archive', 'remove', 'suspend'].contains(verb),
    )) {
      await change(
        verb == 'remove' ? 'DELETE' : 'POST',
        child == 'components'
            ? '$detail/components/{componentId}'
            : child == 'bands'
            ? '$detail/bands/{bandId}/archive'
            : '$detail/$verb',
        child == 'bands'
            ? {
                'expected_package_version': c.record!['version'],
                'expected_band_version': row!['version'],
              }
            : {'expected_version': c.record!['version']},
        extra: row == null
            ? {}
            : {child == 'bands' ? 'bandId' : 'componentId': '${row['id']}'},
      );
    }
  }

  Future<void> preview() async {
    if (preparing || !c.writable) return;
    setState(() => preparing = true);
    try {
      final body = await productionForm(
        context,
        'Check the kitchen can do it',
        [
          PurchaseField(
            'quantity',
            'Quantity',
            kind: 'number',
            required: true,
            min: 1,
            max: 1000000,
            initial: mock ? c.record!['minimum_quantity'] : null,
          ),
          PurchaseField(
            'start_at',
            'Cooking starts',
            kind: 'date',
            initial: mock
                ? DateTime.now()
                      .add(const Duration(days: 1))
                      .toUtc()
                      .toIso8601String()
                : null,
          ),
          PurchaseField(
            'end_at',
            'Cooking ends',
            kind: 'date',
            initial: mock
                ? DateTime.now()
                      .add(const Duration(days: 1, hours: 1))
                      .toUtc()
                      .toIso8601String()
                : null,
          ),
        ],
        validate: (b) =>
            b['start_at'] != null &&
                b['end_at'] != null &&
                !DateTime.parse(
                  '${b['end_at']}',
                ).isAfter(DateTime.parse('${b['start_at']}'))
            ? 'Production end must follow its start.'
            : null,
      );
      if (body == null || !mounted) return;
      final result = jsonObject(
        await c.fetch(
          '$detail/capacity-preview',
          params: params,
          query: {
            for (final e in body.entries)
              if (e.value != null) e.key: '${e.value}',
          },
        ),
      );
      if (!mounted) return;
      await Navigator.push(
        context,
        setupRoute<void>(
          KitchenEvidenceScreen(title: 'Can the kitchen do it?', data: result),
        ),
      );
    } catch (e) {
      if (mounted) {
        await feedback(
          'A capacity preview could not be completed. Check active quantity bands, the window and capacity pool.',
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> exception() async {
    final body = await productionForm(context, 'Skip or change a date', [
      PurchaseField(
        'occurrence_date',
        'Which date',
        kind: 'calendar',
        required: true,
        initial: mock
            ? DateTime.now()
                  .add(const Duration(days: 1))
                  .toIso8601String()
                  .substring(0, 10)
            : null,
      ),
      PurchaseField(
        'action',
        'Change',
        kind: 'select',
        required: true,
        options: const {
          'SKIP': 'Skip date',
          'RESCHEDULE': 'Move to another date',
          'QUANTITY_OVERRIDE': 'Change quantity',
          'PACKAGE_OVERRIDE': 'Change package',
        },
        initial: 'SKIP',
      ),
    ]);
    if (body == null || !mounted) return;
    final fields = <PurchaseField>[];
    if (body['action'] == 'RESCHEDULE') {
      fields.add(
        PurchaseField(
          'replacement_date',
          'Move to',
          kind: 'calendar',
          required: true,
          initial: mock
              ? DateTime.now()
                    .add(const Duration(days: 2))
                    .toIso8601String()
                    .substring(0, 10)
              : null,
        ),
      );
    }
    if (body['action'] == 'QUANTITY_OVERRIDE') {
      fields.add(
        PurchaseField(
          'quantity_override',
          'Make this many instead',
          kind: 'number',
          required: true,
          min: 1,
          initial: mock ? 30 : null,
        ),
      );
    }
    if (body['action'] == 'PACKAGE_OVERRIDE') {
      final packages = await list(
        c.app.cloudKitchenApi,
        '$cloudKitchenBase/bulk-packages',
        'items',
      );
      if (!mounted) return;
      fields.add(
        PurchaseField(
          'package_override',
          'Use this package instead',
          kind: 'select',
          required: true,
          options: {
            for (final p in packages.where(
              (p) =>
                  p['branch_id'] == c.record!['branch_id'] &&
                  p['status'] == 'ACTIVE',
            ))
              '${p['id']}': '${p['name']}',
          },
        ),
      );
    }
    if (fields.isNotEmpty) {
      final details = await productionForm(context, 'Change a date', fields);
      if (details == null || !mounted) return;
      body.addAll(details);
    }
    if (await confirmSettings(
      context,
      'Save this change?',
      'This changes future materialization for that date. Use occurrence controls for an occurrence already created.',
    )) {
      await change('POST', '$detail/exceptions', body);
    }
  }

  Future<void> occurrence(JsonObject row, String verb) async {
    final body = await productionForm(
      context,
      verb == 'reschedule' ? 'Reschedule occurrence' : crmLabel(verb),
      [
        if (verb == 'reschedule') ...[
          PurchaseField(
            'starts_at',
            'Cooking starts',
            kind: 'date',
            required: true,
            initial: row['starts_at'],
          ),
          PurchaseField(
            'ends_at',
            'Cooking ends',
            kind: 'date',
            required: true,
            initial: row['ends_at'],
          ),
        ] else
          PurchaseField(
            'reason',
            'Reason',
            kind: 'notes',
            required: verb == 'cancel',
            initial: mock ? 'Kitchen schedule updated' : null,
          ),
      ],
      validate: (b) =>
          verb == 'reschedule' &&
              !DateTime.parse(
                '${b['ends_at']}',
              ).isAfter(DateTime.parse('${b['starts_at']}'))
          ? 'The end must follow the start.'
          : '${b['reason'] ?? ''}'.length > 280
          ? 'Keep the reason within 280 characters.'
          : null,
    );
    if (body == null || !mounted) return;
    body['expected_version'] = row['version'];
    if (await confirmSettings(
      context,
      '${crmLabel(verb)} occurrence?',
      verb == 'cancel'
          ? 'Linked reservations and unstarted production are handled by the server.'
          : 'The server controls recovery and reservation state.',
      danger: verb == 'cancel',
    )) {
      await change(
        'POST',
        '$base/{occurrenceId}/$verb',
        body,
        extra: {'occurrenceId': '${row['id']}'},
      );
    }
  }

  (String, int) state(Object? value) => switch ('${value ?? ''}') {
    'ACTIVE' => ('Active', 0),
    'DRAFT' => ('Draft', 1),
    'SUSPENDED' => ('Paused', 1),
    'ARCHIVED' => ('Archived', 1),
    'PLANNED' => ('Planned', 0),
    'RESERVED' => ('Kitchen booked', 0),
    'IN_PRODUCTION' || 'PRODUCING' => ('Cooking', 1),
    'COMPLETED' => ('Done', 0),
    'CANCELLED' => ('Cancelled', 1),
    'CAPACITY_CONFLICT' => ('Kitchen full', 2),
    'FAILED' => ('Failed', 2),
    _ => (crmLabel(value), 1),
  };

  Widget stateLabel(Object? value) {
    final (w, l) = state(value);
    return GrowTag(w, level: l);
  }

  Widget button(
    String label,
    VoidCallback onTap, {
    bool secondary = false,
    bool danger = false,
    IconData icon = Icons.arrow_forward_rounded,
    String? route,
  }) => SettingsAction(
    label,
    onPressed: c.writable && evidenceReady && !preparing ? onTap : null,
    busy: route != null && action == route,
    secondary: secondary,
    danger: danger,
  );

  VoidCallback? tap(VoidCallback f) =>
      c.writable && evidenceReady && !preparing ? f : null;

  String mins(Object? m) {
    if (m is! num) return '';
    if (m >= 1440 && m % 1440 == 0) return growCount(m ~/ 1440, 'day');
    if (m >= 60 && m % 60 == 0) return growCount(m ~/ 60, 'hour');
    return '$m min';
  }

  String branchName(Object? id) =>
      '${branches.where((b) => b['id'] == id).map((b) => b['display_name'] ?? b['name']).firstOrNull ?? 'Kitchen'}';

  String weekdays(Object? list) => list is List
      ? list
            .map(
              (d) => d is int && d >= 1 && d <= 7
                  ? const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d -
                        1]
                  : crmLabel(d).substring(0, 3),
            )
            .join(', ')
      : '';

  Widget? kitchenPicker() {
    if (!(area == KitchenArea.settings && branches.length > 1)) return null;
    return SettingsGroup(
      children: [
        SettingsRow(
          'Kitchen',
          trailing: branchName(branchId),
          onTap: c.loading || preparing || readingCloud
              ? null
              : () async {
                  final pick = await growPick(context, 'Which kitchen', {
                    for (final b in branches)
                      '${b['id']}':
                          '${b['display_name'] ?? b['name'] ?? 'Kitchen'}',
                  }, selected: branchId);
                  if (pick == null || pick.isEmpty || !mounted) return;
                  setState(() {
                    branchId = pick;
                    c.data = null;
                    c.record = null;
                  });
                  load();
                },
        ),
      ],
    );
  }

  List<Widget> detailWidgets() {
    final row = c.record!;
    final archived = row['status'] == 'ARCHIVED';
    if (area == KitchenArea.settings) {
      return [
        const GrowTitle(
          'Kitchen settings',
          subtitle: 'How big orders and company plans are handled here.',
        ),
        ?kitchenPicker(),
        GrowFacts([
          if (row['bulk_order_threshold'] != null)
            (
              'Counts as a big order from',
              '${row['bulk_order_threshold']} items',
            ),
          if (row['minimum_lead_time_minutes'] != null)
            (
              'Needs at least',
              '${mins(row['minimum_lead_time_minutes'])} notice',
            ),
          if (row['reservation_hold_duration_minutes'] != null)
            (
              'Holds kitchen time for',
              mins(row['reservation_hold_duration_minutes']),
            ),
          if (row['corporate_reservation_horizon_days'] != null)
            (
              'Books company plans',
              '${row['corporate_reservation_horizon_days']} days ahead',
            ),
        ]),
        button('Change settings', edit, secondary: true),
      ];
    }
    if (area == KitchenArea.plans) {
      final (w, l) = state(row['status']);
      return [
        GrowTitle(
          '${row['name']}',
          subtitle: [
            if (row['quantity'] != null) '${row['quantity']} each time',
            if (row['local_time'] != null) 'at ${row['local_time']}',
          ].join(' '),
          trailing: GrowTag(w, level: l),
        ),
        GrowFacts([
          (
            'Repeats',
            row['recurrence_type'] == 'WEEKLY' || row['weekdays'] is List
                ? weekdays(row['weekdays'])
                : crmLabel(row['recurrence_type']),
          ),
          if (row['effective_from'] != null)
            ('Starts', growDate(row['effective_from'])),
          if (row['effective_until'] != null)
            ('Ends', growDate(row['effective_until'])),
          if (row['production_minutes'] != null)
            ('Cooking time', mins(row['production_minutes'])),
          if (row['lead_time_minutes'] != null)
            ('Notice needed', mins(row['lead_time_minutes'])),
          if (row['reservation_horizon_days'] != null)
            ('Books ahead', '${row['reservation_horizon_days']} days'),
        ]),
        if (row['status'] == 'DRAFT') ...[
          button(
            'Start this plan',
            () => transition('activate'),
            route: '$detail/activate',
          ),
          const SizedBox(height: 12),
        ],
        if (row['status'] == 'SUSPENDED') ...[
          button(
            'Carry on',
            () => transition('resume'),
            route: '$detail/resume',
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 12),
        SettingsGroup(
          children: [
            SettingsRow(
              'Upcoming dates',
              subtitle: 'Each time this plan is cooked',
              onTap: () => open(KitchenArea.occurrences, planId: widget.id),
            ),
            if (!archived)
              SettingsRow('Skip or change a date', onTap: tap(exception)),
            if (['DRAFT', 'SUSPENDED'].contains(row['status']))
              SettingsRow('Edit plan', onTap: tap(edit)),
            if (row['status'] == 'ACTIVE')
              SettingsRow(
                'Pause plan',
                onTap: tap(() => transition('suspend')),
              ),
          ],
        ),
        if (!archived)
          SettingsGroup(
            children: [
              SettingsRow(
                'Archive plan',
                danger: true,
                onTap: tap(() => transition('archive')),
              ),
            ],
          ),
      ];
    }
    final (w, l) = state(row['status']);
    final live = bands.where((b) => b['status'] != 'ARCHIVED').toList();
    final st = SettingsStyle(context);
    return [
      GrowTitle(
        '${row['name']}',
        subtitle: '${row['description'] ?? ''}'.isEmpty
            ? null
            : '${row['description']}',
        trailing: GrowTag(w, level: l),
      ),
      GrowFacts([
        if (row['minimum_quantity'] != null)
          (
            'Order size',
            row['maximum_quantity'] == null
                ? '${row['minimum_quantity']} or more'
                : '${row['minimum_quantity']} to ${row['maximum_quantity']}',
          ),
        if (row['lead_time_minutes'] != null)
          ('Notice needed', mins(row['lead_time_minutes'])),
        if (row['branch_id'] != null) ('Kitchen', branchName(row['branch_id'])),
      ]),
      GrowSectionTitle(
        'What’s in it',
        action: archived ? null : 'Add',
        onAction: tap(component),
      ),
      SettingsGroup(
        children: [
          if (components.isEmpty)
            SettingsRow(
              'Nothing added yet',
              subtitle: 'Add dishes from your menu',
              onTap: archived ? null : tap(component),
            ),
          for (final item in components)
            SettingsRow(
              itemNames['${item['item_ref']}'] ?? 'Menu item',
              subtitle: item['default_quantity'] == null
                  ? null
                  : '× ${item['default_quantity']}',
              trailingWidget: archived
                  ? null
                  : IconButton(
                      tooltip: 'Remove',
                      onPressed: tap(
                        () => transition(
                          'remove',
                          row: item,
                          child: 'components',
                        ),
                      ),
                      icon: Icon(Icons.close_rounded, color: st.muted),
                    ),
            ),
        ],
      ),
      GrowSectionTitle(
        'Prices by quantity',
        action: archived ? null : 'Add',
        onAction: tap(band),
      ),
      SettingsGroup(
        children: [
          if (live.isEmpty)
            SettingsRow(
              'No prices yet',
              subtitle: 'E.g. 20 to 49 packs at ₦2,500 each',
              onTap: archived ? null : tap(band),
            ),
          for (final b in live)
            SettingsRow(
              b['max_quantity'] == null
                  ? '${b['min_quantity']} or more'
                  : '${b['min_quantity']} to ${b['max_quantity']}',
              subtitle: [
                if (b['unit_price_minor'] != null)
                  '${price(b['unit_price_minor'])} each',
                if (b['package_price_minor'] != null &&
                    b['package_price_minor'] != 0)
                  '${price(b['package_price_minor'])} per order',
              ].join(' · '),
              onTap: archived ? null : tap(() => bandMenu(b)),
            ),
        ],
      ),
      if (row['status'] == 'ACTIVE') ...[
        button('Check the kitchen can do it', preview),
        const SizedBox(height: 24),
      ],
      SettingsGroup(
        children: [
          if (!archived) SettingsRow('Edit package', onTap: tap(edit)),
          if (jsonObject(row['logistics'] ?? {}).isNotEmpty && !archived)
            SettingsRow('Delivery handling', onTap: tap(editLogistics)),
        ],
      ),
      if (!archived)
        SettingsGroup(
          children: [
            SettingsRow(
              'Archive package',
              danger: true,
              onTap: tap(() => transition('archive')),
            ),
          ],
        ),
    ];
  }

  Future<void> bandMenu(JsonObject b) async {
    final pick = await growPick(context, 'Price', {
      'edit': 'Edit',
      'archive': 'Remove',
    });
    if (pick == 'edit') {
      await band(b);
    } else if (pick == 'archive') {
      await transition('archive', row: b, child: 'bands');
    }
  }

  Future<void> occurrenceMenu(JsonObject row) async {
    final s = '${row['state']}';
    final pick = await growPick(context, growDate(row['occurrence_date']), {
      if (row['production_job_id'] != null) 'job': 'Open the kitchen job',
      if (row['reservation_id'] != null) 'booking': 'Booked kitchen time',
      if (row['dead_lettered_at'] != null)
        'replay': 'Try again'
      else if (s == 'CAPACITY_CONFLICT')
        'retry': 'Try booking again',
      if (['PLANNED', 'CAPACITY_CONFLICT'].contains(s))
        'reschedule': 'Move to another time',
      if (!['COMPLETED', 'CANCELLED'].contains(s)) 'cancel': 'Skip this date',
    });
    if (pick == null || pick.isEmpty || !mounted) return;
    if (pick == 'job') {
      await Navigator.push(
        context,
        setupRoute<void>(
          ProductionOperationsScreen(
            runtime: widget.runtime,
            jobId: '${row['production_job_id']}',
          ),
        ),
      );
    } else if (pick == 'booking') {
      await Navigator.push(
        context,
        setupRoute<void>(
          ProductionReservationScreen(
            runtime: widget.runtime,
            reservationId: '${row['reservation_id']}',
          ),
        ),
      );
    } else if (c.writable && evidenceReady && !preparing) {
      await occurrence(row, pick);
    }
  }

  Widget occurrenceRow(JsonObject row) {
    final (w, l) = state(row['state']);
    return SettingsRow(
      growWhen(row['starts_at'] ?? row['occurrence_date']),
      subtitle: [
        if (row['quantity'] != null) '${row['quantity']} to make',
        if ('${row['conflict_reason'] ?? ''}'.isNotEmpty)
          crmLabel(row['conflict_reason']),
        if (row['dead_lettered_at'] != null) 'Didn’t go through',
      ].join(' · '),
      oneLine: true,
      trailingWidget: GrowTag(
        w,
        level: row['dead_lettered_at'] != null ? 2 : l,
      ),
      onTap: () => occurrenceMenu(row),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = c.rows
        .where(
          (r) =>
              filter == 'ALL' ||
              area == KitchenArea.occurrences ||
              r['status'] == filter,
        )
        .toList();
    return AnimatedBuilder(
      animation: c,
      builder: (_, _) => GrowPage(
        onRefresh: load,
        children: [
          if (!single) ...[
            GrowTitle(
              switch (area) {
                KitchenArea.packages => 'Bulk packages',
                KitchenArea.plans => 'Company plans',
                _ => 'Upcoming dates',
              },
              subtitle: switch (area) {
                KitchenArea.packages =>
                  'Meal packs for big orders, priced by how many people order.',
                KitchenArea.plans =>
                  'Regular meals you cook for companies, like staff lunch every weekday.',
                _ => 'Each time this plan is cooked.',
              },
            ),
            if (area != KitchenArea.occurrences && c.rows.isNotEmpty) ...[
              button(
                area == KitchenArea.packages ? 'New package' : 'New plan',
                edit,
              ),
              const SizedBox(height: 20),
              GrowFilters(
                {
                  'ACTIVE': 'Active',
                  'DRAFT': 'Drafts',
                  if (area == KitchenArea.plans) 'SUSPENDED': 'Paused',
                  'ARCHIVED': 'Archived',
                  'ALL': 'All',
                },
                selected: filter,
                onSelect: (v) => setState(() => filter = v),
              ),
            ],
          ],
          if (readingCloud &&
              c.data == null &&
              readError == null &&
              c.error == null)
            const PremiumSkeleton(detail: true),
          if (readError != null || c.error != null)
            GrowNotice(
              readError ?? c.error!,
              tone: GrowTone.danger,
              action: c.loading ? null : 'Try again',
              onAction: load,
            ),
          if (c.pending != null)
            GrowNotice(
              'Your last change hasn’t been confirmed yet.',
              tone: GrowTone.attention,
              action: c.busy ? null : 'Try again',
              onAction: () async {
                final saved = await c.save();
                if (!mounted) return;
                await feedback(
                  saved == null
                      ? c.error ?? 'Still not confirmed.'
                      : 'Confirmed',
                  success: saved != null,
                );
                if (mounted) await load();
              },
            ),
          if (c.data != null && !single) ...[
            if (shown.isEmpty)
              area == KitchenArea.occurrences
                  ? const GrowEmpty(
                      icon: Icons.calendar_month_outlined,
                      title: 'No dates yet',
                      message: 'Dates appear here once the plan is started.',
                    )
                  : c.rows.isEmpty
                  ? GrowEmpty(
                      icon: area.icon,
                      title: area == KitchenArea.packages
                          ? 'No packages yet'
                          : 'No company plans yet',
                      message: area == KitchenArea.packages
                          ? 'Make a pack like “Office lunch box” with dishes and prices by quantity.'
                          : 'Set up regular meals for a company, like 50 lunches every weekday.',
                      action: area == KitchenArea.packages
                          ? 'New package'
                          : 'New plan',
                      onAction: tap(edit),
                    )
                  : const GrowEmpty(
                      icon: Icons.filter_alt_off_outlined,
                      title: 'Nothing here',
                      message: 'Nothing matches this filter.',
                    )
            else
              SettingsGroup(
                children: [
                  for (final row in shown)
                    area == KitchenArea.occurrences
                        ? occurrenceRow(row)
                        : SettingsRow(
                            '${row['name']}',
                            subtitle: area == KitchenArea.plans
                                ? [
                                    if (row['quantity'] != null)
                                      '${row['quantity']} each time',
                                    if (row['weekdays'] is List)
                                      weekdays(row['weekdays']),
                                  ].join(' · ')
                                : [
                                    if (row['minimum_quantity'] != null)
                                      'From ${row['minimum_quantity']}',
                                    branchName(row['branch_id']),
                                  ].join(' · '),
                            oneLine: true,
                            trailingWidget: state(row['status']).$2 > 0
                                ? stateLabel(row['status'])
                                : null,
                            onTap: () => open(area, id: '${row['id']}'),
                          ),
                ],
              ),
          ],
          if (single && c.record != null)
            ...detailWidgets()
          else if (area == KitchenArea.settings && c.data != null) ...[
            const GrowTitle(
              'Kitchen settings',
              subtitle: 'How big orders and company plans are handled here.',
            ),
            ?kitchenPicker(),
            GrowEmpty(
              icon: Icons.tune_rounded,
              title: 'Not set up yet',
              message:
                  'Set how much notice you need and how far ahead to book.',
              action: 'Set up',
              onAction: tap(edit),
            ),
          ],
        ],
      ),
    );
  }
}

List<Widget> kitchenFacts(JsonObject data, {int depth = 0}) => [
  for (final e in data.entries.where(
    (e) => ![
      'id',
      'branch_id',
      'version',
      'name',
      'status',
      'state',
      'item_ref',
      'variant_ref',
      'package_id',
      'capacity_pool_id',
      'production_job_id',
      'reservation_id',
      'occurrence_key',
      'lease_owner',
      'lease_expires_at',
      'corporate_profile_ref',
      'default_capacity_pool_ref',
    ].contains(e.key),
  ))
    if (e.value is Map && depth < 2) ...[
      SettingsHeading(crmLabel(e.key)),
      ...kitchenFacts(jsonObject(e.value), depth: depth + 1),
    ] else if (e.value is List) ...[
      SettingsFact(
        crmLabel(e.key),
        (e.value as List)
            .map((v) => v is Map ? crmLabel(v['name'] ?? v['quantity']) : '$v')
            .join(', '),
      ),
    ] else
      SettingsFact(
        crmLabel(e.key),
        e.value == null
            ? 'Not set'
            : e.value is bool
            ? e.value == true
                  ? 'Yes'
                  : 'No'
            : e.key.endsWith('_at') ||
                  e.key.endsWith('_from') ||
                  e.key.endsWith('_until') ||
                  e.key == 'occurrence_date'
            ? supportDate(e.value)
            : e.value is String &&
                  RegExp(r'^[A-Z][A-Z0-9_]*$').hasMatch(e.value)
            ? crmLabel(e.value)
            : '${e.value}',
      ),
];

/// The capacity check for a package: can the kitchen make this many by then?
class KitchenEvidenceScreen extends StatelessWidget {
  const KitchenEvidenceScreen({
    super.key,
    required this.title,
    required this.data,
  });
  final String title;
  final JsonObject data;
  @override
  Widget build(BuildContext context) {
    final ok = data['available'] == true || data['capacity_available'] == true;
    final price = data['total_price_minor'] ?? data['price_minor'];
    return GrowPage(
      children: [
        GrowTitle(
          ok ? 'The kitchen can do it' : 'The kitchen is too busy',
          subtitle: 'A check only. Nothing has been booked.',
        ),
        if (!ok && data['blocking_reason'] != null)
          GrowNotice('${data['blocking_reason']}', tone: GrowTone.attention),
        GrowFacts([
          if (data['quantity'] != null) ('How many', '${data['quantity']}'),
          if (price is num)
            ('Price', growMoney(price, data['currency'] ?? 'NGN')),
          if (data['ready_at'] != null)
            ('Ready by', growWhen(data['ready_at'])),
          if (data['window_start'] != null)
            ('From', growWhen(data['window_start'])),
          if (data['window_end'] != null) ('To', growWhen(data['window_end'])),
        ]),
      ],
    );
  }
}
