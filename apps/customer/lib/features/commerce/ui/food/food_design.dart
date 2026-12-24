import '../../data/commerce_media.dart';
import '../store_rating.dart';
import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../models/storefront.dart';
import '../../models/catalogue.dart';
import '../widgets/commerce_widgets.dart';

const foodPaper = Color(0xFFFAFAF6), foodGreen = Color(0xFF236464);

class FoodSymbol extends StatelessWidget {
  const FoodSymbol(this.kind, {super.key, this.size = 25, this.color});
  final String kind;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final ink =
        '#${(color ?? customerColor(context, foodGreen, role: CustomerColorRole.foreground)).toARGB32().toRadixString(16).substring(2)}';
    final path = switch (kind) {
      'time' => '<circle cx="12" cy="12" r="9"/><path d="M12 6v6l4 2"/>',
      'receipt' =>
        '<path d="M5 3v18l3-2 4 2 4-2 3 2V3l-3 2-4-2-4 2Z"/><path d="M9 9h6m-6 4h6m-6 4h3"/>',
      'restaurant' =>
        '<path d="M4 3v7m3-7v7m3-7v7M4 7h6M7 10v11M18 3c-4 4-4 9 0 9h2V3Zm2 9v9"/>',
      'allergy' =>
        '<path d="M12 3C6 7 3 10 3 15a9 9 0 0 0 18 0c0-5-3-8-9-12Z"/><path d="M12 9v6m0 3h.01"/>',
      'leaf' =>
        '<path d="M20 3C5 1 1 9 5 16c7 6 17 1 15-13ZM4 21 16 9m-5 5v-5m0 5h5"/>',
      'plate' =>
        '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="6"/><path d="m9 12 2 2 4-4"/>',
      _ => '<path d="M4 12a8 8 0 1 1 16 0H4Zm-1 4h18M12 2v2M5 20h14"/>',
    };
    return ExcludeSemantics(
      child: SvgPicture.string(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g fill="none" stroke="$ink" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round">$path</g></svg>',
        width: size,
        height: size,
      ),
    );
  }
}

class FoodPhoto extends StatelessWidget {
  const FoodPhoto({
    super.key,
    required this.refs,
    this.height = 180,
    this.label = 'Meal',
    this.radius = 20,
    this.fallbackSymbol = CustomerSymbol.food,
  });
  final List<String> refs;
  final double height, radius;
  final String label;
  final CustomerSymbol fallbackSymbol;
  @override
  Widget build(BuildContext context) {
    final ref = refs
        .where(
          (r) =>
              r.startsWith('assets/food/') ||
              r.startsWith('assets/home/') ||
              CommerceMedia.isLoadable(r),
        )
        .firstOrNull;
    final fallback = Container(
      color: customerColor(
        context,
        const Color(0xFFEEF1E8),
        role: CustomerColorRole.surface,
      ),
      alignment: Alignment.center,
      child: CustomerIcon(
        fallbackSymbol,
        size: 44,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: ref == null
            ? fallback
            : ref.startsWith('assets/')
            ? _assetPhoto(ref, fallback)
            : CommerceMedia.image(
                ref,
                fallback: fallback,
                semanticLabel: label,
              ),
      ),
    );
  }

  Widget _assetPhoto(String ref, Widget fallback) {
    final parts = ref.split('#');
    final alignment = switch (parts.last) {
      'chicken' || 'bread' => Alignment.topRight,
      'water' || 'drink' => Alignment.bottomLeft,
      'juice' || 'eggs' => Alignment.bottomRight,
      _ => Alignment.topLeft,
    };
    return Image.asset(
      parts.first,
      fit: BoxFit.cover,
      semanticLabel: label,
      errorBuilder: (_, _, _) => fallback,
      frameBuilder: (context, child, frame, sync) {
        if (frame == null && !sync) return fallback;
        if (parts.length == 1) return child;
        return ClipRect(
          child: LayoutBuilder(
            builder: (context, box) {
              final side = box.maxWidth > box.maxHeight
                  ? box.maxWidth
                  : box.maxHeight;
              return OverflowBox(
                maxWidth: side * 2,
                maxHeight: side * 2,
                alignment: alignment,
                child: SizedBox.square(dimension: side * 2, child: child),
              );
            },
          ),
        );
      },
    );
  }
}

class FoodRestaurantCard extends StatelessWidget {
  const FoodRestaurantCard({
    super.key,
    required this.store,
    required this.onTap,
    this.food = true,
  });
  final bool food;
  final Storefront store;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 26),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              FoodPhoto(
                refs: store.mediaRefs,
                label: store.displayName,
                fallbackSymbol: food
                    ? CustomerSymbol.food
                    : CustomerSymbol.shop,
                height: 184,
                radius: 18,
              ),
              Positioned(
                left: 12,
                bottom: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Text(
                    store.canOrder
                        ? 'Open now'
                        : store.isOpen
                        ? 'Orders paused'
                        : 'Closed now',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(
                child: Text(
                  store.displayName,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (store.verifiedBrand)
                CustomerIcon(
                  CustomerSymbol.shield,
                  size: 19,
                  color: Theme.of(context).colorScheme.primary,
                ),
              const SizedBox(width: 8),
              StoreRatingBadge(branchId: store.branchId),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            [
              if (store.description.isNotEmpty) store.description,
              store.distanceLabel,
            ].where((v) => v.isNotEmpty).join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}

class FoodMealCard extends StatelessWidget {
  const FoodMealCard({
    super.key,
    required this.item,
    required this.enabled,
    required this.onTap,
  });
  final FoodItem item;
  final bool enabled;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: enabled ? onTap : null,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
                if (item.description.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Text(
                    item.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.45,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  item.priceMinor == null
                      ? 'Choose a size'
                      : money(item.priceMinor!),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (!enabled)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Unavailable',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          SizedBox(
            width: 116,
            child: Column(
              children: [
                FoodPhoto(
                  refs: item.mediaRefs,
                  height: 108,
                  radius: 16,
                  label: item.name,
                ),
                Transform.translate(
                  offset: const Offset(0, -14),
                  child: SizedBox(
                    height: 34,
                    child: OutlinedButton(
                      onPressed: enabled ? onTap : null,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.surface,
                        foregroundColor: Theme.of(
                          context,
                        ).colorScheme.onSurface,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        side: BorderSide(color: Theme.of(context).dividerColor),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              'Choose',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          SizedBox(width: 6),
                          CustomerIcon(CustomerSymbol.plus, size: 14),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class FoodOption extends StatelessWidget {
  const FoodOption({
    super.key,
    required this.title,
    required this.price,
    required this.selected,
    required this.onTap,
    this.radio = false,
    this.enabled = true,
  });
  final String title, price;
  final bool selected, radio, enabled;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 9),
    child: Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: customerColor(
          context,
          selected ? const Color(0xFFEEF6F6) : Colors.white,
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(17),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(17),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              border: Border.all(
                color: customerColor(
                  context,
                  selected ? const Color(0xFF8AB6B6) : const Color(0xFFE0E9E9),
                  role: CustomerColorRole.border,
                ),
              ),
              borderRadius: BorderRadius.circular(17),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: customerTextStyle(context, journeyBody).copyWith(
                      color: customerColor(
                        context,
                        journeyInk,
                        role: CustomerColorRole.foreground,
                      ),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    price,
                    style: customerTextStyle(context, journeyBody).copyWith(
                      color: customerColor(
                        context,
                        journeyInk,
                        role: CustomerColorRole.foreground,
                      ),
                      fontSize: 14,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: customerColor(
                      context,
                      selected ? foodGreen : Colors.white,
                      role: CustomerColorRole.surface,
                    ),
                    border: Border.all(
                      color: customerColor(
                        context,
                        selected ? foodGreen : const Color(0xFFBACABD),
                        role: CustomerColorRole.border,
                      ),
                    ),
                    borderRadius: BorderRadius.circular(radio ? 12 : 7),
                  ),
                  child: selected
                      ? CustomerIcon(
                          CustomerSymbol.check,
                          size: 18,
                          color: customerColor(
                            context,
                            Colors.white,
                            role: CustomerColorRole.foreground,
                          ),
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class FoodMessage extends StatelessWidget {
  const FoodMessage({
    super.key,
    required this.title,
    this.body,
    this.actionLabel,
    this.onAction,
    this.error = false,
  });
  final String title;
  final String? body, actionLabel;
  final VoidCallback? onAction;
  final bool error;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: customerColor(
              context,
              error ? const Color(0xFFFBEFEA) : const Color(0xFFE9F3F3),
              role: CustomerColorRole.surface,
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: error
              ? CustomerIcon(
                  CustomerSymbol.alert,
                  size: 35,
                  color: customerColor(
                    context,
                    Color(0xFF9D4939),
                    role: CustomerColorRole.foreground,
                  ),
                  accent: customerColor(
                    context,
                    Color(0xFF9D4939),
                    role: CustomerColorRole.foreground,
                  ),
                )
              : const FoodSymbol('restaurant', size: 35),
        ),
        const SizedBox(height: 22),
        Text(
          title,
          style: customerTextStyle(
            context,
            journeyTitle,
          ).copyWith(fontSize: 23),
          textAlign: TextAlign.center,
        ),
        if (body != null) ...[
          const SizedBox(height: 12),
          Text(
            body!,
            style: customerTextStyle(context, journeyBody),
            textAlign: TextAlign.center,
          ),
        ],
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 22),
          TextButton(
            onPressed: onAction,
            child: Text(
              actionLabel!,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: customerColor(
                  context,
                  foodGreen,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

/// Every photo the vendor added, swipeable, with dots and a count. Tap a
/// photo to see it full screen and pinch to zoom.
class ProductGallery extends StatefulWidget {
  const ProductGallery({
    super.key,
    required this.refs,
    required this.label,
    this.height = 280,
    this.radius = 22,
    this.fallbackSymbol = CustomerSymbol.food,
  });
  final List<String> refs;
  final String label;
  final double height, radius;
  final CustomerSymbol fallbackSymbol;

  /// The photos that can actually be shown, once each.
  static List<String> photosOf(List<String> refs) {
    final out = <String>[];
    for (final r in refs) {
      final ok =
          r.startsWith('assets/food/') ||
          r.startsWith('assets/home/') ||
          CommerceMedia.isLoadable(r);
      if (ok && !out.contains(r)) out.add(r);
    }
    return out;
  }

  @override
  State<ProductGallery> createState() => _ProductGalleryState();
}

class _ProductGalleryState extends State<ProductGallery> {
  final _pages = PageController();
  int _at = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _open(List<String> photos) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) =>
          _PhotoViewer(photos: photos, start: _at, label: widget.label),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final photos = ProductGallery.photosOf(widget.refs);
    Widget photo(String ref) => ColoredBox(
      // Product photos are shot on white: a white tile in either theme.
      color: Colors.white,
      child: FoodPhoto(
        refs: [ref],
        height: widget.height,
        label: widget.label,
        radius: 0,
        fallbackSymbol: widget.fallbackSymbol,
      ),
    );
    if (photos.length < 2) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: photos.isEmpty
            ? FoodPhoto(
                refs: const [],
                height: widget.height,
                label: widget.label,
                radius: 0,
                fallbackSymbol: widget.fallbackSymbol,
              )
            : GestureDetector(
                onTap: () => _open(photos),
                child: photo(photos.first),
              ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: SizedBox(
        height: widget.height,
        child: Stack(
          children: [
            PageView.builder(
              controller: _pages,
              itemCount: photos.length,
              onPageChanged: (i) => setState(() => _at = i),
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => _open(photos),
                child: photo(photos[i]),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .55),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  child: Text(
                    '${_at + 1}/${photos.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < photos.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == _at ? 18 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: i == _at
                            ? const Color(0xFF00A3A3)
                            : Colors.black.withValues(alpha: .22),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({
    required this.photos,
    required this.start,
    required this.label,
  });
  final List<String> photos;
  final int start;
  final String label;
  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late final _pages = PageController(initialPage: widget.start);
  late int _at = widget.start;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: widget.photos.length > 1
          ? Text('${_at + 1} of ${widget.photos.length}')
          : null,
    ),
    body: PageView.builder(
      controller: _pages,
      itemCount: widget.photos.length,
      onPageChanged: (i) => setState(() => _at = i),
      itemBuilder: (_, i) {
        final ref = widget.photos[i];
        return InteractiveViewer(
          maxScale: 4,
          child: Center(
            child: ref.startsWith('assets/')
                ? Image.asset(ref.split('#').first, fit: BoxFit.contain)
                : CommerceMedia.image(
                    ref,
                    fit: BoxFit.contain,
                    fallback: const SizedBox.shrink(),
                    semanticLabel: widget.label,
                  ),
          ),
        );
      },
    ),
  );
}
