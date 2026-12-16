import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/format/money_format.dart';
import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_ui.dart';
import '../../home/ui/widgets/home_today_widgets.dart' show formatNairaCompact;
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

/// Even, round axis steps (in kobo) that cover [maxKobo]: 0, 5k, 10k, 15k.
List<int> earningsAxisTicks(int maxKobo) {
  final maxNaira = math.max(maxKobo / 100, 300);
  final rough = maxNaira / 3;
  final magnitude = math
      .pow(10, (math.log(rough) / math.ln10).floor())
      .toDouble();
  final step = [
    1,
    2,
    2.5,
    5,
    10,
  ].map((m) => m * magnitude).firstWhere((s) => s >= rough * .999);
  final count = (maxNaira / step - .001).ceil();
  return [for (var i = 0; i <= count; i++) (i * step * 100).round()];
}

/// Earnings over the chosen period as bars. Tap a bar, or slide along them,
/// to read one hour or day; tap it again to let go.
class EarningsChart extends StatefulWidget {
  const EarningsChart({super.key, required this.series});

  final EarningsSeries series;

  @override
  State<EarningsChart> createState() => _EarningsChartState();
}

class _EarningsChartState extends State<EarningsChart>
    with SingleTickerProviderStateMixin {
  static const _axisWidth = 46.0;
  static const _plotHeight = 150.0;
  static const _labelHeight = 24.0;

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
    final text = Theme.of(context).textTheme;
    final series = widget.series;
    final best = series.best;
    final shown = _selected ?? best;
    final bucket = shown == null ? null : series.buckets[shown];
    final unit = series.hourly ? 'hour' : 'day';

    return KarryamPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Earnings by $unit', style: text.titleMedium),
          SizedBox(height: tokens.space4),
          // One line that always reads out a bar: the best one until the
          // driver picks another.
          Text(
            bucket == null
                ? 'No completed trips in this period yet.'
                : '${_selected == null ? 'Best $unit: ' : ''}${_name(bucket)}'
                      ' · ${formatNaira(bucket.earnedKobo)}'
                      ' · ${_trips(bucket.trips)}',
            style: text.bodySmall?.copyWith(
              color: _selected == null
                  ? tokens.textSecondary
                  : tokens.textPrimary,
            ),
          ),
          SizedBox(height: tokens.space16),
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
                    size: Size(box.maxWidth, _plotHeight + _labelHeight),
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
                      style: text.bodySmall ?? const TextStyle(fontSize: 11),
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
            SizedBox(height: tokens.space8),
            Text(
              'Drawn from your latest ${EarningsSeries.historyLimit} trips, '
              'so earlier days may be missing some.',
              style: text.bodySmall?.copyWith(color: tokens.textSecondary),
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
            fontSize: 11,
            fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textScaler: scaler,
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    // Room for half of the top axis label.
    const top = 8.0;
    final bottom = size.height - labelHeight;
    final ticks = earningsAxisTicks(values.fold(0, math.max));
    double y(num kobo) => bottom - (bottom - top) * kobo / ticks.last;

    final line = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final tick in ticks) {
      canvas.drawLine(
        Offset(axisWidth, y(tick)),
        Offset(size.width, y(tick)),
        line,
      );
      final label = _text(formatNairaCompact(tick), ink);
      label.paint(
        canvas,
        Offset(axisWidth - 8 - label.width, y(tick) - label.height / 2),
      );
    }

    final slot = (size.width - axisWidth) / values.length;
    final width = math.min(24.0, math.max(2.0, slot - math.max(2, slot * .3)));
    for (var i = 0; i < values.length; i++) {
      final centre = axisWidth + slot * (i + .5);
      if (values[i] > 0) {
        // Bars rise one after another, left to right.
        final delay = values.length == 1 ? 0.0 : i / (values.length - 1) * .4;
        final t = Curves.easeOutCubic.transform(
          ((progress - delay) / .6).clamp(0.0, 1.0),
        );
        final height = math.max(2.0, bottom - y(values[i])) * t;
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(centre - width / 2, bottom - height, width, height),
            topLeft: Radius.circular(math.min(4, width / 2)),
            topRight: Radius.circular(math.min(4, width / 2)),
          ),
          Paint()
            ..color = selected == null || selected == i
                ? bar
                : bar.withValues(alpha: .35),
        );
      }
      if (selected == i) {
        // Marks the pick even on a day with no bar.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(centre, bottom + 3),
              width: math.max(width, 6),
              height: 3,
            ),
            const Radius.circular(2),
          ),
          Paint()..color = strongInk,
        );
      }
      final name = labels[i];
      if (name != null) {
        final label = _text(
          name,
          selected == i ? strongInk : ink,
          strong: selected == i,
        );
        final x = (centre - label.width / 2).clamp(
          axisWidth - 8,
          size.width - label.width,
        );
        label.paint(canvas, Offset(x, bottom + 8));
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
