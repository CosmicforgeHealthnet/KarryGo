import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/contracts/vendor_contract.dart';
import '../state/finance_workspace_controller.dart';
import 'bank_account_screen.dart';
import 'earnings_tab.dart' show naira;

// Withdrawals: every transfer with its date, bank and status in plain
// words; one opens to its full record and, if it failed, why.

class _H {
  _H(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark;
  final bool dark;
  Color get ink => dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
  Color get muted => dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
  Color get line => dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
  Color get card => dark ? const Color(0xFF202124) : Colors.white;
  Color get canvas => dark ? const Color(0xFF141517) : const Color(0xFFF8FAF8);
  Color get teal => dark ? const Color(0xFF00AB9C) : const Color(0xFF00968B);
  Color get fill => const Color(0xFF00AB9C);
  Color get tint => dark ? const Color(0xFF103A36) : const Color(0xFFDDF5F2);
  Color get amber => dark ? const Color(0xFFF5B85C) : const Color(0xFFB45309);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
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

  /// A status in the vendor's words, its colour and icon: teal when done,
  /// amber while it moves, red when it didn't go through.
  (String, Color, IconData) status(Object? s) => switch ('$s') {
    'paid' => ('Paid', teal, Icons.check_circle_rounded),
    'failed' => ('Didn’t go through', red, Icons.error_outline_rounded),
    'reversed' => ('Returned to your wallet', red, Icons.undo_rounded),
    'requires_otp' => (
      'Waiting on Karryam',
      amber,
      Icons.hourglass_top_rounded,
    ),
    'processing' => ('On its way', amber, Icons.schedule_rounded),
    _ => ('Requested', amber, Icons.schedule_rounded),
  };
}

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

String _date(Object? raw) {
  final d = DateTime.tryParse('${raw ?? ''}')?.toLocal();
  if (d == null || d.year < 2000) return '';
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${_months[d.month - 1]} ${d.year}, $h:$m${d.hour < 12 ? 'am' : 'pm'}';
}

/// What a status means for the vendor's money, in one sentence.
String withdrawalStatusLine(Object? status) => switch ('$status') {
  'paid' => 'The money has been sent to your bank.',
  'failed' => 'The money didn’t leave your wallet. You can try again.',
  'reversed' => 'Your bank sent it back, so it’s in your wallet again.',
  'requires_otp' =>
    'Karryam needs to approve this transfer. You don’t need to do anything.',
  'processing' => 'Your bank is receiving it. This usually takes minutes.',
  _ => 'We’ve received your request and are sending it.',
};

class WithdrawalHistoryScreen extends StatelessWidget {
  const WithdrawalHistoryScreen({super.key, required this.controller});
  final FinanceWorkspaceController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final m = _H(context);
      final rows = controller.withdrawals;
      final error = controller.errors['withdrawals'];
      final loading = controller.loading.contains('withdrawals');
      return Scaffold(
        backgroundColor: m.canvas,
        appBar: AppBar(
          backgroundColor: m.canvas,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          title: Text('Withdrawals', style: m.t(18, w: FontWeight.w700)),
        ),
        body: RefreshIndicator(
          color: m.teal,
          onRefresh: controller.load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
            children: [
              if (loading && rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Couldn’t load your withdrawals. Pull down to try again.',
                    style: m.t(14, c: m.red),
                  ),
                ),
              if (rows.isEmpty && error == null && !loading)
                Padding(
                  padding: const EdgeInsets.only(top: 60),
                  child: Column(
                    children: [
                      Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          color: m.tint,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.account_balance_outlined,
                          size: 42,
                          color: m.teal,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'No withdrawals yet',
                        style: m.t(18, w: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Money you send to your bank will show here.',
                        style: m.t(14, c: m.muted),
                      ),
                    ],
                  ),
                )
              else if (rows.isNotEmpty)
                Container(
                  decoration: m.box(),
                  child: Column(
                    children: [
                      for (var i = 0; i < rows.length; i++) ...[
                        if (i > 0)
                          Divider(height: 1, indent: 64, color: m.line),
                        _row(context, m, rows[i]),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  Widget _row(BuildContext context, _H m, JsonObject value) {
    final (label, color, icon) = m.status(value['status']);
    final bank = controller.banks
        .where((b) => b['external_ref'] == value['bank_account_id'])
        .firstOrNull;
    return InkWell(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => WithdrawalDetailScreen(
            controller: controller,
            reference: '${value['reference']}',
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withValues(alpha: m.dark ? .2 : .1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 19, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bank == null
                        ? 'To your bank'
                        : 'To ${bankNameForCode(bank['bank_code'])} ${bank['masked_account']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: m.t(15, w: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      _date(value['created_at']),
                      label,
                    ].where((s) => s.isNotEmpty).join(' · '),
                    style: m.t(12.5, c: color == m.teal ? m.muted : color),
                  ),
                ],
              ),
            ),
            Text(
              naira(value['amount_kobo'] as num?),
              style: m.t(15.5, w: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}

class WithdrawalDetailScreen extends StatefulWidget {
  const WithdrawalDetailScreen({
    super.key,
    required this.controller,
    required this.reference,
  });
  final FinanceWorkspaceController controller;
  final String reference;
  @override
  State<WithdrawalDetailScreen> createState() => _WithdrawalDetailScreenState();
}

class _WithdrawalDetailScreenState extends State<WithdrawalDetailScreen> {
  JsonObject? _value;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final value = await widget.controller.readWithdrawal(widget.reference);
      if (mounted) setState(() => _value = value);
    } catch (e) {
      if (mounted) {
        setState(() => _error = FinanceWorkspaceController.message(e));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Reference copied')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _H(context);
    final value = _value;
    final bank = widget.controller.banks
        .where((b) => b['external_ref'] == value?['bank_account_id'])
        .firstOrNull;
    final (label, color, icon) = m.status(value?['status']);
    final reason = '${value?['failure_reason'] ?? ''}'.trim();
    Widget row(String l, String v) => v.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(l, style: m.t(14.5, c: m.muted)),
                ),
                Flexible(
                  flex: 2,
                  child: Text(
                    v,
                    textAlign: TextAlign.right,
                    style: m.t(14.5, w: FontWeight.w600),
                  ),
                ),
              ],
            ),
          );
    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text('Withdrawal', style: m.t(18, w: FontWeight.w700)),
      ),
      body: RefreshIndicator(
        color: m.teal,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'Couldn’t load the latest status. Pull down to try again.',
                  style: m.t(14, c: m.red),
                ),
              ),
            if (_loading && value == null)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (value != null) ...[
              Center(
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: m.dark ? .2 : .1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: color, size: 34),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                naira(value['amount_kobo'] as num?),
                textAlign: TextAlign.center,
                style: m.t(34, w: FontWeight.w800).copyWith(letterSpacing: -1),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: m.t(16, w: FontWeight.w700, c: color),
              ),
              const SizedBox(height: 6),
              Text(
                withdrawalStatusLine(value['status']),
                textAlign: TextAlign.center,
                style: m.t(14, c: m.muted).copyWith(height: 1.4),
              ),
              if (reason.isNotEmpty) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: m.red.withValues(alpha: m.dark ? .16 : .07),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline_rounded, color: m.red, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Why: $reason',
                          style: m.t(14, w: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                decoration: m.box(),
                child: Column(
                  children: [
                    row(
                      'To',
                      bank == null
                          ? 'Your bank account'
                          : '${bank['resolved_account_name']}',
                    ),
                    if (bank != null)
                      row(
                        'Account',
                        '${bankNameForCode(bank['bank_code'])} ${bank['masked_account']}',
                      ),
                    row('Requested', _date(value['created_at'])),
                    if ('${value['updated_at']}' != '${value['created_at']}')
                      row('Last update', _date(value['updated_at'])),
                    row('Fee', 'Free'),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Center(
                child: TextButton.icon(
                  onPressed: () => _copy('${value['reference']}'),
                  style: TextButton.styleFrom(foregroundColor: m.muted),
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: Text('Reference ${value['reference']}'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
