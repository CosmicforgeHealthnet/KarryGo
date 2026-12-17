import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../models/storefront.dart';
import '../../state/commerce_controller.dart';
import '../widgets/commerce_widgets.dart';
import 'food_design.dart';

class FoodDiscoveryView extends StatefulWidget {
  const FoodDiscoveryView({
    super.key,
    required this.controller,
    required this.scroll,
    required this.onLocation,
    required this.onSearch,
    required this.onStore,
  });
  final CommerceController controller;
  final ScrollController scroll;
  final VoidCallback onLocation, onSearch;
  final ValueChanged<Storefront> onStore;
  @override
  State<FoodDiscoveryView> createState() => _FoodDiscoveryViewState();
}

class _FoodDiscoveryViewState extends State<FoodDiscoveryView> {
  bool _openOnly = false;
  @override
  Widget build(BuildContext context) {
    final list = widget.controller.storefronts(CommerceDomain.food);
    final stores = list.storefronts
        .where((s) => !_openOnly || s.canOrder)
        .toList();
    return RefreshIndicator(
      onRefresh: () => widget.controller.loadStorefronts(CommerceDomain.food),
      child: ListView(
        controller: widget.scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Material(
            color: customerColor(
              context,
              Colors.white,
              role: CustomerColorRole.surface,
            ),
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              onTap: widget.onLocation,
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    CustomerIcon(
                      CustomerSymbol.pin,
                      color: customerColor(
                        context,
                        foodGreen,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'DELIVER TO',
                            style: customerTextStyle(context, journeyBody)
                                .copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.4,
                                ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            widget.controller.location?.label ??
                                'Choose your address',
                            style: customerTextStyle(context, journeyBody)
                                .copyWith(
                                  color: customerColor(
                                    context,
                                    journeyInk,
                                    role: CustomerColorRole.foreground,
                                  ),
                                  fontWeight: FontWeight.w700,
                                ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const CustomerIcon(CustomerSymbol.arrow, size: 20),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Material(
            color: customerColor(
              context,
              Colors.white,
              role: CustomerColorRole.surface,
            ),
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              onTap: widget.onSearch,
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: customerColor(
                      context,
                      const Color(0xFFD9E3D8),
                      role: CustomerColorRole.border,
                    ),
                  ),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    CustomerIcon(
                      CustomerSymbol.search,
                      color: customerColor(
                        context,
                        foodGreen,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                    SizedBox(width: 13),
                    Expanded(
                      child: Text(
                        'Search meals or restaurants',
                        style: customerTextStyle(context, journeyBody),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 26),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Restaurants near you',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    color: customerColor(
                      context,
                      journeyInk,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              ),
              if (list.storefronts.isNotEmpty)
                Text(
                  "${stores.length} ${stores.length == 1 ? 'store' : 'stores'}",
                  style: customerTextStyle(
                    context,
                    journeyBody,
                  ).copyWith(fontSize: 13),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              ChoiceChip(
                selectedColor: customerColor(
                  context,
                  const Color(0xFFE4F1E8),
                  role: CustomerColorRole.surface,
                ),
                checkmarkColor: customerColor(
                  context,
                  foodGreen,
                  role: CustomerColorRole.surface,
                ),
                labelStyle: TextStyle(
                  color: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                label: const Text('All restaurants'),
                selected: !_openOnly,
                onSelected: (_) => setState(() => _openOnly = false),
              ),
              ChoiceChip(
                selectedColor: customerColor(
                  context,
                  const Color(0xFFE4F1E8),
                  role: CustomerColorRole.surface,
                ),
                checkmarkColor: customerColor(
                  context,
                  foodGreen,
                  role: CustomerColorRole.surface,
                ),
                labelStyle: TextStyle(
                  color: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                label: const Text('Taking orders'),
                selected: _openOnly,
                onSelected: (_) => setState(() => _openOnly = true),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (widget.controller.location == null)
            FoodMessage(
              title: 'Where should we bring your food?',
              body: 'Choose an address to see nearby restaurants.',
              actionLabel: 'Choose address',
              onAction: widget.onLocation,
            )
          else if (list.loading && list.storefronts.isEmpty)
            const Padding(
              padding: EdgeInsets.all(40),
              child: CommerceMessage.loading(),
            )
          else if (list.error != null && list.storefronts.isEmpty)
            FoodMessage(
              title: 'The restaurants could not load',
              error: true,
              body: list.error,
              actionLabel: 'Try again',
              onAction: () =>
                  widget.controller.loadStorefronts(CommerceDomain.food),
            )
          else if (stores.isEmpty)
            FoodMessage(
              title: _openOnly
                  ? 'No restaurants are taking orders here right now'
                  : 'No restaurants found for this address',
              body: _openOnly
                  ? 'You can still browse the other menus.'
                  : 'Try another delivery address.',
              actionLabel: _openOnly
                  ? 'Show all restaurants'
                  : 'Change address',
              onAction: _openOnly
                  ? () => setState(() => _openOnly = false)
                  : widget.onLocation,
            )
          else ...[
            for (final store in stores)
              FoodRestaurantCard(
                store: store,
                onTap: () => widget.onStore(store),
              ),
            if (list.error != null)
              JourneyNotice(list.error!, tone: JourneyTone.warning),
          ],
          if (list.loadingMore)
            const Padding(
              padding: EdgeInsets.all(20),
              child: CommerceMessage.loading(),
            ),
        ],
      ),
    );
  }
}
