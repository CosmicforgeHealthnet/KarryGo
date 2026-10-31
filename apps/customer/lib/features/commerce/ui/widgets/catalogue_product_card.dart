import 'package:flutter/material.dart';
import '../../../../shared/design/customer_icons.dart';
import '../food/food_design.dart';

class CatalogueProductCard extends StatelessWidget {
  const CatalogueProductCard({
    super.key,
    required this.title,
    required this.description,
    required this.price,
    required this.onTap,
    this.food = false,
    this.enabled = true,
    this.images = const [],
    this.status,
  });
  final String title, description, price;
  final VoidCallback onTap;
  final bool food, enabled;
  final List<String> images;
  final String? status;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: enabled ? onTap : null,
    borderRadius: BorderRadius.circular(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          children: [
            FoodPhoto(
              refs: images,
              height: 145,
              fallbackSymbol: food ? CustomerSymbol.food : CustomerSymbol.shop,
              label: title,
              radius: 18,
            ),
            if (status != null || !enabled)
              Positioned(
                left: 8,
                top: 8,
                right: 8,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      status ?? 'Out of stock',
                      style: TextStyle(
                        fontSize: 11,
                        color: enabled
                            ? Theme.of(context).colorScheme.onSurface
                            : Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ),
        ),
        if (description.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const Spacer(),
        Row(
          children: [
            Expanded(
              child: Text(
                price,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            IconButton(
              tooltip: enabled ? 'Choose $title' : 'Unavailable',
              onPressed: enabled ? onTap : null,
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.surface,
                side: BorderSide(color: Theme.of(context).dividerColor),
              ),
              icon: const CustomerIcon(CustomerSymbol.plus, size: 20),
            ),
          ],
        ),
      ],
    ),
  );
}
