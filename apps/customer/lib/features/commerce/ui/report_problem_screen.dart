import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../shared/design/customer_journey.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../models/orders.dart';
import '../state/commerce_order_controller.dart';
import 'widgets/commerce_widgets.dart';

/// Tell support what went wrong with one shop's part of an order.
class ReportProblemScreen extends StatefulWidget {
  const ReportProblemScreen({
    super.key,
    required this.orderController,
    required this.storeName,
  });

  final CommerceOrderController orderController;
  final String Function(VendorOrder vendorOrder) storeName;

  @override
  State<ReportProblemScreen> createState() => _ReportProblemScreenState();
}

class _ReportProblemScreenState extends State<ReportProblemScreen> {
  late VendorOrder? _vendorOrder =
      widget.orderController.order?.vendorOrders.firstOrNull;
  SupportCategory? _category;
  final Set<String> _lines = {};
  final _description = TextEditingController();

  bool get _valid =>
      _vendorOrder != null &&
      _category != null &&
      _description.text.trim().length >= 10;

  Future<void> _submit() async {
    final sent = await widget.orderController.reportProblem(
      vendorOrder: _vendorOrder!,
      category: _category!,
      description: _description.text.trim(),
      lineIds: _lines.toList(),
    );
    if (!mounted) return;
    await showJourneyResponse(
      context,
      title: sent ? 'Report sent' : 'Could not send report',
      message: sent
          ? 'Your report has been submitted. You can follow updates in this order.'
          : widget.orderController.error ?? 'Please try again.',
      error: !sent,
    );
    if (sent && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.orderController;
    final vendorOrders =
        controller.order?.vendorOrders ?? const <VendorOrder>[];
    return AnimatedBuilder(
      animation: Listenable.merge([controller, _description]),
      builder: (context, _) => Scaffold(
        backgroundColor: customerColor(
          context,
          CustomerFigmaColors.surface,
          role: CustomerColorRole.surface,
        ),
        appBar: commerceAppBar(context, 'Report a problem'),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (vendorOrders.length > 1) ...[
              const CommerceSectionTitle('Which shop?'),
              ChoiceList<VendorOrder>(
                options: vendorOrders,
                selected: _vendorOrder,
                onChanged: (vendorOrder) => setState(() {
                  _vendorOrder = vendorOrder;
                  _lines.clear();
                }),
                title: widget.storeName,
              ),
            ],
            const CommerceSectionTitle('What went wrong?'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final category in SupportCategory.values)
                  ChoiceChip(
                    label: Text(category.label),
                    selected: _category == category,
                    onSelected: (_) => setState(() => _category = category),
                  ),
              ],
            ),
            if ((_vendorOrder?.lines.length ?? 0) > 0) ...[
              const CommerceSectionTitle('Which items? (optional)'),
              for (final line in _vendorOrder!.lines)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _lines.contains(line.id),
                  onChanged: (selected) => setState(() {
                    if (selected == true) {
                      _lines.add(line.id);
                    } else {
                      _lines.remove(line.id);
                    }
                  }),
                  title: Text('${line.quantity} × ${line.name}'),
                ),
            ],
            const CommerceSectionTitle('Tell us more'),
            TextField(
              controller: _description,
              maxLines: 5,
              maxLength: 1000,
              decoration: InputDecoration(
                hintText: 'Describe what happened (at least 10 characters)',
                filled: true,
                fillColor: customerColor(
                  context,
                  Colors.white,
                  role: CustomerColorRole.surface,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            if (controller.error != null) InlineError(controller.error!),
            const SizedBox(height: 16),
            FigmaPrimaryButton(
              label: 'Send report',
              isLoading: controller.acting,
              onPressed: _valid && !controller.acting ? _submit : null,
            ),
          ],
        ),
      ),
    );
  }
}
