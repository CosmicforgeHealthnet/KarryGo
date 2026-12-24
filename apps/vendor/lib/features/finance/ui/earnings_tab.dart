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

// The Earnings tab: what the business made, what it can withdraw, and
// what is still on its way, then each order's money and every movement.

/// The Earnings look: the app's teal, navy ink and quiet greys.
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
  Color get tint => dark ? const Color(0xFF173430) : const Color(0xFFE2F2F3);
  Color get amber => dark ? const Color(0xFFF5B85C) : const Color(0xFFB45309);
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
  final m = d.minute.toString().padLeft(2, '0');
  return '$h:$m${d.hour < 12 ? 'am' : 'pm'}';
}

/// "Today", "Yesterday", "Mon 21 Dec".
String _dayLabel(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
}

/// "Order ·1048": the tail of the order reference, the part people say.
String _orderName(Object? id) {
  final s = '${id ?? ''}'.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  return s.isEmpty
      ? 'Order'
      : 'Order ·${s.substring(math.max(0, s.length - 4)).toUpperCase()}';
}

int _n(Object? v) => (v as num?)?.toInt() ?? 0;

/// Sample money for the sample switch: a month of orders and a wallet.
class _Sample {
  static final List<JsonObject> earnings = () {
    final now = DateTime.now();
    final rows = <JsonObject>[];
    var seed = 7;
    int next(int max) =>
        (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % max;
    for (var d = 0; d < 30; d++) {
      final count = d == 0 ? 6 : 2 + next(7);
      for (var i = 0; i < count; i++) {
        final sales = (3000 + next(9000)) * 100;
        final commission = (sales * .1).round();
        final at = DateTime(
          now.year,
          now.month,
          now.day,
          9 + next(12),
          next(60),
        ).subtract(Duration(days: d));
        if (at.isAfter(now)) continue;
        final refunded = next(25) == 0 ? sales ~/ 2 : 0;
        final earned = sales - commission - refunded;
        final released = d >= 2 ? earned : (d == 1 && i.isEven ? earned : 0);
        rows.add({
          'vendor_order_id': 'vo_sample_${1000 + rows.length}',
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

  static int get pending =>
      earnings.fold(0, (t, e) => t + _n(e['on_its_way_minor']));

  static final List<JsonObject> movements = [
    for (var i = 0; i < 8; i++)
      {
        'reference': 'tx_$i',
        'side': i == 3 ? 'DEBIT' : 'CREDIT',
        'amount_kobo': i == 3 ? 5000000 : 420000 + i * 37000,
        'memo': i == 3 ? 'Withdrawal to GTBank ••4821' : 'Order payment',
        'created_at': DateTime.now()
            .subtract(Duration(hours: i * 9 + 1))
            .toUtc()
            .toIso8601String(),
      },
  ];
}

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
  int _period = 1; // 0 today, 1 week, 2 month
  FinanceWorkspaceController get c => widget.controller;
  bool get _sample => HomeSample.on;
  bool get _show => widget.runtime.balancesVisible;

  List<JsonObject> get _earnings => _sample ? _Sample.earnings : c.earnings;
  List<JsonObject> get _movements =>
      _sample ? _Sample.movements : c.transactions;
  int get _available => _sample ? 4825000 : _n(c.summary['available_kobo']);
  int get _pending => _sample ? _Sample.pending : _n(c.summary['pending_kobo']);

  String _hide(String value) => _show ? value : '₦••••';

  /// The window for a period, and the one before it to compare with.
  (DateTime, DateTime, DateTime) _window(int period) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final days = switch (period) {
      0 => 1,
      1 => 7,
      _ => 30,
    };
    final start = today.subtract(Duration(days: days - 1));
    return (
      start,
      today.add(const Duration(days: 1)),
      start.subtract(Duration(days: days)),
    );
  }

  List<JsonObject> _between(DateTime from, DateTime to) => [
    for (final e in _earnings)
      if (_when(e['created_at']) case final d?
          when !d.isBefore(from) && d.isBefore(to))
        e,
  ];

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
      final (from, to, prevFrom) = _window(_period);
      final current = _between(from, to);
      final previous = _between(prevFrom, from);
      final earned = current.fold(0, (t, e) => t + _n(e['earned_minor']));
      final before = previous.fold(0, (t, e) => t + _n(e['earned_minor']));
      final sales = current.fold(0, (t, e) => t + _n(e['sales_minor']));
      final fees = current.fold(0, (t, e) => t + _n(e['commission_minor']));
      final loading =
          !_sample &&
          c.loading.contains('summary') &&
          !c.fresh.contains('summary');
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
                        .t(28, w: FontWeight.w800)
                        .copyWith(letterSpacing: -.6),
                  ),
                ),
                IconButton(
                  tooltip: _show ? 'Hide amounts' : 'Show amounts',
                  onPressed: widget.runtime.toggleBalances,
                  icon: Icon(
                    _show
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    color: m.muted,
                  ),
                ),
              ],
            ),
            if (!_sample && (c.unknown || c.journalBlocked)) _recovery(m),
            const SizedBox(height: 10),
            _periods(m),
            const SizedBox(height: 14),
            _hero(m, earned, before, sales, fees, current.length),
            const SizedBox(height: 14),
            loading ? _skeleton(m, 150) : _wallet(m),
            const SizedBox(height: 14),
            _shortcuts(m),
            _orders(m),
            _activity(m),
          ],
        ),
      );
    },
  );

  Widget _skeleton(_E m, double height) => Container(
    height: height,
    decoration: m.box(),
    alignment: Alignment.center,
    child: SizedBox.square(
      dimension: 24,
      child: CircularProgressIndicator(strokeWidth: 2.4, color: m.teal),
    ),
  );

  Widget _recovery(_E m) {
    final confirmed = c.lastWithdrawal?['reference'] is String;
    final body = c.pending?['body'] as Map?;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: m.amber.withValues(alpha: m.dark ? .16 : .08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: m.amber.withValues(alpha: .35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hourglass_top_rounded, color: m.amber),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  confirmed
                      ? 'Your withdrawal went through'
                      : 'Checking your last withdrawal',
                  style: m.t(16, w: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            confirmed
                ? 'Tap Done to finish. Then you can withdraw again.'
                : 'We couldn’t confirm it went through${body == null ? '' : ' (${naira(body['amount_kobo'] as num?)})'}. Your money is safe. Check again before withdrawing more.',
            style: m.t(14, c: m.muted).copyWith(height: 1.4),
          ),
          if (c.commandError != null) ...[
            const SizedBox(height: 6),
            Text(c.commandError!, style: m.t(13, c: m.amber)),
          ],
          const SizedBox(height: 12),
          FilledButton(
            onPressed: c.busy
                ? null
                : confirmed && c.journalBlocked
                ? c.clearConfirmedRecovery
                : c.pending != null && !c.journalBlocked
                ? _retry
                : null,
            style: FilledButton.styleFrom(
              backgroundColor: m.amber,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(46),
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

  Widget _periods(_E m) {
    Widget pill(int i, String label) {
      final on = _period == i;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _period = i),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? m.card : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              boxShadow: on
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: m.dark ? .3 : .07,
                        ),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Text(
              label,
              style: m.t(14, w: FontWeight.w700, c: on ? m.ink : m.muted),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: m.soft,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: [pill(0, 'Today'), pill(1, '7 days'), pill(2, '30 days')],
      ),
    );
  }

  Widget _hero(_E m, int earned, int before, int sales, int fees, int orders) {
    final change = before > 0
        ? ((earned - before) / before * 100).round()
        : null;
    final (from, to, _) = _window(_period == 0 ? 1 : _period);
    // Bars: one per day; "today" shows the last 7 days with today marked.
    final days = (to.difference(from).inDays);
    final bars = <(DateTime, int)>[
      for (var i = 0; i < days; i++)
        () {
          final day = from.add(Duration(days: i));
          final total = _between(
            day,
            day.add(const Duration(days: 1)),
          ).fold(0, (t, e) => t + _n(e['earned_minor']));
          return (day, total);
        }(),
    ];
    final top = bars.fold(0, (t, b) => math.max(t, b.$2));
    final today = DateTime.now();
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            m.tint,
            m.tint.withValues(alpha: m.dark ? .45 : .5),
          ],
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (_period) {
            0 => 'You earned today',
            1 => 'You earned in the last 7 days',
            _ => 'You earned in the last 30 days',
          }, style: m.t(14, w: FontWeight.w600, c: m.muted)),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _hide(naira(earned)),
                    style: m
                        .t(34, w: FontWeight.w800)
                        .copyWith(letterSpacing: -1),
                  ),
                ),
              ),
              if (change != null && _show) ...[
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: (change >= 0 ? m.teal : m.amber).withValues(
                        alpha: m.dark ? .22 : .12,
                      ),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      '${change >= 0 ? '↑' : '↓'} ${change.abs()}%',
                      style: m.t(
                        12.5,
                        w: FontWeight.w800,
                        c: change >= 0 ? m.teal : m.amber,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            orders == 0
                ? 'No paid orders yet'
                : '$orders ${orders == 1 ? 'order' : 'orders'} · ${_hide(naira(sales))} sales · ${_hide(naira(fees))} Karryam fee',
            style: m.t(13.5, c: m.muted),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 72,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (day, total) in bars)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: bars.length > 10 ? 1.2 : 4,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 300),
                            curve: Curves.easeOutCubic,
                            height: top == 0
                                ? 4
                                : math.max(4, 52 * total / top).toDouble(),
                            decoration: BoxDecoration(
                              color:
                                  day.day == today.day &&
                                      day.month == today.month
                                  ? m.teal
                                  : m.teal.withValues(alpha: .35),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          if (bars.length <= 10) ...[
                            const SizedBox(height: 6),
                            Text(
                              _days[day.weekday - 1].substring(0, 1),
                              style: m.t(11, w: FontWeight.w600, c: m.muted),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _wallet(_E m) {
    final noBank =
        !_sample &&
        !c.loading.contains('banks') &&
        c.errors['banks'] == null &&
        c.activeBanks.isEmpty;
    final can = _sample || c.canWithdraw;
    final under =
        !_sample &&
        c.withdrawalMin > 0 &&
        _available > 0 &&
        _available < c.withdrawalMin;
    final reason = _sample || can
        ? null
        : c.unknown || c.journalBlocked
        ? 'Waiting for your last withdrawal to be checked'
        : c.withdrawDenied
        ? 'Your role can’t withdraw. Ask the business owner.'
        : c.errors['summary'] != null || c.errors['banks'] != null
        ? 'Couldn’t load your wallet. Pull down to refresh.'
        : under
        ? 'You can withdraw from ${naira(c.withdrawalMin)}'
        : _available <= 0
        ? null
        : null;
    return Container(
      decoration: m.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Available to withdraw',
                        style: m.t(13.5, w: FontWeight.w600, c: m.muted),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _hide(naira(_available)),
                          style: m
                              .t(26, w: FontWeight.w800)
                              .copyWith(letterSpacing: -.6),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: can && !noBank ? _withdraw : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: m.teal,
                    foregroundColor: m.onTeal,
                    disabledBackgroundColor: m.soft,
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  icon: const Icon(Icons.north_east_rounded, size: 18),
                  label: const Text('Withdraw'),
                ),
              ],
            ),
          ),
          if (noBank)
            Material(
              color: m.tint.withValues(alpha: m.dark ? .5 : .55),
              child: InkWell(
                onTap: _addBank,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.account_balance_outlined, color: m.teal),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Add your bank account to withdraw',
                          style: m.t(14.5, w: FontWeight.w700, c: m.teal),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: m.teal),
                    ],
                  ),
                ),
              ),
            )
          else if (reason != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Text(reason, style: m.t(13, c: m.muted)),
            ),
          Divider(height: 1, color: m.line),
          InkWell(
            onTap: _onItsWay,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: m.soft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.schedule_rounded,
                      size: 18,
                      color: m.muted,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('On its way', style: m.t(15, w: FontWeight.w600)),
                        Text(
                          'From orders still being completed',
                          style: m.t(12.5, c: m.muted),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    _hide(naira(_pending)),
                    style: m.t(15.5, w: FontWeight.w700),
                  ),
                  Icon(Icons.chevron_right_rounded, color: m.muted),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _shortcuts(_E m) {
    final active = _sample
        ? 1
        : c.withdrawals
              .where(
                (w) => const {
                  'pending',
                  'processing',
                  'requires_otp',
                }.contains(w['status']),
              )
              .length;
    final bank = _sample
        ? {
            'resolved_account_name': 'Mama Put Ltd',
            'masked_account': '••••4821',
            'bank_code': '058',
          }
        : c.activeBanks.firstOrNull;
    Widget tile(IconData icon, String title, String note, VoidCallback onTap) =>
        Expanded(
          child: Material(
            color: m.card,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: onTap,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: m.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: m.teal, size: 22),
                    const SizedBox(height: 10),
                    Text(title, style: m.t(15, w: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: m.t(12.5, c: m.muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    return Row(
      children: [
        tile(
          Icons.receipt_long_outlined,
          'Withdrawals',
          active > 0 ? '$active in progress' : 'See every transfer',
          () => _sample
              ? showVendorToast(context, 'Sample earnings.')
              : Navigator.push(
                  context,
                  setupRoute<void>(WithdrawalHistoryScreen(controller: c)),
                ),
        ),
        const SizedBox(width: 12),
        tile(
          Icons.account_balance_outlined,
          'Bank account',
          bank == null
              ? 'Not added yet'
              : '${bankNameForCode(bank['bank_code'])} ${bank['masked_account'] ?? ''}',
          () => _sample
              ? showVendorToast(context, 'Sample earnings.')
              : _addBank(),
        ),
      ],
    );
  }

  Widget _section(_E m, String title, {VoidCallback? onAll}) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 26, 2, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: m.t(18, w: FontWeight.w800)),
        ),
        if (onAll != null)
          TextButton(
            onPressed: onAll,
            style: TextButton.styleFrom(foregroundColor: m.teal),
            child: const Text('See all'),
          ),
      ],
    ),
  );

  Widget _orders(_E m) {
    final rows = _earnings;
    final error = !_sample ? c.errors['earnings'] : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          m,
          'Orders',
          onAll: rows.length > 5
              ? () => Navigator.push(
                  context,
                  setupRoute<void>(
                    _EarningsListScreen(rows: rows, show: _show),
                  ),
                )
              : null,
        ),
        if (error != null)
          _note(
            m,
            Icons.cloud_off_rounded,
            'Couldn’t load your orders’ money. Pull down to refresh.',
          )
        else if (rows.isEmpty)
          _note(
            m,
            Icons.receipt_long_outlined,
            'When customers pay for orders, you’ll see what each one made here.',
          )
        else
          Container(
            decoration: m.box(),
            child: Column(
              children: [
                for (var i = 0; i < math.min(5, rows.length); i++) ...[
                  if (i > 0) Divider(height: 1, indent: 64, color: m.line),
                  _EarningRow(row: rows[i], show: _show),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _activity(_E m) {
    final rows = _movements;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          m,
          'Money in and out',
          onAll: rows.length > 5
              ? () => Navigator.push(
                  context,
                  setupRoute<void>(_MovementsScreen(rows: rows, show: _show)),
                )
              : null,
        ),
        if (!_sample && c.errors['transactions'] != null)
          _note(
            m,
            Icons.cloud_off_rounded,
            'Couldn’t load your wallet activity. Pull down to refresh.',
          )
        else if (rows.isEmpty)
          _note(
            m,
            Icons.swap_vert_rounded,
            'Payments in and withdrawals out will show here.',
          )
        else
          Container(
            decoration: m.box(),
            child: Column(
              children: [
                for (var i = 0; i < math.min(5, rows.length); i++) ...[
                  if (i > 0) Divider(height: 1, indent: 64, color: m.line),
                  _MovementRow(row: rows[i], show: _show),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _note(_E m, IconData icon, String text) => Container(
    padding: const EdgeInsets.all(18),
    decoration: m.box(),
    child: Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
          child: Icon(icon, color: m.teal, size: 20),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(text, style: m.t(14, c: m.muted).copyWith(height: 1.4)),
        ),
      ],
    ),
  );

  Future<void> _onItsWay() async {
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
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .7,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text('On its way', style: m.t(22, w: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              'Money from orders that aren’t finished yet. It moves to your available balance once each order is complete.',
              style: m.t(14, c: m.muted).copyWith(height: 1.4),
            ),
            const SizedBox(height: 14),
            Text(
              _hide(naira(_pending)),
              style: m.t(30, w: FontWeight.w800).copyWith(letterSpacing: -.8),
            ),
            const SizedBox(height: 14),
            if (rows.isEmpty)
              Text('Nothing on its way right now.', style: m.t(14, c: m.muted))
            else
              Container(
                decoration: m.box(),
                child: Column(
                  children: [
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i > 0) Divider(height: 1, indent: 64, color: m.line),
                      _EarningRow(row: rows[i], show: _show, onItsWay: true),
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

/// One order's money in a list: tap for the full breakdown.
class _EarningRow extends StatelessWidget {
  const _EarningRow({
    required this.row,
    required this.show,
    this.onItsWay = false,
  });
  final JsonObject row;
  final bool show, onItsWay;

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final at = _when(row['created_at']);
    final refunded = _n(row['refunded_minor']) > 0;
    final amount = onItsWay
        ? _n(row['on_its_way_minor'])
        : _n(row['earned_minor']);
    return InkWell(
      onTap: () => showEarningSheet(context, row, show: show),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
              child: Icon(Icons.receipt_long_outlined, size: 19, color: m.teal),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _orderName(row['vendor_order_id']),
                    style: m.t(15, w: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (at != null) '${_dayLabel(at)}, ${_clock(at)}',
                      if (refunded) 'Part refunded',
                    ].join(' · '),
                    style: m.t(12.5, c: refunded ? m.amber : m.muted),
                  ),
                ],
              ),
            ),
            Text(
              show ? '+${naira(amount)}' : '₦••••',
              style: m.t(15.5, w: FontWeight.w800, c: m.teal),
            ),
          ],
        ),
      ),
    );
  }
}

/// The full money of one order, as a receipt.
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
  final onItsWay = _n(row['on_its_way_minor']);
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
              _orderName(row['vendor_order_id']),
              style: m.t(22, w: FontWeight.w800),
            ),
            if (at != null)
              Text(
                '${_dayLabel(at)}, ${_clock(at)}',
                style: m.t(14, c: m.muted),
              ),
            const SizedBox(height: 16),
            line('Order total', _n(row['sales_minor'])),
            line('Your discount', _n(row['discount_minor']), minus: true),
            line('Karryam fee', _n(row['commission_minor']), minus: true),
            line('Delivery', _n(row['delivery_minor'])),
            line('Refunded', _n(row['refunded_minor']), minus: true),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Divider(height: 1, color: m.line),
            ),
            Row(
              children: [
                Expanded(
                  child: Text('You get', style: m.t(17, w: FontWeight.w800)),
                ),
                Text(
                  money(_n(row['earned_minor'])),
                  style: m
                      .t(24, w: FontWeight.w800, c: m.teal)
                      .copyWith(letterSpacing: -.5),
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
                  Icon(
                    onItsWay > 0
                        ? Icons.schedule_rounded
                        : Icons.check_circle_rounded,
                    size: 18,
                    color: onItsWay > 0 ? m.muted : m.teal,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      onItsWay > 0
                          ? '${money(onItsWay)} is on its way to your wallet'
                          : 'Paid into your wallet',
                      style: m.t(14, w: FontWeight.w600),
                    ),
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

/// One money movement: + in, − out, with a plain title and a time.
class _MovementRow extends StatelessWidget {
  const _MovementRow({required this.row, required this.show});
  final JsonObject row;
  final bool show;

  static String title(JsonObject row) {
    final memo = '${row['memo'] ?? ''}'.trim();
    if (memo.isNotEmpty) return memo;
    final type = '${row['transaction_type'] ?? ''}'.toLowerCase();
    if (type.contains('withdraw')) return 'Withdrawal';
    if (type.contains('refund')) return 'Refund to a customer';
    if (type.contains('release') || type.contains('payable'))
      return 'Order payment';
    final t = type.replaceAll('_', ' ').trim();
    return t.isEmpty ? 'Wallet movement' : t[0].toUpperCase() + t.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final credit = row['side'] == 'CREDIT';
    final at = _when(row['created_at']);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: credit ? m.tint : m.soft,
              shape: BoxShape.circle,
            ),
            child: Icon(
              credit ? Icons.south_west_rounded : Icons.north_east_rounded,
              size: 18,
              color: credit ? m.teal : m.muted,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title(row),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: m.t(15, w: FontWeight.w600),
                ),
                if (at != null)
                  Text(
                    '${_dayLabel(at)}, ${_clock(at)}',
                    style: m.t(12.5, c: m.muted),
                  ),
              ],
            ),
          ),
          Text(
            show
                ? '${credit ? '+' : '−'}${naira(_n(row['amount_kobo']))}'
                : '₦••••',
            style: m.t(15.5, w: FontWeight.w800, c: credit ? m.teal : m.ink),
          ),
        ],
      ),
    );
  }
}

/// A day header with that day's total, for the full lists.
Widget _dayHeader(_E m, String label, String total) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
  child: Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: m.t(14, w: FontWeight.w700, c: m.muted),
        ),
      ),
      Text(
        total,
        style: m.t(14, w: FontWeight.w700, c: m.muted),
      ),
    ],
  ),
);

Map<String, List<JsonObject>> _byDay(List<JsonObject> rows) {
  final out = <String, List<JsonObject>>{};
  for (final r in rows) {
    final d = _when(r['created_at']);
    out.putIfAbsent(d == null ? 'Earlier' : _dayLabel(d), () => []).add(r);
  }
  return out;
}

class _EarningsListScreen extends StatelessWidget {
  const _EarningsListScreen({required this.rows, required this.show});
  final List<JsonObject> rows;
  final bool show;
  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final days = _byDay(rows);
    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text('Orders', style: m.t(18, w: FontWeight.w700)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Text('The last 30 days', style: m.t(14, c: m.muted)),
          for (final entry in days.entries) ...[
            _dayHeader(
              m,
              entry.key,
              show
                  ? naira(
                      entry.value.fold<int>(
                        0,
                        (t, e) => t + _n(e['earned_minor']),
                      ),
                    )
                  : '₦••••',
            ),
            Container(
              decoration: m.box(),
              child: Column(
                children: [
                  for (var i = 0; i < entry.value.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 64, color: m.line),
                    _EarningRow(row: entry.value[i], show: show),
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

class _MovementsScreen extends StatelessWidget {
  const _MovementsScreen({required this.rows, required this.show});
  final List<JsonObject> rows;
  final bool show;
  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final days = _byDay(rows);
    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text('Money in and out', style: m.t(18, w: FontWeight.w700)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          for (final entry in days.entries) ...[
            _dayHeader(m, entry.key, ''),
            Container(
              decoration: m.box(),
              child: Column(
                children: [
                  for (var i = 0; i < entry.value.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 64, color: m.line),
                    _MovementRow(row: entry.value[i], show: show),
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
