import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'pastry_configuration_screen.dart';
import '../../settings/ui/settings_verification_screen.dart';
import 'pastry_workflows_screen.dart';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../crm/ui/crm_design.dart' show crmLabel;
import '../../crm/ui/crm_editors.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../production/ui/production_form_screen.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/pastry_workspace_controller.dart';

enum PastryArea { products, groups, requests }

extension PastryAreaInfo on PastryArea {
  String get title => switch (this) {
    PastryArea.products => 'Products',
    PastryArea.groups => 'Choices',
    PastryArea.requests => 'Custom requests',
  };
  String get collection => switch (this) {
    PastryArea.products => 'products',
    PastryArea.groups => 'option-groups',
    PastryArea.requests => 'custom-requests',
  };
  String get idKey => switch (this) {
    PastryArea.products => 'productId',
    PastryArea.groups => 'groupId',
    PastryArea.requests => 'requestId',
  };
  IconData get icon => switch (this) {
    PastryArea.products => Icons.bakery_dining_outlined,
    PastryArea.groups => Icons.palette_outlined,
    PastryArea.requests => Icons.cake_outlined,
  };
}

class PastryHub extends StatelessWidget {
  const PastryHub({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  Widget build(BuildContext context) {
    void go(PastryArea a) => Navigator.push(
      context,
      setupRoute<void>(PastryWorkspaceScreen(runtime: runtime, area: a)),
    );
    return GrowPage(
      children: [
        const GrowTitle(
          'Pastry & bakery',
          subtitle:
              'Your cakes and treats, the choices customers make, and custom orders.',
        ),
        SettingsGroup(
          children: [
            SettingsRow(
              'Products',
              icon: Icons.bakery_dining_outlined,
              subtitle: 'Cakes, breads and treats with prices',
              onTap: () => go(PastryArea.products),
            ),
            SettingsRow(
              'Choices',
              icon: Icons.palette_outlined,
              subtitle: 'Flavours, sizes and finishes',
              onTap: () => go(PastryArea.groups),
            ),
            SettingsRow(
              'Custom requests',
              icon: Icons.cake_outlined,
              subtitle: 'Special orders, quotes and designs',
              onTap: () => go(PastryArea.requests),
            ),
          ],
        ),
      ],
    );
  }
}

class PastryWorkspaceScreen extends StatefulWidget {
  const PastryWorkspaceScreen({
    super.key,
    required this.runtime,
    required this.area,
    this.id,
  });
  final VendorRuntime runtime;
  final PastryArea area;
  final String? id;
  @override
  State<PastryWorkspaceScreen> createState() => _PastryWorkspaceScreenState();
}

class _PastryWorkspaceScreenState extends State<PastryWorkspaceScreen> {
  PastryArea get area => widget.area;
  String get base => '$pastryBase/${area.collection}';
  String get detail => '$base/{${area.idKey}}';
  Map<String, String> get params => {
    if (widget.id != null) area.idKey: widget.id!,
  };
  late final c = PastryWorkspaceController(
    widget.runtime,
    widget.id == null ? base : detail,
    parameters: params,
  );
  List<JsonObject> branches = [], children = [], attached = [];
  JsonObject? changeEligibility, cancelEligibility;
  bool reading = false, preparing = false, evidenceReady = false;
  String? error, action, buttonAction;
  String filter = 'CURRENT';
  bool get mock => widget.runtime.mode == VendorDataMode.mock;
  bool get writable => c.writable && evidenceReady && !reading && !preparing;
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

  Future<void> load() async {
    if (reading || c.busy) return;
    setState(() {
      reading = true;
      evidenceReady = false;
      error = null;
    });
    try {
      final settings = SettingsController(c.app, SettingsKind.branches);
      List<JsonObject> all;
      try {
        all = await settings.all(
          '/api/v1/vendor/businesses/{businessId}/branches',
          settings.scope,
        );
      } finally {
        settings.dispose();
      }
      final eligible = <JsonObject>[];
      for (final b in all) {
        final r = await c.app.businessApi.request(
          'GET',
          '/api/v1/vendor/businesses/{businessId}/branches/{branchId}/capabilities',
          pathParameters: {
            'businessId': c.app.scope.vendorId!,
            'branchId': '${b['id']}',
          },
        );
        if (c
            .collection(r.data is List ? r.data : jsonObject(r.data)['items'])
            .any(
              (v) =>
                  v['capability_type'] == 'PASTRY_BAKERY' &&
                  v['status'] == 'ACTIVE',
            )) {
          eligible.add(b);
        }
      }
      branches = eligible;
      await c.load();
      if (c.error != null) return;
      if (widget.id != null && area == PastryArea.products) {
        attached = c.collection(
          await c.fetch('$detail/option-groups', params: params),
        );
      }
      if (widget.id != null && area == PastryArea.groups) {
        children = c.collection(
          await c.fetch('$detail/options', params: params),
        );
      }
      if (widget.id != null && area == PastryArea.requests) {
        children = c.collection(
          await c.fetch('$detail/specifications', params: params),
        );
        changeEligibility = jsonObject(
          await c.fetch('$detail/change-eligibility', params: params),
        );
        cancelEligibility = jsonObject(
          await c.fetch('$detail/cancellation-eligibility', params: params),
        );
      }
      if (mounted) setState(() => evidenceReady = true);
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Pastry data could not be loaded. Refresh before making changes.',
        );
      }
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  Future<void> feedback(String message, {bool success = false}) =>
      settingsFeedback(
        context,
        title: success ? 'Saved' : 'Please check',
        message: success ? '' : message,
        success: success,
        warning: !success,
      );
  Future<JsonObject?> save(
    String method,
    String route,
    JsonObject body, {
    Map<String, String>? parameters,
  }) async {
    setState(() => action = route);
    final result = await c.save(
      method: method,
      route: route,
      body: body,
      params: parameters ?? params,
    );
    if (mounted) {
      await feedback(
        result == null
            ? c.error ?? 'The change could not be confirmed.'
            : 'Your changes have been saved.',
        success: result != null,
      );
      if (result != null) await load();
      setState(() => action = null);
    }
    return result;
  }

  Future<void> recover() async {
    String? grant;
    if ('${c.pending?['path']}'.endsWith('/approve')) {
      grant = await Navigator.push<String>(
        context,
        setupRoute<String>(
          SettingsVerificationScreen(
            runtime: widget.runtime,
            purpose: 'pastry.high_value_quote_approval',
            title: 'Verify quote approval',
            actionLabel: 'Approve quote',
          ),
        ),
      );
      if (grant == null || !mounted) return;
    }
    setState(() => action = 'recovery');
    final result = await c.save(headers: {'X-Step-Up-Grant': ?grant});
    if (mounted) {
      await feedback(
        result == null
            ? c.error ?? 'The outcome is still unconfirmed.'
            : 'The saved change is confirmed.',
        success: result != null,
      );
      await load();
      setState(() => action = null);
    }
  }

  Object? initial(JsonObject old, String key, Object? sample) =>
      old.containsKey(key)
      ? old[key]
      : mock
      ? sample
      : null;
  PurchaseField field(
    JsonObject old,
    String key,
    String label, {
    String kind = 'text',
    Object? sample,
    bool required = false,
    int min = 0,
    int? max,
    Map<String, String> options = const {},
  }) => PurchaseField(
    key,
    label,
    kind: kind == 'money' ? 'text' : kind,
    initial: kind == 'money' && initial(old, key, sample) != null
        ? ((initial(old, key, sample) as num) / 100).toStringAsFixed(2)
        : initial(old, key, sample),
    required: required,
    min: min,
    max: max,
    options: options,
  );
  Future<String?> branchChoice(JsonObject old) async {
    if (old['branch_id'] != null) return '${old['branch_id']}';
    if (branches.isEmpty) {
      await feedback(
        'Enable pastry & bakery for a branch before creating records.',
      );
      return null;
    }
    if (!mounted) return null;
    final choice = await crmChoose(context, 'Choose bakery', {
      for (final b in branches)
        '${b['id']}': '${b['display_name'] ?? b['name'] ?? b['id']}',
    }, initial: mock ? ['${branches.first['id']}'] : []);
    return choice?.firstOrNull;
  }

  Future<List<PurchaseField>> relationshipFields(String branch) async {
    final fields = <PurchaseField>[];
    for (final entry in {
      'customer_ref': 'CUSTOMER',
      'corporate_profile_ref': 'CORPORATE',
    }.entries) {
      final choices = <String, String>{};
      var offset = 0;
      String? unavailable;
      try {
        while (true) {
          final response = jsonObject(
            await c.fetch(
              '$pastryBase/request-references',
              query: {
                'branch_id': branch,
                'kind': entry.value,
                'limit': '100',
                'offset': '$offset',
              },
            ),
          );
          if (response['branch_id'] != branch ||
              response['kind'] != entry.value ||
              response['items'] is! List) {
            throw const FormatException('Invalid reference choices');
          }
          for (final item in response['items']) {
            final row = jsonObject(item);
            if (row['reference'] is! String ||
                (row['reference'] as String).isEmpty) {
              throw const FormatException('Invalid relationship reference');
            }
            choices[row['reference']] = '${row['display_label'] ?? 'Customer'}';
          }
          if (response['has_more'] != true) break;
          final next = response['next_offset'];
          if (next is! int || next <= offset) {
            throw const FormatException('Invalid reference pagination');
          }
          offset = next;
        }
      } on ApiException catch (e) {
        if (![403, 404, 503].contains(e.statusCode)) rethrow;
        choices.clear();
        unavailable = 'unavailable';
      }
      fields.add(
        PurchaseField(
          entry.key,
          '${entry.value == 'CUSTOMER' ? 'Customer' : 'Corporate account'} (${unavailable ?? 'optional'})',
          kind: 'select',
          options: {
            '': unavailable == null
                ? 'No linked relationship'
                : 'Unavailable - continue without linking',
            ...choices,
          },
          initial: mock && choices.isNotEmpty && entry.value == 'CUSTOMER'
              ? choices.keys.first
              : '',
        ),
      );
    }
    return fields;
  }

  Future<void> edit() async {
    if (!writable) return;
    setState(() => preparing = true);
    try {
      final old = c.record ?? <String, dynamic>{}, creating = widget.id == null;
      String? branch;
      if (area != PastryArea.groups) {
        branch = await branchChoice(old);
        if (branch == null || !mounted) return;
      }
      final fields = <PurchaseField>[];
      switch (area) {
        case PastryArea.products:
          fields.addAll([
            field(
              old,
              'name',
              'Name',
              required: true,
              sample: 'Chocolate celebration cake',
            ),
            field(
              old,
              'description',
              'Description',
              kind: 'notes',
              sample: 'Rich chocolate sponge with buttercream frosting.',
            ),
            if (creating)
              field(
                old,
                'product_type',
                'Product type',
                kind: 'select',
                required: true,
                sample: 'CAKE',
                options: {
                  for (final t in [
                    'CAKE',
                    'CUPCAKE',
                    'BREAD',
                    'DOUGHNUT',
                    'PIE',
                    'COOKIE',
                    'SMALL_CHOPS',
                    'SNACK',
                    'BOX',
                    'TRAY',
                    'PARTY_PACK',
                    'OTHER',
                  ])
                    t: crmLabel(t),
                },
              ),
            field(
              old,
              'base_price_minor',
              'Starting price',
              kind: 'money',
              required: true,
              sample: 4200000,
            ),
            if (creating)
              field(old, 'currency', 'Currency', required: true, sample: 'NGN'),
            if (creating)
              field(
                old,
                'status',
                'Status',
                kind: 'select',
                required: true,
                sample: 'DRAFT',
                options: const {'DRAFT': 'Draft', 'ACTIVE': 'Active'},
              ),
            field(
              old,
              'customizable',
              'Customers can customise it',
              kind: 'bool',
              sample: true,
            ),
            field(old, 'production_class', 'Kitchen station'),
            field(
              old,
              'setup_buffer_minutes',
              'Minutes to set up',
              kind: 'number',
              required: true,
              sample: 15,
              max: 480,
            ),
            field(
              old,
              'cleanup_buffer_minutes',
              'Minutes to clean up',
              kind: 'number',
              required: true,
              sample: 10,
              max: 480,
            ),
            field(
              old,
              'workload_units_per_item',
              'Kitchen work for each one',
              kind: 'number',
              required: true,
              sample: 1,
              min: 1,
              max: 1000,
            ),
            field(
              old,
              'position',
              'Order in the list',
              kind: 'number',
              required: true,
              sample: 0,
            ),
          ]);
        case PastryArea.groups:
          fields.addAll([
            field(old, 'name', 'Name', required: true, sample: 'Cake finishes'),
            if (creating)
              field(
                old,
                'group_type',
                'Type',
                kind: 'select',
                required: true,
                sample: 'ICING',
                options: {
                  for (final t in [
                    'FLAVOUR',
                    'SIZE',
                    'WEIGHT',
                    'LAYERS',
                    'FILLING',
                    'ICING',
                    'SERVING_COUNT',
                    'PACKAGING',
                    'SHAPE',
                    'COLOUR_SCHEME',
                    'DECORATION_STYLE',
                  ])
                    t: crmLabel(t),
                },
              ),
            field(
              old,
              'min_select',
              'Fewest they must pick',
              kind: 'number',
              required: true,
              sample: 1,
            ),
            field(
              old,
              'max_select',
              'Most they can pick',
              kind: 'number',
              required: true,
              sample: 1,
            ),
          ]);
        case PastryArea.requests:
          fields.addAll([
            field(
              old,
              'title',
              'What they want',
              required: true,
              sample: 'Anniversary celebration cake',
            ),
            field(
              old,
              'notes',
              'Notes from the customer',
              kind: 'notes',
              sample: 'Elegant finish with a personalised inscription.',
            ),
            PurchaseField(
              'event_at',
              'Required date & time',
              kind: 'date',
              initial:
                  old['required_at'] ??
                  (mock
                      ? DateTime.now()
                            .toUtc()
                            .add(const Duration(days: 7))
                            .toIso8601String()
                      : null),
            ),
            if (creating) ...await relationshipFields(branch!),
            if (creating)
              field(old, 'change_cutoff_at', 'Change cutoff', kind: 'date'),
          ]);
      }
      if (!mounted) return;
      final values = await productionForm(
        context,
        creating
            ? 'Create ${area == PastryArea.products
                  ? 'product'
                  : area == PastryArea.groups
                  ? 'option group'
                  : 'custom request'}'
            : 'Edit details',
        fields,
        validate: (v) {
          if (area == PastryArea.products &&
              purchaseDecimal('${v['base_price_minor']}') == null) {
            return 'Enter a valid price with up to two decimal places.';
          }
          if (area == PastryArea.groups && v['max_select'] < v['min_select']) {
            return 'Maximum selections must cover the minimum.';
          }
          if (area == PastryArea.requests && '${v['title']}'.length < 2) {
            return 'Enter a request title with at least two characters.';
          }
          return null;
        },
      );
      if (values == null || !mounted) return;
      final body = <String, dynamic>{...values, 'branch_id': ?branch};
      if (area == PastryArea.products) {
        body['base_price_minor'] = purchaseDecimal(
          '${values['base_price_minor']}',
        );
        body['logistics'] = old['logistics'] ?? {};
        body['capacity_pool_id'] = old['capacity_pool_id'];
        body['production_class'] = values['production_class'];
      }
      if (creating && area == PastryArea.requests) {
        final config = await pastryConfiguration(context, widget.runtime);
        if (config == null || !mounted) return;
        body.addAll(config);
      }
      if (!creating) {
        body[area == PastryArea.requests ? 'expected_version' : 'version'] =
            old['version'];
      }
      await save(creating ? 'POST' : 'PATCH', creating ? base : detail, body);
    } catch (_) {
      if (mounted) {
        await feedback(
          'The editor could not be opened. Refresh and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> editOption([JsonObject? old]) async {
    if (!writable) return;
    final r = old ?? <String, dynamic>{};
    final values = await productionForm(
      context,
      old == null ? 'Add option' : 'Edit option',
      [
        field(r, 'name', 'Name', required: true, sample: 'Buttercream'),
        field(r, 'code', 'Short code', sample: 'BUTTERCREAM'),
        field(
          r,
          'price_delta_minor',
          'Extra cost',
          kind: 'money',
          required: true,
          sample: 0,
        ),
        field(
          r,
          'workload_weight',
          'Extra kitchen work',
          kind: 'number',
          required: true,
          sample: 1,
          min: 1,
        ),
        field(
          r,
          'position',
          'Order in the list',
          kind: 'number',
          required: true,
          sample: 0,
          max: 999,
        ),
        field(
          r,
          'capacity_class',
          'Kitchen station',
          kind: 'select',
          options: {
            for (final t in [
              'GENERAL',
              'HOT',
              'COLD',
              'BAKERY',
              'DECORATION',
              'PACKING',
              'CHILLING',
            ])
              t: crmLabel(t),
          },
        ),
      ],
      validate: (v) => purchaseDecimal('${v['price_delta_minor']}') == null
          ? 'Enter the extra cost, e.g. 500 or 1250.50.'
          : null,
    );
    if (values == null || !mounted) return;
    await save(
      old == null ? 'POST' : 'PATCH',
      old == null ? '$detail/options' : '$pastryBase/options/{optionId}',
      {
        ...values,
        'price_delta_minor': purchaseDecimal('${values['price_delta_minor']}'),
        'capacity_class': values['capacity_class'],
        if (old != null) 'version': old['version'],
      },
      parameters: old == null ? params : {'optionId': '${old['id']}'},
    );
  }

  Future<void> optionActions(JsonObject r) async {
    final selection = await settingsSheet<String>(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsHeading('${r['name']}'),
          SettingsAction(
            'Edit option',
            onPressed: () => Navigator.pop(context, 'edit'),
          ),
          const SizedBox(height: 12),
          if (r['status'] != 'ARCHIVED')
            SettingsAction(
              'Archive option',
              danger: true,
              onPressed: () => Navigator.pop(context, 'archive'),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (selection == 'edit') await editOption(r);
    if (selection == 'archive' &&
        mounted &&
        await confirmSettings(
          context,
          'Archive option?',
          'This option will be archived.',
          danger: true,
        ) &&
        mounted) {
      await save(
        'POST',
        '$pastryBase/options/{optionId}/archive',
        {'expected_version': r['version']},
        parameters: {'optionId': '${r['id']}'},
      );
    }
  }

  Future<void> specification() async {
    if (!writable || changeEligibility?['allowed'] != true) return;
    final old = children.isEmpty
        ? <String, dynamic>{}
        : jsonObject(children.last['specification']);
    final values = await pastryDesign(
      context,
      widget.runtime,
      old,
      requestId: widget.id!,
    );
    if (values == null || !mounted) return;
    await save('POST', '$detail/specifications', {
      'expected_version': c.record!['version'],
      'specification': {...old, ...values},
    });
  }

  Future<void> detachGroup(JsonObject group) async {
    if (!writable) return;
    if (!await confirmSettings(
          context,
          'Remove option group?',
          'Remove ${group['name']} from this product. The reusable group and its options remain available.',
          danger: true,
        ) ||
        !mounted) {
      return;
    }
    await save(
      'DELETE',
      '$detail/option-groups/{groupId}',
      {'expected_version': c.record!['version']},
      parameters: {...params, 'groupId': '${group['group_id']}'},
    );
  }

  Future<void> attachGroup() async {
    if (!writable) return;
    setState(() => preparing = true);
    try {
      final groups = c
          .collection(await c.fetch('$pastryBase/option-groups'))
          .where((g) => g['status'] == 'ACTIVE')
          .toList();
      if (!mounted) return;
      if (groups.isEmpty) {
        await feedback('Create an active option group before attaching it.');
        return;
      }
      final choice = await crmChoose(context, 'Choose option group', {
        for (final g in groups) '${g['id']}': '${g['name']}',
      });
      if (choice == null || !mounted) return;
      final values = await productionForm(context, 'Attach option group', [
        PurchaseField(
          'position',
          'Order in the list',
          kind: 'number',
          required: true,
          initial: mock ? 0 : null,
        ),
        const PurchaseField('required', 'Customers must choose', kind: 'bool'),
      ]);
      if (values == null || !mounted) return;
      await save('POST', '$detail/option-groups', {
        'group_id': choice.single,
        ...values,
        'expected_version': c.record!['version'],
      });
    } catch (_) {
      if (mounted) {
        await feedback(
          'Option groups could not be loaded. Refresh and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> workflow(PastryWork work) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        PastryWorkflowsScreen(
          runtime: widget.runtime,
          sourceId: widget.id!,
          work: work,
        ),
      ),
    );
    if (mounted) await load();
  }

  Future<void> logistics() async {
    if (!writable || area != PastryArea.products) return;
    final old = c.record!, logistics = jsonObject(old['logistics'] ?? {});
    final values = await productionForm(context, 'Delivery handling', [
      field(
        logistics,
        'temperature_class',
        'Temperature',
        kind: 'select',
        options: const {
          'AMBIENT': 'Ambient',
          'CHILLED': 'Chilled',
          'FROZEN': 'Frozen',
        },
      ),
      field(
        logistics,
        'spill_risk',
        'Spill risk',
        kind: 'select',
        options: const {'LOW': 'Low', 'MEDIUM': 'Medium', 'HIGH': 'High'},
      ),
      field(
        logistics,
        'weight_grams',
        'Weight (grams)',
        kind: 'number',
        max: 1000000,
      ),
      field(
        logistics,
        'package_size',
        'Package size',
        kind: 'select',
        options: const {
          'SMALL': 'Small',
          'MEDIUM': 'Medium',
          'LARGE': 'Large',
          'OVERSIZE': 'Oversize',
        },
      ),
      field(logistics, 'fragile', 'Fragile', kind: 'bool'),
      field(logistics, 'upright_required', 'Keep upright', kind: 'bool'),
      field(
        logistics,
        'cold_chain_required',
        'Must stay cold all the way',
        kind: 'bool',
      ),
    ]);
    if (values == null || !mounted) return;
    await save('PATCH', detail, {
      ...old,
      'logistics': {...logistics, ...values},
    });
  }

  Future<void> lifecycle(String state) async {
    if (!writable) return;
    final r = c.record!;
    if (state == 'cancel') {
      if (cancelEligibility?['state'] == 'RESTRICTED') return;
      final needsReview = cancelEligibility?['state'] == 'REQUIRES_REVIEW';
      final values = await productionForm(
        context,
        'Cancel request',
        [
          PurchaseField(
            'reason',
            'Why',
            kind: 'notes',
            required: true,
            initial: mock ? 'Customer no longer needs this request.' : null,
          ),
          if (needsReview)
            const PurchaseField(
              'review_approved',
              'A manager approved this cancellation',
              kind: 'bool',
            ),
        ],
        validate: (v) => needsReview && v['review_approved'] != true
            ? 'Tick that a manager approved it first.'
            : null,
      );
      if (values == null || !mounted) return;
      if (!await confirmSettings(
            context,
            'Cancel request?',
            'The request is closed and any kitchen time you held is freed.',
            danger: true,
          ) ||
          !mounted) {
        return;
      }
      await save('POST', '$detail/cancel', {
        ...values,
        'review_approved': values['review_approved'] ?? false,
        'expected_version': r['version'],
      });
      return;
    }
    if (!await confirmSettings(
          context,
          state == 'submit'
              ? 'Submit request?'
              : 'Archive ${area == PastryArea.products ? 'product' : 'option group'}?',
          state == 'submit'
              ? 'Move this draft into the submitted state.'
              : 'Archive this record.',
          danger: state == 'archive',
        ) ||
        !mounted) {
      return;
    }
    await save('POST', '$detail/$state', {'expected_version': r['version']});
  }

  Future<void> open(JsonObject r) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        PastryWorkspaceScreen(
          runtime: widget.runtime,
          area: area,
          id: '${r['id']}',
        ),
      ),
    );
    if (mounted) await load();
  }

  (String, int) state(Object? value) => switch ('${value ?? ''}') {
    'ACTIVE' => ('On sale', 0),
    'DRAFT' => ('Draft', 1),
    'ARCHIVED' => ('Archived', 1),
    'SUBMITTED' => ('New', 1),
    'PENDING_APPROVAL' || 'REQUIRES_REVIEW' => ('Needs review', 1),
    'QUOTE_PENDING' => ('Waiting for a quote', 1),
    'QUOTED' => ('Quote sent', 0),
    'ACCEPTED' || 'ACCEPTED_PENDING_ORDER' => ('Accepted', 0),
    'CONVERTED' => ('Order placed', 0),
    'APPROVED' => ('Approved', 0),
    'COMPLETED' => ('Done', 0),
    'DECLINED' => ('Declined', 2),
    'CANCELLED' => ('Cancelled', 1),
    'BLOCKED' || 'RESTRICTED' => ('Blocked', 2),
    _ => (crmLabel(value), 1),
  };

  Widget status(Object? value) {
    final (w, l) = state(value);
    return GrowTag(w, level: l);
  }

  Widget empty(String title, String message, IconData icon) =>
      GrowEmpty(icon: icon, title: title, message: message);

  Widget button(
    String label,
    VoidCallback? callback, {
    bool secondary = false,
    bool danger = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: SettingsAction(
      label,
      onPressed: callback == null
          ? null
          : () {
              setState(() => buttonAction = label);
              callback();
            },
      busy: action != null && c.busy && buttonAction == label,
      secondary: secondary,
      danger: danger,
    ),
  );

  String branchName(Object? id) =>
      branches
          .where((b) => b['id'] == id)
          .map((b) => '${b['display_name'] ?? b['name'] ?? 'Branch'}')
          .firstOrNull ??
      'A branch';

  String policyWord(Object? key, Object? value) {
    final k = '$key';
    if (value is bool) return value ? 'Yes' : 'No';
    if (k.endsWith('_hours')) return '$value hours';
    if (k.endsWith('_days')) return '$value days';
    if (k.endsWith('_bps') && value is num) {
      return '${(value / 100).toStringAsFixed(0)}%';
    }
    if (k.endsWith('_minor')) return growMoney(value, 'NGN');
    return '$value'.contains('_') ? crmLabel(value) : '$value';
  }

  List<Widget> detailWidgets() {
    final r = c.record!;
    final editable =
        area != PastryArea.requests ||
        ['DRAFT', 'SUBMITTED'].contains(r['status']);
    final archived = r['status'] == 'ARCHIVED';
    final st = SettingsStyle(context);
    final (w, l) = state(r['status']);
    return [
      GrowTitle(
        '${r['name'] ?? r['title']}',
        subtitle: '${r['description'] ?? r['notes'] ?? ''}'.isEmpty
            ? null
            : '${r['description'] ?? r['notes']}',
        trailing: GrowTag(w, level: l),
      ),
      if (area == PastryArea.products) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: GrowStats([
            (growMoney(r['base_price_minor'], r['currency']), 'Starting price'),
            (r['customizable'] == true ? 'Yes' : 'No', 'Can be customised'),
          ]),
        ),
        GrowFacts([
          if (r['product_type'] != null) ('Type', crmLabel(r['product_type'])),
          if (r['branch_id'] != null) ('Branch', branchName(r['branch_id'])),
          (
            'Kitchen time',
            '${r['setup_buffer_minutes'] ?? 0} min to set up, ${r['cleanup_buffer_minutes'] ?? 0} min to clean',
          ),
        ]),
        GrowSectionTitle(
          'Choices customers can make',
          action: !archived && writable ? 'Add' : null,
          onAction: attachGroup,
        ),
        SettingsGroup(
          children: [
            if (attached.isEmpty)
              SettingsRow(
                'No choices yet',
                subtitle: 'E.g. flavour, size or finish',
                onTap: !archived && writable ? attachGroup : null,
              ),
            for (final group in attached)
              SettingsRow(
                '${group['name']}',
                subtitle: [
                  group['required'] == true ? 'Must choose' : 'Optional',
                  'Pick ${group['min_select']} to ${group['max_select']}',
                  if (group['status'] == 'ARCHIVED') 'Archived',
                ].join(' · '),
                trailingWidget: !archived && writable
                    ? IconButton(
                        tooltip: 'Remove',
                        onPressed: () => detachGroup(group),
                        icon: Icon(Icons.close_rounded, color: st.muted),
                      )
                    : null,
              ),
          ],
        ),
        SettingsGroup(
          children: [
            if (editable && !archived)
              SettingsRow('Edit details', onTap: writable ? edit : null),
            if (!archived)
              SettingsRow(
                'Plan baking',
                subtitle: 'Make a batch for the shop',
                onTap: writable ? () => workflow(PastryWork.standard) : null,
              ),
            SettingsRow(
              'Delivery handling',
              subtitle: 'Fragile, upright, chilled',
              onTap: writable ? logistics : null,
            ),
          ],
        ),
        if (!archived)
          SettingsGroup(
            children: [
              SettingsRow(
                'Archive product',
                danger: true,
                onTap: writable ? () => lifecycle('archive') : null,
              ),
            ],
          ),
      ],
      if (area == PastryArea.groups) ...[
        GrowFacts([
          if (r['group_type'] != null) ('Type', crmLabel(r['group_type'])),
          ('Customers pick', '${r['min_select']} to ${r['max_select']}'),
        ]),
        GrowSectionTitle(
          'Options',
          action: !archived && writable ? 'Add' : null,
          onAction: () => editOption(),
        ),
        if (children.isEmpty)
          GrowEmpty(
            icon: Icons.palette_outlined,
            title: 'No options yet',
            message: 'Add flavours, finishes or extras customers can pick.',
            action: archived ? null : 'Add an option',
            onAction: !archived && writable ? () => editOption() : null,
          )
        else
          SettingsGroup(
            children: [
              for (final option in children)
                SettingsRow(
                  '${option['name']}',
                  subtitle: (option['price_delta_minor'] as num? ?? 0) > 0
                      ? '+ ${growMoney(option['price_delta_minor'], r['currency'] ?? 'NGN')}'
                      : 'No extra cost',
                  trailingWidget:
                      option['status'] == 'ACTIVE' || option['status'] == null
                      ? null
                      : status(option['status']),
                  onTap: writable ? () => optionActions(option) : null,
                ),
            ],
          ),
        if (!archived) ...[
          const SizedBox(height: 8),
          SettingsGroup(
            children: [
              SettingsRow('Edit group', onTap: writable ? edit : null),
            ],
          ),
          SettingsGroup(
            children: [
              SettingsRow(
                'Archive group',
                danger: true,
                onTap: writable ? () => lifecycle('archive') : null,
              ),
            ],
          ),
        ],
      ],
      if (area == PastryArea.requests) ...[
        if (r['risk_flags'] is List && (r['risk_flags'] as List).isNotEmpty)
          GrowNotice(
            (r['risk_flags'] as List).map(crmLabel).join(' · '),
            title: 'Check before you agree',
            tone: GrowTone.attention,
          ),
        GrowFacts([
          if (r['required_at'] != null)
            ('Needed by', growWhen(r['required_at'])),
          if (r['branch_id'] != null) ('Branch', branchName(r['branch_id'])),
        ]),
        SettingsGroup(
          title: 'Next steps',
          children: [
            for (final work in [
              PastryWork.quotes,
              PastryWork.changes,
              PastryWork.milestones,
            ])
              SettingsRow(
                work.title,
                icon: work.icon,
                subtitle: switch (work) {
                  PastryWork.quotes => 'Price it and send to the customer',
                  PastryWork.changes => 'Design changes to approve',
                  _ => 'Track baking and decorating',
                },
                onTap: () => workflow(work),
              ),
          ],
        ),
        GrowSectionTitle(
          'Design',
          action:
              changeEligibility?['allowed'] == true &&
                  ![
                    'ACCEPTED',
                    'ACCEPTED_PENDING_ORDER',
                    'CONVERTED',
                    'CANCELLED',
                  ].contains(r['status']) &&
                  writable
              ? (children.isEmpty ? 'Add' : 'Update')
              : null,
          onAction: specification,
        ),
        if (children.isEmpty)
          const GrowEmpty(
            icon: Icons.draw_outlined,
            title: 'No design yet',
            message: 'Write down what they want before you send a quote.',
          )
        else
          for (final spec in children.reversed.take(1))
            GrowFacts(title: null, [
              ('Version', '${spec['revision']} of ${children.length}'),
              for (final entry
                  in jsonObject(spec['specification']).entries.where(
                    (e) =>
                        e.value != null &&
                        '${e.value}'.isNotEmpty &&
                        e.value is! Map &&
                        e.value is! List,
                  ))
                (crmLabel(entry.key), '${entry.value}'),
            ]),
        if (changeEligibility?['allowed'] == false)
          GrowNotice(
            'The design can’t be changed now: ${crmLabel(changeEligibility?['reason_code']).toLowerCase()}.',
          ),
        if ([
          'change_policy',
          'cancellation_policy',
          'logistics',
        ].any((k) => r[k] is Map && (r[k] as Map).isNotEmpty))
          GrowFacts(title: 'Rules for this order', [
            for (final key in [
              'change_policy',
              'cancellation_policy',
              'logistics',
            ])
              if (r[key] is Map)
                for (final e in jsonObject(r[key]).entries)
                  (crmLabel(e.key), policyWord(e.key, e.value)),
          ]),
        if (r['status'] == 'DRAFT')
          button('Send request', writable ? () => lifecycle('submit') : null),
        if (cancelEligibility?['state'] == 'RESTRICTED')
          GrowNotice(
            'This can’t be cancelled now: ${crmLabel(cancelEligibility?['reason_code']).toLowerCase()}.',
          )
        else if (cancelEligibility != null)
          SettingsGroup(
            children: [
              SettingsRow(
                'Cancel request',
                danger: true,
                onTap: writable ? () => lifecycle('cancel') : null,
              ),
            ],
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final shown = c.rows
        .where(
          (r) => filter == 'ARCHIVED'
              ? r['status'] == 'ARCHIVED'
              : r['status'] != 'ARCHIVED',
        )
        .toList();
    final (noun, many, blurb) = switch (area) {
      PastryArea.products => (
        'product',
        'products',
        'Cakes, breads and treats you sell.',
      ),
      PastryArea.groups => (
        'choice',
        'choices',
        'Flavours, sizes and finishes customers pick from.',
      ),
      PastryArea.requests => (
        'request',
        'requests',
        'Custom cakes and orders customers asked for.',
      ),
    };
    final addLabel = switch (area) {
      PastryArea.products => 'Add a product',
      PastryArea.groups => 'Add a choice',
      PastryArea.requests => 'New custom request',
    };
    return AnimatedBuilder(
      animation: c,
      builder: (_, _) => GrowPage(
        onRefresh: load,
        children: [
          if ((reading || c.loading) && c.record == null && c.rows.isEmpty)
            const PremiumSkeleton(detail: true)
          else ...[
            if (error != null || c.error != null)
              GrowNotice(error ?? c.error!, tone: GrowTone.danger),
            if (c.pending != null)
              GrowNotice(
                'Your last change hasn’t been confirmed yet.',
                tone: GrowTone.attention,
                action: c.busy || reading ? null : 'Try again',
                onAction: recover,
              ),
            if (widget.id == null) ...[
              GrowTitle(area.title, subtitle: blurb),
              if (c.rows.isNotEmpty) ...[
                button(addLabel, writable ? edit : null),
                const SizedBox(height: 8),
                GrowFilters(
                  const {'CURRENT': 'Current', 'ARCHIVED': 'Archived'},
                  selected: filter,
                  onSelect: (v) => setState(() => filter = v),
                ),
              ],
              if (shown.isEmpty)
                filter == 'ARCHIVED'
                    ? GrowEmpty(
                        icon: Icons.archive_outlined,
                        title: 'Nothing archived',
                        message: 'Archived $many will show here.',
                      )
                    : GrowEmpty(
                        icon: area.icon,
                        title: 'No $many yet',
                        message: switch (area) {
                          PastryArea.products =>
                            'Add the cakes and treats you sell, with a starting price.',
                          PastryArea.groups =>
                            'Make choices like Flavour or Size, then add them to products.',
                          PastryArea.requests =>
                            'When a customer asks for something special, it shows here.',
                        },
                        action: area == PastryArea.requests ? null : addLabel,
                        onAction: writable ? edit : null,
                      )
              else
                SettingsGroup(
                  children: [
                    for (final r in shown)
                      SettingsRow(
                        '${r['name'] ?? r['title']}',
                        subtitle: switch (area) {
                          PastryArea.products => [
                            if (r['base_price_minor'] != null)
                              'From ${growMoney(r['base_price_minor'], r['currency'])}',
                            if (r['product_type'] != null)
                              crmLabel(r['product_type']),
                          ].join(' · '),
                          PastryArea.groups =>
                            'Pick ${r['min_select']} to ${r['max_select']}',
                          PastryArea.requests =>
                            r['required_at'] == null
                                ? ''
                                : 'Needed ${growWhen(r['required_at']).toLowerCase()}',
                        },
                        oneLine: true,
                        trailingWidget:
                            state(r['status']).$2 > 0 ||
                                area == PastryArea.requests
                            ? status(r['status'])
                            : null,
                        onTap: () => open(r),
                      ),
                  ],
                ),
              if (noun.isEmpty) const SizedBox.shrink(),
            ] else if (c.record != null)
              ...detailWidgets(),
          ],
        ],
      ),
    );
  }
}
