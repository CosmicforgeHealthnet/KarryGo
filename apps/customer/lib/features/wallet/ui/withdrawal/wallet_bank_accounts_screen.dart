import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../data/wallet_withdrawal_gateway.dart';
import '../../models/wallet_models.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../widgets/wallet_money_form.dart';

/// Linked bank accounts: list, set default, delete, add.
class WalletBankAccountsScreen extends StatefulWidget {
  const WalletBankAccountsScreen({super.key, required this.gateway});
  final WalletWithdrawalGateway gateway;

  @override
  State<WalletBankAccountsScreen> createState() =>
      _WalletBankAccountsScreenState();
}

class _WalletBankAccountsScreenState extends State<WalletBankAccountsScreen> {
  List<BankAccount> _accounts = const [];
  bool _loading = true;
  String? _busyId;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final accounts = await widget.gateway.listBankAccounts();
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _run(String id, Future<void> Function() op) async {
    setState(() => _busyId = id);
    try {
      await op();
      await _load();
    } on ApiException catch (e) {
      if (mounted) {
        await showJourneyResponse(
          context,
          title: e.title,
          message: e.message,
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _delete(BankAccount a) async {
    final ok = await showJourneyConfirm(
      context,
      title: 'Remove bank account?',
      message: '${a.bankName} ${a.maskedNumber} will no longer receive withdrawals.',
      action: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(a.id, () => widget.gateway.deleteBankAccount(a.id));
  }

  Future<void> _add() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => WalletAddBankAccountScreen(gateway: widget.gateway),
      ),
    );
    if (added == true && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    return WalletFlowScaffold(
      title: 'Bank accounts',
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
          children: [
            const JourneyHeading(
              'Withdrawal accounts',
              caption:
                  'Money you withdraw goes to your default account unless you pick another.',
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error case final e?)
              JourneyNotice(e.message, tone: JourneyTone.error)
            else if (_accounts.isEmpty)
              const JourneyNotice(
                'You have not added a bank account yet.',
              )
            else
              for (final a in _accounts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: JourneyCard(
                    padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                    child: Row(
                      children: [
                        Expanded(child: WalletBankTile(account: a)),
                        if (_busyId == a.id)
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        else
                          PopupMenuButton<String>(
                            key: ValueKey('bank-menu-${a.id}'),
                            onSelected: (v) => v == 'default'
                                ? _run(
                                    a.id,
                                    () => widget.gateway
                                        .setDefaultBankAccount(a.id),
                                  )
                                : _delete(a),
                            itemBuilder: (_) => [
                              if (!a.isDefault)
                                const PopupMenuItem(
                                  value: 'default',
                                  child: Text('Set as default'),
                                ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('Remove'),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
            for (final a in _accounts.where((a) => a.isDefault))
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'Default: ${a.bankName} ${a.maskedNumber}',
                  style: customerTextStyle(
                    context,
                    journeyBody,
                  ).copyWith(fontSize: 13),
                ),
              ),
          ],
        ),
      ),
      bottom: JourneyButton(label: 'Add bank account', onPressed: _add),
    );
  }
}

/// Bank picker + 10-digit account number. Resolves the account name
/// automatically before it can be saved.
class WalletAddBankAccountScreen extends StatefulWidget {
  const WalletAddBankAccountScreen({super.key, required this.gateway});
  final WalletWithdrawalGateway gateway;

  @override
  State<WalletAddBankAccountScreen> createState() =>
      _WalletAddBankAccountScreenState();
}

class _WalletAddBankAccountScreenState
    extends State<WalletAddBankAccountScreen> {
  final _number = TextEditingController();
  final _bankField = TextEditingController();
  NigerianBank? _bank;
  ResolvedBankAccount? _resolved;
  bool _resolving = false;
  bool _saving = false;
  String? _error;
  int _resolveSeq = 0;

  @override
  void dispose() {
    _number.dispose();
    _bankField.dispose();
    super.dispose();
  }

  Future<void> _pickBank() async {
    final bank = await showModalBottomSheet<NigerianBank>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              for (final b in nigerianBanks)
                ListTile(
                  title: Text(b.name),
                  trailing: _bank?.code == b.code
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.pop(context, b),
                ),
            ],
          ),
        ),
      ),
    );
    if (bank == null || !mounted) return;
    setState(() {
      _bank = bank;
      _bankField.text = bank.name;
    });
    _maybeResolve();
  }

  void _maybeResolve() {
    final number = _number.text.trim();
    final bank = _bank;
    setState(() {
      _resolved = null;
      _error = null;
    });
    if (bank == null || number.length != 10) return;
    final seq = ++_resolveSeq;
    setState(() => _resolving = true);
    unawaited(() async {
      try {
        final r = await widget.gateway.resolveBankAccount(
          accountNumber: number,
          bankCode: bank.code,
        );
        if (!mounted || seq != _resolveSeq) return;
        setState(() => _resolved = r);
      } on ApiException catch (e) {
        if (!mounted || seq != _resolveSeq) return;
        setState(() => _error = e.message);
      } finally {
        if (mounted && seq == _resolveSeq) setState(() => _resolving = false);
      }
    }());
  }

  Future<void> _save() async {
    final bank = _bank;
    if (bank == null || _resolved == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.gateway.addBankAccount(
        bankCode: bank.code,
        bankName: bank.name,
        accountNumber: _number.text.trim(),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return WalletFlowScaffold(
      title: 'Add bank account',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        children: [
          const JourneyHeading(
            'Enter bank details',
            caption: 'We confirm the account name with your bank before saving.',
          ),
          JourneyField(
            label: 'Bank',
            controller: _bankField,
            hint: 'Select bank',
            readOnly: true,
            onTap: _saving ? null : _pickBank,
          ),
          TextField(
            key: const ValueKey('account-number-field'),
            controller: _number,
            enabled: !_saving,
            keyboardType: TextInputType.number,
            maxLength: 10,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Account number',
              hintText: '10-digit NUBAN',
            ),
            onChanged: (_) => _maybeResolve(),
          ),
          const SizedBox(height: 12),
          if (_resolving)
            const Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text('Checking account name...'),
              ],
            )
          else if (_resolved case final r?)
            JourneyNotice(
              r.accountName,
              title: 'Account name',
              tone: JourneyTone.success,
            ),
          if (_error case final e?) ...[
            const SizedBox(height: 12),
            JourneyNotice(e, tone: JourneyTone.error),
          ],
        ],
      ),
      bottom: JourneyButton(
        label: _saving ? 'Saving...' : 'Save account',
        busy: _saving,
        onPressed: _resolved != null && !_saving && !_resolving ? _save : null,
      ),
    );
  }
}
