import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/vendor_toast.dart';
import '../../dashboard/ui/home_sample.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../orders/ui/order_feedback_dialog.dart';
import '../state/finance_workspace_controller.dart';
import 'bank_account_screen.dart';
import 'finance_design.dart';
import 'withdrawal_history_screen.dart';
import 'withdrawal_request_screen.dart';

// Earnings: balance and pending first, then recent transactions (money
// that moved), then this period as a statement, then each order's money.
// Type: 24 title, 32 balance, 26 earned, 17 section, 15 row, 13 secondary.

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
  Color get brand => dark ? const Color(0xFF0E5E58) : const Color(0xFF00808A);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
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

String _time(DateTime? d) {
  if (d == null) return '';
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${_dayLabel(d)}, $h:${d.minute.toString().padLeft(2, '0')}${d.hour < 12 ? 'am' : 'pm'}';
}

int _n(Object? v) => (v as num?)?.toInt() ?? 0;

/// The short code people say: the last four characters.
String _code(Object? id) {
  final s = '${id ?? ''}'.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
  return '#${s.length > 4 ? s.substring(s.length - 4) : s}';
}

class _Sample {
  static final List<JsonObject> earnings = () {
    final now = DateTime.now();
    final rows = <JsonObject>[];
    var seed = 11;
    int next(int max) =>
        (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % max;
    for (var d = 0; d < 30; d++) {
      for (var i = 0; i < 2 + next(5); i++) {
        final sales = (3000 + next(9000)) * 100;
        final fee = (sales * .08).round();
        final at = DateTime(
          now.year,
          now.month,
          now.day,
          9 + next(11),
          next(60),
        ).subtract(Duration(days: d));
        if (at.isAfter(now)) continue;
        final refunded = next(25) == 0 ? sales - fee : 0;
        final earned = sales - fee - refunded;
        final released = d >= 2 ? earned : 0;
        rows.add({
          'vendor_order_id':
              'vo_${(40000 + rows.length * 37).toRadixString(16)}',
          'sales_minor': sales,
          'commission_minor': fee,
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
  static final List<JsonObject> transactions = [
    for (var i = 0; i < 9; i++)
      {
        'reference': 'tx_$i',
        'transaction_type': i == 2 ? 'withdrawal' : 'vendor_release',
        'side': i == 2 ? 'debit' : 'credit',
        'amount_kobo': i == 2 ? 5000000 : 350000 + i * 41000,
        'created_at': DateTime.now()
            .subtract(Duration(hours: i * 11 + 2))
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
  String _money(int kobo) => _show ? naira(kobo) : '••••';

  List<JsonObject> get _earnings => _sample ? _Sample.earnings : c.earnings;
  List<JsonObject> get _transactions =>
      _sample ? _Sample.transactions : c.transactions;
  int get _available => _sample ? 4825000 : _n(c.summary['available_kobo']);
  int get _pending => _sample
      ? _Sample.earnings.fold(0, (t, e) => t + _n(e['on_its_way_minor']))
      : _n(c.summary['pending_kobo']);

  List<JsonObject> _between(DateTime from, DateTime to) => [
    for (final e in _earnings)
      if (_when(e['created_at']) case final d?
          when !d.isBefore(from) && d.isBefore(to))
        e,
  ];
  int _sum(List<JsonObject> rows, String key) =>
      rows.fold(0, (t, e) => t + _n(e[key]));

  void _sampleNote() =>
      showVendorToast(context, 'Sample earnings. Nothing was sent.');

  Future<void> _withdraw() async {
    if (_sample) return _sampleNote();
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

  Future<void> _bank() async {
    if (_sample) return _sampleNote();
    await openPayoutAccount(context, widget.runtime);
    await c.load();
  }

  void _withdrawals() => _sample
      ? _sampleNote()
      : Navigator.push(
          context,
          setupRoute<void>(WithdrawalHistoryScreen(controller: c)),
        );

  Future<void> _retry() async {
    final ok = await c.retryOriginal();
    await widget.onChanged();
    if (!mounted) return;
    await showOrderFeedback(
      context,
      title: ok ? 'Request confirmed' : 'Still checking',
      message: ok
          ? financeStatusCopy(c.lastWithdrawal?['status'])
          : c.commandError ?? 'We still can’t confirm the earlier request.',
      success: ok,
      warning: !ok,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([c, widget.runtime]),
    builder: (context, _) {
      final m = _E(context);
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Earnings',
                    style: m
                        .t(24, w: FontWeight.w800)
                        .copyWith(letterSpacing: -.4),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  icon: Icon(Icons.more_horiz_rounded, color: m.ink),
                  onSelected: (v) => v == 'bank' ? _bank() : _withdrawals(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'bank', child: Text('Bank account')),
                    PopupMenuItem(
                      value: 'withdrawals',
                      child: Text('Withdrawals'),
                    ),
                  ],
                ),
              ],
            ),
            if (!_sample && (c.unknown || c.journalBlocked)) _recovery(m),
            const SizedBox(height: 12),
            _balance(m),
            const SizedBox(height: 28),
            _transactionsSection(m),
            const SizedBox(height: 28),
            _statement(m),
            const SizedBox(height: 28),
            _orders(m),
          ],
        ),
      );
    },
  );

  // ----- Balance -----

  Widget _balance(_E m) {
    const white = Colors.white;
    final white80 = Colors.white.withValues(alpha: .8);
    final loading =
        !_sample &&
        !c.fresh.contains('summary') &&
        c.loading.contains('summary');
    final noBank =
        !_sample && !c.loading.contains('banks') && c.activeBanks.isEmpty;
    final min = _sample ? 0 : c.withdrawalMin;
    final tooSmall = _available > 0 && min > 0 && _available < min;
    final can = _sample || (c.canWithdraw && !tooSmall);
    final note = !_sample && c.withdrawDenied
        ? 'Your role can’t withdraw.'
        : !_sample && (c.unknown || c.journalBlocked)
        ? 'Waiting for your last withdrawal to be checked.'
        : tooSmall
        ? 'You can withdraw from ${naira(min)}.'
        : null;
    return Container(
      decoration: BoxDecoration(
        color: m.brand,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Available balance',
                        style: m.t(13, w: FontWeight.w600, c: white80),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: _show ? 'Hide amounts' : 'Show amounts',
                      onPressed: widget.runtime.toggleBalances,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        _show
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 18,
                        color: white80,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: loading
                          ? const Align(
                              alignment: Alignment.centerLeft,
                              child: SizedBox.square(
                                dimension: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                  color: white,
                                ),
                              ),
                            )
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _show ? naira(_available) : 'Amounts hidden',
                                style: _show
                                    ? m
                                          .t(32, w: FontWeight.w800, c: white)
                                          .copyWith(letterSpacing: -.8)
                                    : m.t(20, w: FontWeight.w700, c: white80),
                              ),
                            ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: noBank ? _bank : (can ? _withdraw : null),
                      style: FilledButton.styleFrom(
                        backgroundColor: white,
                        foregroundColor: const Color(0xFF00707A),
                        disabledBackgroundColor: white.withValues(alpha: .3),
                        disabledForegroundColor: white80,
                        minimumSize: const Size(0, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: Text(noBank ? 'Add bank' : 'Withdraw'),
                    ),
                  ],
                ),
                if (note != null) ...[
                  const SizedBox(height: 6),
                  Text(note, style: m.t(13, c: white80)),
                ],
              ],
            ),
          ),
          Container(height: 1, color: white.withValues(alpha: .18)),
          InkWell(
            onTap: _pendingSheet,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 14, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pending  ${_money(_pending)}',
                          style: m.t(15, w: FontWeight.w700, c: white),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Moves to your balance when orders complete',
                          style: m.t(13, c: white80),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: white80),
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
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: m.box(),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  confirmed
                      ? 'Your withdrawal went through'
                      : 'Checking your last withdrawal',
                  style: m.t(15, w: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text('Your money is safe.', style: m.t(13, c: m.muted)),
              ],
            ),
          ),
          TextButton(
            onPressed: c.busy
                ? null
                : confirmed && c.journalBlocked
                ? c.clearConfirmedRecovery
                : c.pending != null && !c.journalBlocked
                ? _retry
                : null,
            child: Text(confirmed ? 'Done' : 'Check again'),
          ),
        ],
      ),
    );
  }

  // ----- Recent transactions -----

  Widget _section(
    _E m,
    String title, {
    VoidCallback? onAll,
    Widget? trailing,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: m.t(17, w: FontWeight.w700)),
        ),
        ?trailing,
        if (onAll != null)
          TextButton(
            onPressed: onAll,
            style: TextButton.styleFrom(
              foregroundColor: m.teal,
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('See all'),
          ),
      ],
    ),
  );

  Widget _transactionsSection(_E m) {
    final rows = _transactions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          m,
          'Recent transactions',
          onAll: rows.length > 5
              ? () => Navigator.push(
                  context,
                  setupRoute<void>(
                    _TransactionsScreen(
                      rows: rows,
                      show: _show,
                      withdrawals: c.withdrawals,
                      banks: c.banks,
                    ),
                  ),
                )
              : null,
        ),
        if (!_sample && c.errors['transactions'] != null)
          _empty(m, 'Couldn’t load transactions', 'Pull down to try again.')
        else if (rows.isEmpty)
          _empty(
            m,
            'No transactions yet',
            'Money in and out of your balance shows here.',
          )
        else
          Container(
            decoration: m.box(),
            child: Column(
              children: [
                for (var i = 0; i < math.min(5, rows.length); i++) ...[
                  if (i > 0) Divider(height: 1, indent: 64, color: m.line),
                  _TransactionRow(
                    row: rows[i],
                    show: _show,
                    withdrawals: c.withdrawals,
                    banks: c.banks,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _empty(_E m, String title, String note) => Container(
    padding: const EdgeInsets.all(18),
    decoration: m.box(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: m.t(15, w: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(note, style: m.t(13, c: m.muted)),
      ],
    ),
  );

  // ----- Statement -----

  String get _periodTitle => switch (_period) {
    _Period.today => 'Today',
    _Period.week => 'This week',
    _Period.month => 'This month',
  };

  Future<void> _pickPeriod() async {
    final m = _E(context);
    final picked = await showModalBottomSheet<_Period>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (p, label) in const [
              (_Period.today, 'Today'),
              (_Period.week, 'Last 7 days'),
              (_Period.month, 'Last 30 days'),
            ])
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(label, style: m.t(15, w: FontWeight.w600)),
                trailing: _period == p
                    ? Icon(Icons.check_rounded, color: m.teal)
                    : null,
                onTap: () => Navigator.pop(context, p),
              ),
            const SizedBox(height: 8),
          ],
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

  Widget _statement(_E m) {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final span = switch (_period) {
      _Period.today => 1,
      _Period.week => 7,
      _Period.month => 30,
    };
    final from = tomorrow.subtract(Duration(days: span));
    final rows = _between(from, tomorrow);
    final earned = _sum(rows, 'earned_minor');
    final sales = _sum(rows, 'sales_minor');
    final fees = _sum(rows, 'commission_minor');
    final refunds = _sum(rows, 'refunded_minor');
    // Bars: a week by day; a month as five six-day spans.
    final buckets = <(String, DateTime, DateTime)>[
      if (_period == _Period.week)
        for (var i = 6; i >= 0; i--)
          (
            _days[tomorrow.subtract(Duration(days: i + 1)).weekday - 1]
                .substring(0, 1),
            tomorrow.subtract(Duration(days: i + 1)),
            tomorrow.subtract(Duration(days: i)),
          ),
      if (_period == _Period.month)
        for (var i = 4; i >= 0; i--)
          (
            '${tomorrow.subtract(Duration(days: (i + 1) * 6)).day} ${_months[tomorrow.subtract(Duration(days: (i + 1) * 6)).month - 1]}',
            tomorrow.subtract(Duration(days: (i + 1) * 6)),
            tomorrow.subtract(Duration(days: i * 6)),
          ),
    ];
    final values = [
      for (final b in buckets) _sum(_between(b.$2, b.$3), 'earned_minor'),
    ];
    final top = values.fold(0, math.max);
    final sel = _bar != null && _bar! < values.length ? _bar : null;
    Widget line(String label, int value, {bool minus = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: m.t(15, c: m.muted)),
          ),
          Text(
            '${minus && _show ? '−' : ''}${_money(value)}',
            style: m.t(15, w: FontWeight.w600),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          m,
          _periodTitle,
          trailing: InkWell(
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
                  Text(switch (_period) {
                    _Period.today => 'Today',
                    _Period.week => 'Week',
                    _Period.month => 'Month',
                  }, style: m.t(13, w: FontWeight.w700)),
                  Icon(Icons.expand_more_rounded, size: 18, color: m.muted),
                ],
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          decoration: m.box(),
          child: rows.isEmpty
              ? Text(switch (_period) {
                  _Period.today => 'No sales yet today',
                  _Period.week => 'No sales this week yet',
                  _Period.month => 'No sales this month yet',
                }, style: m.t(15, w: FontWeight.w600, c: m.muted))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      sel == null
                          ? 'You earned'
                          : (_period == _Period.week
                                ? _dayLabel(buckets[sel].$2)
                                : '6 days from ${buckets[sel].$1}'),
                      style: m.t(13, c: m.muted),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _money(sel == null ? earned : values[sel]),
                        style: m
                            .t(26, w: FontWeight.w800)
                            .copyWith(letterSpacing: -.6),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Divider(height: 1, color: m.line),
                    const SizedBox(height: 6),
                    line(
                      '${rows.length} ${rows.length == 1 ? 'order' : 'orders'} · Sales',
                      sales,
                    ),
                    if (fees > 0) line('Karryam fee', fees, minus: true),
                    if (refunds > 0) line('Refunds', refunds, minus: true),
                    if (buckets.isNotEmpty && top > 0) ...[
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 110,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (var i = 0; i < buckets.length; i++)
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => setState(
                                    () => _bar = _bar == i ? null : i,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 220,
                                          ),
                                          height: values[i] == 0
                                              ? 3
                                              : math
                                                    .max(
                                                      8,
                                                      80 * values[i] / top,
                                                    )
                                                    .toDouble(),
                                          decoration: BoxDecoration(
                                            color: values[i] == 0
                                                ? m.line
                                                : (sel == null || sel == i
                                                      ? m.teal
                                                      : m.teal.withValues(
                                                          alpha: .3,
                                                        )),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          buckets[i].$1,
                                          maxLines: 1,
                                          style: m.t(
                                            12,
                                            w: sel == i
                                                ? FontWeight.w800
                                                : FontWeight.w600,
                                            c: sel == i ? m.ink : m.muted,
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
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  // ----- Orders -----

  Widget _orders(_E m) {
    final rows = _earnings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          m,
          'Orders',
          onAll: rows.length > 5
              ? () => Navigator.push(
                  context,
                  setupRoute<void>(_OrdersScreen(rows: rows, show: _show)),
                )
              : null,
        ),
        if (!_sample && c.errors['earnings'] != null)
          _empty(m, 'Couldn’t load orders', 'Pull down to try again.')
        else if (rows.isEmpty)
          _empty(
            m,
            'No paid orders yet',
            'Each paid order and what you earn from it shows here.',
          )
        else
          Container(
            decoration: m.box(),
            child: Column(
              children: [
                for (var i = 0; i < math.min(5, rows.length); i++) ...[
                  if (i > 0) Divider(height: 1, indent: 16, color: m.line),
                  _OrderRow(row: rows[i], show: _show),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _pendingSheet() async {
    final m = _E(context);
    final rows = [
      for (final e in _earnings)
        if (_n(e['on_its_way_minor']) > 0) e,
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
            Text('Pending', style: m.t(20, w: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              _money(_pending),
              style: m.t(26, w: FontWeight.w800).copyWith(letterSpacing: -.6),
            ),
            const SizedBox(height: 6),
            Text(
              'From orders that aren’t complete yet. Each moves to your balance when its order is complete.',
              style: m.t(13, c: m.muted).copyWith(height: 1.4),
            ),
            const SizedBox(height: 16),
            if (rows.isEmpty)
              Text('Nothing pending right now.', style: m.t(13, c: m.muted))
            else
              Container(
                decoration: m.box(),
                child: Column(
                  children: [
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i > 0) Divider(height: 1, indent: 16, color: m.line),
                      _OrderRow(row: rows[i], show: _show, pending: true),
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

/// A movement of money: + in teal, − out in ink; a status only when a
/// withdrawal isn't done.
class _TransactionRow extends StatelessWidget {
  const _TransactionRow({
    required this.row,
    required this.show,
    required this.withdrawals,
    required this.banks,
  });
  final JsonObject row;
  final bool show;
  final List<JsonObject> withdrawals, banks;

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final type = '${row['transaction_type'] ?? ''}'.toLowerCase();
    final credit = '${row['side']}'.toLowerCase() == 'credit';
    final withdrawal = type.contains('withdraw');
    final refund = type.contains('refund');
    final wd = withdrawal
        ? withdrawals
              .where((w) => w['reference'] == row['reference'])
              .firstOrNull
        : null;
    final bank = wd == null
        ? null
        : banks
              .where((b) => b['external_ref'] == wd['bank_account_id'])
              .firstOrNull;
    final title = withdrawal
        ? 'Withdrawal${bank == null ? '' : ' · ${bankNameForCode(bank['bank_code'])} ${bank['masked_account']}'}'
        : refund
        ? 'Refund'
        : credit
        ? 'Paid into balance'
        : 'Money out';
    final status = switch ('${wd?['status'] ?? ''}') {
      'pending' || 'processing' || 'requires_otp' => ('Sending', m.muted),
      'failed' => ('Failed', m.red),
      'reversed' => ('Returned', m.red),
      _ => null,
    };
    final when = _time(_when(row['created_at']));
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: m.soft, shape: BoxShape.circle),
            child: Icon(
              withdrawal
                  ? Icons.north_east_rounded
                  : refund
                  ? Icons.undo_rounded
                  : Icons.south_west_rounded,
              size: 18,
              color: credit ? m.teal : m.ink,
            ),
          ),
          const SizedBox(width: 14),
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
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: when,
                        style: m.t(13, c: m.muted),
                      ),
                      if (status != null)
                        TextSpan(
                          text: ' · ${status.$1}',
                          style: m.t(13, w: FontWeight.w600, c: status.$2),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            show
                ? '${credit ? '+' : '−'}${naira(_n(row['amount_kobo']))}'
                : '••••',
            style: m.t(
              15,
              w: FontWeight.w700,
              c: show ? (credit ? m.teal : m.ink) : m.muted,
            ),
          ),
        ],
      ),
    );
  }
}

/// One order's money: code and time, what it earned, and its state.
class _OrderRow extends StatelessWidget {
  const _OrderRow({
    required this.row,
    required this.show,
    this.pending = false,
  });
  final JsonObject row;
  final bool show, pending;

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final earned = _n(row['earned_minor']);
    final refunded = _n(row['refunded_minor']) > 0 && earned == 0;
    final waiting = _n(row['on_its_way_minor']) > 0;
    final amount = pending ? _n(row['on_its_way_minor']) : earned;
    final (state, color) = refunded
        ? ('Refunded', m.red)
        : waiting
        ? ('Pending', m.muted)
        : ('Paid in', m.muted);
    return InkWell(
      onTap: () => showEarningSheet(context, row, show: show),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: _code(row['vendor_order_id']),
                      style: m.t(15, w: FontWeight.w600),
                    ),
                    TextSpan(
                      text: '  ${_time(_when(row['created_at']))}',
                      style: m.t(13, c: m.muted),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  show ? '${amount > 0 ? '+' : ''}${naira(amount)}' : '••••',
                  style: m.t(
                    15,
                    w: FontWeight.w700,
                    c: refunded || !show ? m.muted : m.ink,
                  ),
                ),
                Text(
                  state,
                  style: m.t(12, w: FontWeight.w600, c: color),
                ),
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
  String money(int v) => show ? naira(v) : '••••';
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
                '${minus && show ? '−' : ''}${money(value)}',
                style: m.t(15, w: FontWeight.w600),
              ),
            ],
          ),
        );
  final earned = _n(row['earned_minor']);
  final refunded = _n(row['refunded_minor']);
  final pending = _n(row['on_its_way_minor']);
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
              'Order ${_code(row['vendor_order_id'])}',
              style: m.t(20, w: FontWeight.w800),
            ),
            Text(_time(_when(row['created_at'])), style: m.t(13, c: m.muted)),
            const SizedBox(height: 14),
            line('Sales', _n(row['sales_minor'])),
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
            const SizedBox(height: 10),
            Text(
              refunded > 0 && earned == 0
                  ? 'Refunded to the customer.'
                  : pending > 0
                  ? '${money(pending)} is pending. It moves to your balance when the order is complete.'
                  : 'Paid into your balance.',
              style: m.t(13, c: refunded > 0 && earned == 0 ? m.red : m.muted),
            ),
          ],
        ),
      ),
    ),
  );
}

Widget _dayGroups<T>(
  BuildContext context,
  List<T> rows,
  DateTime? Function(T) at,
  Widget Function(T) item,
) {
  final m = _E(context);
  final days = <String, List<T>>{};
  for (final r in rows) {
    final d = at(r);
    days.putIfAbsent(d == null ? 'Earlier' : _dayLabel(d), () => []).add(r);
  }
  return ListView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
    children: [
      for (final e in days.entries) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          child: Text(
            e.key,
            style: m.t(13, w: FontWeight.w700, c: m.muted),
          ),
        ),
        Container(
          decoration: m.box(),
          child: Column(
            children: [
              for (var i = 0; i < e.value.length; i++) ...[
                if (i > 0) Divider(height: 1, indent: 16, color: m.line),
                item(e.value[i]),
              ],
            ],
          ),
        ),
      ],
    ],
  );
}

Scaffold _listPage(BuildContext context, String title, Widget body) {
  final m = _E(context);
  return Scaffold(
    backgroundColor: m.canvas,
    appBar: AppBar(
      backgroundColor: m.canvas,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      title: Text(title, style: m.t(17, w: FontWeight.w700)),
    ),
    body: body,
  );
}

class _TransactionsScreen extends StatelessWidget {
  const _TransactionsScreen({
    required this.rows,
    required this.show,
    required this.withdrawals,
    required this.banks,
  });
  final List<JsonObject> rows, withdrawals, banks;
  final bool show;
  @override
  Widget build(BuildContext context) => _listPage(
    context,
    'Transactions',
    _dayGroups<JsonObject>(
      context,
      rows,
      (r) => _when(r['created_at']),
      (r) => _TransactionRow(
        row: r,
        show: show,
        withdrawals: withdrawals,
        banks: banks,
      ),
    ),
  );
}

class _OrdersScreen extends StatelessWidget {
  const _OrdersScreen({required this.rows, required this.show});
  final List<JsonObject> rows;
  final bool show;
  @override
  Widget build(BuildContext context) => _listPage(
    context,
    'Orders',
    _dayGroups<JsonObject>(
      context,
      rows,
      (r) => _when(r['created_at']),
      (r) => _OrderRow(row: r, show: show),
    ),
  );
}
