import 'package:flutter/material.dart';

import '../models/driver_models.dart';
import '../state/driver_account_controller.dart';
import 'shell_theme.dart';

/// The mode picker: the driver's services, the one wallet they share, and
/// the services they can still join.
class DriverHomeScreen extends StatefulWidget {
  const DriverHomeScreen({super.key, required this.account});

  final DriverAccountController account;

  @override
  State<DriverHomeScreen> createState() => _DriverHomeScreenState();
}

class _DriverHomeScreenState extends State<DriverHomeScreen> {
  DriverLine? _opening;

  Future<void> _open(DriverLine line) async {
    if (_opening != null) return;
    setState(() => _opening = line);
    try {
      await widget.account.enterMode(line);
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  Future<void> _confirmSignOut() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('You will be signed out of every service on this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: ShellColors.danger),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (yes ?? false) await widget.account.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final home = account.home;
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: account.refreshHome,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              _Header(
                name: home?.driver.greetingName,
                onSignOut: _confirmSignOut,
              ),
              if (account.notice != null) ...[
                const SizedBox(height: 16),
                _Notice(message: account.notice!, onClose: account.dismissNotice),
              ],
              const SizedBox(height: 18),
              _WalletCard(balance: account.wallet, loading: account.homeLoading && account.wallet == null),
              const SizedBox(height: 26),
              if (home == null)
                _LoadState(
                  loading: account.homeLoading,
                  error: account.homeError,
                  onRetry: account.refreshHome,
                )
              else ...[
                const _SectionTitle('Your services'),
                const SizedBox(height: 10),
                if (home.enrollments.isEmpty)
                  const _EmptyServices()
                else
                  for (final e in home.enrollments) ...[
                    _ServiceCard(
                      enrollment: e,
                      opening: _opening == e.line,
                      onTap: () => _open(e.line),
                    ),
                    const SizedBox(height: 12),
                  ],
                if (home.canJoin.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const _SectionTitle('Add a service'),
                  const SizedBox(height: 4),
                  const Text(
                    'Drive in more ways with the same account and the same wallet.',
                    style: TextStyle(color: ShellColors.muted, fontSize: 13.5),
                  ),
                  const SizedBox(height: 10),
                  for (final offer in home.canJoin) ...[
                    _JoinCard(
                      offer: offer,
                      joining: account.joining == offer.line,
                      enabled: account.joining == null,
                      onJoin: () => account.join(offer.line),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
                if (account.homeError != null) ...[
                  const SizedBox(height: 8),
                  Text(account.homeError!, style: const TextStyle(color: ShellColors.danger, fontSize: 13)),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.name, required this.onSignOut});

  final String? name;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final initial = (name == null || name!.isEmpty) ? '?' : name!.characters.first.toUpperCase();
    return Row(
      children: [
        CircleAvatar(
          radius: 24,
          backgroundColor: ShellColors.navy,
          child: Text(initial, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 18)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name == null ? 'Welcome' : 'Hi, $name',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: ShellColors.text),
                overflow: TextOverflow.ellipsis,
              ),
              const Text(
                'Where do you want to work today?',
                style: TextStyle(fontSize: 13.5, color: ShellColors.muted),
              ),
            ],
          ),
        ),
        IconButton(
          key: const Key('sign-out'),
          tooltip: 'Sign out',
          onPressed: onSignOut,
          icon: const Icon(Icons.logout_rounded, color: ShellColors.muted),
        ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.onClose});

  final String message;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('home-notice'),
      padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
      decoration: BoxDecoration(
        color: ShellColors.warningSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.info_outline_rounded, color: ShellColors.warning, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: const TextStyle(color: ShellColors.text, fontSize: 13.5, height: 1.35)),
          ),
          IconButton(
            tooltip: 'Dismiss',
            visualDensity: VisualDensity.compact,
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded, size: 18, color: ShellColors.muted),
          ),
        ],
      ),
    );
  }
}

class _WalletCard extends StatelessWidget {
  const _WalletCard({required this.balance, required this.loading});

  final WalletBalance? balance;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final balance = this.balance;
    return Container(
      key: const Key('wallet-card'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [ShellColors.navyBright, ShellColors.navy, ShellColors.navyDeep],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.account_balance_wallet_outlined, color: Color(0xFFC9D3EE), size: 18),
              SizedBox(width: 8),
              Text('Wallet balance', style: TextStyle(color: Color(0xFFC9D3EE), fontSize: 13.5)),
            ],
          ),
          const SizedBox(height: 10),
          if (balance != null) ...[
            Text(
              formatNaira(balance.availableKobo),
              style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w700),
            ),
            if (balance.pendingKobo > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${formatNaira(balance.pendingKobo)} pending',
                  style: const TextStyle(color: Color(0xFFC9D3EE), fontSize: 13),
                ),
              ),
          ] else
            Text(
              loading ? 'Loading...' : 'Balance unavailable right now',
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
            ),
          const SizedBox(height: 14),
          const Text(
            'One balance for all your services. Withdraw from the wallet in any of them.',
            style: TextStyle(color: Color(0xFFC9D3EE), fontSize: 12.5, height: 1.35),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ShellColors.text),
  );
}

class _ModeTile extends StatelessWidget {
  const _ModeTile(this.look);
  final ModeLook look;

  @override
  Widget build(BuildContext context) => Container(
    width: 52,
    height: 52,
    decoration: BoxDecoration(
      color: look.tint.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Icon(look.icon, color: look.tint, size: 28),
  );
}

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({required this.enrollment, required this.opening, required this.onTap});

  final DriverEnrollment enrollment;
  final bool opening;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = ModeLook.of(enrollment.line);
    final (label, color, background) = (enrollment.activeJob ?? false)
        ? ('On a job', ShellColors.warning, ShellColors.warningSoft)
        : (enrollment.online ?? false)
        ? ('Online', ShellColors.success, ShellColors.successSoft)
        : ('Offline', ShellColors.muted, ShellColors.canvas);
    return Material(
      color: ShellColors.card,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: Key('service-${enrollment.line.wire}'),
        borderRadius: BorderRadius.circular(18),
        onTap: opening ? null : onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: ShellColors.border),
          ),
          child: Row(
            children: [
              _ModeTile(look),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      enrollment.label,
                      style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: ShellColors.text),
                    ),
                    const SizedBox(height: 3),
                    Text(look.description, style: const TextStyle(fontSize: 13, color: ShellColors.muted)),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(99)),
                      child: Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
              if (opening)
                const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
              else
                const Icon(Icons.chevron_right_rounded, color: ShellColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _JoinCard extends StatelessWidget {
  const _JoinCard({required this.offer, required this.joining, required this.enabled, required this.onJoin});

  final ModeOffer offer;
  final bool joining;
  final bool enabled;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final look = ModeLook.of(offer.line);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ShellColors.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ShellColors.border),
      ),
      child: Row(
        children: [
          _ModeTile(look),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(offer.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ShellColors.text)),
                const SizedBox(height: 3),
                Text(look.description, style: const TextStyle(fontSize: 13, color: ShellColors.muted)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: Key('join-${offer.line.wire}'),
            onPressed: enabled ? onJoin : null,
            style: OutlinedButton.styleFrom(
              foregroundColor: ShellColors.navy,
              side: const BorderSide(color: ShellColors.navy),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: joining
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Join'),
          ),
        ],
      ),
    );
  }
}

class _EmptyServices extends StatelessWidget {
  const _EmptyServices();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: ShellColors.card,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: ShellColors.border),
    ),
    child: const Text(
      'You have not joined a service yet. Pick one below to get started.',
      style: TextStyle(color: ShellColors.muted, fontSize: 14, height: 1.4),
    ),
  );
}

class _LoadState extends StatelessWidget {
  const _LoadState({required this.loading, required this.error, required this.onRetry});

  final bool loading;
  final String? error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    if (loading || error == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Column(
      children: [
        Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: ShellColors.muted)),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    );
  }
}
