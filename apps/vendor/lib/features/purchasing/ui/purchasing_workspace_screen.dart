import 'purchase_policy_screen.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../settings/ui/settings_verification_screen.dart';
import '../state/purchasing_workspace_controller.dart';
import 'purchasing_forms.dart';
import 'purchase_lines_screen.dart';
import 'purchase_receiving_screen.dart';

const purchaseTitles = <String, String>{
  'suppliers': 'Suppliers',
  'supplier-categories': 'Supplier types',
  'contacts': 'Contacts',
  'terms': 'Payment & delivery',
  'products': 'What they sell',
  'purchase-orders': 'Purchase orders',
  'approvals': 'Approvals',
  'goods-receipts': 'Deliveries received',
  'supplier-discrepancies': 'Delivery problems',
  'documents': 'Delivery papers',
  'approval-policy': 'Approval rules',
  'receiving-policy': 'Receiving rules',
  'purchase-cost-history': 'Price history',
  'outstanding-deliveries': 'Expected deliveries',
  'alerts': 'Alerts',
  'performance': 'How they perform',
};
IconData purchaseIcon(String kind) => switch (kind) {
  'suppliers' => Icons.local_shipping_outlined,
  'purchase-orders' => Icons.receipt_long_outlined,
  'goods-receipts' => Icons.inventory_2_outlined,
  'supplier-discrepancies' => Icons.fact_check_outlined,
  'contacts' => Icons.contact_phone_outlined,
  'products' => Icons.widgets_outlined,
  'documents' => Icons.attach_file_rounded,
  'alerts' => Icons.notifications_active_outlined,
  'approval-policy' || 'approvals' => Icons.approval_outlined,
  'performance' => Icons.insights_rounded,
  'purchase-cost-history' => Icons.price_change_outlined,
  _ => Icons.account_tree_outlined,
};
Color purchaseColor(String kind) => switch (kind) {
  'suppliers' => const Color(0xFF3775C5),
  'purchase-orders' => const Color(0xFF8768B8),
  'supplier-discrepancies' || 'alerts' => const Color(0xFFA66028),
  _ => KarryamColors.tealInk,
};
String purchaseTitle(JsonObject r) =>
    '${r['name'] ?? r['purchase_order_number'] ?? r['supplier_sku'] ?? r['display_name'] ?? (r['type'] != null
            ? dashboardLabel(r['type'])
            : r['alert_type'] != null
            ? dashboardLabel(r['alert_type'])
            : r['document_type'] != null
            ? dashboardLabel(r['document_type'])
            : r['decision'] != null
            ? dashboardLabel(r['decision'])
            : r['invoice_reference'] ?? 'Receipt')}';

class PurchasingHub extends StatefulWidget {
  const PurchasingHub({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  State<PurchasingHub> createState() => _PurchasingHubState();
}

class _PurchasingHubState extends State<PurchasingHub> {
  List<JsonObject> branches = [];
  JsonObject? branch;
  JsonObject? dashboard;
  String? error, dashboardError;
  bool loading = true;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
      dashboardError = null;
    });
    try {
      final response = await widget.runtime.backend.businessApi.request(
        'GET',
        '/api/v1/vendor/businesses/{businessId}/branches',
        pathParameters: {'businessId': widget.runtime.backend.scope.vendorId!},
      );
      final raw = response.data is List
          ? response.data
          : response.object['items'];
      if (raw is! List) throw const FormatException('Missing branch list');
      final next = raw
          .map(jsonObject)
          .where((b) => b['status'] != 'ARCHIVED')
          .toList();
      final current =
          next.where((b) => b['id'] == branch?['id']).firstOrNull ??
          next.firstOrNull;
      JsonObject? stats;
      String? statsError;
      if (current != null) {
        try {
          final data = (await widget.runtime.backend.purchasingApi.request(
            'GET',
            '$purchasingBase/dashboard',
            query: {'branch_id': '${current['id']}'},
          )).object;
          stats = jsonObject(data['dashboard']);
          if (stats['business_id'] != widget.runtime.backend.scope.vendorId) {
            throw const FormatException('Invalid purchasing scope');
          }
        } catch (_) {
          statsError = 'Purchasing summary is unavailable for this branch.';
        }
      }
      if (mounted) {
        setState(() {
          branches = next;
          branch = current;
          dashboard = stats;
          dashboardError = statsError;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Branches could not be loaded. Refresh to try again.',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> open(String kind) async {
    await Navigator.push<void>(
      context,
      setupRoute<void>(
        PurchasingWorkspaceScreen(
          runtime: widget.runtime,
          kind: kind,
          branchId: branch?['id'],
        ),
      ),
    );
    if (mounted) await load();
  }

  Future<void> chooseBranch() async {
    final pick = await growPick(context, 'Buying for', {
      for (final b in branches)
        '${b['id']}': '${b['display_name'] ?? b['name']}',
    }, selected: '${branch?['id']}');
    if (pick == null || pick.isEmpty || !mounted) return;
    branch = branches.firstWhere((b) => b['id'] == pick);
    unawaited(load());
  }

  @override
  Widget build(BuildContext context) {
    int n(String a, String b) =>
        (jsonObject(dashboard?[a] ?? {})[b] as num?)?.toInt() ?? 0;
    SettingsRow row(String kind, String subtitle, {int count = 0}) =>
        SettingsRow(
          purchaseTitles[kind]!,
          icon: purchaseIcon(kind),
          subtitle: subtitle,
          trailingWidget: count > 0 ? GrowTag('$count') : null,
          onTap: () => open(kind),
        );
    return GrowPage(
      onRefresh: load,
      children: [
        const GrowTitle(
          'Buy supplies',
          subtitle: 'Order from your suppliers and check what arrives.',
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
          if (branches.isEmpty && error == null)
            const GrowEmpty(
              icon: Icons.storefront_outlined,
              title: 'Add a branch first',
              message: 'Purchase orders are made for a branch.',
            ),
          if (branches.isNotEmpty) ...[
            if (branches.length > 1)
              SettingsGroup(
                children: [
                  SettingsRow(
                    'Buying for',
                    trailing:
                        '${branch?['display_name'] ?? branch?['name'] ?? ''}',
                    onTap: chooseBranch,
                  ),
                ],
              ),
            if (dashboard != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: GrowStats([
                  (
                    growNumber(n('purchase_orders', 'submitted')),
                    'Waiting for approval',
                  ),
                  (
                    growNumber(n('receiving', 'awaiting_inspection')),
                    'To check',
                  ),
                  (growNumber(n('discrepancies', 'unresolved')), 'Problems'),
                ]),
              )
            else if (dashboardError != null)
              GrowNotice(
                'Couldn’t load the summary for this branch.',
                tone: GrowTone.attention,
              ),
            SettingsGroup(
              title: 'Orders',
              children: [
                row(
                  'purchase-orders',
                  'Make and track orders',
                  count: n('purchase_orders', 'submitted'),
                ),
                row(
                  'goods-receipts',
                  'Check deliveries and add them to stock',
                  count: n('receiving', 'awaiting_inspection'),
                ),
                row(
                  'supplier-discrepancies',
                  'Short, damaged or wrong deliveries',
                  count: n('discrepancies', 'unresolved'),
                ),
                row('outstanding-deliveries', 'Orders still on the way'),
              ],
            ),
            SettingsGroup(
              title: 'Suppliers',
              children: [
                row('suppliers', 'Who you buy from'),
                row('supplier-categories', 'Group your suppliers'),
                row('purchase-cost-history', 'What you paid over time'),
                row('alerts', 'Things that need a look'),
              ],
            ),
            SettingsGroup(
              title: 'Rules',
              children: [
                row('approval-policy', 'Who must approve orders'),
                row(
                  'receiving-policy',
                  'What to do when deliveries don’t match',
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

class PurchasingWorkspaceScreen extends StatefulWidget {
  const PurchasingWorkspaceScreen({
    super.key,
    required this.runtime,
    required this.kind,
    this.branchId,
    this.id,
    this.supplierId,
    this.orderId,
    this.receiptId,
  });
  final VendorRuntime runtime;
  final String kind;
  final String? branchId, id, supplierId, orderId, receiptId;
  @override
  State<PurchasingWorkspaceScreen> createState() =>
      _PurchasingWorkspaceScreenState();
}

class _PurchasingWorkspaceScreenState extends State<PurchasingWorkspaceScreen> {
  String get kind => widget.kind;
  bool get singleton => [
    'terms',
    'approval-policy',
    'receiving-policy',
    'performance',
  ].contains(kind);
  String get base => kind == 'receiving-policy'
      ? '$purchasingBase/receiving-policies/branches/{branchId}'
      : ['contacts', 'terms', 'products', 'performance'].contains(kind)
      ? '$purchasingBase/suppliers/{supplierId}/$kind'
      : kind == 'approvals'
      ? '$purchasingBase/purchase-orders/{purchaseOrderId}/approvals'
      : kind == 'documents'
      ? '$purchasingBase/goods-receipts/{receiptId}/documents'
      : '$purchasingBase/$kind';
  String get idKey => switch (kind) {
    'suppliers' => 'supplierId',
    'supplier-categories' => 'categoryId',
    'products' => 'supplierProductId',
    'purchase-orders' => 'purchaseOrderId',
    'goods-receipts' => 'receiptId',
    'supplier-discrepancies' => 'discrepancyId',
    _ => 'contactId',
  };
  String get path => widget.id != null && !singleton ? '$base/{$idKey}' : base;
  Map<String, String> get params => {
    'supplierId': ?widget.supplierId,
    'purchaseOrderId': ?widget.orderId,
    'receiptId': ?widget.receiptId,
    'branchId': ?widget.branchId,
    if (widget.id != null) idKey: widget.id!,
  };
  late final c = PurchasingWorkspaceController(
    widget.runtime,
    path,
    parameters: params,
    branchId: widget.branchId,
    wrapper: ['alerts', 'outstanding-deliveries', 'performance'].contains(kind)
        ? {
            'alerts': 'alerts',
            'outstanding-deliveries': 'deliveries',
            'performance': 'performance',
          }[kind]
        : null,
  );
  String search = '', filter = '';
  @override
  void initState() {
    super.initState();
    unawaited(c.load());
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> open(String type, {JsonObject? row}) async {
    await Navigator.push<void>(
      context,
      setupRoute<void>(
        PurchasingWorkspaceScreen(
          runtime: widget.runtime,
          kind: type,
          branchId: widget.branchId,
          id: row?['id'],
          supplierId:
              type == 'products' ||
                  type == 'contacts' ||
                  type == 'terms' ||
                  type == 'performance'
              ? (kind == 'suppliers' ? c.record!['id'] : widget.supplierId)
              : null,
          orderId: type == 'approvals' ? c.record!['id'] : null,
          receiptId: type == 'documents' ? c.record!['id'] : null,
        ),
      ),
    );
    if (mounted) await c.load(status: filter);
  }

  Future<List<JsonObject>> all(
    String route, {
    Map<String, String> parameters = const {},
    Map<String, String> query = const {},
  }) async {
    final rows = <JsonObject>[];
    for (var offset = 0; ; offset += 200) {
      final response = await widget.runtime.backend.purchasingApi.request(
        'GET',
        route,
        pathParameters: parameters,
        query: {...query, 'limit': '200', 'offset': '$offset'},
      );
      final next = c.collection(response.data);
      for (final r in next) {
        c.validate(r);
      }
      rows.addAll(next);
      if (next.length < 200) return rows;
    }
  }

  String? activeRoute;

  Future<JsonObject?> command(
    String method,
    String route,
    JsonObject body, {
    Map<String, String>? parameters,
    int? version,
    String title = 'Save changes',
    bool danger = false,
    String? confirm,
  }) async {
    if ((danger || confirm != null) &&
        (!await confirmSettings(
              context,
              title,
              confirm ?? 'This can’t be undone.',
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
    if (!mounted) return null;
    setState(() => activeRoute = null);
    // Refresh before the confirmation, so the list behind it already shows
    // the new record instead of "No suppliers yet".
    final saveError = c.error;
    if (result != null) await c.load(status: filter);
    if (!mounted) return null;
    await settingsFeedback(
      context,
      title: result == null ? 'Couldn’t save' : 'Saved',
      message: saveError ?? '',
      success: result != null,
      warning: result == null,
    );
    if (result != null && mounted) {
      if (method == 'POST' &&
          route == base &&
          ['suppliers', 'products', 'purchase-orders'].contains(kind) &&
          widget.id == null &&
          mounted) {
        await open(kind, row: result);
      }
    }
    return result;
  }

  Future<void> retry() async {
    final result = await c.save();
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: result == null ? 'Still not confirmed' : 'Confirmed',
      message: c.error ?? '',
      success: result != null,
      warning: result == null,
    );
    if (result != null && mounted) await c.load(status: filter);
  }

  Future<void> edit([JsonObject? row]) async {
    try {
      final mock = widget.runtime.mode == VendorDataMode.mock;
      final current = row ?? c.record;
      final updating = current != null;
      if (kind == 'approval-policy') {
        if (current != null && current['rules_complete'] != true) {
          throw StateError(
            'The complete policy is not visible with your branch scope. A business administrator must edit these rules.',
          );
        }
        final response = await widget.runtime.backend.businessApi.request(
          'GET',
          '/api/v1/vendor/businesses/{businessId}/branches',
          pathParameters: {
            'businessId': widget.runtime.backend.scope.vendorId!,
          },
        );
        final branches = c.collection(
          response.data is List ? response.data : response.object['items'],
        );
        if (!mounted) return;
        final draft = await Navigator.push<JsonObject>(
          context,
          setupRoute<JsonObject>(
            PurchasePolicyScreen(policy: current, branches: branches),
          ),
        );
        if (draft != null && mounted) {
          await command('PUT', base, draft, title: 'Save approval rules');
        }
        return;
      }
      final fields = <PurchaseField>[];
      PurchaseField f(
        String key,
        String label, {
        String type = 'text',
        bool required = false,
        Object? initial,
        int min = 0,
        int? max,
        Map<String, String> options = const {},
      }) => PurchaseField(
        key,
        label,
        kind: type,
        required: required,
        initial: current?[key] ?? initial,
        min: min,
        max: max,
        options: options,
      );
      if (kind == 'suppliers' || kind == 'supplier-categories') {
        fields.addAll([
          f(
            'code',
            'Short code',
            required: true,
            initial: mock
                ? 'SUP-${DateTime.now().millisecondsSinceEpoch}'
                : null,
          ),
          f(
            'name',
            'Name',
            required: true,
            initial: mock ? 'Fresh Harvest Supplies' : null,
          ),
        ]);
        if (kind == 'supplier-categories') {
          fields.add(f('description', 'Description', type: 'notes'));
        } else {
          final categories = await all('$purchasingBase/supplier-categories');
          fields.addAll([
            f(
              'category_id',
              'Type of supplier',
              type: 'select',
              options: purchaseChoices(
                categories.where((r) => r['status'] == 'ACTIVE').toList(),
              ),
            ),
            f(
              'legal_name',
              'Registered company name',
              initial: mock ? 'Fresh Harvest Limited' : null,
            ),
            f(
              'default_lead_time_hours',
              'Usually delivers in (hours)',
              type: 'number',
              required: true,
              initial: 24,
            ),
            f(
              'status',
              'Status',
              type: 'select',
              required: true,
              initial: 'ACTIVE',
              options: const {
                'ACTIVE': 'Active',
                'INACTIVE': 'Not buying from them now',
                'SUSPENDED': 'Paused',
              },
            ),
            f('notes', 'Notes', type: 'notes'),
          ]);
        }
      } else if (kind == 'contacts') {
        fields.addAll([
          f(
            'contact_role',
            'Role',
            type: 'select',
            required: true,
            initial: 'PRIMARY',
            options: const {
              'PRIMARY': 'Main contact',
              'SALES': 'Sales',
              'OPERATIONS': 'Operations',
              'FINANCE': 'Finance',
              'OTHER': 'Other',
            },
          ),
          f(
            'name',
            'Name',
            required: true,
            initial: mock ? 'Ada Okafor' : null,
          ),
          f('email', 'Email', initial: mock ? 'ada@example.com' : null),
          f('phone', 'Phone', initial: mock ? '+2348012345678' : null),
          f('is_primary', 'Main contact', type: 'bool'),
        ]);
      } else if (kind == 'terms') {
        fields.addAll([
          f(
            'payment_terms_days',
            'Pay within (days)',
            type: 'number',
            required: true,
            initial: 7,
          ),
          f('currency_code', 'Currency', required: true, initial: 'NGN'),
          f(
            'delivery_terms',
            'Delivery arrangement',
            type: 'notes',
            initial: mock ? 'Delivery to branch receiving area.' : null,
          ),
        ]);
      } else if (kind == 'products') {
        if (!updating) {
          final balanceResponse = await widget.runtime.backend.inventoryApi
              .request(
                'GET',
                '/api/v1/vendor/inventory/branches/{branchId}/balances',
                pathParameters: {'branchId': widget.branchId!},
              );
          final balances = c.collection(balanceResponse.object['items']);
          for (final b in balances) {
            c.validate(b);
          }
          if (balances.isEmpty) {
            throw StateError(
              'This branch has no stock items yet. In Production materials, mark an ingredient or packaging as stock-tracked for this branch, then link it here.',
            );
          }
          // Newer servers include the item name on each balance; older ones
          // need a lookup through the production materials.
          final names = balances.every((b) => '${b['name'] ?? ''}'.isNotEmpty)
              ? <String, String>{}
              : await _inventoryItemNamesFor(
                  widget.runtime.backend.productionMasterApi,
                  widget.branchId!,
                );
          var unnamed = 0;
          fields.addAll([
            PurchaseField(
              'inventory_item_id',
              'Which of your items is it',
              kind: 'select',
              required: true,
              options: {
                for (final b in balances)
                  '${b['inventory_item_id']}': '${b['name'] ?? ''}'.isNotEmpty
                      ? '${b['name']}'
                      : names['${b['inventory_item_id']}'] ??
                            'Stock item ${++unnamed}',
              },
            ),
            f(
              'purchase_unit_code',
              'Short code for the unit',
              required: true,
              initial: mock ? 'BAG' : null,
            ),
            f(
              'purchase_unit_name',
              'They sell it by the',
              required: true,
              initial: mock ? 'Bag' : null,
            ),
            f(
              'conversion_mode',
              'How it counts in stock',
              type: 'select',
              required: true,
              initial: 'SAME_AS_INVENTORY',
              options: const {
                'SAME_AS_INVENTORY': 'One for one',
                'EXACT_INTEGER_MULTIPLE': 'Each one holds several',
              },
            ),
            f(
              'inventory_units_per_purchase_unit',
              'How many in each',
              type: 'number',
              required: true,
              initial: 1,
              min: 1,
            ),
          ]);
        }
        fields.addAll([
          f(
            'supplier_sku',
            'Their product code',
            initial: mock ? 'RICE-25KG' : null,
          ),
          f(
            'minimum_order_quantity',
            'Smallest order',
            type: 'number',
            required: true,
            initial: 1,
            min: 1,
          ),
          f(
            'purchase_multiple',
            'Order in steps of',
            type: 'number',
            required: true,
            initial: 1,
            min: 1,
          ),
          f(
            'typical_cost_minor',
            'Usual price',
            type: 'money',
            initial: mock ? 250000 : null,
          ),
          f('currency_code', 'Currency', required: true, initial: 'NGN'),
          f(
            'lead_time_hours',
            'Delivers in (hours)',
            type: 'number',
            initial: 24,
          ),
        ]);
      } else if (kind == 'purchase-orders') {
        if (!updating) {
          final suppliers = (await all(
            '$purchasingBase/suppliers',
            query: {'branch_id': widget.branchId!},
          )).where((r) => r['status'] == 'ACTIVE').toList();
          if (suppliers.isEmpty) {
            throw StateError(
              'No supplier sells to this branch yet. Open Suppliers, choose a supplier and add the products they supply to this branch, then create the order.',
            );
          }
          fields.add(
            PurchaseField(
              'supplier_id',
              'Supplier',
              kind: 'select',
              required: true,
              options: purchaseChoices(suppliers),
              initial: mock ? (suppliers.firstOrNull?['id']) : null,
            ),
          );
          fields.add(
            f('currency_code', 'Currency', required: true, initial: 'NGN'),
          );
        }
        fields.addAll([
          f(
            'expected_delivery_date',
            'When should it arrive',
            type: 'date',
            initial: mock
                ? DateTime.now()
                      .add(const Duration(days: 2))
                      .toUtc()
                      .toIso8601String()
                : null,
          ),
          f('notes', 'Notes', type: 'notes'),
        ]);
      } else if (kind == 'documents') {
        fields.addAll([
          f(
            'document_type',
            'Type of paper',
            type: 'select',
            required: true,
            options: const {
              'INVOICE': 'Invoice',
              'DELIVERY_NOTE': 'Delivery note',
              'PACKING_LIST': 'Packing list',
              'QUALITY_CERTIFICATE': 'Quality certificate',
              'OTHER': 'Other',
            },
            initial: 'INVOICE',
          ),
          f(
            'media_ref',
            'Document number (as printed)',
            required: true,
            initial: mock ? 'mock-receipt-document' : null,
          ),
          f('external_reference', 'Your reference'),
        ]);
      } else if (kind == 'receiving-policy') {
        fields.addAll([
          f(
            'over_delivery_mode',
            'If they send too much',
            type: 'select',
            required: true,
            options: const {
              'DENY': 'Don’t accept extra',
              'ALLOW_WITH_TOLERANCE': 'Accept a little extra',
            },
            initial: 'DENY',
          ),
          f(
            'over_delivery_tolerance_bps',
            'How much extra',
            type: 'percent',
            required: true,
            max: 10000,
            initial: 0,
          ),
          f(
            'cost_variance_approval_bps',
            'Price change that needs approval',
            type: 'percent',
            required: true,
            initial: 0,
          ),
          f(
            'cost_variance_approval_minor',
            'Or a price change above',
            type: 'money',
            required: true,
            initial: 0,
          ),
          f(
            'require_cost_variance_approval',
            'Price changes need approval',
            type: 'bool',
            initial: true,
          ),
        ]);
      } else {
        return;
      }
      if (!mounted) return;
      final body = await purchaseForm(
        context,
        updating
            ? switch (kind) {
                'terms' => 'Payment & delivery',
                'receiving-policy' => 'Receiving rules',
                'purchase-orders' => 'Edit order',
                _ => 'Edit details',
              }
            : switch (kind) {
                'products' => 'Add a product',
                'suppliers' => 'Add a supplier',
                'contacts' => 'Add a contact',
                'documents' => 'Add a delivery paper',
                'supplier-categories' => 'Add a supplier type',
                _ => 'New purchase order',
              },
        fields,
        subtitle: !updating && kind == 'purchase-orders'
            ? 'Pick the supplier. You choose the items next.'
            : null,
        submitLabel: !updating && kind == 'purchase-orders'
            ? 'Next: choose items'
            : 'Save',
      );
      if (body == null || !mounted) return;
      if (kind == 'purchase-orders' && !updating) {
        final lines = await Navigator.push<List<JsonObject>>(
          context,
          setupRoute<List<JsonObject>>(
            PurchaseLinesScreen(
              runtime: widget.runtime,
              branchId: widget.branchId!,
              supplierId: body['supplier_id'],
              currency: body['currency_code'],
            ),
          ),
        );
        if (lines == null || !mounted) return;
        body['branch_id'] = widget.branchId;
        body['lines'] = lines;
      }
      if (kind == 'products' && !updating) body['branch_id'] = widget.branchId;
      if (updating && kind != 'receiving-policy') {
        body['expected_version'] = current['version'];
      }
      await command(
        singleton
            ? 'PUT'
            : updating
            ? 'PATCH'
            : 'POST',
        updating && !singleton ? '$base/{$idKey}' : base,
        body,
        parameters: {
          ...params,
          if (updating && !singleton) idKey: current['id'],
        },
        title: 'Save details',
      );
    } catch (e) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Not ready yet',
          message: e is StateError
              ? e.message
              : 'Couldn’t load what this needs. Pull down and try again.',
          warning: true,
        );
      }
    }
  }

  Future<void> orderAction(String action) async {
    final record = c.record!;
    if (action == 'cancel' &&
        (record['lines'] as List? ?? []).any(
          (l) => (l['received_purchase_quantity'] ?? 0) > 0,
        )) {
      return;
    }
    final note = await purchaseForm(context, actionLabel(action), [
      const PurchaseField('note', 'Note for your team', kind: 'notes'),
    ], submitLabel: actionLabel(action));
    if (note == null || !mounted) return;
    if (action == 'approve' || action == 'reject') {
      if (record['self_approval_allowed'] != true &&
          record['created_by_staff_id'] ==
              widget.runtime.auth.session?.staffId) {
        await settingsFeedback(
          context,
          title: 'Someone else must approve',
          message:
              'You made this order, so another person needs to approve it.',
          warning: true,
        );
        return;
      }
      if (record['approval_step_up_required'] == true) {
        final grant = await Navigator.push<String>(
          context,
          setupRoute<String>(
            SettingsVerificationScreen(
              runtime: widget.runtime,
              purpose: 'purchasing.purchase_order.approve',
              title: 'Confirm it’s you',
              actionLabel: 'Confirm',
            ),
          ),
        );
        if (grant == null || !mounted) return;
        note['step_up_grant_id'] = grant;
      }
    }
    await command(
      'POST',
      '$base/{purchaseOrderId}/$action',
      {'expected_version': record['version'], ...note},
      title: '${actionLabel(action)}?',
      danger: ['cancel', 'reject'].contains(action),
    );
  }

  Future<void> replaceLines() async {
    final r = c.record!;
    final result = await Navigator.push<List<JsonObject>>(
      context,
      setupRoute<List<JsonObject>>(
        PurchaseLinesScreen(
          runtime: widget.runtime,
          branchId: r['branch_id'],
          supplierId: r['supplier_id'],
          currency: r['currency_code'],
          existing: c.collection(r['lines']),
        ),
      ),
    );
    if (result != null && mounted) {
      await command('PUT', '$base/{purchaseOrderId}/lines', {
        'expected_version': r['version'],
        'lines': result,
      });
    }
  }

  Future<void> receive() async {
    final r = c.record!;
    final body = await purchaseForm(
      context,
      'Record a delivery',
      [
        PurchaseField(
          'received_at',
          'When it arrived',
          kind: 'date',
          required: true,
          initial: widget.runtime.mode == VendorDataMode.mock
              ? DateTime.now().toUtc().toIso8601String()
              : null,
        ),
        const PurchaseField(
          'supplier_delivery_reference',
          'Delivery note number',
        ),
        const PurchaseField('invoice_reference', 'Invoice number'),
        const PurchaseField(
          'invoice_total_minor',
          'Invoice total',
          kind: 'money',
        ),
        const PurchaseField('notes', 'Notes', kind: 'notes'),
      ],
      subtitle: 'You check each item on the next screen.',
      submitLabel: 'Save delivery',
    );
    if (body == null || !mounted) return;
    final receipt = await command('POST', '$purchasingBase/goods-receipts', {
      'purchase_order_id': r['id'],
      ...body,
    }, parameters: {});
    if (receipt != null && mounted) await open('goods-receipts', row: receipt);
  }

  Future<void> receiptAction(String action) async {
    final r = c.record!;
    if (action == 'inspection') {
      try {
        final order = jsonObject(
          await c.fetch(
            '$purchasingBase/purchase-orders/{purchaseOrderId}',
            params: {'purchaseOrderId': r['purchase_order_id']},
          ),
        );
        c.validate(order);
        if (!mounted) return;
        final lines = await Navigator.push<List<JsonObject>>(
          context,
          setupRoute<List<JsonObject>>(
            PurchaseReceivingScreen(
              order: order,
              receipt: r,
              mock: widget.runtime.mode == VendorDataMode.mock,
            ),
          ),
        );
        if (lines != null && mounted) {
          await command('PUT', '$base/{receiptId}/inspection', {
            'lines': lines,
          }, version: r['version']);
        }
      } catch (_) {
        if (mounted) {
          await settingsFeedback(
            context,
            title: 'Couldn’t open the check',
            message: 'The order couldn’t be loaded. Try again.',
            warning: true,
          );
        }
      }
    } else {
      JsonObject body = {};
      if (action == 'reverse') {
        final result = await purchaseForm(context, 'Reverse delivery', [
          const PurchaseField('reason', 'Why', kind: 'notes', required: true),
        ], submitLabel: 'Continue');
        if (result == null || !mounted) return;
        body = result;
      }
      await command(
        'POST',
        '$base/{receiptId}/$action',
        body,
        version: r['version'],
        title: action == 'confirm' ? 'Add to stock?' : 'Reverse this delivery?',
        confirm: action == 'confirm'
            ? 'Accepted items are added to your stock now.'
            : 'It comes back out of your stock.',
        danger: action == 'reverse',
      );
    }
  }

  Future<void> discrepancyAction(String action) async {
    final r = c.record!;
    final body = await purchaseForm(context, actionLabel(action), [
      const PurchaseField('notes', 'Notes', kind: 'notes'),
    ], submitLabel: actionLabel(action));
    if (body != null && mounted) {
      await command(
        'POST',
        '$base/{discrepancyId}/$action',
        body,
        version: r['version'],
        title: 'Reject this?',
        danger: action == 'reject',
      );
    }
  }

  bool get canCreate =>
      [
        'suppliers',
        'supplier-categories',
        'contacts',
        'products',
        'documents',
        'purchase-orders',
      ].contains(kind) &&
      widget.id == null;
  bool get canEdit =>
      [
        'suppliers',
        'supplier-categories',
        'contacts',
        'terms',
        'products',
        'receiving-policy',
      ].contains(kind) ||
      kind == 'approval-policy' && c.record?['rules_complete'] == true ||
      kind == 'purchase-orders' && c.record?['status'] == 'DRAFT';

  String money(Object? minor, [Object? currency]) => minor == null
      ? ''
      : growMoney(minor, currency ?? c.record?['currency_code'] ?? 'NGN');

  (String, int) state(Object? s) => switch ('$s') {
    'DRAFT' => kind == 'goods-receipts' ? ('Not checked', 1) : ('Draft', 1),
    'SUBMITTED' => ('Waiting for approval', 1),
    'APPROVED' => ('Approved', 0),
    'ORDERED' => ('Ordered', 0),
    'PARTIALLY_RECEIVED' => ('Partly received', 1),
    'RECEIVED' => ('Received', 0),
    'CLOSED' => ('Closed', 0),
    'REJECTED' => ('Rejected', 2),
    'CANCELLED' => ('Cancelled', 1),
    'INSPECTED' => ('Checked', 0),
    'POSTED' => ('Added to stock', 0),
    'REVERSED' => ('Reversed', 1),
    'OPEN' => ('Open', 1),
    'APPROVAL_REQUIRED' => ('Needs approval', 1),
    'RESOLVED' => ('Sorted', 0),
    'VOIDED' => ('Voided', 1),
    'ACKNOWLEDGED' => ('Seen', 0),
    'ACTIVE' => ('Active', 0),
    'INACTIVE' => ('Inactive', 1),
    'SUSPENDED' => ('Paused', 2),
    'ARCHIVED' => ('Archived', 1),
    _ => (dashboardLabel(s), 1),
  };

  Widget? tag(Object? s, {bool always = false}) {
    if (s == null) return null;
    final (word, level) = state(s);
    return always || level > 0 ? GrowTag(word, level: level) : null;
  }

  String actionLabel(String a) => switch (a) {
    'submit' => 'Send for approval',
    'approve' => 'Approve',
    'reject' => 'Reject',
    'order' => 'Mark as ordered',
    'cancel' => 'Cancel order',
    'close' => 'Close order',
    'resolve' => 'Mark as sorted',
    _ => dashboardLabel(a),
  };

  String get newLabel => switch (kind) {
    'purchase-orders' => 'New purchase order',
    'products' => 'Add a product',
    'documents' => 'Add a delivery paper',
    'contacts' => 'Add a contact',
    'suppliers' => 'Add a supplier',
    _ => 'Add a supplier type',
  };

  (String, String) get blurb => switch (kind) {
    'purchase-orders' => (
      'No purchase orders yet',
      'Make an order to send to a supplier. You can get it approved first.',
    ),
    'goods-receipts' => (
      'No deliveries yet',
      'When a supplier delivers, record it from the purchase order.',
    ),
    'supplier-discrepancies' => (
      'No delivery problems',
      'Short, damaged or wrong deliveries will show here.',
    ),
    'suppliers' => (
      'No suppliers yet',
      'Add the people and companies you buy from.',
    ),
    'supplier-categories' => (
      'No supplier types yet',
      'Group suppliers, e.g. Meat, Vegetables, Packaging.',
    ),
    'contacts' => ('No contacts yet', 'Add who you speak to at this supplier.'),
    'products' => (
      'Nothing added yet',
      'Add what this supplier sells you and at what price.',
    ),
    'documents' => (
      'No papers yet',
      'Add the invoice or delivery note numbers for this delivery.',
    ),
    'approvals' => ('No approvals yet', 'Approvals will show here.'),
    'purchase-cost-history' => (
      'No prices yet',
      'Prices from deliveries will show here.',
    ),
    'outstanding-deliveries' => (
      'Nothing on the way',
      'Orders you’re waiting for will show here.',
    ),
    'alerts' => ('All clear', 'No purchasing alerts right now.'),
    _ => ('Nothing here yet', 'It will show here once there is something.'),
  };

  String get pageBlurb => switch (kind) {
    'purchase-orders' => 'Orders you send to suppliers.',
    'goods-receipts' => 'Deliveries you’ve received and checked.',
    'supplier-discrepancies' => 'Short, damaged or wrong deliveries.',
    'suppliers' => 'The people and companies you buy from.',
    'supplier-categories' => 'Groups for your suppliers.',
    'contacts' => 'Who you speak to at this supplier.',
    'products' => 'What this supplier sells you.',
    'documents' => 'Invoice and delivery note numbers.',
    'approvals' => 'Who approved or rejected this order.',
    'purchase-cost-history' => 'What you paid over time.',
    'outstanding-deliveries' => 'Orders still on the way.',
    'alerts' => 'Things that need a look.',
    _ => '',
  };

  Widget listRow(JsonObject r) {
    final tappable = [
      'suppliers',
      'products',
      'purchase-orders',
      'goods-receipts',
      'supplier-discrepancies',
    ].contains(kind);
    VoidCallback? onTap = tappable
        ? () => open(kind, row: r)
        : kind == 'outstanding-deliveries'
        ? () => open('purchase-orders', row: {'id': r['purchase_order_id']})
        : ['contacts', 'supplier-categories'].contains(kind)
        ? () => rowMenu(r)
        : kind == 'alerts' && r['status'] != 'RESOLVED'
        ? () => alertMenu(r)
        : null;
    final (title, subtitle) = switch (kind) {
      'purchase-orders' => (
        '${r['purchase_order_number'] ?? 'Purchase order'}',
        [
          '${r['supplier_name_snapshot'] ?? ''}',
          money(r['total_amount_minor'], r['currency_code']),
        ].where((s) => s.isNotEmpty).join(' · '),
      ),
      'goods-receipts' => (
        '${r['invoice_reference'] ?? r['supplier_delivery_reference'] ?? 'Delivery'}',
        growWhen(r['received_at']),
      ),
      'supplier-discrepancies' => (
        dashboardLabel(r['type']),
        [
          if (r['quantity'] != null) '${r['quantity']} items',
          if (r['variance_minor'] != null) money(r['variance_minor']),
        ].join(' · '),
      ),
      'suppliers' => (
        '${r['name']}',
        '${r['legal_name'] ?? ''}'.isNotEmpty
            ? '${r['legal_name']}'
            : r['default_lead_time_hours'] != null
            ? 'Delivers in about ${r['default_lead_time_hours']} hours'
            : '',
      ),
      'contacts' => (
        '${r['name']}',
        [
          dashboardLabel(r['contact_role']),
          if (r['phone'] != null) '${r['phone']}',
        ].join(' · '),
      ),
      'products' => (
        '${r['name'] ?? r['supplier_sku'] ?? 'Product'}',
        [
          if (r['purchase_unit_name'] != null)
            'Per ${r['purchase_unit_name']}'.toLowerCase().replaceFirst(
              'per',
              'Per',
            ),
          if (r['typical_cost_minor'] != null)
            money(r['typical_cost_minor'], r['currency_code']),
        ].join(' · '),
      ),
      'documents' => (
        dashboardLabel(r['document_type']),
        '${r['external_reference'] ?? r['media_ref'] ?? ''}',
      ),
      'approvals' => (
        dashboardLabel(r['decision']),
        [
          if (r['note'] != null) '${r['note']}',
          growWhen(r['decided_at'] ?? r['created_at']),
        ].where((s) => s.isNotEmpty).join(' · '),
      ),
      'purchase-cost-history' => (
        money(r['total_cost_minor'], r['currency']),
        [
          growWhen(r['observed_at']),
          if (r['evidence_type'] != null) dashboardLabel(r['evidence_type']),
        ].join(' · '),
      ),
      'outstanding-deliveries' => (
        '${r['supplier_name'] ?? 'Supplier'}',
        r['expected_delivery_date'] == null
            ? 'No date set'
            : 'Expected ${growDate(r['expected_delivery_date'])}',
      ),
      'alerts' => (
        dashboardLabel(r['alert_type']),
        '${r['note'] ?? r['message'] ?? ''}',
      ),
      _ => (purchaseTitle(r), '${r['description'] ?? ''}'),
    };
    return SettingsRow(
      title,
      subtitle: subtitle.isEmpty ? null : subtitle,
      oneLine: true,
      trailingWidget: tag(
        r['status'],
        always: [
          'purchase-orders',
          'goods-receipts',
          'supplier-discrepancies',
        ].contains(kind),
      ),
      onTap: onTap,
    );
  }

  Future<void> rowMenu(JsonObject r) async {
    final pick = await growPick(context, purchaseTitle(r), {
      'edit': 'Edit',
      if (r['status'] != 'ARCHIVED') 'archive': 'Archive',
    });
    if (pick == 'edit') {
      await edit(r);
    } else if (pick == 'archive') {
      await command(
        'POST',
        '$base/{$idKey}/archive',
        {'expected_version': r['version']},
        parameters: {...params, idKey: r['id']},
        title: 'Archive this?',
        danger: true,
      );
    }
  }

  Future<void> alertMenu(JsonObject r) async {
    final pick = await growPick(context, dashboardLabel(r['alert_type']), {
      if (r['status'] == 'OPEN') 'acknowledge': 'I’ve seen it',
      'resolve': 'It’s sorted',
    });
    if (pick == null || pick.isEmpty) return;
    await command(
      'POST',
      '$purchasingBase/alerts/{alertId}/$pick',
      {},
      parameters: {'alertId': r['id']},
    );
  }

  List<Widget> listPage() {
    final shown = c.rows
        .where((r) => purchaseTitle(r).toLowerCase().contains(search))
        .toList();
    final filters = switch (kind) {
      'purchase-orders' => const {
        '': 'All',
        'DRAFT': 'Drafts',
        'SUBMITTED': 'Waiting',
        'ORDERED': 'Ordered',
        'PARTIALLY_RECEIVED': 'Partly received',
        'RECEIVED': 'Received',
        'CANCELLED': 'Cancelled',
      },
      'goods-receipts' => const {
        '': 'All',
        'DRAFT': 'Not checked',
        'INSPECTED': 'Checked',
        'POSTED': 'In stock',
        'REVERSED': 'Reversed',
      },
      'supplier-discrepancies' => const {
        '': 'All',
        'OPEN': 'Open',
        'APPROVAL_REQUIRED': 'Needs approval',
        'RESOLVED': 'Sorted',
      },
      _ => const <String, String>{},
    };
    final (emptyTitle, emptyText) = blurb;
    return [
      GrowTitle(purchaseTitles[kind]!, subtitle: pageBlurb),
      if (c.rows.isNotEmpty || filter.isNotEmpty) ...[
        if (canCreate) ...[
          SettingsAction(newLabel, onPressed: c.writable ? () => edit() : null),
          const SizedBox(height: 20),
        ],
        if (filters.isNotEmpty)
          GrowFilters(
            filters,
            selected: filter,
            onSelect: (s) {
              setState(() => filter = s);
              unawaited(c.load(status: s));
            },
          ),
        if (c.rows.length > 8)
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search',
                prefixIcon: Icon(Icons.search_rounded),
              ),
              onChanged: (s) => setState(() => search = s.toLowerCase()),
            ),
          ),
      ],
      if (c.rows.isEmpty)
        filter.isNotEmpty
            ? const GrowEmpty(
                icon: Icons.filter_alt_off_outlined,
                title: 'Nothing here',
                message: 'Nothing matches this filter.',
              )
            : GrowEmpty(
                icon: purchaseIcon(kind),
                title: emptyTitle,
                message: emptyText,
                action: canCreate ? newLabel : null,
                onAction: canCreate && c.writable ? () => edit() : null,
              )
      else if (shown.isEmpty)
        const GrowEmpty(
          icon: Icons.search_off_rounded,
          title: 'No matches',
          message: 'Try another search.',
        )
      else
        SettingsGroup(children: [for (final r in shown) listRow(r)]),
      if (c.hasMore)
        SettingsAction(
          'Show more',
          secondary: true,
          onPressed: () => c.load(append: true, status: filter),
        ),
    ];
  }

  List<Widget> orderPage(JsonObject r) {
    final st = SettingsStyle(context);
    final s = '${r['status']}';
    final actions = purchaseOrderActions[s] ?? const <String>[];
    final primary = actions
        .where((a) => !['cancel', 'reject'].contains(a))
        .toList();
    final lines = c.collection(r['lines']);
    final received = lines.any(
      (l) => ((l['received_purchase_quantity'] as num?) ?? 0) > 0,
    );
    return [
      GrowTitle(
        '${r['purchase_order_number'] ?? 'Purchase order'}',
        subtitle: '${r['supplier_name_snapshot'] ?? ''}',
        trailing: tag(s, always: true),
      ),
      if (s == 'SUBMITTED' &&
          r['self_approval_allowed'] != true &&
          r['created_by_staff_id'] == widget.runtime.auth.session?.staffId)
        const GrowNotice(
          'Someone else needs to approve this, because you made it.',
          tone: GrowTone.attention,
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats(
          [
            (money(r['total_amount_minor'], r['currency_code']), 'Total'),
            (growNumber(lines.length), lines.length == 1 ? 'Item' : 'Items'),
          ],
          footer: r['expected_delivery_date'] == null
              ? null
              : 'Expected ${growDate(r['expected_delivery_date'])}',
        ),
      ),
      SettingsGroup(
        title: 'What you ordered',
        children: [
          for (final line in lines)
            SettingsRow(
              '${line['product_name_snapshot'] ?? line['supplier_sku_snapshot'] ?? 'Item'}',
              subtitle: [
                '${line['purchase_quantity']} ${'${line['purchase_unit_name_snapshot'] ?? ''}'.toLowerCase()}',
                if (((line['received_purchase_quantity'] as num?) ?? 0) > 0)
                  '${line['received_purchase_quantity']} received',
              ].join(' · '),
              trailing: money(line['line_total_minor'], r['currency_code']),
            ),
          if (s == 'DRAFT')
            SettingsRow(
              'Change items',
              onTap: c.writable ? replaceLines : null,
            ),
        ],
      ),
      if ('${r['notes'] ?? ''}'.isNotEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          margin: const EdgeInsets.only(bottom: 24),
          decoration: st.box(),
          child: Text('${r['notes']}', style: st.t(15).copyWith(height: 1.5)),
        ),
      if (['ORDERED', 'PARTIALLY_RECEIVED'].contains(s)) ...[
        SettingsAction(
          'Record a delivery',
          onPressed: c.writable ? receive : null,
        ),
        const SizedBox(height: 12),
      ],
      for (final (i, action) in primary.indexed) ...[
        SettingsAction(
          actionLabel(action),
          secondary: i > 0 || ['ORDERED', 'PARTIALLY_RECEIVED'].contains(s),
          busy: c.busy && activeRoute == '$base/{purchaseOrderId}/$action',
          onPressed: c.allowed('POST', '$base/{purchaseOrderId}/$action')
              ? () => orderAction(action)
              : null,
        ),
        const SizedBox(height: 12),
      ],
      const SizedBox(height: 12),
      SettingsGroup(
        children: [
          if (s == 'DRAFT' && c.writable)
            SettingsRow('Edit details', onTap: () => edit()),
          SettingsRow('Approvals', onTap: () => open('approvals')),
        ],
      ),
      if (actions.any((a) => ['cancel', 'reject'].contains(a)))
        SettingsGroup(
          children: [
            for (final action in actions.where(
              (a) => ['cancel', 'reject'].contains(a),
            ))
              SettingsRow(
                actionLabel(action),
                subtitle: action == 'cancel' && received
                    ? 'Can’t cancel once something has arrived'
                    : null,
                danger: true,
                onTap:
                    c.allowed('POST', '$base/{purchaseOrderId}/$action') &&
                        !(action == 'cancel' && received)
                    ? () => orderAction(action)
                    : null,
              ),
          ],
        ),
    ];
  }

  List<Widget> receiptPage(JsonObject r) {
    final s = '${r['status']}';
    final actions = receiptActions[s] ?? const <String>[];
    final lines = c.collection(r['lines']);
    return [
      GrowTitle(
        'Delivery',
        subtitle: [
          if (r['invoice_reference'] != null)
            'Invoice ${r['invoice_reference']}',
          growWhen(r['received_at']),
        ].where((x) => x.isNotEmpty).join(' · '),
        trailing: tag(s, always: true),
      ),
      if (s == 'DRAFT')
        const GrowNotice(
          'Check what arrived against the order, then add it to stock.',
          tone: GrowTone.attention,
        ),
      if (r['invoice_total_minor'] != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: GrowStats([
            (money(r['invoice_total_minor']), 'Invoice total'),
            (growNumber(lines.length), lines.length == 1 ? 'Item' : 'Items'),
          ]),
        ),
      if (lines.isNotEmpty)
        SettingsGroup(
          title: 'What arrived',
          children: [
            for (final line in lines)
              SettingsRow(
                line['wrong_item'] == true
                    ? 'Wrong item'
                    : '${line['product_name_snapshot'] ?? line['purchase_unit_code'] ?? 'Item'}',
                subtitle: [
                  '${line['accepted_quantity'] ?? 0} accepted',
                  if (((line['damaged_quantity'] as num?) ?? 0) > 0)
                    '${line['damaged_quantity']} damaged',
                  if (((line['rejected_quantity'] as num?) ?? 0) > 0)
                    '${line['rejected_quantity']} rejected',
                  if (((line['short_quantity'] as num?) ?? 0) > 0)
                    '${line['short_quantity']} short',
                ].join(' · '),
                trailing: '${line['delivered_quantity'] ?? 0} came',
              ),
          ],
        ),
      for (final action in actions.where((a) => a != 'reverse')) ...[
        SettingsAction(
          action == 'inspection'
              ? (s == 'INSPECTED' ? 'Check again' : 'Check the delivery')
              : 'Add to stock',
          secondary: action == 'inspection' && s == 'INSPECTED',
          busy: c.busy && activeRoute == '$base/{receiptId}/$action',
          onPressed: c.writable ? () => receiptAction(action) : null,
        ),
        const SizedBox(height: 12),
      ],
      const SizedBox(height: 12),
      SettingsGroup(
        children: [
          SettingsRow(
            'Delivery papers',
            subtitle: 'Invoice and delivery note numbers',
            onTap: () => open('documents'),
          ),
        ],
      ),
      if (actions.contains('reverse'))
        SettingsGroup(
          children: [
            SettingsRow(
              'Reverse this delivery',
              subtitle: 'Takes it back out of stock',
              danger: true,
              onTap: c.writable ? () => receiptAction('reverse') : null,
            ),
          ],
        ),
    ];
  }

  List<Widget> discrepancyPage(JsonObject r) {
    final actions = discrepancyActions[r['status']] ?? const <String>[];
    return [
      GrowTitle(
        dashboardLabel(r['type']),
        subtitle: 'A problem with a delivery',
        trailing: tag(r['status'], always: true),
      ),
      GrowFacts([
        if (r['quantity'] != null) ('How many', '${r['quantity']}'),
        if (r['variance_minor'] != null)
          ('Price difference', money(r['variance_minor'])),
        if (r['notes'] != null) ('Notes', '${r['notes']}'),
        if (r['created_at'] != null) ('Found', growWhen(r['created_at'])),
      ]),
      for (final (i, action)
          in actions.where((a) => a != 'reject').indexed) ...[
        SettingsAction(
          actionLabel(action),
          secondary: i > 0,
          busy: c.busy && activeRoute == '$base/{discrepancyId}/$action',
          onPressed: c.writable ? () => discrepancyAction(action) : null,
        ),
        const SizedBox(height: 12),
      ],
      if (actions.contains('reject')) ...[
        const SizedBox(height: 12),
        SettingsGroup(
          children: [
            SettingsRow(
              'Reject',
              danger: true,
              onTap: c.writable ? () => discrepancyAction('reject') : null,
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> supplierPage(JsonObject r) => [
    GrowTitle(
      '${r['name']}',
      subtitle: '${r['legal_name'] ?? ''}'.isEmpty
          ? null
          : '${r['legal_name']}',
      trailing: tag(r['status']),
    ),
    GrowFacts([
      if (r['default_lead_time_hours'] != null)
        ('Usually delivers in', '${r['default_lead_time_hours']} hours'),
      ('Code', '${r['code'] ?? ''}'),
      if ('${r['notes'] ?? ''}'.isNotEmpty) ('Notes', '${r['notes']}'),
    ]),
    SettingsGroup(
      children: [
        SettingsRow(
          'What they sell',
          icon: Icons.inventory_2_outlined,
          onTap: () => open('products'),
        ),
        SettingsRow(
          'Contacts',
          icon: Icons.contact_phone_outlined,
          onTap: () => open('contacts'),
        ),
        SettingsRow(
          'Payment & delivery',
          icon: Icons.handshake_outlined,
          onTap: () => open('terms'),
        ),
        SettingsRow(
          'How they perform',
          icon: Icons.insights_rounded,
          onTap: () => open('performance'),
        ),
      ],
    ),
    if (c.writable && r['status'] != 'ARCHIVED') ...[
      SettingsAction('Edit details', secondary: true, onPressed: () => edit()),
      const SizedBox(height: 24),
      archiveRow(r, 'Archive supplier'),
    ],
  ];

  Widget archiveRow(JsonObject r, String label) => SettingsGroup(
    children: [
      SettingsRow(
        label,
        danger: true,
        onTap: c.writable
            ? () => command(
                'POST',
                '$base/{$idKey}/archive',
                {'expected_version': r['version']},
                title: '$label?',
                danger: true,
              )
            : null,
      ),
    ],
  );

  List<Widget> productPage(JsonObject r) => [
    GrowTitle(
      '${r['name'] ?? r['supplier_sku'] ?? 'Product'}',
      subtitle: r['supplier_sku'] == null
          ? null
          : 'Their code: ${r['supplier_sku']}',
      trailing: tag(r['status']),
    ),
    if (r['typical_cost_minor'] != null)
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats([
          (money(r['typical_cost_minor'], r['currency_code']), 'Usual price'),
          ('${r['purchase_unit_name'] ?? 'Unit'}', 'Sold by the'),
        ]),
      ),
    GrowFacts([
      if (r['inventory_units_per_purchase_unit'] != null &&
          r['conversion_mode'] == 'EXACT_INTEGER_MULTIPLE')
        (
          'Each one holds',
          '${r['inventory_units_per_purchase_unit']} stock units',
        ),
      ('Smallest order', '${r['minimum_order_quantity'] ?? 1}'),
      if ((r['purchase_multiple'] as num? ?? 1) > 1)
        ('Order in steps of', '${r['purchase_multiple']}'),
      if (r['lead_time_hours'] != null)
        ('Delivers in', '${r['lead_time_hours']} hours'),
    ]),
    if (c.writable && r['status'] != 'ARCHIVED') ...[
      SettingsAction('Edit details', secondary: true, onPressed: () => edit()),
      const SizedBox(height: 24),
      archiveRow(r, 'Archive product'),
    ],
  ];

  String pct(Object? bps) => bps is num
      ? '${(bps / 100).toStringAsFixed(bps % 100 == 0 ? 0 : 1)}%'
      : '';

  List<Widget> singletonPage(JsonObject? r) {
    final title = purchaseTitles[kind]!;
    if (r == null) {
      return [
        GrowTitle(title),
        GrowEmpty(
          icon: purchaseIcon(kind),
          title: 'Not set up yet',
          message: switch (kind) {
            'terms' => 'Add how and when you pay this supplier.',
            'receiving-policy' =>
              'Set what happens when a delivery doesn’t match the order.',
            _ => 'Nothing here yet.',
          },
          action: kind == 'performance' ? null : 'Set it up',
          onAction: c.writable && kind != 'performance' ? () => edit() : null,
        ),
      ];
    }
    String rate(String key) {
      final m = r[key];
      if (m is! Map) return '';
      return m['metric_status'] == 'OK' && m['value'] is num
          ? '${((m['value'] as num) * 100).toStringAsFixed(0)}%'
          : 'Not enough yet';
    }

    return [
      GrowTitle(
        title,
        subtitle: switch (kind) {
          'terms' => 'How and when you pay this supplier.',
          'receiving-policy' =>
            'What happens when a delivery doesn’t match the order.',
          'approval-policy' => 'Who must approve orders before they go out.',
          'performance' => 'Based on your past orders and deliveries.',
          _ => null,
        },
      ),
      if (kind == 'terms')
        GrowFacts([
          ('Pay within', '${r['payment_terms_days'] ?? 0} days'),
          ('Currency', '${r['currency_code'] ?? 'NGN'}'),
          if ('${r['delivery_terms'] ?? ''}'.isNotEmpty)
            ('Delivery', '${r['delivery_terms']}'),
        ]),
      if (kind == 'receiving-policy')
        GrowFacts([
          (
            'If they send too much',
            r['over_delivery_mode'] == 'ALLOW_WITH_TOLERANCE'
                ? 'Accept up to ${pct(r['over_delivery_tolerance_bps'])} extra'
                : 'Don’t accept extra',
          ),
          (
            'If the price changes',
            r['require_cost_variance_approval'] == true
                ? 'Needs approval above ${pct(r['cost_variance_approval_bps'])} or ${money(r['cost_variance_approval_minor'], 'NGN')}'
                : 'No approval needed',
          ),
        ]),
      if (kind == 'approval-policy') ...[
        if (r['rules_complete'] != true)
          const GrowNotice(
            'You can only see some rules. A business admin can change them.',
            tone: GrowTone.attention,
          ),
        GrowFacts([
          (
            'Approve your own orders',
            r['allow_self_approval'] == true ? 'Allowed' : 'Not allowed',
          ),
        ]),
        if (c.collection(r['rules']).isNotEmpty)
          SettingsGroup(
            title: 'Rules',
            children: [
              for (final rule in c.collection(r['rules']))
                SettingsRow(
                  rule['maximum_amount_minor'] == null
                      ? 'From ${money(rule['minimum_amount_minor'], 'NGN')}'
                      : '${money(rule['minimum_amount_minor'], 'NGN')} to ${money(rule['maximum_amount_minor'], 'NGN')}',
                  subtitle: [
                    growCount(rule['required_approval_count'] ?? 1, 'approval'),
                    if (rule['step_up_required'] == true) 'Code check needed',
                  ].join(' · '),
                ),
            ],
          ),
      ],
      if (kind == 'performance') ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: GrowStats([
            (rate('on_time_rate'), 'On time'),
            (rate('acceptance_rate'), 'Accepted'),
            (growNumber(r['open_discrepancies'] ?? 0), 'Open problems'),
          ]),
        ),
        GrowFacts([
          ('Orders', growNumber(r['total_purchase_orders'] ?? 0)),
          ('Still waiting', growNumber(r['orders_outstanding'] ?? 0)),
          ('Fully received', growNumber(r['orders_fully_received'] ?? 0)),
          ('Damaged', rate('damage_rate')),
          ('Short deliveries', rate('short_delivery_rate')),
          ('Price changes', rate('cost_variance_rate')),
        ]),
      ],
      if (c.writable && canEdit && kind != 'performance')
        SettingsAction('Change', secondary: true, onPressed: () => edit()),
    ];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, _) => GrowPage(
      onRefresh: () => c.load(status: filter),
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
              onAction: retry,
            ),
          if (c.blocked)
            const GrowNotice(
              'Close Buy supplies and open it again to finish your last change.',
            ),
          if (!c.stale) ...[
            if (singleton)
              ...singletonPage(c.record)
            else if (c.record != null)
              ...switch (kind) {
                'purchase-orders' => orderPage(c.record!),
                'goods-receipts' => receiptPage(c.record!),
                'supplier-discrepancies' => discrepancyPage(c.record!),
                'suppliers' => supplierPage(c.record!),
                'products' => productPage(c.record!),
                _ => [GrowTitle(purchaseTitle(c.record!))],
              }
            else
              ...listPage(),
          ],
        ],
      ],
    ),
  );
}

/// Maps inventory item ids to the merchant's ingredient and packaging names,
/// so pickers never show raw ids. Missing names are tolerated.
Future<Map<String, String>> _inventoryItemNamesFor(
  dynamic api,
  String branchId,
) async {
  final names = <String, String>{};
  for (final (kind, param) in [
    ('ingredients', 'ingredientId'),
    ('packaging-materials', 'packagingId'),
  ]) {
    try {
      final list = await api.request('GET', '/api/v1/vendor/$kind');
      final rows = list.data;
      if (rows is! List) continue;
      await Future.wait(
        rows.whereType<Map>().map((r) async {
          try {
            final cfg = await api.request(
              'GET',
              '/api/v1/vendor/$kind/{$param}/branches/{branchId}',
              pathParameters: {param: '${r['id']}', 'branchId': branchId},
            );
            final d = cfg.data;
            if (d is Map && d['inventory_item_id'] != null) {
              names['${d['inventory_item_id']}'] = '${r['name']}';
            }
          } catch (_) {}
        }),
      );
    } catch (_) {}
  }
  return names;
}
