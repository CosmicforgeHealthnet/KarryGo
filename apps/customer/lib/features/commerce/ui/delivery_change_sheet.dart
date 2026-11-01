import 'package:flutter/material.dart';

import '../../../shared/design/customer_colors.dart';
import '../../../shared/design/customer_icons.dart';
import '../../../shared/design/customer_journey.dart';
import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../auth/models/customer_auth_models.dart';
import '../models/checkout.dart';
import '../models/orders.dart';
import '../state/commerce_order_controller.dart';
import 'widgets/commerce_widgets.dart';

/// Lets the customer pick a new address and/or delivery speed for an order
/// that has not been picked up, then prices the change.
Future<void> showDeliveryChangeSheet(
  BuildContext context, {
  required CommerceOrderController order,
  required Future<List<SavedLocation>> Function() savedLocations,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: customerColor(
    context,
    Colors.white,
    role: CustomerColorRole.surface,
  ),
  builder: (_) =>
      _DeliveryChangeSheet(order: order, savedLocations: savedLocations),
);

class _DeliveryChangeSheet extends StatefulWidget {
  const _DeliveryChangeSheet({
    required this.order,
    required this.savedLocations,
  });

  final CommerceOrderController order;
  final Future<List<SavedLocation>> Function() savedLocations;

  @override
  State<_DeliveryChangeSheet> createState() => _DeliveryChangeSheetState();
}

class _DeliveryChangeSheetState extends State<_DeliveryChangeSheet> {
  late final Future<List<SavedLocation>> _locations = widget.savedLocations();
  String? _locationId;
  var _speed = DeliverySpeed.balanced;

  Future<void> _price() async {
    final ok = await widget.order.requestDeliveryChange(
      savedLocationId: _locationId,
      speed: _speed,
    );
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.order.order?.addressRef;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: AnimatedBuilder(
          animation: widget.order,
          builder: (context, _) => SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Change delivery',
                  style: customerTextStyle(context, journeyTitle),
                ),
                const SizedBox(height: 6),
                Text(
                  'We will show the new price before anything changes.',
                  style: customerTextStyle(context, journeyBody),
                ),
                const CommerceSectionTitle('Deliver to'),
                FutureBuilder<List<SavedLocation>>(
                  future: _locations,
                  builder: (context, snapshot) {
                    final saved = snapshot.data ?? const <SavedLocation>[];
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator();
                    }
                    return ChoiceList<String?>(
                      options: [null, ...saved.map((l) => l.id)],
                      selected: _locationId,
                      onChanged: (id) => setState(() => _locationId = id),
                      title: (id) {
                        if (id == null) return 'Keep the current address';
                        final l = saved.firstWhere((l) => l.id == id);
                        return l.title.isNotEmpty ? l.title : l.address;
                      },
                      subtitle: (id) => id == null
                          ? (widget.order.order?.address ?? '')
                          : saved.firstWhere((l) => l.id == id).address,
                      trailing: (id) => id != null && id == current
                          ? const CustomerIcon(CustomerSymbol.pin, size: 18)
                          : null,
                    );
                  },
                ),
                const CommerceSectionTitle('Delivery speed'),
                ChoiceList<DeliverySpeed>(
                  options: DeliverySpeed.values,
                  selected: _speed,
                  onChanged: (speed) => setState(() => _speed = speed),
                  title: (speed) => speed.label,
                  subtitle: (speed) => speed.detail,
                ),
                if (widget.order.error != null)
                  InlineError(widget.order.error!),
                const SizedBox(height: 12),
                FigmaPrimaryButton(
                  label: 'See new price',
                  isLoading: widget.order.changing,
                  onPressed: widget.order.changing ? null : _price,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Old versus new total for a pending change, with approve / reject.
class CommercialChangeCard extends StatelessWidget {
  const CommercialChangeCard({
    super.key,
    required this.change,
    required this.busy,
    required this.onDecide,
    this.title = 'Approve the new price',
  });

  final CommercialChange change;
  final bool busy;
  final ValueChanged<bool> onDecide;
  final String title;

  @override
  Widget build(BuildContext context) {
    final delta = change.deltaMinor;
    final deltaText = delta == 0
        ? 'No change in price'
        : delta > 0
        ? 'You pay ${money(delta)} more from your wallet'
        : 'We refund ${money(-delta)} to your wallet';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: CommerceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (change.replacementAddress.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                change.replacementAddress,
                style: customerTextStyle(context, journeyBody),
              ),
            ],
            const SizedBox(height: 10),
            _line('Current total', money(change.originalTotalMinor)),
            _line('New total', money(change.replacementTotalMinor), bold: true),
            const SizedBox(height: 6),
            StatusPill(
              deltaText,
              tone: delta > 0 ? PillTone.warning : PillTone.good,
            ),
            if (change.replacementExpiresAt != null) ...[
              const SizedBox(height: 6),
              Text(
                'Price held until '
                '${TimeOfDay.fromDateTime(change.replacementExpiresAt!).format(context)}.',
                style: customerTextStyle(
                  context,
                  journeyBody,
                ).copyWith(fontSize: 12),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FigmaSecondaryButton(
                    label: 'Keep current',
                    onPressed: () {
                      if (!busy) onDecide(false);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FigmaPrimaryButton(
                    label: 'Approve',
                    isLoading: busy,
                    onPressed: busy ? null : () => onDecide(true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _line(String label, String value, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(
          value,
          style: TextStyle(fontWeight: bold ? FontWeight.w700 : null),
        ),
      ],
    ),
  );
}
