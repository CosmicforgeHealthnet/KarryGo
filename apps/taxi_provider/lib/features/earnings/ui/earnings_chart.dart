import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/format/money_format.dart';
import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../models/earnings_series.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _hour(int hour) {
  final h = hour % 12 == 0 ? 12 : hour % 12;
  return '$h${hour % 24 < 12 ? 'am' : 'pm'}';
}

/// Three axis lines (in kobo): zero, a round half-way step, and the top,
/// e.g. 0, 2.5k, 5k. The top always covers [maxKobo].
List<int> earningsAxisTicks(int maxKobo) {
  final half = math.max(maxKobo / 100, 300) / 2;
  final magnitude = math
      .pow(10, (math.log(half) / math.ln10).floor())
      .toDouble();
  final step = [
    1,
    1.5,
    2,
    2.5,
    3,
    4,
    5,
    7.5,
    10,
  ].map((m) => m * magnitude).firstWhere((s) => s >= half * .999);
  return [0, (step * 100).round(), (step * 200).round()];
}

/// "₦0", "₦2.5k", "₦15k", "₦1.2m".
String _axisLabel(int kobo) {
  final naira = kobo / 100;
  String trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
  if (naira >= 1000000) return '₦${trim(naira / 1000000)}m';
  if (naira >= 1000) return '₦${trim(naira / 1000)}k';
  return '₦${naira.toStringAsFixed(0)}';
}

String _naira(int kobo) => formatNaira(kobo).replaceFirst(RegExp(r'\.00$'), '');

/// Earnings over the chosen period as bars. Tap a bar, or slide along them,
/// to read one hour or day; tap it again to let go.
class EarningsChart extends StatefulWidget {
  const EarningsChart({super.key, required this.series, this.short = false});

  final EarningsSeries series;

  /// A lower plot, used when there are many stats to fit below.
  final bool short;

  @override
  State<EarningsChart> createState() => _EarningsChartState();
}

class _EarningsChartState extends State<EarningsChart>
    with SingleTickerProviderStateMixin {
  static final _axisWidth = 56.kp;
  static final _labelHeight = 30.kp;

  /// Board pixels: 170 normally, 110 when [EarningsChart.short].

  late final _grow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  int? _selected;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (KarryamMotion.reduced(context)) {
      _grow.value = 1;
    } else {
      _grow.forward();
    }
  }

  @override
  void didUpdateWidget(EarningsChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.series.buckets.length != widget.series.buckets.length) {
      _selected = null;
    }
  }

  @override
  void dispose() {
    _grow.dispose();
    super.dispose();
  }

  int _indexAt(double x, double width) {
    final count = widget.series.buckets.length;
    final plot = width - _axisWidth;
    return ((x - _axisWidth) / plot * count).floor().clamp(0, count - 1);
  }

  void _select(int? index) {
    if (index == _selected) return;
    KarryamHaptics.selection();
    setState(() => _selected = index);
  }

  String _name(EarningsBucket b) {
    final at = b.start;
    if (widget.series.hourly) {
      return '${_hour(at.hour)} – ${_hour(at.hour + 1)}';
    }
    return '${_weekdays[at.weekday - 1]} ${at.day} ${_months[at.month - 1]}';
  }

  static String _trips(int n) => '$n ${n == 1 ? 'trip' : 'trips'}';

  String? _tick(int i) {
    final at = widget.series.buckets[i].start;
    if (widget.series.hourly) return i % 6 == 0 ? _hour(at.hour) : null;
    if (widget.series.buckets.length <= 7) return _weekdays[at.weekday - 1];
    // Counted back from today, so today is always labelled.
    final fromEnd = widget.series.buckets.length - 1 - i;
    return fromEnd % 7 == 0 ? '${at.day} ${_months[at.month - 1]}' : null;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final series = widget.series;
    final best = series.best;
    final shown = _selected ?? best;
    final bucket = shown == null ? null : series.buckets[shown];
    final unit = series.hourly ? 'hour' : 'day';

    final plotHeight = (widget.short ? 110 : 170).kp;
    return KarryamCard(
      padding: EdgeInsets.fromLTRB(20.kp, 24.kp, 20.kp, 18.kp),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Earnings by $unit',
            style: KarryamType.size(
              21,
              weight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          SizedBox(height: 6.kp),
          // One line that always reads out a bar: the best one until the
          // driver picks another.
          Text(
            bucket == null
                ? 'No completed trips in this period yet.'
                : '${_selected == null ? 'Best $unit: ' : ''}${_name(bucket)}'
                      ' · ${_naira(bucket.earnedKobo)}'
                      ' · ${_trips(bucket.trips)}',
            style: KarryamType.size(
              16,
              color: _selected == null
                  ? tokens.textSecondary
                  : tokens.textPrimary,
            ),
          ),
          SizedBox(height: 20.kp),
          LayoutBuilder(
            builder: (context, box) => Semantics(
              container: true,
              label: 'Earnings by $unit',
              value: [
                for (final b in series.buckets)
                  if (b.trips > 0)
                    '${_name(b)}, ${formatNaira(b.earnedKobo)}, ${_trips(b.trips)}',
              ].join('. '),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) {
                  final i = _indexAt(d.localPosition.dx, box.maxWidth);
                  _select(i == _selected ? null : i);
                },
                onHorizontalDragUpdate: (d) =>
                    _select(_indexAt(d.localPosition.dx, box.maxWidth)),
                child: AnimatedBuilder(
                  animation: _grow,
                  builder: (context, _) => CustomPaint(
                    size: Size(box.maxWidth, plotHeight + _labelHeight),
                    painter: _BarsPainter(
                      values: [for (final b in series.buckets) b.earnedKobo],
                      labels: [
                        for (var i = 0; i < series.buckets.length; i++)
                          _tick(i),
                      ],
                      selected: _selected,
                      progress: _grow.value,
                      axisWidth: _axisWidth,
                      labelHeight: _labelHeight,
                      // The brand teal is too faint against a white panel.
                      bar: tokens.brightness == Brightness.dark
                          ? tokens.accent
                          : const Color(0xFF00917E),
                      grid: tokens.border,
                      ink: tokens.textSecondary,
                      strongInk: tokens.textPrimary,
                      style: KarryamType.size(14),
                      scaler: MediaQuery.textScalerOf(
                        context,
                      ).clamp(maxScaleFactor: 1.15),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (!series.complete) ...[
            SizedBox(height: 8.kp),
            Text(
              'Drawn from your latest ${EarningsSeries.historyLimit} trips, '
              'so earlier days may be missing some.',
              style: KarryamType.size(14, color: tokens.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  const _BarsPainter({
    required this.values,
    required this.labels,
    required this.selected,
    required this.progress,
    required this.axisWidth,
    required this.labelHeight,
    required this.bar,
    required this.grid,
    required this.ink,
    required this.strongInk,
    required this.style,
    required this.scaler,
  });

  final List<int> values;
  final List<String?> labels;
  final int? selected;
  final double progress, axisWidth, labelHeight;
  final Color bar, grid, ink, strongInk;
  final TextStyle style;
  final TextScaler scaler;

  TextPainter _text(String value, Color color, {bool strong = false}) =>
      TextPainter(
        text: TextSpan(
          text: value,
          style: style.copyWith(
            color: color,
            fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textScaler: scaler,
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    // As the board: bars stop 12px short of the top line.
    final bottom = size.height - labelHeight;
    final ticks = earningsAxisTicks(values.fold(0, math.max));
    final top = ticks.last;
    double y(num kobo) => bottom - (bottom - 12.kp) * kobo / top;

    final line = Paint()
      ..color = grid
      ..strokeWidth = 1.5.kp;
    for (final tick in ticks) {
      canvas.drawLine(
        Offset(axisWidth, y(tick)),
        Offset(size.width, y(tick)),
        line,
      );
      final label = _text(_axisLabel(tick), ink);
      label.paint(
        canvas,
        Offset(axisWidth - 10.kp - label.width, y(tick) - label.height / 2),
      );
    }

    final slot = (size.width - axisWidth) / values.length;
    final width = math.max(4.kp, math.min(30.kp, slot * .62));
    final radius = Radius.circular(math.min(6.kp, width / 2));
    for (var i = 0; i < values.length; i++) {
      final centre = axisWidth + slot * (i + .5);
      // Bars rise one after another, left to right.
      final delay = values.length == 1 ? 0.0 : i / (values.length - 1) * .4;
      final t = Curves.easeOutCubic.transform(
        ((progress - delay) / .6).clamp(0.0, 1.0),
      );
      // Empty slots keep a 3px stub, as on the board.
      final height = math.max(3.kp, bottom - y(values[i])) * t;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(centre - width / 2, bottom - height, width, height),
          radius,
        ),
        Paint()
          ..color = selected == null || selected == i
              ? bar
              : bar.withValues(alpha: .35),
      );
      final name = labels[i];
      if (name != null) {
        final label = _text(
          name,
          selected == i ? strongInk : ink,
          strong: selected == i,
        );
        // The last of many labels hugs the right edge.
        final x = i == values.length - 1 && values.length > 7
            ? size.width - label.width
            : (centre - label.width / 2).clamp(
                axisWidth - 10.kp,
                size.width - label.width,
              );
        label.paint(canvas, Offset(x, bottom + 24.kp - label.height * .8));
      }
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.progress != progress ||
      old.selected != selected ||
      old.values != values ||
      old.bar != bar ||
      old.ink != ink ||
      old.scaler != scaler;
}
