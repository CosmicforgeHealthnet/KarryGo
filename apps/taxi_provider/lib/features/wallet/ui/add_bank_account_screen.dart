import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../data/wallet_api.dart';

/// Adds a payout account. The account name is looked up from the bank so
/// the driver can confirm it before saving. Pops `true` when saved.
class AddBankAccountScreen extends StatefulWidget {
  const AddBankAccountScreen({super.key, required this.api});
  final WalletApi api;

  @override
  State<AddBankAccountScreen> createState() => _AddBankAccountScreenState();
}

class _AddBankAccountScreenState extends State<AddBankAccountScreen> {
  final _number = TextEditingController();
  final _focus = FocusNode();
  NigerianBank? _bank;
  List<NigerianBank>? _banks;
  bool _loadingBanks = false;
  String? _accountName;
  bool _resolving = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _number.addListener(_maybeResolve);
    _focus.addListener(() => setState(() {}));
    _loadBanks();
  }

  /// Paystack's bank list, through payment-wallet.
  Future<void> _loadBanks() async {
    setState(() {
      _loadingBanks = true;
      _error = null;
    });
    try {
      final banks = await widget.api.banks();
      if (mounted) setState(() => _banks = banks);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loadingBanks = false);
    }
  }

  @override
  void dispose() {
    _number.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The ten NUBAN digits, without the spaces shown while typing.
  String get _digits => _number.text.replaceAll(' ', '');

  Future<void> _maybeResolve() async {
    final number = _digits;
    final bank = _bank;
    if (bank == null || number.length != 10) {
      if (_accountName != null) setState(() => _accountName = null);
      return;
    }
    setState(() {
      _resolving = true;
      _error = null;
    });
    try {
      final name = await widget.api.resolveAccountName(
        bankCode: bank.code,
        accountNumber: number,
      );
      if (!mounted || number != _digits || bank != _bank) return;
      setState(() => _accountName = name);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  Future<void> _chooseBank() async {
    final banks = _banks;
    if (banks == null) {
      // The list failed to load (or is still loading): try again.
      if (!_loadingBanks) _loadBanks();
      return;
    }
    final bank = await showModalBottomSheet<NigerianBank>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      showDragHandle: false,
      barrierColor: const Color(0x59000000),
      builder: (_) => _BankPicker(banks: banks, selected: _bank),
    );
    if (bank == null || !mounted) return;
    setState(() => _bank = bank);
    _maybeResolve();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.addBankAccount(bank: _bank!, accountNumber: _digits);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final valueStyle = KarryamType.size(
      21,
      weight: FontWeight.w500,
      color: tokens.textPrimary,
    );
    Widget label(String text, double top) => Padding(
      padding: EdgeInsets.only(top: top.kp, bottom: 10.kp),
      child: Text(
        text,
        style: KarryamType.size(17, color: tokens.textSecondary),
      ),
    );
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
                const KarryamHeader(
                  'Add bank account',
                  subtitle: 'Where your withdrawals are paid',
                ),
                SizedBox(height: 28.kp),
                Center(
                  child: KarryamHalo(
                    size: 140,
                    child: KarryamIcon(
                      KarryamIcons.bank,
                      size: 50.kp,
                      color: tokens.accent,
                      strokeWidth: 1.8,
                    ),
                  ),
                ),
                label('Bank', 26),
                KarryamFieldBox(
                  minHeight: 66,
                  chevron: _banks != null,
                  onTap: _loadingBanks ? null : _chooseBank,
                  trailing: _loadingBanks
                      ? SizedBox(
                          width: 20.kp,
                          height: 20.kp,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: tokens.accent,
                          ),
                        )
                      : _banks == null
                      ? KarryamIcon(
                          KarryamIcons.refresh,
                          size: 22.kp,
                          color: tokens.textSecondary,
                        )
                      : null,
                  child: Text(
                    _bank?.name ??
                        (_loadingBanks
                            ? 'Loading banks…'
                            : _banks == null
                            ? 'Couldn’t load banks. Tap to retry'
                            : 'Choose your bank'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _bank == null
                        ? valueStyle.copyWith(color: tokens.textSecondary)
                        : valueStyle,
                  ),
                ),
                label('Account number', 18),
                KarryamFieldBox(
                  minHeight: 66,
                  active: _focus.hasFocus,
                  child: TextField(
                    controller: _number,
                    focusNode: _focus,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(10),
                      const _NubanFormatter(),
                    ],
                    cursorColor: tokens.accent,
                    style: valueStyle,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      hintText: '10-digit account number',
                      hintStyle: valueStyle.copyWith(
                        color: tokens.textSecondary.withValues(alpha: .6),
                      ),
                    ),
                  ),
                ),
                if (_resolving) ...[
                  SizedBox(height: 14.kp),
                  _NamePanel(
                    leading: SizedBox.square(
                      dimension: 30.kp,
                      child: Padding(
                        padding: EdgeInsets.all(4.kp),
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: tokens.accent,
                        ),
                      ),
                    ),
                    name: 'Checking the account…',
                  ),
                ] else if (_accountName != null) ...[
                  SizedBox(height: 14.kp),
                  _NamePanel(
                    leading: const KarryamCheckBadge(size: 30),
                    name: _accountName!,
                  ),
                ],
                if (_error != null) ...[
                  SizedBox(height: 14.kp),
                  KarryamNotice(_error!),
                ],
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(28.kp, 0, 28.kp, safe.bottom + 40.kp),
            child: KarryamAction(
              'Save account',
              busy: _saving,
              onPressed: _accountName == null ? null : _save,
            ),
          ),
        ],
      ),
    );
  }
}

/// The looked-up account holder, shown before the driver saves.
class _NamePanel extends StatelessWidget {
  const _NamePanel({required this.leading, required this.name});

  final Widget leading;
  final String name;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 16.kp),
      decoration: BoxDecoration(
        color: tokens.accent.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(30.kp),
        border: Border.all(color: tokens.accent.withValues(alpha: .3)),
      ),
      child: Row(
        children: [
          leading,
          SizedBox(width: 14.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Account name',
                  style: KarryamType.size(15, color: tokens.textSecondary),
                ),
                SizedBox(height: 2.kp),
                Text(
                  name,
                  style: KarryamType.size(
                    19,
                    weight: FontWeight.w600,
                    color: tokens.textPrimary,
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

/// Shows a NUBAN as "0123 45 4821" while it is typed.
class _NubanFormatter extends TextInputFormatter {
  const _NubanFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(' ', '');
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i == 4 || i == 6) out.write(' ');
      out.write(digits[i]);
    }
    final text = out.toString();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// The bank list with a search box: Paystack lists a few hundred banks.
class _BankPicker extends StatefulWidget {
  const _BankPicker({required this.banks, this.selected});

  final List<NigerianBank> banks;
  final NigerianBank? selected;

  @override
  State<_BankPicker> createState() => _BankPickerState();
}

class _BankPickerState extends State<_BankPicker> {
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final q = _query.text.trim().toLowerCase();
    final shown = q.isEmpty
        ? widget.banks
        : widget.banks.where((b) => b.name.toLowerCase().contains(q)).toList();
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(12.kp, 0, 12.kp, 12.kp + insets),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: KarryamFloatingSheet(
          padding: EdgeInsets.fromLTRB(24.kp, 16.kp, 24.kp, 12.kp),
          child: Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Choose your bank',
                  style: KarryamType.h2(tokens.textPrimary),
                ),
                SizedBox(height: 16.kp),
                KarryamFieldBox(
                  minHeight: 58,
                  active: true,
                  icon: KarryamIcons.search,
                  child: TextField(
                    controller: _query,
                    autofocus: false,
                    textCapitalization: TextCapitalization.words,
                    cursorColor: tokens.accent,
                    style: KarryamType.size(18, color: tokens.textPrimary),
                    decoration: InputDecoration(
                      isCollapsed: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      hintText: 'Search banks',
                      hintStyle: KarryamType.size(
                        18,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 8.kp),
                Flexible(
                  child: shown.isEmpty
                      ? Padding(
                          padding: EdgeInsets.symmetric(vertical: 28.kp),
                          child: Text(
                            'No bank matches “${_query.text.trim()}”.',
                            textAlign: TextAlign.center,
                            style: KarryamType.size(
                              17,
                              color: tokens.textSecondary,
                            ),
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: shown.length,
                          itemBuilder: (context, i) {
                            final bank = shown[i];
                            final picked = bank == widget.selected;
                            return InkWell(
                              borderRadius: BorderRadius.circular(14.kp),
                              onTap: () => Navigator.of(context).pop(bank),
                              child: Container(
                                padding: EdgeInsets.symmetric(vertical: 16.kp),
                                decoration: BoxDecoration(
                                  border: i == 0
                                      ? null
                                      : Border(
                                          top: BorderSide(color: tokens.border),
                                        ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        bank.name,
                                        style: KarryamType.size(
                                          19,
                                          weight: FontWeight.w500,
                                          color: picked
                                              ? tokens.accentText
                                              : tokens.textPrimary,
                                        ),
                                      ),
                                    ),
                                    if (picked)
                                      KarryamIcon(
                                        KarryamIcons.check,
                                        size: 22.kp,
                                        color: tokens.accent,
                                        strokeWidth: 2.4,
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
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
