import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../../shared/design/customer_journey.dart';

class WalletStepHeader extends StatelessWidget {
  const WalletStepHeader({
    super.key,
    required this.step,
    required this.title,
    required this.message,
    required this.symbol,
  });
  final int step;
  final String title, message;
  final CustomerSymbol symbol;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: customerColor(
                context,
                const Color(0xFFE8F2EC),
                role: CustomerColorRole.surface,
              ),
              borderRadius: BorderRadius.circular(17),
            ),
            child: CustomerIcon(symbol, size: 27),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Step $step of 3',
                  style: TextStyle(
                    fontSize: 13,
                    color: customerColor(
                      context,
                      journeyMuted,
                      role: CustomerColorRole.foreground,
                    ),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: List.generate(
                    3,
                    (i) => Expanded(
                      child: Container(
                        height: 3,
                        margin: const EdgeInsets.only(right: 5),
                        decoration: BoxDecoration(
                          color: customerColor(
                            context,
                            i < step ? journeyTeal : const Color(0xFFDCE6DF),
                            role: CustomerColorRole.surface,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 24),
      Text(
        title,
        style: customerTextStyle(context, journeyTitle).copyWith(fontSize: 28),
      ),
      const SizedBox(height: 10),
      Text(message, style: customerTextStyle(context, journeyBody)),
      const SizedBox(height: 26),
    ],
  );
}
