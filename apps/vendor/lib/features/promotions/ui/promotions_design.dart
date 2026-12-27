import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../settings/ui/settings_design.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../state/promotion_rules.dart';

Color promotionStatusColor(Object? status) => switch (status) {
  'ACTIVE' => KarryamColors.tealInk,
  'SCHEDULED' => const Color(0xFF346BA6),
  'PAUSED' => const Color(0xFF986013),
  'ENDED' => const Color(0xFFB05B55),
  _ => const Color(0xFF64748B),
};
IconData promotionIcon(Object? type) => switch (type) {
  'FREE_DELIVERY' ||
  'DELIVERY_PERCENTAGE_DISCOUNT' ||
  'DELIVERY_FLAT_DISCOUNT' => Icons.local_shipping_outlined,
  'BUNDLE' => Icons.widgets_outlined,
  'QUANTITY_BREAK' => Icons.stacked_bar_chart_rounded,
  'COUPON' => Icons.confirmation_number_outlined,
  'FIXED_DISCOUNT' => Icons.sell_outlined,
  _ => Icons.percent_rounded,
};

class PromotionBadge extends StatelessWidget {
  const PromotionBadge(this.status, {super.key});
  final Object? status;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final (word, level) = switch ('$status') {
      'ACTIVE' => ('On', 0),
      'SCHEDULED' => ('Scheduled', 0),
      'DRAFT' => ('Draft', 1),
      'PAUSED' => ('Paused', 1),
      'ENDED' => ('Ended', 1),
      _ => ('Archived', 1),
    };
    final (fg, bg) = level == 0 ? (st.teal, st.tint) : (st.amber, st.amberTint);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        word,
        style: st.t(12, w: FontWeight.w600, c: fg),
      ),
    );
  }
}

class PromotionSurface extends StatelessWidget {
  const PromotionSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: st.box(),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class PromotionTicket extends StatelessWidget {
  const PromotionTicket({
    super.key,
    required this.row,
    this.onTap,
    this.hero = false,
  });
  final JsonObject row;
  final VoidCallback? onTap;
  final bool hero;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final end = DateTime.tryParse('${row['ends_at'] ?? ''}')?.toLocal();
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: st.box(),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        promotionBenefit(row),
                        style: st
                            .t(hero ? 28 : 20, w: FontWeight.w700)
                            .copyWith(letterSpacing: -.4),
                      ),
                    ),
                    const SizedBox(width: 10),
                    PromotionBadge(row['status']),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  row['name'].toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: st.t(14, c: st.muted),
                ),
                const SizedBox(height: 14),
                CustomPaint(
                  size: const Size(double.infinity, 1),
                  painter: _TicketRule(st.line),
                ),
                const SizedBox(height: 12),
                Text(
                  end == null
                      ? 'No end date'
                      : end.isBefore(DateTime.now())
                      ? 'Ended ${promotionDate(row['ends_at'])}'
                      : 'Ends ${promotionDate(row['ends_at'])}',
                  style: st.t(13, c: st.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TicketRule extends CustomPainter {
  const _TicketRule(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 8) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(math.min(x + 4, size.width), 0),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TicketRule oldDelegate) => color != oldDelegate.color;
}

String promotionDate(Object? raw, {bool time = false}) {
  final at = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
  if (at == null) return 'Unavailable';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final date =
      '${at.day} ${months[at.month - 1]}${at.year == DateTime.now().year ? '' : ' ${at.year}'}';
  final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
  return time
      ? '$date · $h:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'am' : 'pm'}'
      : date;
}

class PromotionFact extends StatelessWidget {
  const PromotionFact(this.label, this.value, {super.key});
  final String label, value;
  @override
  Widget build(BuildContext context) => SettingsFact(label, value);
}

class PromotionBusyLabel extends StatelessWidget {
  const PromotionBusyLabel(this.label, this.busy, {super.key});
  final String label;
  final bool busy;
  @override
  Widget build(BuildContext context) => busy
      ? const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      : Text(label);
}
