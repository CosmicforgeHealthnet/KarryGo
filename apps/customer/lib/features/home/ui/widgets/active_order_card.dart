import 'package:flutter/material.dart';

import '../../../../shared/design/customer_colors.dart';

// Colours from the approved reference.
const _deep = Color(0xFF0B6B3A);
const _mint = Color(0xFF9BD9BE);
const _pill = Color(0xFFE3F4EA);
const _soft = Color(0xFFEBF4EF);

/// A home section title: near-black, with a compact "See all" link so the
/// row adds no hidden height. Every home section uses it.
class HomeSectionTitle extends StatelessWidget {
  const HomeSectionTitle(
    this.text, {
    super.key,
    this.action = 'See all →',
    this.onTap,
  });
  final String text, action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              letterSpacing: -.2,
              color: customerColor(
                context,
                const Color(0xFF111418),
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
        ),
        if (onTap != null)
          TextButton(
            onPressed: onTap,
            // Compact: the link must not push the title away from its cards.
            style: TextButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              minimumSize: const Size(44, 32),
              textStyle: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(action.replaceAll('→', '').trim()),
                const SizedBox(width: 3),
                const Icon(Icons.arrow_forward_rounded, size: 16),
              ],
            ),
          ),
      ],
    ),
  );
}

/// "Active Orders" with "View all".
class ActiveOrdersHeader extends StatelessWidget {
  const ActiveOrdersHeader({super.key, this.onViewAll});
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) =>
      HomeSectionTitle('Active Orders', action: 'View all →', onTap: onViewAll);
}

/// One active order or booking: picture, status pill, title, a line of
/// detail and the delivery progress, in the reference card style.
class ActiveOrderCard extends StatelessWidget {
  const ActiveOrderCard({
    super.key,
    required this.image,
    required this.status,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.extraItems = 0,
    this.progress,
    this.endIcon = Icons.local_shipping,
  });

  /// The picture on the left (product photo, parcel box, vehicle tile).
  final Widget image;

  /// Other items in the order, shown as "+N" on the picture.
  final int extraItems;
  final String status, title, subtitle;

  /// 0..1, or null to hide the progress line.
  final double? progress;
  final IconData endIcon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: dark
              ? null
              : const [
                  BoxShadow(
                    color: Color(0x12000000),
                    blurRadius: 18,
                    offset: Offset(0, 4),
                  ),
                ],
        ),
        child: Material(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              child: Row(
                children: [
                  _Picture(image: image, extraItems: extraItems),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: dark ? const Color(0xFF15281F) : _pill,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            status,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: dark ? const Color(0xFF4CC38A) : _deep,
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (progress != null) ...[
                          const SizedBox(height: 8),
                          _ProgressLine(
                            value: progress!.clamp(0, 1),
                            endIcon: endIcon,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF15281F) : _soft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      color: customerColor(
                        context,
                        const Color(0xFF111418),
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A product or vehicle picture for [ActiveOrderCard]: an asset photo, or a
/// deep-green icon on the pale tile when no photo exists.
class ActiveOrderPicture extends StatelessWidget {
  const ActiveOrderPicture.asset(String this.asset, {super.key}) : icon = null;
  const ActiveOrderPicture.icon(IconData this.icon, {super.key}) : asset = null;
  final String? asset;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    if (asset != null) {
      return Image.asset(asset!, fit: BoxFit.contain);
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF15281F) : _soft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Center(
        child: Icon(
          icon,
          size: 36,
          color: dark ? const Color(0xFF4CC38A) : const Color(0xFF037A3D),
        ),
      ),
    );
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.image, required this.extraItems});
  final Widget image;
  final int extraItems;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 64,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: image),
        if (extraItems > 0)
          Positioned(
            right: -4,
            bottom: -4,
            child: Semantics(
              label: '$extraItems more items',
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: _deep,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.surface,
                    width: 2,
                  ),
                ),
                child: Text(
                  '+$extraItems',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Dot, line, dot, then a line fading towards the vehicle, as in the
/// reference. Reached stops are solid; the rest of the way fades to mint.
class _ProgressLine extends StatelessWidget {
  const _ProgressLine({required this.value, required this.endIcon});
  final double value;
  final IconData endIcon;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final deep = dark ? const Color(0xFF4CC38A) : _deep;
    return Semantics(
      label: 'Progress ${(value * 100).round()} percent',
      child: SizedBox(
        height: 20,
        child: Row(
          children: [
            Expanded(
              child: CustomPaint(
                size: const Size.fromHeight(20),
                painter: _LinePainter(value, deep, _mint),
              ),
            ),
            const SizedBox(width: 4),
            Icon(endIcon, size: 20, color: deep),
          ],
        ),
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.value, this.deep, this.mint);
  final double value;
  final Color deep, mint;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    const r = 5.0;
    final start = r, end = size.width;
    final reached = start + (end - start) * value;
    final line = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    // The way still to go fades from the current point towards mint.
    canvas.drawLine(
      Offset(reached, y),
      Offset(end, y),
      line
        ..shader = LinearGradient(
          colors: [deep, mint],
        ).createShader(Rect.fromLTRB(reached, 0, end, size.height)),
    );
    line.shader = null;
    canvas.drawLine(Offset(start, y), Offset(reached, y), line..color = deep);
    // Two stops: pick-up and halfway, solid once reached.
    for (final at in const [0.0, .5]) {
      final x = start + (end - start - r) * at;
      final done = value >= at;
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()..color = done ? deep : Colors.white,
      );
      if (!done) {
        canvas.drawCircle(
          Offset(x, y),
          r - 1,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = mint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.value != value || old.deep != deep || old.mint != mint;
}
