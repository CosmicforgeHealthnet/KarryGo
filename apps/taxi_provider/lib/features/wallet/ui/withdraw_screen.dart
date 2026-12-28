import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../trips/ui/trips_screen.dart' show tripFare;
import '../data/wallet_api.dart';

/// Withdraw to a payout account, authorised with the transaction PIN (set
/// up here the first time). Pops `true` once the withdrawal is accepted.
class WithdrawScreen extends StatefulWidget {
  const WithdrawScreen({
    super.key,
    required this.api,
    required this.availableKobo,
    required this.accounts,
    this.referral = false,
  });

  final WalletApi api;

  /// Pays out referral earnings; [availableKobo] is then the referral balance.
  final bool referral;
  final int availableKobo;
  final List<BankAccount> accounts;

  @override
  State<WithdrawScreen> createState() => _WithdrawScreenState();
}

class _WithdrawScreenState extends State<WithdrawScreen> {
  /// What the driver has typed on the keypad, e.g. "15000" or "250.5".
  String _amount = '';
  late BankAccount? _account = widget.accounts.isEmpty
      ? null
      : widget.accounts.firstWhere(
          (a) => a.isDefault,
          orElse: () => widget.accounts.first,
        );
  bool _busy = false;
  String? _error;

  /// A PIN or success dialog is up; the screen's own action steps back so
  /// only the dialog's buttons show through the blur.
  bool _covered = false;

  /// One key per withdrawal attempt on this screen: a retry after a lost
  /// response reuses it, so the payout cannot happen twice.
  final _idempotencyKey = List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  int get _amountKobo => ((double.tryParse(_amount) ?? 0) * 100).round();

  String? get _amountProblem {
    final kobo = _amountKobo;
    if (kobo <= 0) return null;
    if (kobo > widget.availableKobo) {
      return 'That is more than your available balance.';
    }
    return null;
  }

  void _type(String key) {
    var next = _amount;
    if (key == '.') {
      if (next.contains('.')) return;
      next = next.isEmpty ? '0.' : '$next.';
    } else {
      final dot = next.indexOf('.');
      // Kobo has two places; a whole amount stays within ten digits.
      if (dot >= 0 && next.length - dot > 2) return;
      if (dot < 0 && next.length >= 10) return;
      next = next == '0' ? key : '$next$key';
    }
    setState(() {
      _amount = next;
      _error = null;
    });
  }

  void _backspace() {
    if (_amount.isEmpty) return;
    setState(() => _amount = _amount.substring(0, _amount.length - 1));
  }

  /// "15000.5" as "₦15,000.5": grouped while typing, decimals left as typed.
  String get _display {
    if (_amount.isEmpty) return '₦0';
    final parts = _amount.split('.');
    final whole = parts.first.isEmpty ? '0' : parts.first;
    final grouped = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) grouped.write(',');
      grouped.write(whole[i]);
    }
    return parts.length > 1 ? '₦$grouped.${parts[1]}' : '₦$grouped';
  }

  Future<void> _submit() async {
    final account = _account;
    if (account == null || _amountKobo <= 0 || _amountProblem != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final hasPin = await widget.api.hasPin();
      if (mounted) setState(() => _covered = true);
      if (!mounted) return;
      final String? pin;
      if (hasPin) {
        pin = await askPin(
          context,
          title: 'Enter your transaction PIN',
          message: 'Approve this withdrawal.',
        );
      } else {
        pin = await _createPin();
      }
      if (pin == null) return;
      await widget.api.withdraw(
        bankAccountId: account.id,
        amountKobo: _amountKobo,
        pin: pin,
        idempotencyKey: _idempotencyKey,
        referral: widget.referral,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await _showDialog<void>(
        context,
        (c) => _SuccessDialog(
          amountKobo: _amountKobo,
          destination: account.masked,
          onDone: () => Navigator.pop(c),
        ),
        top: 300,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _covered = false;
        });
      }
    }
  }

  Future<String?> _createPin() async {
    final first = await askPin(
      context,
      title: 'Create a transaction PIN',
      message: 'You’ll use these 4 digits to approve every withdrawal.',
    );
    if (first == null || !mounted) return null;
    final second = await askPin(
      context,
      title: 'Enter the PIN again',
      message: 'Make sure it matches.',
      icon: KarryamIcons.shieldcheck,
    );
    if (second == null) return null;
    if (first != second) {
      if (mounted) {
        setState(() => _error = 'The two PINs did not match. Try again.');
      }
      return null;
    }
    await widget.api.setPin(first);
    return first;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final problem = _amountProblem;
    final label = KarryamType.size(17, color: tokens.textSecondary);
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                28.kp,
                safe.top + 20.kp,
                28.kp,
                24.kp,
              ),
              children: [
                KarryamHeader(
                  widget.referral ? 'Cash out referrals' : 'Withdraw',
                  subtitle: widget.referral
                      ? 'Referral earnings: ${tripFare(widget.availableKobo)}'
                      : 'Available: ${tripFare(widget.availableKobo)}',
                ),
                SizedBox(height: 22.kp),
                _AmountField(
                  text: _display,
                  empty: _amount.isEmpty,
                  error: problem != null,
                ),
                if (problem != null) ...[
                  SizedBox(height: 10.kp),
                  Text(
                    problem,
                    style: KarryamType.size(16, color: tokens.danger),
                  ),
                ],
                Padding(
                  padding: EdgeInsets.only(top: 20.kp, bottom: 10.kp),
                  child: Text('Pay to', style: label),
                ),
                if (widget.accounts.isEmpty)
                  Text('Add a bank account first.', style: label)
                else
                  for (var i = 0; i < widget.accounts.length; i++)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 10.kp),
                      child: _PayToCard(
                        account: widget.accounts[i],
                        selected: widget.accounts[i] == _account,
                        onTap: () =>
                            setState(() => _account = widget.accounts[i]),
                      ),
                    ),
                if (_error != null) ...[
                  SizedBox(height: 14.kp),
                  KarryamNotice(_error!),
                ],
                SizedBox(height: 20.kp),
                KarryamKeypad(
                  left: '.',
                  keyHeight: 64,
                  onDigit: _type,
                  onBackspace: _backspace,
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(28.kp, 0, 28.kp, safe.bottom + 40.kp),
            child: Opacity(
              opacity: _covered ? 0 : 1,
              child: KarryamAction(
                'Withdraw',
                busy: _busy,
                onPressed:
                    _account == null || _amountKobo <= 0 || problem != null
                    ? null
                    : _submit,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The big amount box, with the teal caret after what has been typed.
class _AmountField extends StatelessWidget {
  const _AmountField({
    required this.text,
    required this.empty,
    required this.error,
  });

  final String text;
  final bool empty;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final line = error ? tokens.danger : tokens.accent;
    return Semantics(
      label: 'Amount',
      value: text,
      child: Container(
        constraints: BoxConstraints(minHeight: 96.kp),
        padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 14.kp),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(18.kp),
          border: Border.all(color: line, width: 1.5.kp),
        ),
        child: Row(
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  text,
                  maxLines: 1,
                  style: KarryamType.size(
                    44,
                    weight: FontWeight.w700,
                    color: empty ? tokens.textSecondary : tokens.textPrimary,
                  ),
                ),
              ),
            ),
            SizedBox(width: 4.kp),
            Container(width: 3.kp, height: 40.kp, color: line),
          ],
        ),
      ),
    );
  }
}

/// One payout account to choose, with its radio.
class _PayToCard extends StatelessWidget {
  const _PayToCard({
    required this.account,
    required this.selected,
    required this.onTap,
  });

  final BankAccount account;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Semantics(
      selected: selected,
      button: true,
      child: KarryamCard(
        onTap: onTap,
        padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 16.kp),
        child: Row(
          children: [
            Container(
              width: 24.kp,
              height: 24.kp,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? tokens.accent : tokens.line2,
                  width: selected ? 7.kp : 2.kp,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: tokens.accent.withValues(alpha: .25),
                          spreadRadius: 3.kp,
                        ),
                      ]
                    : null,
              ),
            ),
            SizedBox(width: 16.kp),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    account.masked.replaceFirst(' ••••', ' · ••••'),
                    style: KarryamType.size(
                      19,
                      weight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  SizedBox(height: 3.kp),
                  Text(
                    account.accountName,
                    style: KarryamType.size(16, color: tokens.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows [builder]'s card floating over the blurred screen, [top] board
/// pixels from the top of the screen (status bar included).
Future<T?> _showDialog<T>(
  BuildContext context,
  WidgetBuilder builder, {
  required double top,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (c, _, _) => _DialogFrame(top: top, card: builder(c)),
    transitionBuilder: (_, animation, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    ),
  );
}

class _DialogFrame extends StatelessWidget {
  const _DialogFrame({required this.top, required this.card, this.bottom});

  final double top;
  final Widget card;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    // The board's status bar is 64 pixels; the real one is the safe inset.
    final cardTop = safe.top + (top - 64).kp;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 4.kp, sigmaY: 4.kp),
              child: ColoredBox(
                color: tokens.canvas.withValues(alpha: .25),
                child: const ColoredBox(color: Color(0x73000000)),
              ),
            ),
          ),
          Positioned(
            left: 24.kp,
            right: 24.kp,
            top: cardTop,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 26.kp, vertical: 28.kp),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(32.kp),
                border: Border.all(color: tokens.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .4),
                    blurRadius: 60.kp,
                    offset: Offset(0, 30.kp),
                  ),
                ],
              ),
              child: card,
            ),
          ),
          if (bottom != null)
            Positioned(
              left: 24.kp,
              right: 24.kp,
              bottom: safe.bottom + 40.kp,
              child: bottom!,
            ),
        ],
      ),
    );
  }
}

/// Asks for a 4-digit PIN on the keypad; returns null if cancelled.
Future<String?> askPin(
  BuildContext context, {
  required String title,
  String? message,
  KarryamIconData icon = KarryamIcons.lock,
}) => showGeneralDialog<String>(
  context: context,
  barrierDismissible: false,
  barrierColor: Colors.transparent,
  transitionDuration: const Duration(milliseconds: 220),
  pageBuilder: (_, _, _) =>
      _PinDialog(title: title, message: message, icon: icon),
  transitionBuilder: (_, animation, _, child) => FadeTransition(
    opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
    child: child,
  ),
);

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.title, this.message, required this.icon});
  final String title;
  final String? message;
  final KarryamIconData icon;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  String _pin = '';

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final message = widget.message;
    final long = message != null && message.length > 30;
    return _DialogFrame(
      top: 220,
      bottom: KarryamKeypad(
        keyHeight: 62,
        onDigit: (d) {
          if (_pin.length < 4) setState(() => _pin += d);
        },
        onBackspace: () {
          if (_pin.isNotEmpty) {
            setState(() => _pin = _pin.substring(0, _pin.length - 1));
          }
        },
      ),
      card: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: KarryamHalo(
              size: 96,
              child: KarryamIcon(
                widget.icon,
                size: 36.kp,
                color: tokens.accent,
                strokeWidth: 2,
              ),
            ),
          ),
          SizedBox(height: 18.kp),
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: KarryamType.h2(tokens.textPrimary).copyWith(fontSize: 26.kp),
          ),
          if (message != null) ...[
            SizedBox(height: (long ? 8 : 6).kp),
            Text(
              message,
              textAlign: TextAlign.center,
              style: KarryamType.size(
                long ? 18 : 17,
                color: tokens.textSecondary,
              ).copyWith(height: long ? 1.45 : null),
            ),
          ],
          SizedBox(height: (long ? 24 : 20).kp),
          KarryamCodeBoxes(
            length: 4,
            digits: _pin,
            obscure: true,
            boxWidth: 64,
            boxHeight: 72,
          ),
          SizedBox(height: (long ? 24 : 22).kp),
          KarryamAction(
            'Continue',
            height: 62,
            onPressed: _pin.length == 4
                ? () => Navigator.pop(context, _pin)
                : null,
          ),
          SizedBox(height: 4.kp),
          KarryamAction(
            'Cancel',
            kind: KarryamButtonKind.text,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}

class _SuccessDialog extends StatelessWidget {
  const _SuccessDialog({
    required this.amountKobo,
    required this.destination,
    required this.onDone,
  });

  final int amountKobo;
  final String destination;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final muted = KarryamType.size(17, color: tokens.textSecondary);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 20.kp),
        const Center(child: KarryamCheckCircle(size: 80)),
        SizedBox(height: 42.kp),
        Text(
          'Withdrawal requested',
          textAlign: TextAlign.center,
          style: KarryamType.h2(tokens.textPrimary).copyWith(fontSize: 26.kp),
        ),
        SizedBox(height: 8.kp),
        Text(
          tripFare(amountKobo),
          textAlign: TextAlign.center,
          style: KarryamType.size(
            44,
            weight: FontWeight.w700,
            color: tokens.textPrimary,
          ),
        ),
        SizedBox(height: 8.kp),
        Text.rich(
          TextSpan(
            text: 'On its way to ',
            children: [
              TextSpan(
                text: destination.replaceFirst(' ••••', ' · ••••'),
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          textAlign: TextAlign.center,
          style: muted,
        ),
        Container(
          height: 1,
          margin: EdgeInsets.symmetric(vertical: 20.kp),
          color: tokens.border,
        ),
        Text(
          'Bank transfers usually arrive within minutes.',
          textAlign: TextAlign.center,
          style: muted.copyWith(height: 1.45),
        ),
        SizedBox(height: 22.kp),
        KarryamAction('Done', height: 62, onPressed: onDone),
      ],
    );
  }
}
