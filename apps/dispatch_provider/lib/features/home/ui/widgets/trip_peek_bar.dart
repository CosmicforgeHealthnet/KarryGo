import 'package:flutter/material.dart';
import '../../../../core/theme/theme_extensions.dart';

class TripPeekBar extends StatelessWidget {
  const TripPeekBar({
    super.key,
    required this.title,
    required this.statusText,
    required this.onExpand,
    this.accentColor,
    this.stage = 1,
  });
  final String title, statusText;
  final VoidCallback onExpand;
  final Color? accentColor;
  final int stage;
  @override
  Widget build(BuildContext context) {
    final c = context.palette;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .05),
            blurRadius: 22,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.brandTeal600.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  stage == 3
                      ? Icons.near_me_outlined
                      : Icons.inventory_2_outlined,
                  color: c.brandTeal600,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      stage == 3
                          ? 'DELIVERY'
                          : stage == 2
                          ? 'AT PICKUP'
                          : 'PICKUP',
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 1.2,
                        color: c.brandTeal600,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: c.text,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (statusText.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              statusText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, height: 1.4, color: c.textMuted),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              for (var i = 1; i <= 3; i++) ...[
                if (i > 1) const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= stage ? c.brandTeal600 : c.divider,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onExpand,
            style: FilledButton.styleFrom(
              backgroundColor: c.brandTeal600,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: Icon(
              stage == 3
                  ? Icons.navigation_outlined
                  : Icons.arrow_forward_rounded,
              size: 18,
            ),
            label: Text(
              stage == 3
                  ? 'Open delivery'
                  : stage == 2
                  ? 'Verify pickup'
                  : 'Open pickup',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}
