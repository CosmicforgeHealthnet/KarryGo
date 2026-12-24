import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../core/contracts/vendor_contract.dart';
import '../state/finance_workspace_controller.dart';
import 'earnings_tab.dart' show naira;

// Insights: how the store is trading over a period. Same type scale and
// cards as Earnings: section 17, label 14, money 36, rows 15/13, cards 22.

class _I {
  _I(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark;
  final bool dark;
  Color get ink => dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
  Color get muted => dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
  Color get line => dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
  Color get card => dark ? const Color(0xFF202124) : Colors.white;
  Color get canvas => dark ? const Color(0xFF141517) : const Color(0xFFF8FAF8);
  Color get teal => dark ? const Color(0xFF00A3A3) : const Color(0xFF009595);
  Color get fill => const Color(0xFF00A3A3);
  Color get tint => dark ? const Color(0xFF103A3A) : const Color(0xFFDDF5F5);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
  Color get soft => dark ? const Color(0xFF2A2C30) : const Color(0xFFF0F3F4);
  Color get navy => dark ? const Color(0xFF8FA6C8) : const Color(0xFF1F3A5F);
  TextStyle t(double size, {FontWeight w = FontWeight.w400, Color? c}) =>
      TextStyle(fontSize: size, fontWeight: w, color: c ?? ink, height: 1.3);
  BoxDecoration box() => BoxDecoration(
    color: card,
    borderRadius: BorderRadius.circular(18),
    border: dark ? Border.all(color: line) : null,
    boxShadow: dark
        ? null
        : const [
            BoxShadow(
              color: Color(0x0A000000),
              blurRadius: 12,
              offset: Offset(0, 2),
            ),
          ],
  );
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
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

int _n(Object? v) => (v as num?)?.toInt() ?? 0;

/// ₦12k, ₦1.2m: short money for chart axes.
String _short(int kobo) {
  final v = kobo / 100;
  if (v >= 1000000)
    return '₦${(v / 1000000).toStringAsFixed(v >= 10000000 ? 0 : 1)}m';
  if (v >= 1000) return '₦${(v / 1000).toStringAsFixed(v >= 10000 ? 0 : 1)}k';
  return '₦${v.round()}';
}

String _hour(int h) => switch (h) {
  0 => '12am',
  12 => '12pm',
  _ => h < 12 ? '${h}am' : '${h - 12}pm',
};

String _reason(String code) => switch (code) {
  'OUT_OF_STOCK' || 'ITEM_UNAVAILABLE' => 'Out of stock',
  'STORE_CLOSED' || 'VENDOR_CLOSED' => 'Store closed',
  'TOO_BUSY' || 'VENDOR_BUSY' => 'Too busy',
  'CUSTOMER_REQUEST' || 'CUSTOMER_CANCELLED' => 'Customer cancelled',
  'PAYMENT_FAILED' => 'Payment failed',
  'NO_RIDER' => 'No rider found',
  'OTHER' => 'Other',
  _ => () {
    final t = code.replaceAll('_', ' ').toLowerCase();
    return t.isEmpty ? 'Other' : t[0].toUpperCase() + t.substring(1);
  }(),
};

/// The period's numbers: from the server, or worked out from the Earnings
/// rows when the server cannot be reached (and in the sample store).
class _Data {
  _Data(this.raw);
  final JsonObject raw;
  int get orders => _n(raw['orders']);
  int get cancelled => _n(raw['cancelled']);
  int get sales => _n(raw['sales_minor']);
  int get average => _n(raw['average_order_minor']);
  int get customers => _n(raw['customers']);
  int get newCustomers => _n(raw['new_customers']);
  int get repeat => _n(raw['repeat_customers']);
  int get previousSales => _n(raw['previous_sales_minor']);
  int get previousOrders => _n(raw['previous_orders']);
  List<JsonObject> get days =>
      (raw['days'] as List? ?? const []).map(jsonObject).toList();
  List<int> get hours => _ints(raw['hours'], 24);
  List<int> get weekdays => _ints(raw['weekdays'], 7);
  List<JsonObject> get top =>
      (raw['top_items'] as List? ?? const []).map(jsonObject).toList();
  List<JsonObject> get reasons =>
      (raw['cancel_reasons'] as List? ?? const []).map(jsonObject).toList();
  static List<int> _ints(Object? v, int length) {
    final list = (v as List? ?? const []).map(_n).toList();
    return list.length == length ? list : List.filled(length, 0);
  }

  factory _Data.fromEarnings(
    List<JsonObject> earnings,
    DateTime from,
    DateTime to,
  ) {
    final days = <String, JsonObject>{};
    for (
      var d = DateTime(from.year, from.month, from.day);
      d.isBefore(to);
      d = DateTime(d.year, d.month, d.day + 1)
    ) {
      days[_key(d)] = {'date': _key(d), 'orders': 0, 'sales_minor': 0};
    }
    final hours = List.filled(24, 0), weekdays = List.filled(7, 0);
    var orders = 0, sales = 0, prevOrders = 0, prevSales = 0;
    final span = to.difference(from);
    for (final e in earnings) {
      final at = DateTime.tryParse('${e['created_at'] ?? ''}')?.toLocal();
      if (at == null) continue;
      final value = _n(e['sales_minor']);
      if (!at.isBefore(from.subtract(span)) && at.isBefore(from)) {
        prevOrders++;
        prevSales += value;
      }
      if (at.isBefore(from) || !at.isBefore(to)) continue;
      orders++;
      sales += value;
      final day = days[_key(at)];
      if (day != null) {
        day['orders'] = _n(day['orders']) + 1;
        day['sales_minor'] = _n(day['sales_minor']) + value;
      }
      hours[at.hour]++;
      weekdays[at.weekday - 1]++;
    }
    return _Data({
      'orders': orders,
      'sales_minor': sales,
      'average_order_minor': orders == 0 ? 0 : sales ~/ orders,
      'previous_orders': prevOrders,
      'previous_sales_minor': prevSales,
      'days': days.values.toList(),
      'hours': hours,
      'weekdays': weekdays,
    });
  }

  static String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class InsightsScreen extends StatefulWidget {
  const InsightsScreen({
    super.key,
    required this.controller,
    required this.earnings,
    required this.show,
    this.sample = false,
  });
  final FinanceWorkspaceController controller;
  final List<JsonObject> earnings;
  final bool show;

  /// The sample store has no server: work from the sample earnings.
  final bool sample;
  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  int _days = 7;
  _Data? _data;
  bool _loading = true;
  bool _offline = false;
  int _request = 0;

  (DateTime, DateTime) get _window {
    final now = DateTime.now();
    final to = DateTime(now.year, now.month, now.day + 1);
    return (to.subtract(Duration(days: _days)), to);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ticket = ++_request;
    final (from, to) = _window;
    setState(() => _loading = true);
    _Data data;
    var offline = false;
    if (widget.sample) {
      data = _Data.fromEarnings(widget.earnings, from, to);
    } else {
      try {
        data = _Data(await widget.controller.loadInsights(from, to));
      } catch (_) {
        data = _Data.fromEarnings(widget.earnings, from, to);
        offline = true;
      }
    }
    if (!mounted || ticket != _request) return;
    setState(() {
      _data = data;
      _offline = offline;
      _loading = false;
    });
  }

  String _money(int kobo) => widget.show ? naira(kobo) : '₦••••';

  /// What the store kept and paid in fees over the same window.
  (int, int) get _earned {
    final (from, to) = _window;
    var earned = 0, fees = 0;
    for (final e in widget.earnings) {
      final at = DateTime.tryParse('${e['created_at'] ?? ''}')?.toLocal();
      if (at == null || at.isBefore(from) || !at.isBefore(to)) continue;
      earned += _n(e['earned_minor']);
      fees += _n(e['commission_minor']);
    }
    return (earned, fees);
  }

  @override
  Widget build(BuildContext context) {
    final m = _I(context);
    final data = _data;
    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text('Insights', style: m.t(17, w: FontWeight.w700)),
      ),
      body: RefreshIndicator(
        color: m.teal,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            _periods(m),
            const SizedBox(height: 16),
            if (_loading && data == null)
              const Padding(
                padding: EdgeInsets.only(top: 80),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (data == null || data.orders == 0)
              _empty(m)
            else ...[
              if (_offline)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Showing what this phone has. Pull down to try again.',
                    style: m.t(13, c: m.muted),
                  ),
                ),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: _loading ? .5 : 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _sections(m, data),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _periods(_I m) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final (days, label) in const [
          (1, 'Today'),
          (7, '7 days'),
          (30, '30 days'),
          (90, '90 days'),
        ])
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Material(
              color: _days == days ? m.tint : m.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: _days == days ? m.teal.withValues(alpha: .4) : m.line,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: _days == days
                    ? null
                    : () {
                        setState(() => _days = days);
                        _load();
                      },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  child: Text(
                    label,
                    style: m.t(14, c: _days == days ? m.teal : m.ink),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _empty(_I m) => Padding(
    padding: const EdgeInsets.only(top: 60),
    child: Column(
      children: [
        Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: m.fill, shape: BoxShape.circle),
            child: const Icon(
              Icons.insights_rounded,
              color: Colors.white,
              size: 24,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text('No orders yet', style: m.t(15, w: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(
          _days == 1
              ? 'Today\'s sales, busy hours and best sellers show up here.'
              : 'Sales, busy times and best sellers for this period show up here.',
          textAlign: TextAlign.center,
          style: m.t(13, c: m.muted),
        ),
      ],
    ),
  );

  String get _periodName => switch (_days) {
    1 => 'yesterday',
    7 => 'previous 7 days',
    30 => 'previous 30 days',
    _ => 'previous 90 days',
  };

  List<Widget> _sections(_I m, _Data d) {
    final (earned, fees) = _earned;
    final paid = d.orders - d.cancelled;
    return [
      _salesCard(m, d),
      const SizedBox(height: 12),
      Row(
        children: [
          _tile(
            m,
            'Orders',
            '$paid',
            note: _change(d.orders - d.cancelled, d.previousOrders),
          ),
          const SizedBox(width: 12),
          _tile(m, 'Average order', _money(d.average)),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          _tile(m, 'You earned', _money(earned)),
          const SizedBox(width: 12),
          _tile(m, 'Karryam fee', _money(fees)),
        ],
      ),
      if (d.top.isNotEmpty) ...[
        _title(m, 'Best sellers'),
        _bestSellers(m, d.top),
      ],
      _title(m, 'Busiest hours'),
      _hoursCard(m, d.hours),
      if (_days > 1) ...[
        _title(m, 'Busiest days'),
        _weekdaysCard(m, d.weekdays),
      ],
      if (d.customers > 0) ...[_title(m, 'Customers'), _customersCard(m, d)],
      if (d.cancelled > 0) ...[
        _title(m, 'Cancelled orders'),
        _cancelCard(m, d),
      ],
    ];
  }

  Widget _title(_I m, String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Text(text, style: m.t(16, w: FontWeight.w700)),
  );

  /// "▲ 12% vs previous 7 days", or null when there is nothing to compare.
  String? _change(int now, int before) {
    if (before <= 0) return null;
    final pct = ((now - before) / before * 100).round();
    if (pct == 0) return 'Same as $_periodName';
    return '${pct > 0 ? '▲' : '▼'} ${pct.abs()}% vs $_periodName';
  }

  Widget _tile(_I m, String label, String value, {String? note}) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(16),
      decoration: m.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: m.t(13, w: FontWeight.w500, c: m.muted),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: m.t(18, w: FontWeight.w700).copyWith(letterSpacing: -.2),
            ),
          ),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(
              note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: m.t(
                12,
                c: note.startsWith('▼')
                    ? m.red
                    : (note.startsWith('▲') ? m.teal : m.muted),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _salesCard(_I m, _Data d) {
    final change = _change(d.sales, d.previousSales);
    final up = change != null && change.startsWith('▲');
    final down = change != null && change.startsWith('▼');
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      decoration: m.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sales',
            style: m.t(14, w: FontWeight.w500, c: m.muted),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _money(d.sales),
              style: m.t(28, w: FontWeight.w700).copyWith(letterSpacing: -.6),
            ),
          ),
          if (change != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: (down ? m.red : (up ? m.teal : m.muted)).withValues(
                  alpha: .1,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                change,
                style: m.t(
                  12,
                  w: FontWeight.w600,
                  c: down ? m.red : (up ? m.teal : m.muted),
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          SizedBox(
            height: 170,
            child: _days == 1
                ? _bars(
                    m,
                    [for (final v in d.hours) v.toDouble()],
                    label: (i) => i % 6 == 0 ? _hour(i) : '',
                    tip: (i, v) =>
                        '${_hour(i)}\n${v.round()} ${v == 1 ? 'order' : 'orders'}',
                  )
                : _line(m, d.days),
          ),
        ],
      ),
    );
  }

  Widget _line(_I m, List<JsonObject> days) {
    final values = [for (final p in days) _n(p['sales_minor']).toDouble()];
    final top = values.fold<double>(0, math.max);
    final maxY = top <= 0 ? 100.0 : top * 1.2;
    final step = (days.length / 4).ceil().clamp(1, 1000);
    String dayLabel(int i) {
      final d = DateTime.tryParse('${days[i]['date']}');
      return d == null ? '' : '${d.day} ${_months[d.month - 1]}';
    }

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: (days.length - 1).toDouble(),
        minY: 0,
        maxY: maxY,
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: maxY / 4,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: m.line, strokeWidth: 1, dashArray: const [4, 4]),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: widget.show,
              reservedSize: 44,
              interval: maxY / 4,
              getTitlesWidget: (v, meta) => v == 0 || v >= maxY
                  ? const SizedBox.shrink()
                  : SideTitleWidget(
                      meta: meta,
                      child: Text(
                        _short(v.round()),
                        style: m.t(11, c: m.muted),
                      ),
                    ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 26,
              interval: 1,
              getTitlesWidget: (v, meta) {
                final i = v.round();
                if (i < 0 ||
                    i >= days.length ||
                    (i % step != 0 && i != days.length - 1)) {
                  return const SizedBox.shrink();
                }
                if (i != days.length - 1 && days.length - 1 - i < step / 2) {
                  return const SizedBox.shrink();
                }
                return SideTitleWidget(
                  meta: meta,
                  child: Text(
                    days.length <= 7
                        ? _weekdays[(DateTime.tryParse(
                                    '${days[i]['date']}',
                                  )?.weekday ??
                                  1) -
                              1]
                        : dayLabel(i),
                    style: m.t(11, c: m.muted),
                  ),
                );
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) =>
                m.dark ? const Color(0xFF2A2C30) : const Color(0xFF092339),
            getTooltipItems: (spots) => [
              for (final s in spots)
                LineTooltipItem(
                  '${dayLabel(s.x.round())}\n${_money(s.y.round())}',
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (var i = 0; i < values.length; i++)
                FlSpot(i.toDouble(), values[i]),
            ],
            isCurved: true,
            preventCurveOverShooting: true,
            color: m.fill,
            barWidth: 3,
            dotData: FlDotData(show: values.length <= 7),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  m.fill.withValues(alpha: .25),
                  m.fill.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Bars with the highest one in full aqua and the rest softer.
  Widget _bars(
    _I m,
    List<double> values, {
    required String Function(int) label,
    required String Function(int, double) tip,
  }) {
    final top = values.fold<double>(0, math.max);
    return BarChart(
      BarChartData(
        maxY: top <= 0 ? 1 : top * 1.15,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              getTitlesWidget: (v, meta) => SideTitleWidget(
                meta: meta,
                child: Text(label(v.round()), style: m.t(11, c: m.muted)),
              ),
            ),
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) =>
                m.dark ? const Color(0xFF2A2C30) : const Color(0xFF092339),
            getTooltipItem: (group, _, rod, _) => BarTooltipItem(
              tip(group.x, rod.toY),
              const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < values.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: values[i],
                  width: values.length > 12 ? 7 : 22,
                  color: values[i] == top && top > 0
                      ? m.fill
                      : m.fill.withValues(alpha: .35),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(4),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _hoursCard(_I m, List<int> hours) {
    final top = hours.fold(0, math.max);
    final peak = hours.indexOf(top);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      decoration: m.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            top == 0 ? 'No orders yet' : 'Busiest around ${_hour(peak)}',
            style: m.t(15, w: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text('Orders by hour of the day', style: m.t(13, c: m.muted)),
          const SizedBox(height: 16),
          SizedBox(
            height: 140,
            child: _bars(
              m,
              [for (final v in hours) v.toDouble()],
              label: (i) => i % 6 == 0 ? _hour(i) : '',
              tip: (i, v) =>
                  '${_hour(i)}\n${v.round()} ${v == 1 ? 'order' : 'orders'}',
            ),
          ),
        ],
      ),
    );
  }

  Widget _weekdaysCard(_I m, List<int> weekdays) {
    final top = weekdays.fold(0, math.max);
    const full = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      decoration: m.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            top == 0
                ? 'No orders yet'
                : '${full[weekdays.indexOf(top)]} is busiest',
            style: m.t(15, w: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text('Orders by day of the week', style: m.t(13, c: m.muted)),
          const SizedBox(height: 16),
          SizedBox(
            height: 140,
            child: _bars(
              m,
              [for (final v in weekdays) v.toDouble()],
              label: (i) => _weekdays[i],
              tip: (i, v) =>
                  '${full[i]}\n${v.round()} ${v == 1 ? 'order' : 'orders'}',
            ),
          ),
        ],
      ),
    );
  }

  Widget _bestSellers(_I m, List<JsonObject> items) {
    final top = items.map((i) => _n(i['quantity'])).fold(0, math.max);
    return Container(
      decoration: m.box(),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(height: 1, indent: 18, endIndent: 18, color: m.line),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == 0 ? m.fill : m.soft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${i + 1}',
                      style: m.t(
                        13,
                        w: FontWeight.w700,
                        c: i == 0 ? Colors.white : m.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${items[i]['name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: m.t(14, w: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: top == 0
                                ? 0
                                : _n(items[i]['quantity']) / top,
                            minHeight: 5,
                            color: m.fill,
                            backgroundColor: m.soft,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${_n(items[i]['quantity'])} sold',
                        style: m.t(14, w: FontWeight.w600),
                      ),
                      Text(
                        _money(_n(items[i]['sales_minor'])),
                        style: m.t(13, c: m.muted),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _customersCard(_I m, _Data d) {
    final returning = (d.customers - d.newCustomers).clamp(0, d.customers);
    Widget legend(Color color, String label, int value) => Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label, style: m.t(14, c: m.muted)),
        ),
        Text('$value', style: m.t(14, w: FontWeight.w600)),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: m.box(),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            height: 110,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PieChart(
                  PieChartData(
                    startDegreeOffset: -90,
                    sectionsSpace: 2,
                    centerSpaceRadius: 38,
                    sections: [
                      PieChartSectionData(
                        value: math.max(d.newCustomers, 0).toDouble(),
                        color: m.fill,
                        radius: 16,
                        showTitle: false,
                      ),
                      PieChartSectionData(
                        value: returning.toDouble(),
                        color: m.navy,
                        radius: 16,
                        showTitle: false,
                      ),
                    ],
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${d.customers}', style: m.t(18, w: FontWeight.w700)),
                    Text('people', style: m.t(11, c: m.muted)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              children: [
                legend(m.fill, 'New', d.newCustomers),
                const SizedBox(height: 12),
                legend(m.navy, 'Came back', returning),
                const SizedBox(height: 12),
                Divider(height: 1, color: m.line),
                const SizedBox(height: 12),
                legend(m.muted, 'Ordered more than once', d.repeat),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cancelCard(_I m, _Data d) {
    final rate = d.orders == 0 ? 0 : (d.cancelled / d.orders * 100).round();
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      decoration: m.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${d.cancelled} of ${d.orders} orders ($rate%)',
            style: m.t(15, w: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          for (final r in d.reasons)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(_reason('${r['code']}'), style: m.t(14)),
                  ),
                  Text(
                    '${_n(r['count'])}',
                    style: m.t(14, w: FontWeight.w600, c: m.red),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
