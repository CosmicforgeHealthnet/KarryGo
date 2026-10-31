import 'package:flutter/material.dart';

class CustomerServicePhoto extends StatelessWidget {
  const CustomerServicePhoto({
    super.key,
    this.truck = false,
    this.height = 150,
  });
  final bool truck;
  final double height;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(18),
    child: SizedBox(
      height: height,
      width: double.infinity,
      child: Image.asset(
        'assets/services/delivery-photography.png',
        semanticLabel: truck ? 'Movers loading a truck' : 'Preparing a parcel',
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
        ),
        frameBuilder: (context, child, frame, sync) {
          if (frame == null && !sync) {
            return ColoredBox(color: Theme.of(context).colorScheme.surface);
          }
          return ClipRect(
            child: LayoutBuilder(
              builder: (context, box) {
                final side = box.maxWidth > box.maxHeight
                    ? box.maxWidth
                    : box.maxHeight;
                return OverflowBox(
                  maxWidth: side * 2,
                  maxHeight: side,
                  alignment: truck
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: SizedBox(width: side * 2, height: side, child: child),
                );
              },
            ),
          );
        },
      ),
    ),
  );
}
