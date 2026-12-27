import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/purchasing_workspace_controller.dart';
import 'purchasing_forms.dart';

class PurchaseLinesScreen extends StatefulWidget {
  const PurchaseLinesScreen({
    super.key,
    required this.runtime,
    required this.branchId,
    required this.supplierId,
    required this.currency,
    this.existing = const [],
  });
  final VendorRuntime runtime;
  final String branchId, supplierId, currency;
  final List<JsonObject> existing;
  @override
  State<PurchaseLinesScreen> createState() => _PurchaseLinesScreenState();
}

class _PurchaseLinesScreenState extends State<PurchaseLinesScreen> {
  List<JsonObject> products = [], lines = [];
  Map<String, String> itemNames = {};
  bool loading = true;

  /// A merchant-facing label: stock item name and purchase unit.
  String productLabel(JsonObject? p) {
    if (p == null) return 'Unavailable product';
    final sku = '${p['supplier_sku'] ?? ''}'.trim();
    final name =
        itemNames['${p['inventory_item_id']}'] ??
        (sku.isNotEmpty ? sku : 'Supplier product');
    final unit = '${p['purchase_unit_name'] ?? ''}'.trim();
    return unit.isEmpty ? name : '$name ($unit)';
  }

  String? error;
  @override
  void initState() {
    super.initState();
    lines = [
      for (final r in widget.existing)
        {
          'supplier_product_id': r['supplier_product_id'],
          'purchase_quantity': r['purchase_quantity'],
          'unit_cost_minor': r['unit_cost_minor'],
        },
    ];
    unawaited(load());
  }

  Future<void> load() async {
    try {
      final all = <JsonObject>[];
      for (var offset = 0; ; offset += 200) {
        final response = await widget.runtime.backend.purchasingApi.request(
          'GET',
          '$purchasingBase/suppliers/{supplierId}/products',
          pathParameters: {'supplierId': widget.supplierId},
          query: {
            'branch_id': widget.branchId,
            'limit': '200',
            'offset': '$offset',
          },
        );
        final rows = response.list.map(jsonObject).toList();
        if (rows.any(
          (r) =>
              r['supplier_id'] != widget.supplierId ||
              r['branch_id'] != widget.branchId ||
              r['business_id'] != widget.runtime.backend.scope.vendorId,
        )) {
          throw const FormatException('Out-of-scope products');
        }
        all.addAll(rows);
        if (rows.length < 200) break;
      }
      final names = <String, String>{};
      try {
        final balances = await widget.runtime.backend.inventoryApi.request(
          'GET',
          '/api/v1/vendor/inventory/branches/{branchId}/balances',
          pathParameters: {'branchId': widget.branchId},
          query: {'limit': '500'},
        );
        for (final b in jsonObject(balances.data)['items'] as List? ?? []) {
          final row = jsonObject(b);
          if ('${row['name'] ?? ''}'.isNotEmpty) {
            names['${row['inventory_item_id']}'] = '${row['name']}';
          }
        }
      } catch (_) {
        // Names are a convenience; the SKU is shown instead.
      }
      if (mounted) {
        itemNames = names;
        setState(
          () => products = all
              .where(
                (p) =>
                    p['status'] == 'ACTIVE' &&
                    p['currency_code'] == widget.currency,
              )
              .toList(),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'load');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> edit([int? index]) async {
    final current = index == null ? null : lines[index];
    final available = products
        .where(
          (p) => !lines.any(
            (l) => l['supplier_product_id'] == p['id'] && l != current,
          ),
        )
        .toList();
    final result = await purchaseForm(
      context,
      index == null ? 'Add an item' : 'Edit item',
      [
        PurchaseField(
          'supplier_product_id',
          'Item',
          kind: 'select',
          required: true,
          options: {for (final p in available) '${p['id']}': productLabel(p)},
          initial:
              current?['supplier_product_id'] ??
              (widget.runtime.mode == VendorDataMode.mock
                  ? (available.firstOrNull?['id'])
                  : null),
        ),
        PurchaseField(
          'purchase_quantity',
          'How many',
          kind: 'number',
          required: true,
          min: 1,
          initial: current?['purchase_quantity'] ?? 1,
        ),
        PurchaseField(
          'unit_cost_minor',
          'Price each',
          kind: 'money',
          initial: current?['unit_cost_minor'],
          hint: 'Leave empty to use the usual price.',
        ),
      ],
      submitLabel: index == null ? 'Add' : 'Save',
      validate: (body) {
        final product = products
            .where((p) => p['id'] == body['supplier_product_id'])
            .firstOrNull;
        if (product == null) return 'Choose an available product.';
        final q = body['purchase_quantity'] as int;
        final multiple = product['purchase_multiple'] as int;
        if (q < (product['minimum_order_quantity'] as int) ||
            multiple < 1 ||
            q % multiple != 0) {
          return 'Order at least ${product['minimum_order_quantity']}, in steps of ${product['purchase_multiple']}.';
        }
        if (body['unit_cost_minor'] == null &&
            product['typical_cost_minor'] == null) {
          return 'Enter the price; this item has no usual price.';
        }
        return null;
      },
    );
    if (result != null && mounted) {
      setState(() {
        result.removeWhere((k, v) => v == null);
        if (index == null) {
          lines.add(result);
        } else {
          lines[index] = result;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final ready =
        !loading &&
        error == null &&
        lines.isNotEmpty &&
        !lines.any(
          (l) => !products.any((p) => p['id'] == l['supplier_product_id']),
        );
    var total = 0;
    var known = true;
    for (final l in lines) {
      final p = products
          .where((p) => p['id'] == l['supplier_product_id'])
          .firstOrNull;
      final cost = l['unit_cost_minor'] ?? p?['typical_cost_minor'];
      if (cost is int) {
        total += cost * (l['purchase_quantity'] as int);
      } else {
        known = false;
      }
    }
    return GrowPage(
      bottom: SettingsAction(
        lines.isEmpty
            ? 'Add items first'
            : 'Continue with ${growCount(lines.length, 'item')}',
        onPressed: ready ? () => Navigator.pop(context, lines) : null,
      ),
      children: [
        const GrowTitle(
          'What are you ordering?',
          subtitle: 'Pick what to buy from this supplier and how many.',
        ),
        if (loading)
          const PremiumSkeleton()
        else ...[
          if (error != null)
            GrowNotice(
              'Couldn’t load what this supplier sells.',
              tone: GrowTone.danger,
            ),
          if (products.isEmpty && error == null)
            const GrowEmpty(
              icon: Icons.inventory_2_outlined,
              title: 'Nothing to order yet',
              message:
                  'Open the supplier and add what they sell to this branch first.',
            )
          else if (products.isNotEmpty) ...[
            if (lines.isEmpty)
              GrowEmpty(
                icon: Icons.shopping_cart_outlined,
                title: 'No items yet',
                message: 'Add the first thing you want to order.',
                action: 'Add an item',
                onAction: () => edit(),
              )
            else ...[
              SettingsGroup(
                children: [
                  for (var i = 0; i < lines.length; i++)
                    SettingsRow(
                      productLabel(
                        products
                            .where(
                              (p) => p['id'] == lines[i]['supplier_product_id'],
                            )
                            .firstOrNull,
                      ),
                      subtitle: [
                        '× ${lines[i]['purchase_quantity']}',
                        if (lines[i]['unit_cost_minor'] != null)
                          '${growMoney(lines[i]['unit_cost_minor'], widget.currency)} each'
                        else
                          'Usual price',
                      ].join(' · '),
                      trailingWidget: IconButton(
                        tooltip: 'Remove',
                        onPressed: () => setState(() => lines.removeAt(i)),
                        icon: Icon(Icons.close_rounded, color: st.muted),
                      ),
                      onTap: () => edit(i),
                    ),
                ],
              ),
              if (known)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 16),
                  child: Text(
                    'About ${growMoney(total, widget.currency)} in total',
                    style: st.t(15, w: FontWeight.w600),
                  ),
                ),
              SettingsAction(
                'Add an item',
                secondary: true,
                onPressed: () => edit(),
              ),
            ],
          ],
        ],
      ],
    );
  }
}
