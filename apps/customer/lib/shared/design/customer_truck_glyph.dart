import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Vehicle silhouettes distinguish body types without implying load capacity.
class CustomerTruckGlyph extends StatelessWidget {
  const CustomerTruckGlyph({super.key, required this.type, this.size = 54});
  final String type;
  final double size;
  @override
  Widget build(BuildContext context) {
    final ink =
        '#${Theme.of(context).colorScheme.onSurface.toARGB32().toRadixString(16).substring(2)}';
    final accent =
        '#${Theme.of(context).colorScheme.primary.toARGB32().toRadixString(16).substring(2)}';
    final body = switch (type) {
      'pickup' => '<path d="M5 25V14h24v11M29 25V10h11l9 11v4"/>',
      'flatbed' ||
      'trailer' ||
      'lowbed' => '<path d="M4 25h35M6 21v4m7-4v4m7-4v4m7-4v4"/>',
      'tanker' =>
        '<rect x="5" y="8" width="32" height="17" rx="8"/><path d="M13 9v15m16-15v15"/>',
      'dump' || 'tipper' => '<path d="m5 9 31 5-5 11H10Z"/>',
      'crane' => '<path d="M5 25h32M15 25V7h6l13 12m-13-8 17 8v6"/>',
      'van' => '<path d="M5 25V9h31l13 12v4M34 9v16"/>',
      'container' =>
        '<rect x="4" y="6" width="33" height="19" rx="1"/><path d="M11 9v13m7-13v13m7-13v13m7-13v13"/>',
      _ => '<rect x="4" y="6" width="33" height="19" rx="2"/>',
    };
    final snow = type == 'refrigerated'
        ? '<path stroke="$accent" d="M20 10v11m-5-8 10 5m0-5-10 5"/>'
        : '';
    return ExcludeSemantics(
      child: SvgPicture.string(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 40"><g fill="none" stroke="$ink" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">$body<path d="M39 25V13h10l10 10v7H4v-5m40-9h5l6 7H44Z"/>$snow</g><g fill="$accent"><circle cx="14" cy="31" r="4"/><circle cx="49" cy="31" r="4"/></g><g fill="$ink"><circle cx="14" cy="31" r="1.6"/><circle cx="49" cy="31" r="1.6"/></g></svg>',
        width: size,
        height: size * .68,
      ),
    );
  }
}
