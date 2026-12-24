import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/vendor_toast.dart';
import '../../dashboard/ui/home_sample.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../orders/ui/order_detail_screen.dart';
import '../../orders/ui/order_feedback_dialog.dart';
import '../state/finance_workspace_controller.dart';
import 'bank_account_screen.dart';
import 'finance_design.dart';
import 'withdrawal_history_screen.dart';
import 'withdrawal_request_screen.dart';

// Earnings: the balance, four quick actions, recent transactions, this
// period as a statement, then each order's money. Sizes, corners and
// shadows follow Home and Orders: title 28, money 36, label 14, section
// 17, card title 16, row 15, secondary 13, tag 12; cards 22, hero 24.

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
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
  Color get soft => dark ? const Color(0xFF2A2C30) : const Color(0xFFF0F3F4);
  TextStyle t(double size, {FontWeight w = FontWeight.w400, Color? c}) =>
      TextStyle(fontSize: size, fontWeight: w, color: c ?? ink, height: 1.3);
  BoxDecoration box() => BoxDecoration(
    color: card,
    borderRadius: BorderRadius.circular(22),
    border: dark ? Border.all(color: line) : null,
    boxShadow: dark
        ? null
        : const [
            BoxShadow(
              color: Color(0x12000000),
              blurRadius: 18,
              offset: Offset(0, 4),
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

/// The short order code people say: its last four characters.
String _four(String id) {
  final code = shortOrderId(id);
  return code.substring(math.max(0, code.length - 4));
}

/// A long reference, kept to one line: its start and its end.
String _shortRef(String ref) => ref.length <= 18
    ? ref
    : '${ref.substring(0, 8)}\u2026${ref.substring(ref.length - 8)}';

/// The vendor order behind a wallet movement, from its reference.
String? _orderOf(JsonObject tx) {
  final ref = '${tx['reference'] ?? ''}';
  final at = ref.indexOf('cvo_');
  return at < 0 ? null : ref.substring(at);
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
          'vendor_order_id': 'sample-${rows.length}',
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
        'reference': i == 2 ? 'wd_sample' : 'vendor_release-sample-$i',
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
  FinanceWorkspaceController get c => widget.controller;
  bool get _sample => HomeSample.on;
  bool get _show => widget.runtime.balancesVisible;
  String _money(int kobo) => _show ? naira(kobo) : '₦••••';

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
    if (c.activeBanks.isEmpty) return _bank();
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

  void _history() => Navigator.push(
    context,
    setupRoute<void>(
      _TransactionsScreen(
        runtime: widget.runtime,
        controller: c,
        rows: _transactions,
        show: _show,
      ),
    ),
  );

  void _insights() => Navigator.push(
    context,
    setupRoute<void>(InsightsScreen(earnings: _earnings, show: _show)),
  );

  void _openOrder(JsonObject row) {
    if (_sample) return _sampleNote();
    Navigator.push(
      context,
      setupRoute<void>(
        OrderDetailScreen(
          runtime: widget.runtime,
          id: '${row['vendor_order_id']}',
          onChanged: () {},
          earning: row,
        ),
      ),
    );
  }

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
            Text(
              'Earnings',
              style: m.t(28, w: FontWeight.w700).copyWith(letterSpacing: -.5),
            ),
            if (!_sample && (c.unknown || c.journalBlocked)) _recovery(m),
            const SizedBox(height: 16),
            _balance(m),
            const SizedBox(height: 16),
            _actions(m),
            const SizedBox(height: 28),
            _transactionsSection(m),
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
    final soft = Colors.white.withValues(alpha: .85);
    final brand = m.dark ? const Color(0xFF0E6B62) : const Color(0xFF00808A);
    final loading =
        !_sample &&
        !c.fresh.contains('summary') &&
        c.loading.contains('summary');
    final now = DateTime.now();
    final today = _between(
      DateTime(now.year, now.month, now.day),
      DateTime(now.year, now.month, now.day + 1),
    );
    final latest = _transactions.firstOrNull;
    final tx = latest == null ? null : _Tx(latest, c);
    final noBank =
        !_sample && !c.loading.contains('banks') && c.activeBanks.isEmpty;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: m.tint,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The balance: label and eye together, the one action flush right.
          Container(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
            decoration: BoxDecoration(
              color: brand,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              'Available balance',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: m.t(14, w: FontWeight.w500, c: soft),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Semantics(
                            button: true,
                            label: _show ? 'Hide amounts' : 'Show amounts',
                            child: Tooltip(
                              message: _show ? 'Hide amounts' : 'Show amounts',
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: widget.runtime.toggleBalances,
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    _show
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    size: 18,
                                    color: soft,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: OutlinedButton.icon(
                            onPressed: noBank ? _bank : _withdraw,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: white,
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: .6),
                              ),
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            icon: Icon(
                              noBank
                                  ? Icons.add_rounded
                                  : Icons.north_east_rounded,
                              size: 17,
                            ),
                            label: Text(noBank ? 'Add bank' : 'Withdraw'),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                loading
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: SizedBox.square(
                          dimension: 24,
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
                          _money(_available),
                          style: const TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.9,
                            color: white,
                            height: 1.1,
                          ),
                        ),
                      ),
                const SizedBox(height: 8),
                Text(
                  'Earned today ${_money(_sum(today, 'earned_minor'))}',
                  style: m.t(14, w: FontWeight.w500, c: soft),
                ),
              ],
            ),
          ),
          // The latest movement, spread across the card's width.
          InkWell(
            onTap: _history,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(22),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_outline_rounded,
                    size: 20,
                    color: m.teal,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: tx == null
                        ? Text(
                            'No transactions yet',
                            style: m.t(14, c: m.muted),
                          )
                        : Row(
                            children: [
                              Flexible(
                                child: Text(
                                  tx.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: m.t(14, w: FontWeight.w500),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    _show
                                        ? '${tx.credit ? '+' : '\u2212'}${naira(tx.amount)}'
                                        : '\u20a6\u2022\u2022\u2022\u2022',
                                    style: m.t(14, w: FontWeight.w600),
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(width: 12),
                  if (MediaQuery.sizeOf(context).width >= 360 &&
                      MediaQuery.textScalerOf(context).scale(14) <= 16)
                    Text('Transactions', style: m.t(14, c: m.muted)),
                  Icon(Icons.chevron_right_rounded, size: 20, color: m.muted),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions(_E m) {
    final brand = m.dark ? const Color(0xFF0E6B62) : const Color(0xFF00808A);
    Widget action(IconData icon, String label, VoidCallback onTap) => Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(color: brand, shape: BoxShape.circle),
                child: Icon(icon, color: Colors.white, size: 24),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: m.t(13, w: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
      decoration: m.box(),
      child: Row(
        children: [
          action(Icons.receipt_long_rounded, 'History', _history),
          action(Icons.hourglass_bottom_rounded, 'Pending', _pendingSheet),
          action(Icons.account_balance_rounded, 'Bank', _bank),
          action(Icons.insights_rounded, 'Insights', _insights),
        ],
      ),
    );
  }

  Widget _recovery(_E m) {
    final confirmed = c.lastWithdrawal?['reference'] is String;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: m.box(),
      child: Row(
        children: [
          Expanded(
            child: Text(
              confirmed
                  ? 'Your withdrawal went through'
                  : 'Checking your last withdrawal',
              style: m.t(15, w: FontWeight.w600),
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

  Widget _section(
    _E m,
    String title, {
    VoidCallback? onAll,
    Widget? trailing,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: m.t(17, w: FontWeight.w700)),
        ),
        ?trailing,
        if (onAll != null)
          GestureDetector(
            onTap: onAll,
            child: Text(
              'See all',
              style: m.t(14, w: FontWeight.w600, c: m.teal),
            ),
          ),
      ],
    ),
  );

  Widget _empty(_E m, IconData icon, String title, String note) => Container(
    padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
    decoration: m.box(),
    child: Column(
      children: [
        Container(
          width: 76,
          height: 76,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: m.dark ? const Color(0xFF0E6B62) : const Color(0xFF00808A),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: m.t(16, w: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          note,
          textAlign: TextAlign.center,
          style: m.t(13, c: m.muted).copyWith(height: 1.45),
        ),
      ],
    ),
  );

  Widget _transactionsSection(_E m) {
    final rows = _transactions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(m, 'Transactions', onAll: _history),
        if (!_sample && c.errors['transactions'] != null)
          _empty(
            m,
            Icons.cloud_off_rounded,
            'Couldn’t load transactions',
            'Pull down to try again.',
          )
        else if (rows.isEmpty)
          _empty(
            m,
            Icons.receipt_long_outlined,
            'No transactions yet',
            'When an order is complete, its money lands in your balance and shows here.',
          )
        else
          Container(
            decoration: m.box(),
            child: Column(
              children: [
                for (var i = 0; i < math.min(5, rows.length); i++) ...[
                  if (i > 0) Divider(height: 1, indent: 70, color: m.line),
                  _TransactionRow(
                    runtime: widget.runtime,
                    controller: c,
                    row: rows[i],
                    show: _show,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  // ----- Statement -----

  // ----- Orders -----

  Widget _orders(_E m) {
    final rows = _earnings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          m,
          'Orders',
          onAll: rows.isEmpty
              ? null
              : () => Navigator.push(
                  context,
                  setupRoute<void>(
                    _OrdersScreen(rows: rows, show: _show, onOpen: _openOrder),
                  ),
                ),
        ),
        if (!_sample && c.errors['earnings'] != null)
          _empty(
            m,
            Icons.cloud_off_rounded,
            'Couldn’t load orders',
            'Pull down to try again.',
          )
        else if (rows.isEmpty)
          _empty(
            m,
            Icons.receipt_long_outlined,
            'No paid orders yet',
            'Each paid order and what you earn from it shows here.',
          )
        else
          Container(
            decoration: m.box(),
            child: Column(
              children: [
                for (var i = 0; i < math.min(5, rows.length); i++) ...[
                  if (i > 0) Divider(height: 1, indent: 18, color: m.line),
                  _OrderRow(row: rows[i], show: _show, onOpen: _openOrder),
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
    await Navigator.push(
      context,
      setupRoute<void>(
        Builder(
          builder: (context) => _page(
            context,
            'Pending',
            ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
              children: [
                Text(
                  _money(_pending),
                  style: m
                      .t(36, w: FontWeight.w700)
                      .copyWith(letterSpacing: -.9),
                ),
                const SizedBox(height: 6),
                Text(
                  'Money from orders that aren\u2019t complete yet. Each moves to your balance when its order is complete.',
                  style: m.t(14, c: m.muted).copyWith(height: 1.45),
                ),
                const SizedBox(height: 24),
                if (rows.isEmpty)
                  _empty(
                    m,
                    Icons.hourglass_bottom_rounded,
                    'Nothing pending',
                    'Money from orders in progress shows here.',
                  )
                else
                  Container(
                    decoration: m.box(),
                    child: Column(
                      children: [
                        for (var i = 0; i < rows.length; i++) ...[
                          if (i > 0)
                            Divider(height: 1, indent: 18, color: m.line),
                          _OrderRow(
                            row: rows[i],
                            show: _show,
                            pending: true,
                            onOpen: _openOrder,
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A movement of money; opens its full detail.
class _TransactionRow extends StatelessWidget {
  const _TransactionRow({
    required this.runtime,
    required this.controller,
    required this.row,
    required this.show,
  });
  final VendorRuntime runtime;
  final FinanceWorkspaceController controller;
  final JsonObject row;
  final bool show;

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final tx = _Tx(row, controller);
    return InkWell(
      onTap: () => Navigator.push(
        context,
        setupRoute<void>(
          TransactionDetailScreen(
            runtime: runtime,
            controller: controller,
            row: row,
            show: show,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: tx.credit ? m.tint : m.soft,
                shape: BoxShape.circle,
              ),
              child: Icon(tx.icon, size: 19, color: tx.credit ? m.teal : m.ink),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: m.t(15, w: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: _time(_when(row['created_at'])),
                          style: m.t(13, c: m.muted),
                        ),
                        if (tx.status case final s?)
                          TextSpan(
                            text: ' · ${s.$1}',
                            style: m.t(
                              13,
                              w: FontWeight.w600,
                              c: s.$2 ? m.red : m.muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              show ? '${tx.credit ? '+' : '−'}${naira(tx.amount)}' : '₦••••',
              style: m.t(
                15,
                w: FontWeight.w700,
                c: tx.credit && show ? m.teal : m.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What a wallet movement means, in plain words.
class _Tx {
  _Tx(this.row, FinanceWorkspaceController c) {
    final type = '${row['transaction_type'] ?? ''}'.toLowerCase();
    credit = '${row['side']}'.toLowerCase() == 'credit';
    withdrawal = type.contains('withdraw');
    refund = type.contains('refund');
    amount = _n(row['amount_kobo']);
    order = _orderOf(row);
    wd = withdrawal
        ? c.withdrawals
              .where((w) => w['reference'] == row['reference'])
              .firstOrNull
        : null;
    final bank = wd == null
        ? null
        : c.banks
              .where((b) => b['external_ref'] == wd!['bank_account_id'])
              .firstOrNull;
    bankLine = bank == null
        ? null
        : '${bankNameForCode(bank['bank_code'])} ${bank['masked_account']}';
  }
  final JsonObject row;
  late final bool credit, withdrawal, refund;
  late final int amount;
  late final String? order, bankLine;
  late final JsonObject? wd;

  String get title => withdrawal
      ? 'Withdrawal${bankLine == null ? '' : ' to $bankLine'}'
      : refund
      ? 'Refund to customer'
      : credit
      ? (order == null
            ? 'Order payment'
            : 'Payment for order #${_four(order!)}')
      : 'Money out';

  IconData get icon => withdrawal
      ? Icons.north_east_rounded
      : refund
      ? Icons.undo_rounded
      : Icons.south_west_rounded;

  /// A status worth showing, and whether it's a problem.
  (String, bool)? get status => switch ('${wd?['status'] ?? ''}') {
    'pending' || 'processing' || 'requires_otp' => ('Sending', false),
    'failed' => ('Failed', true),
    'reversed' => ('Returned', true),
    _ => null,
  };
}

/// A movement of money in full, like a bank receipt.
class TransactionDetailScreen extends StatelessWidget {
  const TransactionDetailScreen({
    super.key,
    required this.runtime,
    required this.controller,
    required this.row,
    required this.show,
  });
  final VendorRuntime runtime;
  final FinanceWorkspaceController controller;
  final JsonObject row;
  final bool show;

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final tx = _Tx(row, controller);
    final status = tx.status;
    Widget fact(String label, String value, {Widget? trailing}) => SizedBox(
      height: 52,
      child: Row(
        children: [
          Text(label, style: m.t(15, c: m.muted)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: m.t(15, w: FontWeight.w600),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 4), trailing],
        ],
      ),
    );
    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text('Transaction', style: m.t(17, w: FontWeight.w700)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Center(
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: tx.credit ? m.tint : m.soft,
                shape: BoxShape.circle,
              ),
              child: Icon(tx.icon, size: 30, color: tx.credit ? m.teal : m.ink),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            show ? '${tx.credit ? '+' : '−'}${naira(tx.amount)}' : '₦••••',
            textAlign: TextAlign.center,
            style: m
                .t(36, w: FontWeight.w700, c: tx.credit ? m.teal : m.ink)
                .copyWith(letterSpacing: -.9),
          ),
          const SizedBox(height: 4),
          Text(
            tx.title,
            textAlign: TextAlign.center,
            style: m.t(16, w: FontWeight.w600),
          ),
          if (status != null) ...[
            const SizedBox(height: 6),
            Text(
              status.$1,
              textAlign: TextAlign.center,
              style: m.t(
                14,
                w: FontWeight.w700,
                c: status.$2 ? m.red : m.muted,
              ),
            ),
          ],
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            decoration: m.box(),
            child: Column(
              children: [
                fact('Date & time', _time(_when(row['created_at']))),
                if (tx.order != null) ...[
                  Divider(height: 1, color: m.line),
                  fact('Order', '#${_four(tx.order!)}'),
                ],
                if (tx.bankLine != null) ...[
                  Divider(height: 1, color: m.line),
                  fact('Bank', tx.bankLine!),
                ],
                Divider(height: 1, color: m.line),
                fact(
                  'Reference',
                  _shortRef('${row['reference'] ?? ''}'),
                  trailing: IconButton(
                    tooltip: 'Copy reference',
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: '${row['reference'] ?? ''}'),
                      );
                      if (context.mounted)
                        showVendorToast(context, 'Reference copied');
                    },
                    icon: Icon(Icons.copy_rounded, size: 18, color: m.muted),
                  ),
                ),
              ],
            ),
          ),
          if (tx.order != null)
            if (controller.earnings
                    .where((e) => e['vendor_order_id'] == tx.order)
                    .firstOrNull
                case final e?) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                decoration: m.box(),
                child: Column(
                  children: [
                    for (final (label, key, minus) in const [
                      ('Order total', 'sales_minor', false),
                      ('Karryam fee', 'commission_minor', true),
                      ('Refunded', 'refunded_minor', true),
                      ('You receive', 'earned_minor', false),
                    ])
                      if (_n(e[key]) > 0 || key == 'earned_minor')
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  style: key == 'earned_minor'
                                      ? m.t(15, w: FontWeight.w700)
                                      : m.t(15, c: m.muted),
                                ),
                              ),
                              Text(
                                show
                                    ? '${minus ? '\u2212' : ''}${naira(_n(e[key]))}'
                                    : '\u20a6\u2022\u2022\u2022\u2022',
                                style: m.t(
                                  15,
                                  w: key == 'earned_minor'
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
              ),
            ],
          const SizedBox(height: 16),
          if (tx.order != null)
            OutlinedButton(
              onPressed: HomeSample.on
                  ? null
                  : () => Navigator.push(
                      context,
                      setupRoute<void>(
                        OrderDetailScreen(
                          runtime: runtime,
                          id: tx.order!,
                          onChanged: () {},
                          earning: controller.earnings
                              .where((e) => e['vendor_order_id'] == tx.order)
                              .firstOrNull,
                        ),
                      ),
                    ),
              style: OutlinedButton.styleFrom(
                foregroundColor: m.teal,
                side: BorderSide(color: m.line),
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text('View order #${shortOrderId(tx.order!)}'),
            )
          else if (tx.wd != null)
            OutlinedButton(
              onPressed: () => Navigator.push(
                context,
                setupRoute<void>(
                  WithdrawalDetailScreen(
                    controller: controller,
                    reference: '${tx.wd!['reference']}',
                  ),
                ),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: m.teal,
                side: BorderSide(color: m.line),
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text('View withdrawal'),
            ),
        ],
      ),
    );
  }
}

/// One order's money; opens the full order.
class _OrderRow extends StatelessWidget {
  const _OrderRow({
    required this.row,
    required this.show,
    required this.onOpen,
    this.pending = false,
  });
  final JsonObject row;
  final bool show, pending;
  final void Function(JsonObject) onOpen;

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final earned = _n(row['earned_minor']);
    final refunded = _n(row['refunded_minor']) > 0 && earned == 0;
    final waiting = _n(row['on_its_way_minor']) > 0;
    final amount = pending ? _n(row['on_its_way_minor']) : earned;
    return InkWell(
      onTap: () => onOpen(row),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '#${shortOrderId('${row['vendor_order_id']}')}',
                    style: m.t(15, w: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _time(_when(row['created_at'])),
                    style: m.t(13, c: m.muted),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  show ? naira(amount) : '₦••••',
                  style: m.t(
                    15,
                    w: FontWeight.w700,
                    c: refunded ? m.muted : m.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  refunded
                      ? 'Refunded'
                      : waiting
                      ? 'Pending'
                      : 'Paid in',
                  style: m.t(
                    12,
                    w: FontWeight.w600,
                    c: refunded ? m.red : m.muted,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Widget _dayGroups(
  BuildContext context,
  List<JsonObject> rows,
  Widget Function(JsonObject) item, {
  double indent = 16,
}) {
  final m = _E(context);
  final days = <String, List<JsonObject>>{};
  for (final r in rows) {
    final d = _when(r['created_at']);
    days.putIfAbsent(d == null ? 'Earlier' : _dayLabel(d), () => []).add(r);
  }
  if (rows.isEmpty) {
    return Center(
      child: Text('Nothing here yet', style: m.t(15, c: m.muted)),
    );
  }
  return ListView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
    children: [
      for (final e in days.entries) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          child: Text(
            e.key,
            style: m.t(13, w: FontWeight.w600, c: m.muted),
          ),
        ),
        Container(
          decoration: m.box(),
          child: Column(
            children: [
              for (var i = 0; i < e.value.length; i++) ...[
                if (i > 0) Divider(height: 1, indent: indent, color: m.line),
                item(e.value[i]),
              ],
            ],
          ),
        ),
      ],
    ],
  );
}

Scaffold _page(BuildContext context, String title, Widget body) {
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

/// A full list with filters: date, type or status, and sort. Each chip
/// opens a short sheet; Clear appears once anything is set.
class _FilteredList extends StatefulWidget {
  const _FilteredList({
    required this.title,
    required this.rows,
    required this.item,
    required this.amount,
    required this.statuses,
    required this.statusOf,
    this.kindOf,
    this.indent = 18,
  });
  final String title;
  final List<JsonObject> rows;
  final Widget Function(JsonObject) item;
  final int Function(JsonObject) amount;
  final List<String> statuses;
  final String Function(JsonObject) statusOf;

  /// 'in' or 'out', for lists that have a type.
  final String Function(JsonObject)? kindOf;
  final double indent;
  @override
  State<_FilteredList> createState() => _FilteredListState();
}

class _FilteredListState extends State<_FilteredList> {
  int _days = 0; // 0 any time; 1, 7, 30; -1 picked range
  DateTimeRange? _range;
  String? _kind, _status;
  String _sort = 'Newest';

  bool get _active =>
      _days != 0 || _kind != null || _status != null || _sort != 'Newest';

  String get _dateLabel => switch (_days) {
    1 => 'Today',
    7 => 'Last 7 days',
    30 => 'Last 30 days',
    -1 when _range != null =>
      '${_range!.start.day} ${_months[_range!.start.month - 1]} – ${_range!.end.day} ${_months[_range!.end.month - 1]}',
    _ => 'Date',
  };

  List<JsonObject> get _shown {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final out = widget.rows.where((r) {
      final d = _when(r['created_at']);
      if (_days > 0) {
        if (d == null ||
            d.isBefore(today.subtract(Duration(days: _days - 1)))) {
          return false;
        }
      } else if (_days == -1 && _range != null) {
        final end = DateTime(
          _range!.end.year,
          _range!.end.month,
          _range!.end.day + 1,
        );
        if (d == null || d.isBefore(_range!.start) || !d.isBefore(end))
          return false;
      }
      if (_kind != null && widget.kindOf?.call(r) != _kind) return false;
      if (_status != null && widget.statusOf(r) != _status) return false;
      return true;
    }).toList();
    if (_sort == 'Highest amount') {
      out.sort((a, b) => widget.amount(b).compareTo(widget.amount(a)));
    } else if (_sort == 'Lowest amount') {
      out.sort((a, b) => widget.amount(a).compareTo(widget.amount(b)));
    }
    return out;
  }

  Future<T?> _choose<T>(String title, List<(T, String)> options, T current) {
    final m = _E(context);
    return showModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(title, style: m.t(18, w: FontWeight.w700)),
            ),
            for (final (value, label) in options)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(label, style: m.t(15, w: FontWeight.w500)),
                trailing: value == current
                    ? Icon(Icons.check_rounded, color: m.teal)
                    : null,
                onTap: () => Navigator.pop(context, value),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await _choose<int>('Date', const [
      (0, 'Any time'),
      (1, 'Today'),
      (7, 'Last 7 days'),
      (30, 'Last 30 days'),
      (-1, 'Choose dates'),
    ], _days);
    if (picked == null || !mounted) return;
    if (picked == -1) {
      final now = DateTime.now();
      final range = await showDateRangePicker(
        context: context,
        firstDate: now.subtract(const Duration(days: 365)),
        lastDate: now,
        initialDateRange: _range,
      );
      if (range == null || !mounted) return;
      setState(() {
        _days = -1;
        _range = range;
      });
    } else {
      setState(() => _days = picked);
    }
  }

  Widget _chip(_E m, String label, bool on, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Material(
      color: on ? m.teal : m.card,
      shape: StadiumBorder(side: BorderSide(color: on ? m.teal : m.line)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: m.t(
                  13,
                  w: FontWeight.w600,
                  c: on ? Colors.white : m.ink,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.expand_more_rounded,
                size: 18,
                color: on ? Colors.white : m.muted,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final rows = _shown;
    return _page(
      context,
      widget.title,
      Column(
        children: [
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
              children: [
                _chip(m, _dateLabel, _days != 0, _pickDate),
                if (widget.kindOf != null)
                  _chip(
                    m,
                    _kind == null
                        ? 'Type'
                        : (_kind == 'in' ? 'Money in' : 'Money out'),
                    _kind != null,
                    () async {
                      final v = await _choose<String?>('Type', const [
                        (null, 'All'),
                        ('in', 'Money in'),
                        ('out', 'Money out'),
                      ], _kind);
                      if (mounted && v != _kind) setState(() => _kind = v);
                    },
                  ),
                _chip(m, _status ?? 'Status', _status != null, () async {
                  final v = await _choose<String?>('Status', [
                    (null, 'All'),
                    for (final s in widget.statuses) (s, s),
                  ], _status);
                  if (mounted && v != _status) setState(() => _status = v);
                }),
                _chip(
                  m,
                  _sort == 'Newest' ? 'Sort' : _sort,
                  _sort != 'Newest',
                  () async {
                    final v = await _choose<String>('Sort by', const [
                      ('Newest', 'Newest first'),
                      ('Highest amount', 'Highest amount'),
                      ('Lowest amount', 'Lowest amount'),
                    ], _sort);
                    if (mounted && v != null) setState(() => _sort = v);
                  },
                ),
                if (_active)
                  TextButton(
                    onPressed: () => setState(() {
                      _days = 0;
                      _range = null;
                      _kind = null;
                      _status = null;
                      _sort = 'Newest';
                    }),
                    style: TextButton.styleFrom(foregroundColor: m.teal),
                    child: const Text('Clear'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        _active
                            ? 'Nothing matches these filters.'
                            : 'Nothing here yet.',
                        textAlign: TextAlign.center,
                        style: m.t(15, c: m.muted),
                      ),
                    ),
                  )
                : _sort == 'Newest'
                ? _dayGroups(context, rows, widget.item, indent: widget.indent)
                : ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                    children: [
                      Container(
                        decoration: m.box(),
                        child: Column(
                          children: [
                            for (var i = 0; i < rows.length; i++) ...[
                              if (i > 0)
                                Divider(
                                  height: 1,
                                  indent: widget.indent,
                                  color: m.line,
                                ),
                              widget.item(rows[i]),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _TransactionsScreen extends StatelessWidget {
  const _TransactionsScreen({
    required this.runtime,
    required this.controller,
    required this.rows,
    required this.show,
  });
  final VendorRuntime runtime;
  final FinanceWorkspaceController controller;
  final List<JsonObject> rows;
  final bool show;
  @override
  Widget build(BuildContext context) => _FilteredList(
    title: 'Transactions',
    rows: rows,
    indent: 70,
    item: (r) => _TransactionRow(
      runtime: runtime,
      controller: controller,
      row: r,
      show: show,
    ),
    amount: (r) => _n(r['amount_kobo']),
    kindOf: (r) => '${r['side']}'.toLowerCase() == 'credit' ? 'in' : 'out',
    statuses: const ['Completed', 'Sending', 'Failed'],
    statusOf: (r) => switch (_Tx(r, controller).status?.$1) {
      'Sending' => 'Sending',
      'Failed' || 'Returned' => 'Failed',
      _ => 'Completed',
    },
  );
}

class _OrdersScreen extends StatelessWidget {
  const _OrdersScreen({
    required this.rows,
    required this.show,
    required this.onOpen,
  });
  final List<JsonObject> rows;
  final bool show;
  final void Function(JsonObject) onOpen;
  @override
  Widget build(BuildContext context) => _FilteredList(
    title: 'Orders',
    rows: rows,
    item: (r) => _OrderRow(row: r, show: show, onOpen: onOpen),
    amount: (r) => _n(r['earned_minor']),
    statuses: const ['Paid in', 'Pending', 'Refunded'],
    statusOf: (r) => _n(r['refunded_minor']) > 0 && _n(r['earned_minor']) == 0
        ? 'Refunded'
        : _n(r['on_its_way_minor']) > 0
        ? 'Pending'
        : 'Paid in',
  );
}

/// How the business is doing, from the last 30 days of orders. Best
/// sellers and busy hours come with the analytics endpoint.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key, required this.earnings, required this.show});
  final List<JsonObject> earnings;
  final bool show;
  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  int _days = 7;

  @override
  Widget build(BuildContext context) {
    final m = _E(context);
    final show = widget.show;
    final now = DateTime.now();
    final from = DateTime(
      now.year,
      now.month,
      now.day + 1,
    ).subtract(Duration(days: _days));
    final earnings = [
      for (final e in widget.earnings)
        if (_when(e['created_at']) case final d? when !d.isBefore(from)) e,
    ];
    String money(int v) => show ? naira(v) : '₦••••';
    final orders = earnings.length;
    final sales = earnings.fold(0, (t, e) => t + _n(e['sales_minor']));
    final earned = earnings.fold(0, (t, e) => t + _n(e['earned_minor']));
    final fees = earnings.fold(0, (t, e) => t + _n(e['commission_minor']));
    final refunds = earnings.fold(0, (t, e) => t + _n(e['refunded_minor']));
    final refundedOrders = earnings
        .where((e) => _n(e['refunded_minor']) > 0)
        .length;
    final byDay = List.filled(7, 0);
    for (final e in earnings) {
      final d = _when(e['created_at']);
      if (d != null) byDay[d.weekday - 1] += _n(e['sales_minor']);
    }
    final best = byDay.fold(0, math.max);
    Widget tile(String label, String value, {String? note}) => Expanded(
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
                style: m.t(22, w: FontWeight.w700).copyWith(letterSpacing: -.4),
              ),
            ),
            if (note != null) ...[
              const SizedBox(height: 2),
              Text(note, style: m.t(12, c: m.muted)),
            ],
          ],
        ),
      ),
    );
    return _page(
      context,
      'Insights',
      widget.earnings.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'Your insights start with your first paid order.',
                  textAlign: TextAlign.center,
                  style: m.t(15, c: m.muted),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
              children: [
                Text(
                  'Last 30 days',
                  style: m.t(14, w: FontWeight.w500, c: m.muted),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    tile('Sales', money(sales)),
                    const SizedBox(width: 12),
                    tile('You earned', money(earned)),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    tile('Orders', '$orders'),
                    const SizedBox(width: 12),
                    tile(
                      'Average order',
                      money(orders == 0 ? 0 : sales ~/ orders),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    tile('Karryam fee', money(fees)),
                    const SizedBox(width: 12),
                    tile(
                      'Refunds',
                      money(refunds),
                      note:
                          '$refundedOrders ${refundedOrders == 1 ? 'order' : 'orders'}',
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                Text('Busiest days', style: m.t(17, w: FontWeight.w700)),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: m.box(),
                  child: Column(
                    children: [
                      for (var i = 0; i < 7; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 44,
                                child: Text(
                                  const [
                                    "Mon",
                                    "Tue",
                                    "Wed",
                                    "Thu",
                                    "Fri",
                                    "Sat",
                                    "Sun",
                                  ][i],
                                  style: m.t(14, w: FontWeight.w600),
                                ),
                              ),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: LinearProgressIndicator(
                                    value: best == 0 ? 0 : byDay[i] / best,
                                    minHeight: 10,
                                    color: byDay[i] == best && best > 0
                                        ? m.teal
                                        : m.teal.withValues(alpha: .4),
                                    backgroundColor: m.soft,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              SizedBox(
                                width: 84,
                                child: Text(
                                  money(byDay[i]),
                                  textAlign: TextAlign.right,
                                  style: m.t(13, c: m.muted),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
