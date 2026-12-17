import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

enum DispatchSymbol {
  home,
  requests,
  activity,
  wallet,
  account,
  parcel,
  bell,
  broadcast,
}

class DispatchIcon extends StatelessWidget {
  const DispatchIcon(this.symbol, {super.key, this.size = 24, this.color});
  final DispatchSymbol symbol;
  final double size;
  final Color? color;
  static const _paths = {
    DispatchSymbol.broadcast:
        '<circle cx="12" cy="12" r="2"/><path d="M7.1 7.1a7 7 0 0 0 0 9.8M16.9 7.1a7 7 0 0 1 0 9.8M3.6 3.6a12 12 0 0 0 0 16.8M20.4 3.6a12 12 0 0 1 0 16.8"/>',
    DispatchSymbol.home:
        '<path d="m3.5 10 8.5-7 8.5 7v9a2 2 0 0 1-2 2H5.5a2 2 0 0 1-2-2Z"/><path d="M9 21v-7h6v7"/>',
    DispatchSymbol.requests:
        '<path d="M5 4h10a3 3 0 0 1 3 3v5M19 20H9a3 3 0 0 1-3-3v-5M15 9l3 3 3-3M3 15l3-3 3 3"/><circle cx="5" cy="4" r="1.5"/><circle cx="19" cy="20" r="1.5"/>',
    DispatchSymbol.activity:
        '<rect x="4" y="4.5" width="16" height="16" rx="4"/><path d="M8 3v3M16 3v3M4 10h16M8 15l2.5 2.5L16 12"/>',
    DispatchSymbol.wallet:
        '<path d="M19 8V6a2 2 0 0 0-2-2H6a3 3 0 0 0 0 6h14v10H6a3 3 0 0 1-3-3V7"/><path d="M20 12h-4a2 2 0 0 0 0 4h4"/>',
    DispatchSymbol.account:
        '<circle cx="12" cy="8" r="4"/><path d="M4.5 21v-2a6 6 0 0 1 6-6h3a6 6 0 0 1 6 6v2"/>',
    DispatchSymbol.parcel:
        '<path d="m3 7 9-4 9 4v10l-9 4-9-4Zm0 0 9 4 9-4M12 11v10M7.5 5l9 4v4"/>',
    DispatchSymbol.bell:
        '<path d="M5 16h14l-2-3V9a5 5 0 0 0-10 0v4ZM10 20h4"/><path d="M12 3V2"/>',
  };
  @override
  Widget build(BuildContext context) => SvgPicture.string(
    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${_paths[symbol]}</svg>',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(
      color ?? Theme.of(context).colorScheme.onSurface,
      BlendMode.srcIn,
    ),
  );
}
