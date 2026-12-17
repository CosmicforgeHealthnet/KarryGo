import 'package:flutter/material.dart';
import '../../../../core/theme/theme_extensions.dart';

class DriverPin extends StatelessWidget {
  const DriverPin({super.key, this.online = false});
  final bool online;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Your location',
    child: Container(
      decoration: BoxDecoration(
        color: context.palette.surface,
        shape: BoxShape.circle,
        border: Border.all(color: context.palette.brandTeal600, width: 2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x26000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Icon(
        Icons.two_wheeler_rounded,
        size: 26,
        color: context.palette.brandTeal600,
      ),
    ),
  );
}
