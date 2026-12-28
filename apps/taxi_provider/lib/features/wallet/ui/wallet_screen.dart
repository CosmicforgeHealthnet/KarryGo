import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/karryam_ui.dart'
    show KarryamPlaceholder, humanize, showApiError;
import '../../../core/widgets/trip_action_sheet.dart';
import '../../trips/ui/trips_screen.dart' show tripFare, tripWhen;
import '../data/wallet_api.dart';
import 'add_bank_account_screen.dart';
import 'withdraw_screen.dart';

/// Wallet: balance, payout accounts and recent activity.
class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key, required this.api});
  final WalletApi api;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  WalletBalance? _balance;
  List<BankAccount>? _accounts;

  /// Null while loading, or when the history could not be read: the
  /// balance and accounts are what the screen is for, so a history failure
  /// hides that section rather than the whole wallet.
  List<WalletTransaction>? _activity;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final results = await Future.wait([
        widget.api.balance(),
        widget.api.bankAccounts(),
      ]);
      if (!mounted) return;
      setState(() {
        _balance = results[0] as WalletBalance;
        _accounts = results[1] as List<BankAccount>;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    try {
      final activity = await widget.api.transactions();
      if (mounted) setState(() => _activity = activity);
    } on ApiException {
      // Keeps the wallet usable; the section simply stays hidden.
    }
  }

  Future<void> _open(Widget screen) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => screen));
    if (changed == true) _load();
  }

  Future<void> _accountActions(BankAccount account) async {
    final choice = await showKarryamChoice<String>(
      context,
      title: account.masked,
      options: [if (!account.isDefault) 'default', 'remove'],
      label: (o) => o == 'default' ? 'Make default' : 'Remove account',
      icon: (o) => o == 'default' ? KarryamIcons.check : KarryamIcons.x,
    );
    if (!mounted || choice == null) return;
    if (choice == 'default') {
      await _makeDefault(account);
    } else {
      await _remove(account);
    }
  }

  Future<void> _remove(BankAccount account) async {
    final tokens = KarryamDesignTokens.of(context);
    final ok = await showTripActionSheet<bool>(
      context,
      (c) => TripActionSheet(
        icon: KarryamIcons.bank,
        iconColor: tokens.danger,
        title: 'Remove this account?',
        description: account.masked,
        action: 'Remove',
        onAction: () => Navigator.pop(c, true),
        secondary: KarryamAction(
          'Cancel',
          kind: KarryamButtonKind.soft,
          onPressed: () => Navigator.pop(c, false),
        ),
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.removeBankAccount(account.id);
      _load();
    } on ApiException catch (e) {
      if (mounted) showApiError(context, e);
    }
  }

  Future<void> _makeDefault(BankAccount account) async {
    try {
      await widget.api.setDefault(account.id);
      _load();
    } on ApiException catch (e) {
      if (mounted) showApiError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final balance = _balance;
    final accounts = _accounts;
    final activity = _activity;
    final Widget body;
    if (_error != null && balance == null) {
      body = KarryamPlaceholder.error(message: _error!, onRetry: _load);
    } else if (balance == null || accounts == null) {
      body = const KarryamPlaceholder.loading();
    } else {
      body = RefreshIndicator(
        color: tokens.accent,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            _BalanceCard(
              availableKobo: balance.availableKobo,
              pendingKobo: balance.pendingKobo,
              // Withdrawing needs both money and somewhere to send it, so
              // the reason is said up front instead of at the end.
              disabledReason: balance.availableKobo <= 0
                  ? 'Earnings appear here once a trip is settled.'
                  : accounts.isEmpty
                  ? 'Add a payout account to withdraw.'
                  : null,
              onWithdraw: () => _open(
                WithdrawScreen(
                  api: widget.api,
                  availableKobo: balance.availableKobo,
                  accounts: accounts,
                ),
              ),
            ),
            _title(context, 'Payout accounts'),
            if (accounts.isEmpty)
              Padding(
                padding: EdgeInsets.only(top: 12.kp),
                child: KarryamCard(
                  padding: EdgeInsets.symmetric(
                    horizontal: 20.kp,
                    vertical: 18.kp,
                  ),
                  child: Row(
                    children: [
                      KarryamIconTile(
                        size: 52,
                        radius: 16,
                        child: KarryamIcon(
                          KarryamIcons.bank,
                          size: 26.kp,
                          color: tokens.textSecondary,
                        ),
                      ),
                      SizedBox(width: 16.kp),
                      Expanded(
                        child: Text(
                          'Add a bank account to withdraw your earnings.',
                          style: KarryamType.size(
                            17,
                            color: tokens.textSecondary,
                          ).copyWith(height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            for (final account in accounts)
              Padding(
                padding: EdgeInsets.only(top: 12.kp),
                child: _AccountCard(
                  account: account,
                  onMore: () => _accountActions(account),
                ),
              ),
            SizedBox(height: 14.kp),
            KarryamAction(
              'Add bank account',
              kind: KarryamButtonKind.ghost,
              icon: KarryamIcons.plus,
              height: 62,
              onPressed: () => _open(AddBankAccountScreen(api: widget.api)),
            ),
            if (activity != null && activity.isNotEmpty) ...[
              _title(context, 'Recent activity'),
              SizedBox(height: 12.kp),
              KarryamListRows([
                for (final item in activity) _activityRow(tokens, item),
              ], rowPadding: 14),
            ],
          ],
        ),
      );
    }
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Padding(
        padding: EdgeInsets.fromLTRB(28.kp, safe.top + 20.kp, 28.kp, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const KarryamHeader(
              'Wallet',
              subtitle: 'Your earnings and payouts',
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: safe.bottom),
                child: body,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _title(BuildContext context, String text) => Padding(
    padding: EdgeInsets.only(top: 28.kp),
    child: Text(
      text,
      style: KarryamType.h3(
        KarryamDesignTokens.of(context).textPrimary,
      ).copyWith(fontSize: 22.kp),
    ),
  );

  KarryamRowData _activityRow(
    KarryamDesignTokens tokens,
    WalletTransaction item,
  ) {
    final (
      KarryamIconData icon,
      Color? iconColor,
      String title,
    ) = switch (item.type) {
      'job_settlement' || 'managed_work_settlement' => (
        KarryamIcons.car,
        tokens.accent,
        'Trip earnings',
      ),
      'withdrawal_reserved' ||
      'withdrawal_paid' => (KarryamIcons.bank, null, 'Payout to your bank'),
      'withdrawal_reversed' ||
      'withdrawal_cancelled' => (KarryamIcons.bank, null, 'Payout returned'),
      _ => (
        item.credit ? KarryamIcons.plus : KarryamIcons.bank,
        null,
        humanize(item.type),
      ),
    };
    final amount = tripFare(item.amountKobo);
    return KarryamRowData(
      icon: icon,
      iconColor: iconColor,
      title: title,
      subtitle: tripWhen(item.createdAt),
      trailing: Text(
        item.credit ? '+ $amount' : '− $amount',
        style: KarryamType.size(
          19,
          weight: FontWeight.w600,
          color: item.credit ? tokens.accentText : tokens.textPrimary,
        ),
      ),
    );
  }
}

/// One saved payout account.
class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.account, required this.onMore});

  final BankAccount account;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final number = account.accountNumber;
    final tail = number.length > 4
        ? number.substring(number.length - 4)
        : number;
    return KarryamCard(
      padding: EdgeInsets.fromLTRB(20.kp, 18.kp, 8.kp, 18.kp),
      child: Row(
        children: [
          KarryamIconTile(
            size: 52,
            radius: 16,
            child: KarryamIcon(
              KarryamIcons.bank,
              size: 26.kp,
              color: tokens.textPrimary,
            ),
          ),
          SizedBox(width: 16.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        account.bankName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KarryamType.size(
                          19,
                          weight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    if (account.isDefault) ...[
                      SizedBox(width: 10.kp),
                      const KarryamTag('Default'),
                    ],
                  ],
                ),
                SizedBox(height: 4.kp),
                Text(
                  '•••• $tail · ${account.accountName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KarryamType.size(16, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Account options',
            onPressed: onMore,
            icon: KarryamIcon(
              KarryamIcons.dots,
              size: 24.kp,
              color: tokens.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// The wallet's hero card: what the driver can withdraw, and the action.
///
/// It keeps its charcoal gradient in both themes: it is the one surface on the
/// screen that should read as a balance rather than another row.
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({
    required this.availableKobo,
    required this.pendingKobo,
    required this.disabledReason,
    required this.onWithdraw,
  });

  final int availableKobo;
  final int pendingKobo;

  /// Why withdrawing is unavailable, or null when it is available.
  final String? disabledReason;
  final VoidCallback onWithdraw;

  static const _muted = Color(0xFFA8A8A8);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.only(top: 24.kp),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30.kp),
        border: Border.all(color: const Color(0x1FFFFFFF)),
        gradient: const LinearGradient(
          // 150deg, as on the board: raised into surface by 60%.
          begin: Alignment(-.5, -.87),
          end: Alignment(.5, .87),
          colors: [Color(0xFF303030), Color(0xFF262626)],
          stops: [0, .6],
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            right: -20.kp,
            top: -10.kp,
            child: Opacity(
              opacity: .25,
              child: CustomPaint(
                size: Size(200.kp, 140.kp),
                painter: const _CurvesPainter(),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(24.kp),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Available to withdraw',
                  style: KarryamType.size(17, color: _muted),
                ),
                SizedBox(height: 6.kp),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: KarryamCountUp(
                    value: availableKobo,
                    format: tripFare,
                    duration: const Duration(milliseconds: 1100),
                    style: KarryamType.size(
                      48,
                      weight: FontWeight.w700,
                      color: Colors.white,
                    ).copyWith(letterSpacing: -.5.kp, height: 1.2),
                  ),
                ),
                SizedBox(height: 8.kp),
                // Pending is always shown, including at zero, so a fare that
                // has not settled yet reads as a wait, not as missing money.
                Row(
                  children: [
                    KarryamIcon(
                      KarryamIcons.clock,
                      size: 20.kp,
                      color: KarryamColors.teal,
                    ),
                    SizedBox(width: 8.kp),
                    Expanded(
                      child: Text(
                        pendingKobo > 0
                            ? '${tripFare(pendingKobo)} still settling'
                            : 'Nothing pending',
                        style: KarryamType.size(17, color: _muted),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 20.kp),
                KarryamAction(
                  'Withdraw',
                  height: 62,
                  onPressed: disabledReason == null ? onWithdraw : null,
                ),
                if (disabledReason != null) ...[
                  SizedBox(height: 10.kp),
                  Text(
                    disabledReason!,
                    style: KarryamType.size(16, color: _muted),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The five sweeping mint lines in the balance card's corner.
class _CurvesPainter extends CustomPainter {
  const _CurvesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 200;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2 * s
      ..color = const Color(0xFF99E7DC);
    for (var i = 0; i < 5; i++) {
      final x = 22.0 * i;
      final path = Path()
        ..moveTo((20 + x) * s, -10 * s)
        ..cubicTo(
          (60 + x) * s,
          40 * s,
          (30 + x) * s,
          90 * s,
          (110 + x) * s,
          150 * s,
        );
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_CurvesPainter old) => false;
}
