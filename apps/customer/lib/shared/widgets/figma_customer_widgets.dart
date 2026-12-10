import '../../shared/design/customer_colors.dart';
import '../design/customer_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class CustomerFigmaColors {
  static const primary = Color(0xFF00BFAE);
  static const primarySoft = Color(0xFFC4DCD5);
  static const primaryPale = Color(0xFFE7F4EF);
  static const darkGreen = Color(0xFF092339);
  static const darkGreenAlt = Color(0xFF007D73);
  static const text = Color(0xFF092339);
  static const muted = Color(0xFF586B76);
  static const surface = Color(0xFFF8FAF8);
  static const field = Color(0xFFFEFEFE);
  static const fieldMuted = Color(0xFFF5F6F8);
  static const border = Color(0xFFE3E4E8);
  static const primaryTint = Color(0xFFE5F3ED);
  static const success = Color(0xFF1F9D55);
  static const successSoft = Color(0xFFE7F5EC);

  const CustomerFigmaColors._();
}

class CustomerFigmaAssets {
  static const authCar = 'assets/figma/auth_car_header.png';
  static const locationMap = 'assets/figma/location_map.png';
  static const notificationBell = 'assets/figma/notification_bell.png';
  static const updatesTag = 'assets/figma/updates_tag.png';
  static const allSetPeople = 'assets/figma/all_set_people.png';

  const CustomerFigmaAssets._();
}

class FigmaPhoneScaffold extends StatelessWidget {
  const FigmaPhoneScaffold({
    super.key,
    required this.child,
    this.bottom,
    this.backgroundColor = CustomerFigmaColors.surface,
    this.padding = const EdgeInsets.fromLTRB(24, 18, 24, 16),
  });

  final Widget child;
  final Widget? bottom;
  final Color backgroundColor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: customerColor(
        context,
        backgroundColor,
        role: CustomerColorRole.surface,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Padding(
              padding: padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: child),
                  ?bottom,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FigmaPrimaryButton extends StatelessWidget {
  const FigmaPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !isLoading;

    return SizedBox(
      height: 56,
      child: FilledButton(
        onPressed: enabled ? onPressed : null,
        style: FilledButton.styleFrom(
          backgroundColor: customerColor(
            context,
            const Color(0xFF00BFAE),
            role: CustomerColorRole.surface,
          ),
          foregroundColor: customerColor(
            context,
            const Color(0xFF092339),
            role: CustomerColorRole.button,
          ),
          disabledBackgroundColor: customerColor(
            context,
            CustomerFigmaColors.primarySoft,
            role: CustomerColorRole.surface,
          ),
          disabledForegroundColor: customerColor(
            context,
            const Color(0xFF536C63),
            role: CustomerColorRole.button,
          ),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          elevation: 0,
        ),
        child: isLoading
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            : Text(label),
      ),
    );
  }
}

class FigmaSecondaryButton extends StatelessWidget {
  const FigmaSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.dark = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: customerColor(
            context,
            dark
                ? CustomerFigmaColors.darkGreen
                : CustomerFigmaColors.primaryPale,
            role: CustomerColorRole.surface,
          ),
          foregroundColor: customerColor(
            context,
            dark ? Colors.white : const Color(0xFF006E64),
            role: CustomerColorRole.foreground,
          ),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
          elevation: 0,
        ),
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
  }
}

class FigmaBackButton extends StatelessWidget {
  const FigmaBackButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return CustomerBackButton(onPressed: onPressed);
  }
}

class FigmaProgressHeader extends StatelessWidget {
  const FigmaProgressHeader({super.key, required this.progress, this.onBack});

  final double progress;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (onBack != null) ...[
          GestureDetector(
            onTap: onBack,
            child: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 4),
        ],
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              backgroundColor: customerColor(
                context,
                CustomerFigmaColors.primaryPale,
                role: CustomerColorRole.surface,
              ),
              color: customerColor(
                context,
                CustomerFigmaColors.primary,
                role: CustomerColorRole.surface,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Visual style for [FigmaTextField].
///
/// - [standard]: white fill, 10px radius, green focus outline (default).
/// - [grey]: light-grey fill, 12px radius, borderless in every state —
///   matches the dispatch provider app's Emergency Contact field look.
enum FigmaTextFieldVariant { standard, grey }

class FigmaTextField extends StatelessWidget {
  const FigmaTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hintText,
    this.keyboardType,
    this.readOnly = false,
    this.inputFormatters,
    this.onSubmitted,
    this.variant = FigmaTextFieldVariant.standard,
  });

  final TextEditingController controller;
  final String label;
  final String? hintText;
  final TextInputType? keyboardType;
  final bool readOnly;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onSubmitted;
  final FigmaTextFieldVariant variant;

  @override
  Widget build(BuildContext context) {
    final isGrey = variant == FigmaTextFieldVariant.grey;
    final radius = isGrey ? 12.0 : 10.0;
    final fillColor = isGrey
        ? CustomerFigmaColors.fieldMuted
        : CustomerFigmaColors.field;
    final focusedBorder = isGrey
        ? OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: BorderSide.none,
          )
        : OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: BorderSide(
              color: customerColor(
                context,
                CustomerFigmaColors.primary,
                role: CustomerColorRole.border,
              ),
            ),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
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
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          readOnly: readOnly,
          inputFormatters: inputFormatters,
          textInputAction: TextInputAction.next,
          onSubmitted: onSubmitted,
          decoration: InputDecoration(
            hintText: hintText,
            filled: true,
            fillColor: customerColor(
              context,
              fillColor,
              role: CustomerColorRole.surface,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(radius),
              borderSide: BorderSide.none,
            ),
            // A visible edge, so a field always reads as something to type in.
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(radius),
              borderSide: BorderSide(
                color: customerColor(
                  context,
                  const Color(0xFFD5DEDB),
                  role: CustomerColorRole.border,
                ),
              ),
            ),
            focusedBorder: isGrey
                ? OutlineInputBorder(
                    borderRadius: BorderRadius.circular(radius),
                    borderSide: BorderSide(
                      color: customerColor(
                        context,
                        CustomerFigmaColors.primary,
                        role: CustomerColorRole.border,
                      ),
                      width: 1.5,
                    ),
                  )
                : focusedBorder,
          ),
        ),
      ],
    );
  }
}

class FigmaCheckeredCircle extends StatelessWidget {
  const FigmaCheckeredCircle({super.key});

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: CustomPaint(
        painter: _CheckerPainter(),
        child: const SizedBox(width: 230, height: 230),
      ),
    );
  }
}

class _CheckerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const tile = 18.0;
    final light = Paint()..color = const Color(0xFFF8F8F8);
    final mid = Paint()..color = const Color(0xFFEFEFEF);
    canvas.drawRect(Offset.zero & size, light);
    for (var y = 0.0; y < size.height; y += tile) {
      for (var x = 0.0; x < size.width; x += tile) {
        final index = ((x / tile).floor() + (y / tile).floor()) % 2;
        if (index == 0) {
          canvas.drawRect(Rect.fromLTWH(x, y, tile, tile), mid);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
