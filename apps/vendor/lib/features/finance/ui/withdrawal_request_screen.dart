import 'dart:math' as math;
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../auth/models/vendor_session.dart';
import '../../orders/ui/order_feedback_dialog.dart';
import '../state/finance_workspace_controller.dart';
import 'bank_account_screen.dart';
import 'earnings_tab.dart' show naira;
import 'finance_design.dart';

class WithdrawalRequestScreen extends StatefulWidget {
  const WithdrawalRequestScreen({
    super.key,
    required this.runtime,
    required this.controller,
  });
  final VendorRuntime runtime;
  final FinanceWorkspaceController controller;
  @override
  State<WithdrawalRequestScreen> createState() =>
      _WithdrawalRequestScreenState();
}

class _WithdrawalRequestScreenState extends State<WithdrawalRequestScreen> {
  late final _amount = TextEditingController(
    text: widget.runtime.mode == VendorDataMode.mock ? '10,000' : '',
  );
  final _code = TextEditingController();
  JsonObject? _bank;
  VendorChallenge? _challenge;
  DateTime? _expires;
  Timer? _timer;
  bool _starting = false, _submitting = false, _verify = false;
  bool get _busy => _starting || _submitting;
  String? _error;
  int? _lockedAmount;
  String? _lockedCurrency;
  String? _staffId, _vendorId;
  FinanceWorkspaceController get c => widget.controller;

  /// The typed amount in kobo; commas are only for reading.
  int? get _kobo => financeMinor(_amount.text.replaceAll(',', ''));
  int get _remaining => _expires == null
      ? 0
      : (_expires!.difference(DateTime.now()).inMilliseconds / 1000)
            .ceil()
            .clamp(0, 86400);
  bool get _valid =>
      c.canWithdraw &&
      !_busy &&
      _bank != null &&
      c.activeBanks.any(
        (bank) => bank['external_ref'] == _bank!['external_ref'],
      ) &&
      _kobo != null &&
      _kobo! > 0 &&
      _kobo! <= (c.summary['available_kobo'] as int) &&
      (c.withdrawalMin <= 0 || _kobo! >= c.withdrawalMin) &&
      (c.withdrawalMax <= 0 || _kobo! <= c.withdrawalMax);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  Future<void> _load() async {
    if (!c.initialized) {
      await c.initialize();
    } else {
      await c.load();
    }
    if (mounted) {
      setState(() {
        if (c.activeBanks.length == 1 ||
            widget.runtime.mode == VendorDataMode.mock) {
          _bank = c.activeBanks.firstOrNull;
        }
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _amount.dispose();
    _code.clear();
    _code.dispose();
    super.dispose();
  }

  Future<void> _selectBank() async {
    final value = await financeSheet<JsonObject>(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FinanceTitle(
            'Payout account',
            'Choose an active account linked to your business.',
          ),
          for (final bank in c.activeBanks)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                tileColor: Colors.white.forSurface(context),
                leading: Icon(
                  Icons.account_balance_outlined,
                  color: KarryamColors.tealInk.forInk(context),
                ),
                title: Text(bank['resolved_account_name'].toString()),
                subtitle: Text(bank['masked_account'].toString()),
                trailing: _bank?['external_ref'] == bank['external_ref']
                    ? Icon(
                        Icons.check_rounded,
                        color: KarryamColors.tealInk.forInk(context),
                      )
                    : null,
                onTap: () => Navigator.pop(context, bank),
              ),
            ),
        ],
      ),
    );
    if (mounted && value != null) setState(() => _bank = value);
  }

  Future<void> _review() async {
    if (!_valid) return;
    FocusScope.of(context).unfocus();
    final amount = _kobo!;
    final currency = c.summary['currency'] as String;
    final bank = _bank!;
    final m = _W(context);
    final accepted = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Check and confirm', style: m.t(22, w: FontWeight.w800)),
              const SizedBox(height: 18),
              Center(
                child: Text(
                  naira(amount),
                  style: m
                      .t(36, w: FontWeight.w800)
                      .copyWith(letterSpacing: -1),
                ),
              ),
              const SizedBox(height: 18),
              m.row('To', '${bank['resolved_account_name']}'),
              m.row(
                'Account',
                '${bankNameForCode(bank['bank_code'])} ${bank['masked_account']}',
              ),
              m.row('Fee', 'Free'),
              const SizedBox(height: 18),
              m.button(
                'Confirm with a code',
                () => Navigator.pop(context, true),
                icon: Icons.lock_outline_rounded,
              ),
              const SizedBox(height: 6),
              Text(
                'We\u2019ll send a code to keep your money safe.',
                textAlign: TextAlign.center,
                style: m.t(13, c: m.muted),
              ),
            ],
          ),
        ),
      ),
    );
    if (accepted != true || !mounted || !_valid) return;
    setState(() {
      _verify = true;
      _lockedAmount = amount;
      _lockedCurrency = currency;
    });
    await _startCode();
  }

  Future<void> _startCode() async {
    if (_busy) return;
    setState(() {
      _starting = true;
      _error = null;
      _challenge = null;
      _code.clear();
    });
    _timer?.cancel();
    try {
      final challenge = await widget.runtime.auth.startStepUp(
        'finance.withdrawal',
      );
      final session = widget.runtime.auth.session;
      if (!mounted) return;
      if (session == null || challenge.expiresIn <= 0) {
        throw StateError('Verification session is unavailable');
      }
      setState(() {
        _challenge = challenge;
        _expires = DateTime.now().add(Duration(seconds: challenge.expiresIn));
        _staffId = session.staffId;
        _vendorId = session.vendorId;
        if (widget.runtime.mode == VendorDataMode.mock) _code.text = '123456';
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _remaining == 0) _timer?.cancel();
        if (mounted) setState(() {});
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = FinanceWorkspaceController.message(e));
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _submit() async {
    if (_busy ||
        _challenge == null ||
        _remaining == 0 ||
        _code.text.length != 6) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final session = widget.runtime.auth.session;
      if (session == null ||
          session.staffId != _staffId ||
          session.vendorId != _vendorId) {
        throw StateError('Verification session changed');
      }
      final grant = await widget.runtime.auth.verifyStepUp(
        purpose: 'finance.withdrawal',
        challengeId: _challenge!.challengeId,
        otp: _code.text,
      );
      _code.clear();
      if (grant.expiresIn <= 0) throw StateError('Verification grant expired');
      final accepted = await c.submit(
        bankAccountId: _bank!['external_ref'] as String,
        amount: _lockedAmount!,
        currency: _lockedCurrency!,
        grantId: grant.grantId,
      );
      if (!mounted) return;
      _timer?.cancel();
      setState(() {
        _submitting = false;
        _challenge = null;
      });
      if (accepted) {
        await showOrderFeedback(
          context,
          title: 'Withdrawal on its way',
          message: financeStatusCopy(c.lastWithdrawal?['status']),
          success: c.lastWithdrawal?['status'] != 'requires_otp',
          warning: c.lastWithdrawal?['status'] == 'requires_otp',
        );
        if (mounted) Navigator.pop(context, c.lastWithdrawal?['reference']);
      } else if (c.unknown || c.journalBlocked) {
        await showOrderFeedback(
          context,
          title: 'We\u2019re checking your withdrawal',
          message:
              'We couldn\u2019t confirm it went through. Your money is safe. Check again from Earnings before withdrawing more.',
          warning: true,
        );
        if (mounted) Navigator.pop(context);
      } else {
        setState(() {
          _challenge = null;
          _error =
              c.commandError ??
              'Your balance or payout account changed. Go back and check your withdrawal details.';
        });
        await showOrderFeedback(
          context,
          title: 'Withdrawal didn\u2019t go through',
          message: _error!,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = FinanceWorkspaceController.message(e);
        });
        await showOrderFeedback(
          context,
          title: 'That code didn\u2019t work',
          message: _error!,
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) => PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: _W(context).canvas,
        appBar: AppBar(
          backgroundColor: _W(context).canvas,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          title: Text(
            _verify ? 'Enter your code' : 'Withdraw',
            style: _W(context).t(18, w: FontWeight.w700),
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            // Rides above the keyboard so Continue is always reachable.
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              12 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: _W(context).button(
              _verify ? 'Withdraw' : 'Continue',
              _verify
                  ? (_challenge != null &&
                            _remaining > 0 &&
                            _code.text.length == 6 &&
                            !_busy &&
                            c.canWithdraw
                        ? _submit
                        : null)
                  : (_valid ? _review : null),
              busy: _submitting,
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          children: [
            AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 280),
              child: _verify ? _security() : _details(),
            ),
          ],
        ),
      ),
    ),
  );

  /// Round amounts under the balance to tap, then All.
  List<(String, int)> _quickAmounts(int available) {
    final min = c.withdrawalMin;
    final max = c.withdrawalMax > 0 ? c.withdrawalMax : available;
    final cap = math.min(available, max);
    if (cap <= 0) return const [];
    const steps = [
      100000,
      200000,
      500000,
      1000000,
      2000000,
      5000000,
      10000000,
      20000000,
      50000000,
      100000000,
    ];
    final under = [
      for (final s in steps)
        if (s < cap && s >= min) s,
    ];
    final picks = under.length <= 3 ? under : under.sublist(under.length - 3);
    return [for (final p in picks) (naira(p), p), ('All', cap)];
  }

  Widget _details() {
    final m = _W(context);
    final amount = _kobo;
    final available = (c.summary['available_kobo'] as num?)?.toInt() ?? 0;
    final min = c.withdrawalMin, max = c.withdrawalMax;
    final problem = _amount.text.isEmpty
        ? null
        : amount == null || amount <= 0
        ? 'Enter an amount'
        : amount > available
        ? 'That’s more than you have'
        : min > 0 && amount < min
        ? 'The least you can withdraw is ${naira(min)}'
        : max > 0 && amount > max
        ? 'The most at once is ${naira(max)}'
        : null;
    void set(int kobo) {
      _amount.text = _commas('${kobo ~/ 100}');
      _amount.selection = TextSelection.collapsed(offset: _amount.text.length);
      setState(() {});
    }

    return Column(
      key: const ValueKey('withdrawal-details'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (c.loading.contains('summary') || c.loading.contains('banks'))
          const LinearProgressIndicator(minHeight: 2),
        for (final key in ['summary', 'banks'])
          if (c.errors[key] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(c.errors[key]!, style: m.t(14, c: m.red)),
            ),
        const SizedBox(height: 28),
        Text(
          'Amount',
          textAlign: TextAlign.center,
          style: m.t(14, w: FontWeight.w500, c: m.muted),
        ),
        const SizedBox(height: 8),
        // The ₦ sits with the number, both centred; commas as you type.
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '₦',
              style: m.t(
                36,
                w: FontWeight.w700,
                c: _amount.text.isEmpty ? m.line : m.ink,
              ),
            ),
            const SizedBox(width: 4),
            IntrinsicWidth(
              child: TextField(
                controller: _amount,
                autofocus: widget.runtime.mode != VendorDataMode.mock,
                onChanged: (_) => setState(() {}),
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                  _CommaFormatter(),
                ],
                style: m.t(36, w: FontWeight.w700).copyWith(letterSpacing: -.9),
                cursorColor: m.teal,
                // Plain number: no box, even when the app theme adds one.
                decoration: InputDecoration(
                  isCollapsed: true,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  hintText: '0',
                  hintStyle: m.t(36, w: FontWeight.w700, c: m.line),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          problem ?? 'Available ${naira(available)}',
          textAlign: TextAlign.center,
          style: m.t(14, c: problem != null ? m.red : m.muted),
        ),
        const SizedBox(height: 20),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, value) in _quickAmounts(available))
              Material(
                color: amount == value ? m.tint : m.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(
                    color: amount == value
                        ? m.teal.withValues(alpha: .5)
                        : m.line,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: _busy ? null : () => set(value),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    child: Text(
                      label,
                      style: m.t(14, c: amount == value ? m.teal : m.ink),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (min > 0 || max > 0)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              [
                if (min > 0) 'Min ${naira(min)}',
                if (max > 0) 'Max ${naira(max)}',
              ].join(' · '),
              textAlign: TextAlign.center,
              style: m.t(13, c: m.muted),
            ),
          ),
        const SizedBox(height: 32),
        Text(
          'Send to',
          style: m.t(14, w: FontWeight.w500, c: m.muted),
        ),
        const SizedBox(height: 8),
        if (c.activeBanks.isEmpty && !c.loading.contains('banks'))
          Material(
            color: m.card,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: _busy
                  ? null
                  : () async {
                      final saved = await openPayoutAccount(
                        context,
                        widget.runtime,
                      );
                      if (saved) await c.load();
                      if (mounted) setState(() {});
                    },
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: m.line),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.account_balance_outlined,
                      color: m.teal,
                      size: 22,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Add bank account',
                        style: m.t(15, w: FontWeight.w600, c: m.teal),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: m.muted),
                  ],
                ),
              ),
            ),
          )
        else
          Material(
            color: m.card,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: _busy || c.activeBanks.length < 2 ? null : _selectBank,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: m.line),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.account_balance_outlined,
                      color: m.ink,
                      size: 22,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _bank?['resolved_account_name']?.toString() ??
                                'Choose an account',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: m.t(15, w: FontWeight.w600),
                          ),
                          if (_bank != null)
                            Text(
                              '${bankNameForCode(_bank!['bank_code'])} ${_bank!['masked_account']}',
                              style: m.t(13, c: m.muted),
                            ),
                        ],
                      ),
                    ),
                    if (c.activeBanks.length > 1)
                      Icon(Icons.chevron_right_rounded, color: m.muted),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _security() {
    final m = _W(context);
    return Column(
      key: const ValueKey('withdrawal-security'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Container(
          width: 64,
          height: 64,
          margin: const EdgeInsets.symmetric(horizontal: 140),
          decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
          child: Icon(Icons.lock_outline_rounded, color: m.teal, size: 30),
        ),
        const SizedBox(height: 14),
        Text(
          'Enter the 6-digit code',
          textAlign: TextAlign.center,
          style: m.t(21, w: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'We sent it to the phone number or email you sign in with. It confirms ${naira(_lockedAmount)} to ${_bank?['resolved_account_name'] ?? 'your account'}.',
          textAlign: TextAlign.center,
          style: m.t(14, c: m.muted).copyWith(height: 1.4),
        ),
        const SizedBox(height: 22),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _error!,
              textAlign: TextAlign.center,
              style: m.t(14, c: m.red),
            ),
          ),
        TextField(
          controller: _code,
          autofocus: true,
          enabled: !_busy && _challenge != null && _remaining > 0,
          onChanged: (_) => setState(() {}),
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          obscureText: true,
          obscuringCharacter: '\u25cf',
          enableSuggestions: false,
          autocorrect: false,
          textAlign: TextAlign.center,
          style: m.t(28, w: FontWeight.w800).copyWith(letterSpacing: 14),
          decoration: InputDecoration(
            hintText: '\u2022\u2022\u2022\u2022\u2022\u2022',
            hintStyle: m
                .t(28, w: FontWeight.w800, c: m.line)
                .copyWith(letterSpacing: 14),
            filled: true,
            fillColor: m.soft,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none,
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 18),
          ),
        ),
        const SizedBox(height: 12),
        if (_challenge != null)
          Text(
            _remaining > 0
                ? 'Code expires in ${_remaining ~/ 60}:${(_remaining % 60).toString().padLeft(2, '0')}'
                : 'This code has expired.',
            textAlign: TextAlign.center,
            style: m.t(13.5, c: _remaining > 0 ? m.muted : m.red),
          ),
        const SizedBox(height: 10),
        TextButton(
          onPressed: _busy ? null : _startCode,
          style: TextButton.styleFrom(foregroundColor: m.teal),
          child: _starting
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Send a new code'),
        ),
        TextButton(
          onPressed: _busy
              ? null
              : () {
                  _timer?.cancel();
                  _code.clear();
                  setState(() {
                    _verify = false;
                    _challenge = null;
                    _error = null;
                  });
                  unawaited(_load());
                },
          style: TextButton.styleFrom(foregroundColor: m.muted),
          child: const Text('Change the amount or account'),
        ),
      ],
    );
  }
}

/// The withdraw look: the app's teal and navy, big clear type.
class _W {
  _W(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark;
  final bool dark;
  Color get ink => dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
  Color get muted => dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
  Color get line => dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
  Color get card => dark ? const Color(0xFF202124) : Colors.white;
  Color get canvas => dark ? const Color(0xFF141517) : const Color(0xFFF8FAF8);
  Color get teal => dark ? const Color(0xFF00BFAE) : const Color(0xFF007D73);
  Color get fill => const Color(0xFF00BFAE);
  Color get tint => dark ? const Color(0xFF103A36) : const Color(0xFFDDF5F2);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
  Color get onTeal => const Color(0xFF092339);
  Color get soft => dark ? const Color(0xFF2A2C30) : const Color(0xFFF0F3F4);
  TextStyle t(double size, {FontWeight w = FontWeight.w400, Color? c}) =>
      TextStyle(fontSize: size, fontWeight: w, color: c ?? ink, height: 1.25);
  Widget row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: t(15, c: muted)),
        ),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: t(15, w: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
  Widget button(
    String label,
    VoidCallback? onPressed, {
    bool busy = false,
    IconData? icon,
  }) => FilledButton(
    onPressed: busy ? null : onPressed,
    style: FilledButton.styleFrom(
      backgroundColor: fill,
      foregroundColor: onTeal,
      disabledBackgroundColor: soft,
      minimumSize: const Size.fromHeight(54),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
    ),
    child: busy
        ? SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2.4, color: onTeal),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
              ),
            ],
          ),
  );
}

String _commas(String digits) =>
    digits.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// Shows 50000 as 50,000 while typing; the cursor stays at the end.
class _CommaFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text
        .replaceAll(',', '')
        .replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final text = _commas(digits);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
