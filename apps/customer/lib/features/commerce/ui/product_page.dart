import 'package:flutter/material.dart';

import '../../../shared/design/customer_icons.dart';
import '../data/commerce_media.dart';
import 'food/food_design.dart';

// The product page shared by shop products and dishes: a big photo with
// thumbnails, a white panel that overlaps it, option cards, a details grid
// and a floating add bar.

const _aqua = Color(0xFF00A3A3);

class _P {
  _P(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark,
      scheme = Theme.of(context).colorScheme;
  final bool dark;
  final ColorScheme scheme;
  Color get ink => scheme.onSurface;
  Color get muted => scheme.onSurfaceVariant;
  Color get panel => dark ? const Color(0xFF1B1C1F) : Colors.white;
  Color get soft => dark ? const Color(0xFF26282C) : const Color(0xFFF3F5F6);
  Color get line => dark ? const Color(0xFF3A3D43) : const Color(0xFFE6E9EC);
  Color get tint => dark ? const Color(0xFF103A3A) : const Color(0xFFE3F6F6);
  Color get teal => dark ? _aqua : const Color(0xFF009595);
}

/// A full-screen product page. [children] is the panel content; [bottom] is
/// the add bar.
class ProductPage extends StatefulWidget {
  const ProductPage({
    super.key,
    required this.photos,
    required this.label,
    required this.children,
    required this.bottom,
    this.actions = const [],
    this.fallbackSymbol = CustomerSymbol.food,
  });
  final List<String> photos;
  final String label;
  final List<Widget> children;
  final Widget bottom;
  final List<Widget> actions;
  final CustomerSymbol fallbackSymbol;
  @override
  State<ProductPage> createState() => _ProductPageState();
}

class _ProductPageState extends State<ProductPage> {
  final _pages = PageController();
  int _at = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _show(int i) {
    setState(() => _at = i);
    _pages.animateToPage(
      i,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _zoom(List<String> photos) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) =>
          ProductPhotoViewer(photos: photos, start: _at, label: widget.label),
    ),
  );

  Widget _round(IconData icon, VoidCallback onTap, String tip) => Material(
    color: Colors.white,
    shape: const CircleBorder(),
    elevation: 2,
    shadowColor: Colors.black26,
    child: IconButton(
      tooltip: tip,
      onPressed: onTap,
      icon: Icon(icon, color: const Color(0xFF092339), size: 22),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = _P(context);
    final photos = ProductGallery.photosOf(widget.photos);
    final height = (MediaQuery.sizeOf(context).height * .44).clamp(
      260.0,
      420.0,
    );
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: p.panel,
      body: Stack(
        children: [
          ListView(
            padding: EdgeInsets.zero,
            children: [
              SizedBox(
                height: height + top,
                child: ColoredBox(
                  color: Colors.white,
                  child: Padding(
                    padding: EdgeInsets.only(top: top),
                    child: photos.isEmpty
                        ? FoodPhoto(
                            refs: const [],
                            height: height,
                            label: widget.label,
                            radius: 0,
                            fallbackSymbol: widget.fallbackSymbol,
                          )
                        : PageView.builder(
                            controller: _pages,
                            itemCount: photos.length,
                            onPageChanged: (i) => setState(() => _at = i),
                            itemBuilder: (_, i) => GestureDetector(
                              onTap: () => _zoom(photos),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  24,
                                  56,
                                  24,
                                  36,
                                ),
                                child: _Photo(
                                  ref: photos[i],
                                  label: widget.label,
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
              Transform.translate(
                offset: const Offset(0, -24),
                child: Container(
                  decoration: BoxDecoration(
                    color: p.panel,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x14000000),
                        blurRadius: 20,
                        offset: Offset(0, -4),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (photos.length > 1) ...[
                        SizedBox(
                          height: 60,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: photos.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 10),
                            itemBuilder: (_, i) => GestureDetector(
                              onTap: () => _show(i),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                width: 60,
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: i == _at ? _aqua : p.line,
                                    width: i == _at ? 2 : 1,
                                  ),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Opacity(
                                    opacity: i == _at ? 1 : .7,
                                    child: _Photo(
                                      ref: photos[i],
                                      label: widget.label,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],
                      ...widget.children,
                    ],
                  ),
                ),
              ),
            ],
          ),
          Positioned(
            top: top + 8,
            left: 16,
            child: _round(
              Icons.arrow_back_rounded,
              () => Navigator.of(context).maybePop(),
              'Back',
            ),
          ),
          if (photos.length > 1)
            Positioned(
              top: top + height - 72,
              right: 20,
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
          if (widget.actions.isNotEmpty)
            Positioned(
              top: top + 8,
              right: 16,
              child: Material(
                color: Colors.white,
                shape: const CircleBorder(),
                elevation: 2,
                shadowColor: Colors.black26,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: widget.actions,
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: widget.bottom,
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({required this.ref, required this.label});
  final String ref, label;
  @override
  Widget build(BuildContext context) => ref.startsWith('assets/')
      ? FoodPhoto(refs: [ref], height: double.infinity, label: label, radius: 0)
      : CommerceMedia.image(
          ref,
          fit: BoxFit.contain,
          fallback: const SizedBox.shrink(),
          semanticLabel: label,
        );
}

/// Full-screen photos with pinch to zoom.
class ProductPhotoViewer extends StatefulWidget {
  const ProductPhotoViewer({
    super.key,
    required this.photos,
    required this.start,
    required this.label,
  });
  final List<String> photos;
  final int start;
  final String label;
  @override
  State<ProductPhotoViewer> createState() => _ProductPhotoViewerState();
}

class _ProductPhotoViewerState extends State<ProductPhotoViewer> {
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
      itemBuilder: (_, i) => InteractiveViewer(
        maxScale: 4,
        child: Center(
          child: _Photo(ref: widget.photos[i], label: widget.label),
        ),
      ),
    ),
  );
}

/// Section heading inside the panel.
class ProductSection extends StatelessWidget {
  const ProductSection(this.title, {super.key, this.note});
  final String title;
  final String? note;
  @override
  Widget build(BuildContext context) {
    final p = _P(context);
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: p.ink,
              ),
            ),
          ),
          if (note != null)
            Text(note!, style: TextStyle(fontSize: 13, color: p.muted)),
        ],
      ),
    );
  }
}

/// Brand, name, price and a stock tag.
class ProductHeader extends StatelessWidget {
  const ProductHeader({
    super.key,
    this.brand = '',
    required this.name,
    required this.price,
    this.priceNote,
    this.tag,
    this.tagColor,
    this.hint,
  });
  final String brand, name, price;
  final String? priceNote, tag, hint;
  final Color? tagColor;
  @override
  Widget build(BuildContext context) {
    final p = _P(context);
    final color = tagColor ?? p.teal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (brand.isNotEmpty) ...[
          Text(
            brand.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: .8,
              color: p.teal,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Text(
          name,
          style: TextStyle(
            fontSize: 24,
            height: 1.25,
            fontWeight: FontWeight.w700,
            letterSpacing: -.3,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: price,
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.5,
                          color: p.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (tag != null) ...[
              const SizedBox(width: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        tag!,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: color,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        if (priceNote != null) ...[
          const SizedBox(height: 2),
          Text(priceNote!, style: TextStyle(fontSize: 14, color: p.muted)),
        ],
        if (hint != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.local_offer_outlined, size: 16, color: p.teal),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  hint!,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.teal,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// One selectable choice: a size, a pack or an add-on.
class ProductOptionCard extends StatelessWidget {
  const ProductOptionCard({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.selected,
    this.enabled = true,
    this.radio = true,
    required this.onTap,
  });
  final String title;
  final String? subtitle, trailing;
  final bool selected, enabled, radio;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = _P(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Opacity(
        opacity: enabled ? 1 : .45,
        child: Material(
          color: selected ? p.tint : p.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: selected ? _aqua : p.line,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: enabled ? onTap : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: selected ? _aqua : Colors.transparent,
                      shape: radio ? BoxShape.circle : BoxShape.rectangle,
                      borderRadius: radio ? null : BorderRadius.circular(6),
                      border: Border.all(
                        color: selected ? _aqua : p.line,
                        width: 2,
                      ),
                    ),
                    child: selected
                        ? const Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: Colors.white,
                          )
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: p.ink,
                          ),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            style: TextStyle(fontSize: 13, color: p.muted),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 10),
                    Text(
                      trailing!,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: p.ink,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The product's facts as one card: a row each, icon and label on the left,
/// value on the right. A value too long for its side moves under the label,
/// so only that row grows.
class ProductFacts extends StatelessWidget {
  const ProductFacts(this.facts, {super.key});
  final List<(IconData, String, String)> facts;
  @override
  Widget build(BuildContext context) {
    final p = _P(context);
    final labelStyle = TextStyle(fontSize: 14, color: p.muted, height: 1.3);
    final valueStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: p.ink,
      height: 1.35,
    );
    return Container(
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.line),
        boxShadow: p.dark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x08000000),
                  blurRadius: 14,
                  offset: Offset(0, 3),
                ),
              ],
      ),
      child: Column(
        children: [
          for (var i = 0; i < facts.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 62, color: p.line),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
              child: LayoutBuilder(
                builder: (context, box) {
                  final (icon, label, value) = facts[i];
                  final scaler = MediaQuery.textScalerOf(context);
                  double width(String s, TextStyle style) {
                    final painter = TextPainter(
                      text: TextSpan(text: s, style: style),
                      maxLines: 1,
                      textDirection: Directionality.of(context),
                      textScaler: scaler,
                    )..layout();
                    final w = painter.width;
                    painter.dispose();
                    return w;
                  }

                  // Room left beside the icon (36) and its gap (12).
                  final room = box.maxWidth - 48;
                  final side =
                      width(label, labelStyle) +
                          16 +
                          width(value, valueStyle) <=
                      room;
                  final badge = Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: p.tint,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(icon, size: 18, color: p.teal),
                  );
                  return Row(
                    crossAxisAlignment: side
                        ? CrossAxisAlignment.center
                        : CrossAxisAlignment.start,
                    children: [
                      badge,
                      const SizedBox(width: 12),
                      Expanded(
                        child: side
                            ? Row(
                                children: [
                                  Text(label, style: labelStyle),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Text(
                                      value,
                                      textAlign: TextAlign.end,
                                      style: valueStyle,
                                    ),
                                  ),
                                ],
                              )
                            : Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(label, style: labelStyle),
                                    const SizedBox(height: 3),
                                    Text(value, style: valueStyle),
                                  ],
                                ),
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Small coloured tags, e.g. "Fragile" or "Vegetarian".
class ProductTags extends StatelessWidget {
  const ProductTags(this.tags, {super.key, this.color});
  final List<String> tags;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final c = color ?? const Color(0xFFB7791F);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final t in tags)
          DecoratedBox(
            decoration: BoxDecoration(
              color: c.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                t,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: c,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The floating bar: a pill stepper and "Add to cart" with the total. On
/// success the button shows a check before the page closes.
class ProductAddBar extends StatefulWidget {
  const ProductAddBar({
    super.key,
    required this.label,
    this.total,
    required this.quantity,
    this.min = 1,
    this.max = 100,
    this.step = 1,
    this.onQuantity,
    required this.busy,
    required this.onAdd,
  });
  final String label;
  final String? total;
  final int quantity, min, max, step;
  final ValueChanged<int>? onQuantity;
  final bool busy;

  /// Null disables the button. Returns whether the item was added.
  final Future<bool> Function()? onAdd;
  @override
  State<ProductAddBar> createState() => _ProductAddBarState();
}

class _ProductAddBarState extends State<ProductAddBar> {
  bool _done = false;

  Future<void> _press() async {
    final added = await widget.onAdd!();
    if (!added || !mounted) return;
    setState(() => _done = true);
    await Future<void>.delayed(const Duration(milliseconds: 550));
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final p = _P(context);
    final enabled = widget.onAdd != null && !widget.busy && !_done;
    Widget step(IconData icon, int next, bool ok, String tip) => Semantics(
      button: true,
      label: tip,
      child: Material(
        color: ok ? p.panel : Colors.transparent,
        shape: const CircleBorder(),
        elevation: ok ? 1 : 0,
        shadowColor: Colors.black26,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: ok && widget.onQuantity != null
              ? () => widget.onQuantity!(next)
              : null,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(
              icon,
              size: 22,
              color: ok ? p.ink : p.muted.withValues(alpha: .35),
            ),
          ),
        ),
      ),
    );
    const text = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1A000000),
            blurRadius: 24,
            offset: Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: LayoutBuilder(
            builder: (context, box) {
              final stepper = widget.onQuantity != null;
              return Row(
                children: [
                  if (stepper) ...[
                    Container(
                      height: 56,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: p.soft,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          step(
                            Icons.remove_rounded,
                            widget.quantity - widget.step,
                            widget.quantity - widget.step >= widget.min,
                            'Fewer',
                          ),
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 36),
                            child: Text(
                              '${widget.quantity}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: p.ink,
                              ),
                            ),
                          ),
                          step(
                            Icons.add_rounded,
                            widget.quantity + widget.step,
                            widget.quantity + widget.step <= widget.max,
                            'More',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: SizedBox(
                      height: 56,
                      child: FilledButton(
                        onPressed: enabled ? _press : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: _aqua,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: p.soft,
                          disabledForegroundColor: p.muted,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(28),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: _done
                              ? const Row(
                                  key: ValueKey('done'),
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.check_circle_rounded, size: 22),
                                    SizedBox(width: 8),
                                    Text('Added', style: text),
                                  ],
                                )
                              : widget.busy
                              ? const SizedBox(
                                  key: ValueKey('busy'),
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: Colors.white,
                                  ),
                                )
                              : _Label(
                                  key: const ValueKey('label'),
                                  label: widget.label,
                                  total: enabled ? widget.total : null,
                                  style: text,
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// "Add to cart · ₦7,200" as one phrase. When it does not fit, the words
/// shorten to "Add"; the total is never cut, only scaled down last.
class _Label extends StatelessWidget {
  const _Label({
    super.key,
    required this.label,
    required this.total,
    required this.style,
  });
  final String label;
  final String? total;
  final TextStyle style;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final total = this.total;
      if (total == null) {
        return Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: style,
        );
      }
      bool fits(String s) {
        final painter = TextPainter(
          text: TextSpan(text: s, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final ok = painter.width <= box.maxWidth;
        painter.dispose();
        return ok;
      }

      final full = '$label · $total';
      final short = label == 'Add to cart' ? 'Add · $total' : full;
      final pick = fits(full) ? full : short;
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(pick, maxLines: 1, style: style),
      );
    },
  );
}

/// Opens a product page and reports whether something was added.
Future<bool> openProductPage(BuildContext context, Widget page) async =>
    (await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute<bool>(builder: (_) => page))) ==
    true;

/// Long text starts at four lines with "Read more".
class ProductReadMore extends StatefulWidget {
  const ProductReadMore(this.text, {super.key});
  final String text;
  @override
  State<ProductReadMore> createState() => _ProductReadMoreState();
}

class _ProductReadMoreState extends State<ProductReadMore> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    final p = _P(context);
    final style = TextStyle(fontSize: 15, height: 1.55, color: p.muted);
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 4,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth);
        final long = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.text,
              style: style,
              maxLines: _open ? null : 4,
              overflow: _open ? null : TextOverflow.ellipsis,
            ),
            if (long)
              GestureDetector(
                onTap: () => setState(() => _open = !_open),
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _open ? 'Show less' : 'Read more',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.teal,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
