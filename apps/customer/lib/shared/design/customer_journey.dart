import '../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';

import 'customer_icons.dart';

const journeyInk = Color(0xFF092339),
    journeyTeal = Color(0xFF00BFAE),
    journeyPaper = Color(0xFFF7FAF8),
    journeyMuted = Color(0xFF5B706C);
const journeyTitle = TextStyle(
  fontFamily: 'Inter',
  fontSize: 24,
  fontWeight: FontWeight.w700,
  height: 1.15,
  letterSpacing: -.9,
  color: journeyInk,
);
const journeyBody = TextStyle(
  fontFamily: 'Inter',
  fontSize: 16,
  height: 1.5,
  color: journeyMuted,
);

class JourneyPage extends StatelessWidget {
  const JourneyPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
    this.onBack,
    this.action,
    this.onAction,
    this.destructiveAction = false,
    this.busy = false,
    this.step = 0,
    this.steps = 3,
    this.footer,
    this.actions,
  });
  final String title, subtitle;
  final List<Widget> children;
  final VoidCallback? onBack, onAction;
  final String? action;
  final bool busy;
  final bool destructiveAction;
  final int step, steps;
  final Widget? footer;
  final List<Widget>? actions;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: customerColor(
      context,
      journeyPaper,
      role: CustomerColorRole.surface,
    ),
    appBar: AppBar(
      backgroundColor: customerColor(
        context,
        journeyPaper,
        role: CustomerColorRole.surface,
      ),
      surfaceTintColor: customerColor(
        context,
        Colors.transparent,
        role: CustomerColorRole.surface,
      ),
      scrolledUnderElevation: 0,
      leading: CustomerBackButton(
        onPressed: busy
            ? null
            : onBack ?? () => Navigator.of(context).maybePop(),
      ),
      actions: actions,
      title: Text(
        step > 0 ? 'STEP $step OF $steps' : 'KARRYAM',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 12,
          letterSpacing: 1.7,
          fontWeight: FontWeight.w700,
          color: customerColor(
            context,
            journeyMuted,
            role: CustomerColorRole.foreground,
          ),
        ),
      ),
    ),
    body: SafeArea(
      top: false,
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
            children: [
              if (step > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Row(
                    children: [
                      for (var i = 0; i < steps; i++)
                        Expanded(
                          child: Container(
                            height: 4,
                            margin: EdgeInsets.only(
                              right: i == steps - 1 ? 0 : 6,
                            ),
                            decoration: BoxDecoration(
                              color: customerColor(
                                context,
                                i < step
                                    ? journeyTeal
                                    : const Color(0xFFDCE6E0),
                                role: CustomerColorRole.surface,
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Text(title, style: customerTextStyle(context, journeyTitle)),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(subtitle, style: customerTextStyle(context, journeyBody)),
              ],
              const SizedBox(height: 26),
              ...children,
            ],
          ),
        ),
      ),
    ),
    bottomNavigationBar: action == null && footer == null
        ? null
        : Container(
            decoration: BoxDecoration(
              color: customerColor(
                context,
                Colors.white,
                role: CustomerColorRole.surface,
              ),
              border: Border(
                top: BorderSide(
                  color: customerColor(
                    context,
                    Color(0xFFE1E9E3),
                    role: CustomerColorRole.border,
                  ),
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(22, 14, 22, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (footer != null) ...[footer!, const SizedBox(height: 12)],
                  if (action != null)
                    JourneyButton(
                      label: action!,
                      destructive: destructiveAction,
                      onPressed: busy ? null : onAction,
                      busy: busy,
                    ),
                ],
              ),
            ),
          ),
  );
}

class JourneyButton extends StatelessWidget {
  const JourneyButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.destructive = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool busy, destructive;
  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: onPressed,
    style: FilledButton.styleFrom(
      backgroundColor: customerColor(
        context,
        destructive ? const Color(0xFFAF3E39) : journeyTeal,
        role: CustomerColorRole.surface,
      ),
      foregroundColor: customerColor(
        context,
        destructive ? Colors.white : journeyInk,
        role: CustomerColorRole.button,
      ),
      disabledBackgroundColor: customerColor(
        context,
        const Color(0xFFDCE8E0),
        role: CustomerColorRole.surface,
      ),
      disabledForegroundColor: customerColor(
        context,
        const Color(0xFF6C8077),
        role: CustomerColorRole.button,
      ),
      minimumSize: const Size.fromHeight(58),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 17),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(19)),
      textStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 17,
        fontWeight: FontWeight.w700,
      ),
    ),
    child: busy
        ? SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: customerColor(
                context,
                journeyInk,
                role: CustomerColorRole.surface,
              ),
            ),
          )
        : Text(label, textAlign: TextAlign.center),
  );
}

class JourneyCard extends StatelessWidget {
  const JourneyCard({
    super.key,
    required this.child,
    this.tint = Colors.white,
    this.onTap,
    this.padding = const EdgeInsets.all(20),
  });
  final Widget child;
  final Color tint;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Material(
    color: customerColor(context, tint, role: CustomerColorRole.surface),
    borderRadius: BorderRadius.circular(25),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(25),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(25),
          border: Border.all(
            color: customerColor(
              context,
              const Color(0xFFE0E9E2),
              role: CustomerColorRole.border,
            ),
          ),
        ),
        child: child,
      ),
    ),
  );
}

class JourneyHeading extends StatelessWidget {
  const JourneyHeading(this.text, {super.key, this.caption});
  final String text;
  final String? caption;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: customerColor(
              context,
              journeyInk,
              role: CustomerColorRole.foreground,
            ),
            letterSpacing: -.4,
          ),
        ),
        if (caption != null) ...[
          const SizedBox(height: 7),
          Text(
            caption!,
            style: customerTextStyle(
              context,
              journeyBody,
            ).copyWith(fontSize: 14),
          ),
        ],
      ],
    ),
  );
}

class JourneyField extends StatelessWidget {
  const JourneyField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.onChanged,
    this.keyboardType,
    this.maxLines = 1,
    this.prefix,
    this.readOnly = false,
    this.onTap,
  });
  final String label;
  final TextEditingController controller;
  final String? hint;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final int maxLines;
  final Widget? prefix;
  final bool readOnly;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: customerColor(
              context,
              journeyInk,
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
        const SizedBox(height: 9),
        TextField(
          controller: controller,
          onChanged: onChanged,
          keyboardType: keyboardType,
          maxLines: maxLines,
          readOnly: readOnly,
          onTap: onTap,
          textCapitalization: keyboardType == TextInputType.phone
              ? TextCapitalization.none
              : TextCapitalization.sentences,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 16,
            color: customerColor(
              context,
              journeyInk,
              role: CustomerColorRole.foreground,
            ),
            height: 1.4,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
              color: customerColor(
                context,
                Color(0xFF586D62),
                role: CustomerColorRole.foreground,
              ),
              fontSize: 15,
            ),
            filled: true,
            fillColor: customerColor(
              context,
              Colors.white,
              role: CustomerColorRole.surface,
            ),
            prefixIcon: prefix,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 17,
              vertical: 17,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(17),
              borderSide: BorderSide(
                color: customerColor(
                  context,
                  Color(0xFFDBE5DE),
                  role: CustomerColorRole.border,
                ),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(17),
              borderSide: BorderSide(
                color: customerColor(
                  context,
                  Color(0xFFDBE5DE),
                  role: CustomerColorRole.border,
                ),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(17),
              borderSide: BorderSide(
                color: customerColor(
                  context,
                  journeyTeal,
                  role: CustomerColorRole.border,
                ),
                width: 1.8,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Semantic tone of a [JourneyNotice].
///
/// * [info]: neutral guidance or a state the customer should know about.
/// * [success]: a confirmation that something worked.
/// * [warning]: something needs attention but nothing has failed.
/// * [error]: something failed or cannot continue.
enum JourneyTone { info, success, error, warning }

/// Resolved colours for one [JourneyTone] in the current brightness.
@immutable
class JourneyNoticePalette {
  const JourneyNoticePalette({
    required this.background,
    required this.border,
    required this.accent,
    required this.text,
  });
  final Color background, border, accent, text;

  static JourneyNoticePalette of(BuildContext context, JourneyTone tone) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch ((tone, dark)) {
      (JourneyTone.info, false) => const JourneyNoticePalette(
        background: Color(0xFFEEF4FC),
        border: Color(0xFFC9DCF5),
        accent: Color(0xFF2563B5),
        text: Color(0xFF17365F),
      ),
      (JourneyTone.info, true) => const JourneyNoticePalette(
        background: Color(0xFF16243A),
        border: Color(0xFF2A4366),
        accent: Color(0xFF8AB8F5),
        text: Color(0xFFDCE8F9),
      ),
      (JourneyTone.success, false) => const JourneyNoticePalette(
        background: Color(0xFFEAF6EF),
        border: Color(0xFFBFE3CD),
        accent: Color(0xFF1B7A4C),
        text: Color(0xFF14532F),
      ),
      (JourneyTone.success, true) => const JourneyNoticePalette(
        background: Color(0xFF132C21),
        border: Color(0xFF24503B),
        accent: Color(0xFF7FD3A6),
        text: Color(0xFFD6F1E2),
      ),
      (JourneyTone.warning, false) => const JourneyNoticePalette(
        background: Color(0xFFFFF6E5),
        border: Color(0xFFF1D7A0),
        accent: Color(0xFF9A5B00),
        text: Color(0xFF5C3A00),
      ),
      (JourneyTone.warning, true) => const JourneyNoticePalette(
        background: Color(0xFF33270F),
        border: Color(0xFF5C451A),
        accent: Color(0xFFF2C46D),
        text: Color(0xFFF8E8C6),
      ),
      (JourneyTone.error, false) => const JourneyNoticePalette(
        background: Color(0xFFFDEEEC),
        border: Color(0xFFF3C3BD),
        accent: Color(0xFFC0362C),
        text: Color(0xFF7A1F17),
      ),
      (JourneyTone.error, true) => const JourneyNoticePalette(
        background: Color(0xFF3A1C1A),
        border: Color(0xFF66302C),
        accent: Color(0xFFF29B92),
        text: Color(0xFFF9DCD8),
      ),
    };
  }
}

/// The leading symbol for each [JourneyTone].
CustomerSymbol journeyToneSymbol(JourneyTone tone) => switch (tone) {
  JourneyTone.info => CustomerSymbol.info,
  JourneyTone.success => CustomerSymbol.success,
  JourneyTone.warning => CustomerSymbol.alert,
  JourneyTone.error => CustomerSymbol.error,
};

/// An inline notice: a tinted, bordered strip with a tone icon. It is
/// deliberately distinct from plain surface cards so the customer can tell
/// guidance, confirmation, warning and failure apart at a glance.
class JourneyNotice extends StatelessWidget {
  const JourneyNotice(
    this.message, {
    super.key,
    this.tone = JourneyTone.info,
    this.title,
  });
  final String message;
  final JourneyTone tone;
  final String? title;

  static const _toneLabel = {
    JourneyTone.info: 'Information',
    JourneyTone.success: 'Success',
    JourneyTone.warning: 'Warning',
    JourneyTone.error: 'Error',
  };

  @override
  Widget build(BuildContext context) {
    final palette = JourneyNoticePalette.of(context, tone);
    return Semantics(
      liveRegion: true,
      label: _toneLabel[tone],
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: palette.background,
          border: Border.all(color: palette.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CustomerIcon(
              journeyToneSymbol(tone),
              color: palette.accent,
              accent: palette.accent,
              size: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null) ...[
                    Text(
                      title!,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        color: palette.text,
                        fontSize: 15,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                  Text(
                    message,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 14,
                      height: 1.45,
                      color: palette.text,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class JourneyRoute extends StatelessWidget {
  const JourneyRoute({
    super.key,
    required this.pickup,
    required this.dropoff,
    this.onEdit,
  });
  final String pickup, dropoff;
  final VoidCallback? onEdit;
  @override
  Widget build(BuildContext context) => JourneyCard(
    child: Column(
      children: [
        _line(context, CustomerSymbol.home, 'PICKUP', readableAddress(pickup)),
        Padding(
          padding: const EdgeInsets.fromLTRB(11, 8, 0, 8),
          child: Row(
            children: [
              Container(
                width: 2,
                height: 19,
                color: customerColor(
                  context,
                  const Color(0xFFC5DCD1),
                  role: CustomerColorRole.surface,
                ),
              ),
              const SizedBox(width: 15),
              const Expanded(child: Divider(height: 1)),
            ],
          ),
        ),
        _line(
          context,
          CustomerSymbol.pin,
          'DESTINATION',
          readableAddress(dropoff),
        ),
        if (onEdit != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onEdit,
              child: const Text('Edit route'),
            ),
          ),
      ],
    ),
  );
  Widget _line(
    BuildContext context,
    CustomerSymbol icon,
    String label,
    String text,
  ) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      CustomerIcon(icon, size: 24),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                color: customerColor(
                  context,
                  journeyMuted,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              text.isEmpty ? 'Choose an address' : text,
              style: TextStyle(
                color: customerColor(
                  context,
                  journeyInk,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 16,
                height: 1.4,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class JourneyChoice extends StatelessWidget {
  const JourneyChoice({
    super.key,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.selected = false,
    this.symbol = CustomerSymbol.parcel,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool selected;
  final CustomerSymbol symbol;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 11),
    child: Semantics(
      selected: selected,
      button: true,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          color: customerColor(
            context,
            selected ? const Color(0xFFE3F3EA) : Colors.white,
            role: CustomerColorRole.surface,
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: customerColor(
              context,
              selected ? const Color(0xFF54BFA3) : const Color(0xFFDCE6DE),
              role: CustomerColorRole.border,
            ),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Material(
          color: customerColor(
            context,
            Colors.transparent,
            role: CustomerColorRole.surface,
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  CustomerIcon(symbol, size: 29),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: customerColor(
                              context,
                              journeyInk,
                              role: CustomerColorRole.foreground,
                            ),
                          ),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            subtitle!,
                            style: customerTextStyle(
                              context,
                              journeyBody,
                            ).copyWith(fontSize: 14),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  trailing ??
                      Container(
                        width: 23,
                        height: 23,
                        decoration: BoxDecoration(
                          color: customerColor(
                            context,
                            selected ? journeyInk : Colors.transparent,
                            role: CustomerColorRole.surface,
                          ),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: customerColor(
                              context,
                              selected ? journeyInk : const Color(0xFFBCCFC4),
                              role: CustomerColorRole.border,
                            ),
                          ),
                        ),
                        child: selected
                            ? Center(
                                child: CustomerIcon(
                                  CustomerSymbol.check,
                                  color: customerColor(
                                    context,
                                    Colors.white,
                                    role: CustomerColorRole.foreground,
                                  ),
                                  size: 15,
                                ),
                              )
                            : null,
                      ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class JourneyVehicleArt extends StatelessWidget {
  const JourneyVehicleArt({super.key, this.truck = false, this.size = 150});
  final bool truck;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size * .55,
    child: CustomPaint(painter: _VehiclePainter(truck)),
  );
}

class _VehiclePainter extends CustomPainter {
  const _VehiclePainter(this.truck);
  final bool truck;
  @override
  void paint(Canvas c, Size s) {
    c.scale(s.width / 180, s.height / 100);
    final p = Paint()..isAntiAlias = true;
    c.drawOval(
      const Rect.fromLTWH(7, 78, 164, 13),
      p..color = const Color(0x18092339),
    );
    if (truck) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(9, 12, 100, 62),
          const Radius.circular(5),
        ),
        p..color = const Color(0xFFE0EEE7),
      );
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(109, 35, 57, 40),
          const Radius.circular(9),
        ),
        p..color = const Color(0xFF167C68),
      );
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(117, 40, 34, 18),
          const Radius.circular(5),
        ),
        p..color = journeyInk,
      );
    } else {
      final body = Path()
        ..moveTo(11, 59)
        ..lineTo(36, 48)
        ..lineTo(62, 21)
        ..quadraticBezierTo(70, 15, 91, 17)
        ..lineTo(121, 24)
        ..lineTo(146, 50)
        ..lineTo(169, 58)
        ..lineTo(170, 77)
        ..lineTo(11, 77)
        ..close();
      c.drawPath(body, p..color = const Color(0xFFD8E9E2));
      final glass = Path()
        ..moveTo(47, 47)
        ..lineTo(68, 24)
        ..lineTo(88, 23)
        ..lineTo(88, 47)
        ..close();
      c.drawPath(glass, p..color = const Color(0xFF143A40));
      final g2 = Path()
        ..moveTo(95, 24)
        ..lineTo(115, 30)
        ..lineTo(135, 48)
        ..lineTo(95, 47)
        ..close();
      c.drawPath(g2, p..color = const Color(0xFF315B60));
      c.drawRect(
        const Rect.fromLTWH(11, 65, 158, 10),
        p..color = const Color(0xFF8BB5A5),
      );
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(148, 56, 18, 7),
          const Radius.circular(3),
        ),
        p..color = const Color(0xFFFFE7A5),
      );
    }
    for (final x in [39.0, 141.0]) {
      c.drawCircle(Offset(x, 76), 15, p..color = journeyInk);
      c.drawCircle(Offset(x, 76), 8, p..color = const Color(0xFFC6D5D0));
      c.drawCircle(Offset(x, 76), 3, p..color = journeyInk);
    }
  }

  @override
  bool shouldRepaint(_VehiclePainter old) => old.truck != truck;
}

Future<bool> showJourneyConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String action = 'Confirm',
  bool destructive = false,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (MediaQuery.sizeOf(context).height * .34).clamp(
                      190,
                      280,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      destructive
                          ? Center(
                              child: CustomerIcon(
                                CustomerSymbol.alert,
                                size: 64,
                                color: customerColor(
                                  context,
                                  Color(0xFF9D352F),
                                  role: CustomerColorRole.foreground,
                                ),
                              ),
                            )
                          : Center(
                              child: CustomerIcon(
                                CustomerSymbol.shield,
                                size: 48,
                                color: customerColor(
                                  context,
                                  journeyInk,
                                  role: CustomerColorRole.foreground,
                                ),
                                accent: customerColor(
                                  context,
                                  journeyMuted,
                                  role: CustomerColorRole.foreground,
                                ),
                              ),
                            ),
                      const SizedBox(height: 12),
                      Text(
                        title,
                        style: customerTextStyle(
                          context,
                          journeyTitle,
                        ).copyWith(fontSize: 20),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        message,
                        style: customerTextStyle(context, journeyBody),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 25),
                JourneyButton(
                  label: action,
                  onPressed: () => Navigator.pop(context, true),
                  destructive: destructive,
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(
                    'Cancel',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 16,
                      color: customerColor(
                        context,
                        journeyMuted,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ) ??
    false;
Future<void> showJourneyResponse(
  BuildContext context, {
  required String title,
  required String message,
  bool error = false,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (sheetContext) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (MediaQuery.sizeOf(sheetContext).height * .36).clamp(
                210,
                320,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CustomerOutcomeArt(error: error),
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: customerTextStyle(
                    sheetContext,
                    journeyTitle,
                  ).copyWith(fontSize: 20),
                ),
                const SizedBox(height: 10),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: customerTextStyle(sheetContext, journeyBody),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          JourneyButton(
            label: 'Got it',
            onPressed: () => Navigator.pop(sheetContext),
          ),
        ],
      ),
    ),
  ),
);

void showJourneyToast(
  BuildContext context,
  String message, {
  bool error = false,
}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: customerColor(
        context,
        error ? const Color(0xFFFBEFEC) : const Color(0xFFEDF5F1),
        role: CustomerColorRole.surface,
      ),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      padding: const EdgeInsets.all(18),
      content: Row(
        children: [
          CustomerIcon(
            error ? CustomerSymbol.alert : CustomerSymbol.check,
            color: customerColor(
              context,
              error ? const Color(0xFF9D352F) : const Color(0xFF357463),
              role: CustomerColorRole.foreground,
            ),
            accent: customerColor(
              context,
              error ? const Color(0xFF9D352F) : const Color(0xFF357463),
              role: CustomerColorRole.foreground,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 15,
                height: 1.4,
                color: customerColor(
                  context,
                  journeyInk,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// An address as a person reads it: without a Google plus code
/// ("RJ8V+53V") or the country, which add nothing inside Nigeria.
String readableAddress(String address) {
  final parts = address
      .split(',')
      .map((part) => part.trim())
      .where(
        (part) =>
            part.isNotEmpty &&
            !RegExp(r'^[A-Z0-9]{4,}\+[A-Z0-9]{2,}$').hasMatch(part) &&
            part.toLowerCase() != 'nigeria',
      )
      .toList();
  return parts.isEmpty ? address : parts.join(', ');
}
