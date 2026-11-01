import 'dart:math';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/foundation.dart';

import '../data/wallet_withdrawal_gateway.dart';
import '../models/wallet_models.dart';
import '../ui/widgets/wallet_amount_keypad.dart';

enum WalletWithdrawalStatus {
  /// Amount + bank account form.
  enterAmount,

  /// Kept for compatibility; account selection lives on the amount form.
  selectAccount,

  /// PIN gate (enter, or create + confirm when no PIN is set).
  authorize,
  submitting,
  success,
}

enum WalletPinPhase { checking, enter, create, confirm }

/// Drives the real customer withdrawal flow against payment-wallet-service:
/// load bank accounts + PIN status, enter amount, pick account, authorize with
/// a transaction PIN, submit `POST /withdrawals`.
///
/// Idempotency: one key per attempt. A retry of the same attempt (e.g. after a
/// network error or wrong PIN) reuses the key; changing the amount or account
/// starts a new attempt with a new key.
class WalletWithdrawalController extends ChangeNotifier {
  WalletWithdrawalController({
    required this.gateway,
    required this.availableKobo,
    this.pendingKobo = 0,
  });

  final WalletWithdrawalGateway gateway;

  /// Withdrawable balance (wallet summary `available_kobo`).
  final int availableKobo;

  /// Money already in flight (wallet summary `pending_kobo`).
  final int pendingKobo;

  static const int minimumKobo = 10000;
  static const int pinLength = 4;

  bool _disposed = false;
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  WalletWithdrawalStatus _status = WalletWithdrawalStatus.enterAmount;
  WalletWithdrawalStatus get status => _status;

  bool _loading = false;
  bool get loading => _loading;
  ApiException? _loadError;
  ApiException? get loadError => _loadError;

  List<BankAccount> _bankAccounts = const [];
  List<BankAccount> get bankAccounts => _bankAccounts;

  bool? _pinSet;
  bool? get pinSet => _pinSet;

  // ── Load ─────────────────────────────────────────────────────────────────

  Future<void> load() async {
    _loading = true;
    _loadError = null;
    _notify();
    try {
      final results = await Future.wait([
        gateway.listBankAccounts(),
        gateway.pinIsSet(),
      ]);
      _bankAccounts = results[0] as List<BankAccount>;
      _pinSet = results[1] as bool;
      _reconcileSelection();
    } on ApiException catch (e) {
      _loadError = e;
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// Re-reads bank accounts (after the manage screen changed them).
  Future<void> refreshAccounts() async {
    try {
      _bankAccounts = await gateway.listBankAccounts();
      _reconcileSelection();
      _notify();
    } on ApiException catch (e) {
      _loadError = e;
      _notify();
    }
  }

  void _reconcileSelection() {
    final current = _selectedAccount;
    if (current != null) {
      final match = _bankAccounts.where((a) => a.id == current.id);
      if (match.isNotEmpty) {
        _selectedAccount = match.first;
        return;
      }
    }
    final def = _bankAccounts.where((a) => a.isDefault);
    _selectedAccount = def.isNotEmpty
        ? def.first
        : (_bankAccounts.isNotEmpty ? _bankAccounts.first : null);
    _newAttempt();
  }

  // ── Amount ───────────────────────────────────────────────────────────────

  String _amountText = '';
  String get amountText => _amountText;

  int get amountKobo {
    final value = double.tryParse(_amountText) ?? 0;
    return (value * 100).round();
  }

  String get amountDisplay {
    if (_amountText.isEmpty) return '₦0';
    return formatKobo(amountKobo);
  }

  String? _amountError;
  String? get amountError => _amountError;

  bool get amountValid =>
      amountKobo >= minimumKobo && amountKobo <= availableKobo;

  bool get canReview =>
      amountValid && _selectedAccount != null && !_loading;

  void setAmount(String value) {
    if (value == _amountText) return;
    _amountText = value;
    _amountError = null;
    _newAttempt();
    _notify();
  }

  void appendAmount(String digitOrDot) =>
      setAmount(applyAmountKey(_amountText, digitOrDot));

  void backspaceAmountKey() => setAmount(backspaceAmount(_amountText));

  void confirmAmount() {
    if (amountKobo < minimumKobo) {
      _amountError = 'Minimum withdrawal is ${formatKobo(minimumKobo)}.';
      _notify();
      return;
    }
    if (amountKobo > availableKobo) {
      _amountError = 'Amount exceeds your available balance.';
      _notify();
      return;
    }
    _amountError = null;
    _notify();
  }

  // ── Account ──────────────────────────────────────────────────────────────

  BankAccount? _selectedAccount;
  BankAccount? get selectedAccount => _selectedAccount;

  void selectAccount(BankAccount account) {
    if (_selectedAccount?.id != account.id) _newAttempt();
    _selectedAccount = account;
    _notify();
  }

  /// Compatibility no-op: account selection no longer has its own step.
  void confirmAccount() {}

  // ── Authorize (PIN) ──────────────────────────────────────────────────────

  String? _idempotencyKey;
  String? get idempotencyKey => _idempotencyKey;

  void _newAttempt() => _idempotencyKey = null;

  WalletPinPhase _pinPhase = WalletPinPhase.checking;
  WalletPinPhase get pinPhase => _pinPhase;

  String _pin = '';
  String get pin => _pin;
  String _firstPin = '';

  String? _pinError;
  String? get pinError => _pinError;

  /// Moves from the review sheet to the PIN gate.
  Future<void> startAuthorize() async {
    confirmAmount();
    if (!canReview) return;
    _idempotencyKey ??= _generateKey();
    _status = WalletWithdrawalStatus.authorize;
    _pin = '';
    _firstPin = '';
    _pinError = null;
    if (_pinSet == null) {
      _pinPhase = WalletPinPhase.checking;
      _notify();
      try {
        _pinSet = await gateway.pinIsSet();
      } on ApiException catch (e) {
        _pinError = e.message;
        _pinSet = true; // fall back to enter; server will tell us otherwise
      }
    }
    _pinPhase = _pinSet! ? WalletPinPhase.enter : WalletPinPhase.create;
    _notify();
  }

  void appendPin(String digit) {
    if (_status != WalletWithdrawalStatus.authorize ||
        _pinPhase == WalletPinPhase.checking ||
        _pin.length >= pinLength) {
      return;
    }
    _pin = '$_pin$digit';
    _pinError = null;
    _notify();
    if (_pin.length == pinLength) _onPinComplete();
  }

  void backspacePin() {
    if (_pin.isEmpty) return;
    _pin = _pin.substring(0, _pin.length - 1);
    _notify();
  }

  Future<void> _onPinComplete() async {
    switch (_pinPhase) {
      case WalletPinPhase.create:
        _firstPin = _pin;
        _pin = '';
        _pinPhase = WalletPinPhase.confirm;
        _notify();
      case WalletPinPhase.confirm:
        if (_pin != _firstPin) {
          _pin = '';
          _firstPin = '';
          _pinPhase = WalletPinPhase.create;
          _pinError = 'PINs did not match. Create your PIN again.';
          _notify();
          return;
        }
        final chosen = _pin;
        _status = WalletWithdrawalStatus.submitting;
        _notify();
        try {
          await gateway.setPin(chosen);
          _pinSet = true;
        } on ApiException catch (e) {
          if (_disposed) return;
          _status = WalletWithdrawalStatus.authorize;
          _pin = '';
          _firstPin = '';
          _pinPhase = WalletPinPhase.create;
          _pinError = e.message;
          _notify();
          return;
        }
        await _submit(chosen);
      case WalletPinPhase.enter:
        await _submit(_pin);
      case WalletPinPhase.checking:
        break;
    }
  }

  // ── Submit ───────────────────────────────────────────────────────────────

  CustomerWithdrawal? _result;
  CustomerWithdrawal? get result => _result;

  ApiException? _submitError;
  ApiException? get submitError => _submitError;

  Future<void> _submit(String pin) async {
    final account = _selectedAccount;
    if (account == null || !amountValid) return;
    _idempotencyKey ??= _generateKey();
    _status = WalletWithdrawalStatus.submitting;
    _submitError = null;
    _notify();
    try {
      _result = await gateway.requestWithdrawal(
        bankAccountId: account.id,
        amountKobo: amountKobo,
        idempotencyKey: _idempotencyKey!,
        pin: pin,
      );
      if (_disposed) return;
      _status = WalletWithdrawalStatus.success;
      _notify();
    } on ApiException catch (e) {
      if (_disposed) return;
      _submitError = e;
      _pin = '';
      switch (e.code) {
        case 'pin_not_set':
          _pinSet = false;
          _status = WalletWithdrawalStatus.authorize;
          _pinPhase = WalletPinPhase.create;
          _pinError = 'Create a transaction PIN to continue.';
        case 'invalid_pin':
          _status = WalletWithdrawalStatus.authorize;
          _pinPhase = WalletPinPhase.enter;
          _pinError = e.message.isEmpty ? 'Incorrect PIN.' : e.message;
        case 'pin_locked':
          _status = WalletWithdrawalStatus.authorize;
          _pinPhase = WalletPinPhase.enter;
          _pinError = e.message.isEmpty
              ? 'Too many wrong attempts. Try again later.'
              : e.message;
        default:
          // conflict (insufficient balance), validation, network, etc.
          // Network/server errors keep the key so a retry is the same attempt.
          if (!e.isRetryable) _newAttempt();
          _status = WalletWithdrawalStatus.enterAmount;
          _amountError = e.message;
      }
      _notify();
    }
  }

  // ── Navigation ───────────────────────────────────────────────────────────

  void back() {
    if (_status == WalletWithdrawalStatus.authorize) {
      _pin = '';
      _firstPin = '';
      _pinError = null;
      _status = WalletWithdrawalStatus.enterAmount;
      _notify();
    }
  }

  static String _generateKey() {
    final r = Random.secure();
    final hex = List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'cust-wd-$hex';
  }
}
