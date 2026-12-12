import 'package:flutter/material.dart';
import '../../models/checkout.dart';

/// Ownership comes from the quoted plan, never from the selected speed.
class CheckoutDeliverySummary extends StatelessWidget {
  const CheckoutDeliverySummary({
    super.key,
    required this.missions,
    this.compact = false,
  });
  final List<PlanMission> missions;

  /// One quiet line (icon and who delivers) instead of the full card.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final vendor = missions.any((m) => m.isVendorDelivery);
    final platform = missions.any((m) => m.isPlatformDelivery);
    final known =
        missions.isNotEmpty &&
        missions.every((m) => m.isVendorDelivery || m.isPlatformDelivery);
    final title = !known
        ? 'Delivery provider not confirmed'
        : vendor && platform
        ? 'Delivered by shops and KarryGo'
        : vendor
        ? 'Delivered by the shop'
        : 'Delivered by KarryGo';
    final detail = !known
        ? 'Review the delivery details before paying.'
        : vendor && platform
        ? 'Some shops use their own delivery person. KarryGo riders handle the other deliveries.'
        : vendor
        ? 'The shop uses its own delivery person. Its delivery fee is included in your total.'
        : 'A KarryGo rider collects from the shop and delivers to your address. The quoted delivery fee is included in your total.';
    final scheme = Theme.of(context).colorScheme;
    if (compact) {
      return Row(
        children: [
          Icon(
            vendor && !platform
                ? Icons.storefront_outlined
                : Icons.delivery_dining_outlined,
            size: 18,
            color: scheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              !known
                  ? title
                  : vendor && !platform
                  ? "The shop's own rider brings it to you"
                  : vendor
                  ? 'Shop and KarryGo riders bring it to you'
                  : 'A KarryGo rider brings it to you',
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            vendor && !platform
                ? Icons.storefront_outlined
                : Icons.delivery_dining_outlined,
            color: scheme.primary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  detail,
                  style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
