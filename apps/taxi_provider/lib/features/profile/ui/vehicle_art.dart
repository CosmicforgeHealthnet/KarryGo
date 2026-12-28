import 'package:flutter/material.dart';

import '../../../core/widgets/taxi_side_art.dart';

/// The driver's own photo of their car, or the drawn taxi when they have
/// not added one (or it cannot be loaded).
class VehicleArt extends StatelessWidget {
  const VehicleArt({
    super.key,
    required this.photoUrl,
    this.fit = BoxFit.cover,
  });

  final String photoUrl;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final url = photoUrl.trim();
    if (url.isEmpty) return const TaxiSideArt();
    return Image.network(
      url,
      fit: fit,
      excludeFromSemantics: true,
      // Fade the photo in rather than flashing the taxi while it loads.
      frameBuilder: (context, child, frame, synchronous) => synchronous
          ? child
          : AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: const Duration(milliseconds: 250),
              child: child,
            ),
      errorBuilder: (_, _, _) => const TaxiSideArt(),
    );
  }
}
