import '../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'customer_journey.dart';

/// Fixed main-tab heading. Place above the scrollable content, inside SafeArea.
class CustomerTabHeader extends StatelessWidget {
  const CustomerTabHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.action,
    this.leading,
  });
  final String title, subtitle;
  final Widget? action, leading;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: customerColor(context, journeyPaper, role: CustomerColorRole.surface),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?leading,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: customerTextStyle(context, journeyTitle)),
                const SizedBox(height: 8),
                Text(subtitle, style: customerTextStyle(context, journeyBody)),
              ],
            ),
          ),
          if (action != null) ...[const SizedBox(width: 8), action!],
        ],
      ),
    ),
  );
}
