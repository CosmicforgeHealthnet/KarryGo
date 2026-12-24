import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/vendor_toast.dart';
import '../../dashboard/ui/home_sample.dart';
import '../../dashboard/ui/vendor_icons.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../orders/ui/order_detail_screen.dart' show shortOrderId;
import '../../orders/ui/order_feedback_dialog.dart';
import '../state/finance_workspace_controller.dart';
import 'bank_account_screen.dart';
import 'finance_design.dart';
import 'withdrawal_history_screen.dart';
import 'withdrawal_request_screen.dart';

// Earnings, in the order a vendor asks: how much can I take out, how much
// did I make, and what just happened. Balance first, then earnings with a
// labelled chart, then one activity list; the rarely used rows at the foot.
//
// Type scale: 24 page title, 32 balance, 26 earnings figure, 17 section,
// 15 row, 13 secondary, 12 tag. Edges 20, sections 24 apart.

class _E {
  _E(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark;
  final bool dark;
  Color get ink => dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
  Color get muted => dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
  Color get line => dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
  Color get card => dark ? const Color(0xFF202124) : Colors.white;
  Color get canvas => dark ? const Color(0xFF141517) : const Color(0xFFF8FAF8);
  Color get teal => dark ? const Color(0xFF45D7C4) : const Color(0xFF00808A);
  Color get deep => dark ? const Color(0xFF0F4F4A) : const Color(0xFF00707A);
  Color get tint => dark ? const Color(0xFF173430) : const Color(0xFFE2F2F3);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
  Color get onTeal => dark ? const Color(0xFF06201D) : Colors.white;
  Color get soft => dark ? const Color(0xFF2A2C30) : const Color(0xFFF0F3F4);
  TextStyle t(double size, {FontWeight w = FontWeight.w400, Color? c}) =>
      TextStyle(fontSize: size, fontWeight: w, color: c ?? ink, height: 1.25);
  BoxDecoration box() => BoxDecoration(
    color: card,
    borderRadius: BorderRadius.circular(20),
    border: dark ? Border.all(color: line) : null,
    boxShadow: dark
        ? null
        : [
            BoxShadow(
              color: const Color(0xFF092339).withValues(alpha: .05),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
  );
}

/// ₦12,500 from kobo; no decimals unless there are some.
String naira(num? kobo) {
  if (kobo == null) return '₦—';
  final negative = kobo < 0;
  final value = kobo.abs() / 100;
  final whole = value.truncate();
  final cents = ((value - whole) * 100).round();
  final digits = whole.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '${negative ? '−' : ''}₦$digits${cents == 0 ? '' : '.${cents.toString().padLeft(2, '0')}'}';
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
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

DateTime? _when(Object? raw) => DateTime.tryParse('${raw ?? ''}')?.toLocal();

String _clock(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${d.minute.toString().padLeft(2, '0')}${d.hour < 12 ? 'am' : 'pm'}';
}

String _dayLabel(DateTime d) {
  final now = DateTime.now();
  final diff = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
}

String _whenLine(DateTime? d) =>
    d == null ? '' : '${_dayLabel(d)}, ${_clock(d)}';

int _n(Object? v) => (v as num?)?.toInt() ?? 0;

/// One thing that happened to the money: an order paid, or a withdrawal.
class _Activity {
  _Activity.order(JsonObject row)
    : kind = 'order',
      data = row,
      at = _when(row['created_at']);
  _Activity.withdrawal(JsonObject row)
    : kind = 'withdrawal',
      data = row,
      at = _when(row['created_at']);
  final String kind;
  final JsonObject data;
  final DateTime? at;

  bool get refunded =>
      kind == 'order' &&
      _n(data['refunded_minor']) > 0 &&
      _n(data['earned_minor']) == 0;
  bool get partRefunded =>
      kind == 'order' &&
      _n(data['refunded_minor']) > 0 &&
      _n(data['earned_minor']) > 0;
}

/// A small status tag: the one place colour says what happened.
Widget _tag(_E m, String text, Color color) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
  decoration: BoxDecoration(
    color: color.withValues(alpha: m.dark ? .2 : .1),
    borderRadius: BorderRadius.circular(99),
  ),
  child: Text(
    text,
    style: m.t(12, w: FontWeight.w700, c: color),
  ),
);

/// Sample money for the sample switch.
class _Sample {
  static final List<JsonObject> earnings = () {
    final now = DateTime.now();
    final rows = <JsonObject>[];
    var seed = 7;
    int next(int max) =>
        (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % max;
    for (var d = 0; d < 30; d++) {
      final count = d == 0 ? 5 : 2 + next(6);
      for (var i = 0; i < count; i++) {
        final sales = (3000 + next(9000)) * 100;
        final commission = (sales * .08).round();
        final at = DateTime(
          now.year,
          now.month,
          now.day,
          9 + next(11),
          next(60),
        ).subtract(Duration(days: d));
        if (at.isAfter(now)) continue;
        final refunded = next(30) == 0 ? sales - commission : 0;
        final earned = sales - commission - refunded;
        final released = d >= 2 ? earned : 0;
        rows.add({
          'vendor_order_id':
              'vo_sample_${(1048 + rows.length).toRadixString(16)}',
          'sales_minor': sales,
          'discount_minor': 0,
          'commission_minor': commission,
          'delivery_minor': 0,
          'refunded_minor': refunded,
          'earned_minor': earned,
          'released_minor': released,
          'on_its_way_minor': earned - released,
          'created_at': at.toUtc().toIso8601String(),
        });
      }
    }
    rows.sort((a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'));
    return rows;
  }();
  static final List<JsonObject> withdrawals = [
    {
      'reference': 'wd_sample_1',
      'amount_kobo': 5000000,
      'status': 'paid',
      'bank_account_id': 'sample',
      'created_at': DateTime.now()
          .subtract(const Duration(days: 2, hours: 3))
          .toUtc()
          .toIso8601String(),
    },
  ];
}

enum _Period { today, week, month }

class EarningsTab extends StatefulWidget {
  const EarningsTab({
    super.key,
    required this.runtime,
    required this.controller,
    required this.onChanged,
  });
  final VendorRuntime runtime;
  final FinanceWorkspaceController controller;
  final Future<void> Function() onChanged;
  @override
  State<EarningsTab> createState() => _EarningsTabState();
}

class _EarningsTabState extends State<EarningsTab> {
  _Period _period = _Period.week;
  int? _bar;
  FinanceWorkspaceController get c => widget.controller;
  bool get _sample => HomeSample.on;
  bool get _show => widget.runtime.balancesVisible;
  String _hide(String v) => _show ? v : '₦••••';

  List<JsonObject> get _earnings => _sample ? _Sample.earnings : c.earnings;
  List<JsonObject> get _withdrawals =>
      _sample ? _Sample.withdrawals : c.withdrawals;
  int get _available => _sample ? 4825000 : _n(c.summary['available_kobo']);
  int get _onItsWay => _sample
      ? _Sample.earnings.fold(0, (t, e) => t + _n(e['on_its_way_minor']))
      : _n(c.summary['pending_kobo']);
  JsonObject? get _bank => _sample
      ? {'bank_code': '058', 'masked_account': '••4821'}
      : c.activeBanks.firstOrNull;

  List<_Activity> get _activity => [
    for (final e in _earnings) _Activity.order(e),
    for (final w in _withdrawals) _Activity.withdrawal(w),
  ]..sort((a, b) => (b.at ?? DateTime(2000)).compareTo(a.at ?? DateTime(2000)));

  List<JsonObject> _between(DateTime from, DateTime to) => [
    for (final e in _earnings)
      if (_when(e['created_at']) case final d?
          when !d.isBefore(from) && d.isBefore(to))
        e,
  ];

  int _sum(List<JsonObject> rows, String key) =>
      rows.fold(0, (t, e) => t + _n(e[key]));

  Future<void> _withdraw() async {
    if (_sample) {
      showVendorToast(context, 'Sample earnings. Nothing was sent.');
      return;
    }
    final reference = await Navigator.push<String>(
      context,
      setupRoute<String>(
        WithdrawalRequestScreen(runtime: widget.runtime, controller: c),
      ),
    );
    await widget.onChanged();
    if (reference != null && mounted) {
      await Navigator.push(
        context,
        setupRoute<void>(
          WithdrawalDetailScreen(controller: c, reference: reference),
        ),
      );
    }
  }

  Future<void> _addBank() async {
    if (_sample) {
      showVendorToast(context, 'Sample earnings.');
      return;
    }
    await openPayoutAccount(context, widget.runtime);
    await c.load();
  }

  Future<void> _retry() async {
    final accepted = await c.retryOriginal();
    await widget.onChanged();
    if (!mounted) return;
    await showOrderFeedback(
      context,
      title: accepted ? 'Request confirmed' : 'Still checking',
      message: accepted
          ? financeStatusCopy(c.lastWithdrawal?['status'])
          : c.commandError ??
                'We still can’t confirm the earlier request. New withdrawals stay paused until we can.',
      success: accepted,
      warning: !accepted,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([c, widget.runtime]),
    builder: (context, _) {
      final m = _E(context);
      final loading =
          !_sample &&
          !c.fresh.contains('summary') &&
          c.loading.contains('summary');
      return RefreshIndicator(
        color: m.teal,
        onRefresh: () async {
          await c.load();
          await widget.onChanged();
        },
        child: ListView(
          key: const PageStorageKey('earnings'),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            Text(
              'Earnings',
              style: m.t(24, w: FontWeight.w800).copyWith(letterSpacing: -.4),
            ),
            if (!_sample && (c.unknown || c.journalBlocked)) _recovery(m),
            const SizedBox(height: 16),
            _balance(m, loading),
            const SizedBox(height: 24),
            _earningsCard(m),
            const SizedBox(height: 24),
            _recent(m),
            const SizedBox(height: 24),
            _manage(m),
          ],
        ),
      );
    },
  );

  // ----- Balance -----

  Widget _balance(_E m, bool loading) {
    final min = _sample ? 0 : c.withdrawalMin;
    final noBank =
        !_sample && !c.loading.contains('banks') && c.activeBanks.isEmpty;
    final blocked =
        !_sample && (c.unknown || c.journalBlocked || c.withdrawDenied);
    final tooSmall = _available > 0 && min > 0 && _available < min;
    final can = _sample || (c.canWithdraw && !tooSmall);
    final note = blocked
        ? c.withdrawDenied
              ? 'Your role can’t withdraw. Ask the business owner.'
              : 'Waiting for your last withdrawal to be checked.'
        : tooSmall
        ? 'You can withdraw from ${naira(min)}.'
        : _available <= 0 && !noBank
        ? 'Money from completed orders lands here.'
        : null;
    final onTeal = m.dark ? const Color(0xFFE8FFFB) : Colors.white;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [m.teal, m.deep],
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Available balance',
                    style: m.t(
                      13,
                      w: FontWeight.w600,
                      c: onTeal.withValues(alpha: .85),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                customBorder: const CircleBorder(),
                onTap: widget.runtime.toggleBalances,
                child: Tooltip(
                  message: _show ? 'Hide amounts' : 'Show amounts',
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: VendorIcon(
                      _show ? VendorSymbol.eye : VendorSymbol.eyeOff,
                      size: 18,
                      color: onTeal.withValues(alpha: .85),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          loading
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: onTeal,
                    ),
                  ),
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _hide(naira(_available)),
                    style: m
                        .t(32, w: FontWeight.w800, c: onTeal)
                        .copyWith(letterSpacing: -.8),
                  ),
                ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: noBank ? _addBank : (can ? _withdraw : null),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF00707A),
                disabledBackgroundColor: Colors.white.withValues(alpha: .25),
                disabledForegroundColor: onTeal.withValues(alpha: .7),
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VendorIcon(
                    noBank ? VendorSymbol.bank : VendorSymbol.moneyOut,
                    size: 20,
                    color: noBank || can
                        ? const Color(0xFF00707A)
                        : onTeal.withValues(alpha: .7),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        noBank ? 'Add bank account to withdraw' : 'Withdraw',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (note != null) ...[
            const SizedBox(height: 8),
            Text(note, style: m.t(13, c: onTeal.withValues(alpha: .85))),
          ],
          const SizedBox(height: 10),
          InkWell(
            onTap: _onItsWaySheet,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  VendorIcon(
                    VendorSymbol.clock,
                    size: 18,
                    color: onTeal.withValues(alpha: .85),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: _hide(naira(_onItsWay)),
                            style: m.t(13, w: FontWeight.w700, c: onTeal),
                          ),
                          TextSpan(
                            text: ' on its way from orders in progress',
                            style: m.t(13, c: onTeal.withValues(alpha: .85)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: onTeal.withValues(alpha: .85),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recovery(_E m) {
    final confirmed = c.lastWithdrawal?['reference'] is String;
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      decoration: m.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const VendorIcon(VendorSymbol.clock, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  confirmed
                      ? 'Your withdrawal went through'
                      : 'Checking your last withdrawal',
                  style: m.t(15, w: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            confirmed
                ? 'Tap Done to finish, then you can withdraw again.'
                : 'We couldn’t confirm it went through. Your money is safe.',
            style: m.t(13, c: m.muted).copyWith(height: 1.4),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: c.busy
                ? null
                : confirmed && c.journalBlocked
                ? c.clearConfirmedRecovery
                : c.pending != null && !c.journalBlocked
                ? _retry
                : null,
            style: OutlinedButton.styleFrom(
              foregroundColor: m.teal,
              side: BorderSide(color: m.teal),
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(confirmed ? 'Done' : 'Check again'),
          ),
        ],
      ),
    );
  }

  // ----- Earnings -----

  String get _periodLabel => switch (_period) {
    _Period.today => 'Today',
    _Period.week => 'Last 7 days',
    _Period.month => 'Last 30 days',
  };

  Future<void> _pickPeriod() async {
    final m = _E(context);
    final picked = await showModalBottomSheet<_Period>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (p, label) in const [
                (_Period.today, 'Today'),
                (_Period.week, 'Last 7 days'),
                (_Period.month, 'Last 30 days'),
              ])
                ListTile(
                  title: Text(label, style: m.t(15, w: FontWeight.w600)),
                  trailing: _period == p
                      ? Icon(Icons.check_rounded, color: m.teal)
                      : null,
                  onTap: () => Navigator.pop(context, p),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _period = picked;
        _bar = null;
      });
    }
  }

  /// Bars: 7 days for a week, 5 spans of 6 days for a month.
  List<(String, DateTime, DateTime)> _buckets() {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    if (_period == _Period.month) {
      return [
        for (var i = 4; i >= 0; i--)
          () {
            final to = tomorrow.subtract(Duration(days: i * 6));
            final from = to.subtract(const Duration(days: 6));
            return ('${from.day} ${_months[from.month - 1]}', from, to);
          }(),
      ];
    }
    return [
      for (var i = 6; i >= 0; i--)
        () {
          final from = tomorrow.subtract(Duration(days: i + 1));
          return (
            _days[from.weekday - 1].substring(0, 1),
            from,
            from.add(const Duration(days: 1)),
          );
        }(),
    ];
  }

  Widget _earningsCard(_E m) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final span = switch (_period) {
      _Period.today => 1,
      _Period.week => 7,
      _Period.month => 30,
    };
    final from = today.subtract(Duration(days: span - 1));
    final to = today.add(const Duration(days: 1));
    final rows = _between(from, to);
    final earned = _sum(rows, 'earned_minor');
    final sales = _sum(rows, 'sales_minor');
    final fees = _sum(rows, 'commission_minor');
    final before = _sum(
      _between(from.subtract(Duration(days: span)), from),
      'earned_minor',
    );
    final change = before > 0 && earned > 0
        ? ((earned - before) / before * 100).round()
        : null;
    final buckets = _period == _Period.today
        ? const <(String, DateTime, DateTime)>[]
        : _buckets();
    final values = [
      for (final b in buckets) _sum(_between(b.$2, b.$3), 'earned_minor'),
    ];
    final top = values.fold(0, math.max);
    final selected = _bar != null && _bar! < values.length ? _bar! : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Your earnings', style: m.t(17, w: FontWeight.w700)),
            ),
            InkWell(
              onTap: _pickPeriod,
              borderRadius: BorderRadius.circular(99),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
                decoration: BoxDecoration(
                  color: m.soft,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_periodLabel, style: m.t(13, w: FontWeight.w700)),
                    Icon(Icons.expand_more_rounded, size: 18, color: m.muted),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          decoration: m.box(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (earned == 0 && rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    _period == _Period.today
                        ? 'No sales yet today'
                        : 'No sales in this period',
                    style: m.t(17, w: FontWeight.w700, c: m.muted),
                  ),
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _hide(
                            naira(selected == null ? earned : values[selected]),
                          ),
                          style: m
                              .t(26, w: FontWeight.w800)
                              .copyWith(letterSpacing: -.6),
                        ),
                      ),
                    ),
                    if (change != null && _show && selected == null) ...[
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '${change >= 0 ? '↑' : '↓'} ${change.abs()}%',
                          style: m.t(
                            13,
                            w: FontWeight.w700,
                            c: change >= 0 ? m.teal : m.muted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              const SizedBox(height: 4),
              Text(
                selected != null
                    ? (_period == _Period.month
                          ? '6 days from ${buckets[selected].$1}'
                          : _dayLabel(buckets[selected].$2))
                    : rows.isEmpty
                    ? 'Paid orders will show here'
                    : [
                        '${rows.length} ${rows.length == 1 ? 'order' : 'orders'}',
                        '${_hide(naira(sales))} sales',
                        if (fees > 0) '${_hide(naira(fees))} Karryam fee',
                      ].join(' · '),
                style: m.t(13, c: m.muted),
              ),
              if (buckets.isNotEmpty) ...[
                const SizedBox(height: 18),
                SizedBox(
                  height: 120,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < buckets.length; i++)
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                setState(() => _bar = _bar == i ? null : i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 260),
                                    curve: Curves.easeOutCubic,
                                    height: top == 0
                                        ? 6
                                        : math
                                              .max(6, 88 * values[i] / top)
                                              .toDouble(),
                                    decoration: BoxDecoration(
                                      color: selected == null
                                          ? (i == buckets.length - 1
                                                ? m.teal
                                                : m.teal.withValues(alpha: .4))
                                          : (selected == i
                                                ? m.teal
                                                : m.teal.withValues(
                                                    alpha: .25,
                                                  )),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    buckets[i].$1,
                                    maxLines: 1,
                                    style: m.t(
                                      12,
                                      w: selected == i
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      c: selected == i ? m.ink : m.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (selected == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Tap a bar to see its total',
                      textAlign: TextAlign.center,
                      style: m.t(12, c: m.muted),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ----- Recent activity -----

  Widget _recent(_E m) {
    final rows = _activity;
    final error =
        !_sample &&
        (c.errors['earnings'] != null && c.errors['withdrawals'] != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Recent activity',
                style: m.t(17, w: FontWeight.w700),
              ),
            ),
            if (rows.length > 6)
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  setupRoute<void>(
                    _ActivityScreen(rows: rows, show: _show, banks: c.banks),
                  ),
                ),
                style: TextButton.styleFrom(foregroundColor: m.teal),
                child: const Text('See all'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (error)
          _empty(
            m,
            VendorSymbol.receipt,
            'Couldn’t load your activity',
            'Pull down to try again.',
          )
        else if (rows.isEmpty)
          _empty(
            m,
            VendorSymbol.wallet,
            'Your first payment will show here',
            'When a customer pays for an order, you’ll see it here. Once the order is complete, the money moves to your balance.',
          )
        else
          Container(
            decoration: m.box(),
            child: Column(
              children: [
                for (var i = 0; i < math.min(6, rows.length); i++) ...[
                  if (i > 0) Divider(height: 1, indent: 66, color: m.line),
                  _ActivityRow(activity: rows[i], show: _show, banks: c.banks),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _empty(_E m, VendorSymbol icon, String title, String note) =>
      Container(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        decoration: m.box(),
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
              child: VendorIcon(icon, size: 26),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: m.t(15, w: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              note,
              textAlign: TextAlign.center,
              style: m.t(13, c: m.muted).copyWith(height: 1.4),
            ),
          ],
        ),
      );

  // ----- Manage -----

  Widget _manage(_E m) {
    final bank = _bank;
    final active = _withdrawals
        .where(
          (w) => const {
            'pending',
            'processing',
            'requires_otp',
          }.contains(w['status']),
        )
        .length;
    Widget row(
      VendorSymbol icon,
      String title,
      String value,
      VoidCallback onTap,
    ) => InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(
          children: [
            VendorIcon(icon, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Text(title, style: m.t(15, w: FontWeight.w600)),
            ),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: m.t(13, c: m.muted),
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: m.muted),
          ],
        ),
      ),
    );
    return Container(
      decoration: m.box(),
      child: Column(
        children: [
          row(
            VendorSymbol.history,
            'Withdrawals',
            active > 0 ? '$active in progress' : '',
            () => _sample
                ? showVendorToast(context, 'Sample earnings.')
                : Navigator.push(
                    context,
                    setupRoute<void>(WithdrawalHistoryScreen(controller: c)),
                  ),
          ),
          Divider(height: 1, indent: 52, color: m.line),
          row(
            VendorSymbol.bank,
            'Bank account',
            bank == null
                ? 'Add'
                : '${bankNameForCode(bank['bank_code'])} ${bank['masked_account'] ?? ''}',
            _addBank,
          ),
        ],
      ),
    );
  }

  Future<void> _onItsWaySheet() async {
    final m = _E(context);
    final rows = [
      for (final e in _earnings)
        if (_n(e['on_its_way_minor']) > 0) _Activity.order(e),
    ];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .6,
        maxChildSize: .9,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text('On its way', style: m.t(20, w: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
              'Money from orders that aren’t complete yet. It moves to your balance when each order is complete.',
              style: m.t(13, c: m.muted).copyWith(height: 1.4),
            ),
            const SizedBox(height: 14),
            Text(
              _hide(naira(_onItsWay)),
              style: m.t(26, w: FontWeight.w800).copyWith(letterSpacing: -.6),
            ),
            const SizedBox(height: 14),
            if (rows.isEmpty)
              Text('Nothing on its way right now.', style: m.t(13, c: m.muted))
            else
              Container(
                decoration: m.box(),
                child: Column(
                  children: [
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i > 0) Divider(height: 1, indent: 66, color: m.line),
                      _ActivityRow(
                        activity: rows[i],
                        show: _show,
                        banks: const [],
                        onItsWay: true,
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One line of activity: an order's money or a withdrawal, with one tag.
class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.activity,
    required this.show,
    required this.banks,
    this.onItsWay = false,
  });
  final _Activity activity;
  final bool show, onItsWay;
  final List<JsonObject> banks;

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final a = activity;
    final d = a.data;
    late final String title;
    late final int amount;
    late final VendorSymbol icon;
    late final (String, Color) tag;
    var sign = '';
    if (a.kind == 'withdrawal') {
      final bank = banks
          .where((b) => b['external_ref'] == d['bank_account_id'])
          .firstOrNull;
      title = bank == null
          ? 'Withdrawal to your bank'
          : 'Withdrawal to ${bankNameForCode(bank['bank_code'])} ${bank['masked_account']}';
      amount = _n(d['amount_kobo']);
      icon = VendorSymbol.moneyOut;
      sign = '−';
      tag = switch ('${d['status']}') {
        'paid' => ('Sent', m.muted),
        'failed' => ('Failed', m.red),
        'reversed' => ('Returned', m.red),
        _ => ('Sending', m.muted),
      };
    } else {
      title = 'Order #${shortOrderId('${d['vendor_order_id']}')}';
      icon = a.refunded ? VendorSymbol.refund : VendorSymbol.receipt;
      amount = onItsWay ? _n(d['on_its_way_minor']) : _n(d['earned_minor']);
      sign = amount > 0 ? '+' : '';
      tag = a.refunded
          ? ('Refunded', m.red)
          : _n(d['on_its_way_minor']) > 0
          ? ('On its way', m.muted)
          : ('Paid in', m.teal);
    }
    return InkWell(
      onTap: a.kind == 'order'
          ? () => showEarningSheet(context, d, show: show)
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: a.refunded
                    ? m.red.withValues(alpha: m.dark ? .16 : .08)
                    : m.soft,
                shape: BoxShape.circle,
              ),
              child: VendorIcon(icon, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: m.t(15, w: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(_whenLine(a.at), style: m.t(13, c: m.muted)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  show ? '$sign${naira(amount)}' : '₦••••',
                  style: m.t(
                    15,
                    w: FontWeight.w700,
                    c: a.refunded ? m.muted : m.ink,
                  ),
                ),
                const SizedBox(height: 4),
                _tag(m, tag.$1, tag.$2),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One order's money as a receipt.
Future<void> showEarningSheet(
  BuildContext context,
  JsonObject row, {
  required bool show,
}) {
  final m = _E(context);
  final at = _when(row['created_at']);
  String money(int v) => show ? naira(v) : '₦••••';
  Widget line(String label, int value, {bool minus = false}) => value == 0
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(
            children: [
              Expanded(
                child: Text(label, style: m.t(15, c: m.muted)),
              ),
              Text(
                '${minus ? '−' : ''}${money(value)}',
                style: m.t(15, w: FontWeight.w600),
              ),
            ],
          ),
        );
  final earned = _n(row['earned_minor']);
  final refunded = _n(row['refunded_minor']);
  final onItsWay = _n(row['on_its_way_minor']);
  final (statusText, statusIcon, statusColor) = refunded > 0 && earned == 0
      ? ('Refunded to the customer', VendorSymbol.refund, m.red)
      : onItsWay > 0
      ? (
          '${money(onItsWay)} on its way to your balance',
          VendorSymbol.clock,
          m.muted,
        )
      : ('Paid into your balance', VendorSymbol.success, m.teal);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Order #${shortOrderId('${row['vendor_order_id']}')}',
              style: m.t(20, w: FontWeight.w800),
            ),
            if (at != null) Text(_whenLine(at), style: m.t(13, c: m.muted)),
            const SizedBox(height: 16),
            line('Order total', _n(row['sales_minor'])),
            line('Your discount', _n(row['discount_minor']), minus: true),
            line('Karryam fee', _n(row['commission_minor']), minus: true),
            line('Delivery', _n(row['delivery_minor'])),
            line('Refunded', refunded, minus: true),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Divider(height: 1, color: m.line),
            ),
            Row(
              children: [
                Expanded(
                  child: Text('You get', style: m.t(17, w: FontWeight.w700)),
                ),
                Text(
                  money(earned),
                  style: m
                      .t(
                        26,
                        w: FontWeight.w800,
                        c: earned > 0 ? m.teal : m.muted,
                      )
                      .copyWith(letterSpacing: -.6),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: m.soft,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  VendorIcon(
                    statusIcon,
                    size: 20,
                    color: statusColor == m.muted ? null : statusColor,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(statusText, style: m.t(13, w: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ActivityScreen extends StatelessWidget {
  const _ActivityScreen({
    required this.rows,
    required this.show,
    required this.banks,
  });
  final List<_Activity> rows;
  final bool show;
  final List<JsonObject> banks;
  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final days = <String, List<_Activity>>{};
    for (final r in rows) {
      days
          .putIfAbsent(r.at == null ? 'Earlier' : _dayLabel(r.at!), () => [])
          .add(r);
    }
    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text('Activity', style: m.t(17, w: FontWeight.w700)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          for (final entry in days.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
              child: Text(
                entry.key,
                style: m.t(13, w: FontWeight.w700, c: m.muted),
              ),
            ),
            Container(
              decoration: m.box(),
              child: Column(
                children: [
                  for (var i = 0; i < entry.value.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 66, color: m.line),
                    _ActivityRow(
                      activity: entry.value[i],
                      show: show,
                      banks: banks,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
