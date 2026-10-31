import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';

/// Wraps each hauling flow view in a consistent scaffold layout.
Widget haulingFlowScaffold({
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

Widget haulingSectionLabel(BuildContext context, String text) => Padding(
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

Widget haulingFareRow(BuildContext context, String label, int kobo) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(
        label,
        style: TextStyle(
          color: customerColor(
            context,
            CustomerFigmaColors.muted,
            role: CustomerColorRole.foreground,
          ),
          fontSize: 13,
        ),
      ),
      Text(
        '₦${(kobo / 100).toStringAsFixed(0)}',
        style: TextStyle(
          color: customerColor(
            context,
            CustomerFigmaColors.text,
            role: CustomerColorRole.foreground,
          ),
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  ),
);
