import 'package:flutter/material.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import 'purchasing_forms.dart';

String? validatePurchaseInspection(JsonObject body) {
  final delivered = body['delivered_quantity'] as int,
      accepted = body['accepted_quantity'] as int,
      damaged = body['damaged_quantity'] as int,
      rejected = body['rejected_quantity'] as int;
  if (delivered != accepted + damaged + rejected) {
    return 'Delivered must equal accepted, damaged and rejected quantities combined.';
  }
  if (body['wrong_item'] == true &&
      (accepted != 0 ||
          (body['wrong_item_reference'] as String).trim().isEmpty ||
          delivered <= 0 ||
          (body['purchase_unit_code'] as String).trim().isEmpty)) {
    return 'Wrong items need a reference and unit, and cannot have accepted stock.';
  }
  return null;
}

class PurchaseReceivingScreen extends StatefulWidget {
  const PurchaseReceivingScreen({
    super.key,
    required this.order,
    required this.receipt,
    required this.mock,
  });
  final JsonObject order, receipt;
  final bool mock;
  @override
  State<PurchaseReceivingScreen> createState() =>
      _PurchaseReceivingScreenState();
}

class _PurchaseReceivingScreenState extends State<PurchaseReceivingScreen> {
  late final poLines = (widget.order['lines'] as List).map(jsonObject).toList();
  late final lines = <JsonObject>[
    for (final line in (widget.receipt['lines'] as List? ?? []))
      {
        for (final key in [
          'purchase_order_line_id',
          'delivered_quantity',
          'accepted_quantity',
          'damaged_quantity',
          'rejected_quantity',
          'short_quantity',
          'wrong_item',
          'wrong_item_reference',
          'purchase_unit_code',
          'quality_issue',
          'quality_notes',
          'actual_unit_cost_minor',
          'lot_number',
          'batch_number',
          'manufactured_at',
          'best_before_at',
          'expires_at',
        ])
          if (line[key] != null) key: line[key],
      },
  ];
  Future<void> edit({String? poId, int? index, bool wrong = false}) async {
    final current = index == null ? null : lines[index];
    wrong = current?['wrong_item'] == true || wrong;
    final po = poLines
        .where((p) => p['id'] == (current?['purchase_order_line_id'] ?? poId))
        .firstOrNull;
    final remaining = po == null
        ? 0
        : (po['purchase_quantity'] as int) -
              (po['received_purchase_quantity'] as int);
    PurchaseField f(
      String key,
      String label, {
      String kind = 'text',
      bool required = false,
      Object? initial,
    }) => PurchaseField(
      key,
      label,
      kind: kind,
      required: required,
      initial: current?[key] ?? initial,
    );
    final body = await purchaseForm(
      context,
      wrong
          ? 'Wrong item'
          : '${po?['product_name_snapshot'] ?? po?['supplier_sku_snapshot'] ?? 'Item'}',
      [
        if (wrong) ...[
          f('wrong_item_reference', 'What arrived', required: true),
          f('purchase_unit_code', 'Unit', required: true),
        ],
        for (final key in [
          'delivered_quantity',
          'accepted_quantity',
          'damaged_quantity',
          'rejected_quantity',
          'short_quantity',
        ])
          f(
            key,
            switch (key) {
              'delivered_quantity' => 'How many came',
              'accepted_quantity' => 'How many you accept',
              'damaged_quantity' => 'Damaged',
              'rejected_quantity' => 'Rejected',
              _ => 'Missing',
            },
            kind: 'number',
            required: true,
            initial:
                widget.mock &&
                    ['delivered_quantity', 'accepted_quantity'].contains(key) &&
                    !wrong
                ? remaining
                : 0,
          ),
        f('quality_issue', 'Quality problem', kind: 'bool', initial: false),
        f('quality_notes', 'What was wrong', kind: 'notes'),
        f(
          'actual_unit_cost_minor',
          'Price each on the invoice',
          kind: 'money',
          initial: po?['unit_cost_minor'],
        ),
        f('lot_number', 'Lot number'),
        f('batch_number', 'Batch number'),
        f('manufactured_at', 'Made on', kind: 'date'),
        f('best_before_at', 'Best before', kind: 'date'),
        f('expires_at', 'Expiry date', kind: 'date'),
      ],
      validate: (body) {
        body['wrong_item'] = wrong;
        return validatePurchaseInspection(body);
      },
    );
    if (body == null || !mounted) return;
    body['wrong_item'] = wrong;
    if (!wrong) body['purchase_order_line_id'] = po!['id'];
    body.removeWhere((k, v) => v == null);
    setState(() {
      if (index == null) {
        lines.add(body);
      } else {
        lines[index] = body;
      }
    });
  }

  String name(Object? poLineId) {
    final po = poLines.where((p) => p['id'] == poLineId).firstOrNull;
    return '${po?['product_name_snapshot'] ?? po?['supplier_sku_snapshot'] ?? 'Item'}';
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final todo = poLines
        .where((p) => !lines.any((l) => l['purchase_order_line_id'] == p['id']))
        .toList();
    return GrowPage(
      bottom: SettingsAction(
        'Save check',
        onPressed: lines.isEmpty ? null : () => Navigator.pop(context, lines),
      ),
      children: [
        const GrowTitle(
          'Check the delivery',
          subtitle:
              'For each item, say how many came and how many you accept. Only accepted items go into stock.',
        ),
        if (todo.isNotEmpty)
          SettingsGroup(
            title: 'To check',
            children: [
              for (final po in todo)
                SettingsRow(
                  name(po['id']),
                  subtitle:
                      '${po['purchase_quantity']} ordered${(po['received_purchase_quantity'] as num? ?? 0) > 0 ? ' · ${po['received_purchase_quantity']} already received' : ''}',
                  onTap: () => edit(poId: po['id']),
                ),
            ],
          ),
        if (lines.isNotEmpty)
          SettingsGroup(
            title: 'Checked',
            children: [
              for (var i = 0; i < lines.length; i++)
                SettingsRow(
                  lines[i]['wrong_item'] == true
                      ? 'Wrong item: ${lines[i]['wrong_item_reference']}'
                      : name(lines[i]['purchase_order_line_id']),
                  subtitle: [
                    '${lines[i]['accepted_quantity'] ?? 0} accepted',
                    if ((lines[i]['damaged_quantity'] as num? ?? 0) > 0)
                      '${lines[i]['damaged_quantity']} damaged',
                    if ((lines[i]['rejected_quantity'] as num? ?? 0) > 0)
                      '${lines[i]['rejected_quantity']} rejected',
                    if ((lines[i]['short_quantity'] as num? ?? 0) > 0)
                      '${lines[i]['short_quantity']} short',
                  ].join(' · '),
                  trailingWidget: IconButton(
                    tooltip: 'Remove',
                    onPressed: () => setState(() => lines.removeAt(i)),
                    icon: Icon(Icons.close_rounded, color: st.muted),
                  ),
                  onTap: () => edit(index: i),
                ),
            ],
          ),
        SettingsGroup(
          children: [
            SettingsRow(
              'Something else arrived',
              subtitle: 'Record a wrong item',
              onTap: () => edit(wrong: true),
            ),
          ],
        ),
      ],
    );
  }
}
