import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';

export '../../../hauling/ui/widgets/hauling_trip_sheet_widgets.dart'
    show formatHaulingFare;

/// Wraps each taxi flow view in a consistent scaffold, mirroring
/// `haulingFlowScaffold` so the three booking flows feel identical.
Widget taxiFlowScaffold({
  required BuildContext context,
  required Widget body,
  String? title,
  VoidCallback? onBack,
  Widget? bottom,
  Color bg = CustomerFigmaColors.surface,
}) {
  return Scaffold(
    backgroundColor: customerColor(
      context,
      bg,
      role: CustomerColorRole.surface,
    ),
    appBar: title != null
        ? AppBar(
            backgroundColor: customerColor(
              context,
              bg,
              role: CustomerColorRole.surface,
            ),
            surfaceTintColor: Colors.transparent,
            scrolledUnderElevation: 0,
            leading: onBack == null
                ? null
                : CustomerBackButton(onPressed: onBack),
            centerTitle: false,
            title: Text(
              title,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: customerColor(
                  context,
                  CustomerFigmaColors.text,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          )
        : null,
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: body),
            ?bottom,
          ],
        ),
      ),
    ),
  );
}

Widget taxiSectionLabel(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.only(bottom: 6),
  child: Text(
    text,
    style: TextStyle(
      color: customerColor(
        context,
        CustomerFigmaColors.text,
        role: CustomerColorRole.foreground,
      ),
      fontSize: 13,
      fontWeight: FontWeight.w800,
    ),
  ),
);

/// "12 min" style duration label.
String taxiDurationLabel(int minutes) =>
    minutes <= 1 ? '1 min' : '$minutes min';

/// "8.1 km" style distance label.
String taxiDistanceLabel(double km) => '${km.toStringAsFixed(1)} km';

/// The green/orange dotted route summary shown above the fare tiles and on
/// the active-trip sheet.
class TaxiRouteSummary extends StatelessWidget {
  const TaxiRouteSummary({
    super.key,
    required this.pickupAddress,
    required this.dropoffAddress,
  });

  final String pickupAddress;
  final String dropoffAddress;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: customerColor(
          context,
          CustomerFigmaColors.field,
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: customerColor(
            context,
            CustomerFigmaColors.border,
            role: CustomerColorRole.border,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Icon(
                Icons.radio_button_checked,
                size: 16,
                color: customerColor(
                  context,
                  CustomerFigmaColors.success,
                  role: CustomerColorRole.foreground,
                ),
              ),
              SizedBox(
                height: 26,
                child: CustomPaint(
                  size: const Size(2, 26),
                  painter: _TaxiDottedLinePainter(),
                ),
              ),
              CustomerIcon(
                CustomerSymbol.pin,
                size: 16,
                color: customerColor(
                  context,
                  Color(0xFFE9A13B),
                  role: CustomerColorRole.foreground,
                ),
              ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _line(
                  context,
                  pickupAddress.isEmpty ? 'Pick-up' : pickupAddress,
                ),
                const SizedBox(height: 22),
                _line(
                  context,
                  dropoffAddress.isEmpty ? 'Destination' : dropoffAddress,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(BuildContext context, String text) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: customerColor(
        context,
        CustomerFigmaColors.text,
        role: CustomerColorRole.foreground,
      ),
      fontSize: 13,
      fontWeight: FontWeight.w600,
    ),
  );
}

class _TaxiDottedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = CustomerFigmaColors.primarySoft
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    const dash = 3.0;
    const gap = 3.0;
    var y = 0.0;
    while (y < size.height) {
      canvas.drawLine(
        Offset(size.width / 2, y),
        Offset(size.width / 2, (y + dash).clamp(0, size.height)),
        paint,
      );
      y += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
