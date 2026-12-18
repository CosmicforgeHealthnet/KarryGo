import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';

import '../models/wallet_models.dart';
import 'wallet_api.dart';

/// Everything the withdrawal / bank-account screens need from the backend.
///
/// [ApiWalletWithdrawalGateway] talks to payment-wallet-service with the
/// customer bearer token; [MockWalletWithdrawalGateway] is an in-memory stand
/// in used when the app runs in mock mode (no real money moves).
abstract class WalletWithdrawalGateway {
  Future<List<BankAccount>> listBankAccounts();
  Future<ResolvedBankAccount> resolveBankAccount({
    required String accountNumber,
    required String bankCode,
  });
  Future<BankAccount> addBankAccount({
    required String bankCode,
    required String bankName,
    required String accountNumber,
  });
  Future<void> deleteBankAccount(String id);
  Future<BankAccount> setDefaultBankAccount(String id);
  Future<CustomerWithdrawal> requestWithdrawal({
    required String bankAccountId,
    required int amountKobo,
    required String idempotencyKey,
    required String pin,
  });
  Future<List<CustomerWithdrawal>> listWithdrawals();
  Future<bool> pinIsSet();
  Future<void> setPin(String pin);
  Future<void> changePin({required String currentPin, required String newPin});
}

class ApiWalletWithdrawalGateway implements WalletWithdrawalGateway {
  ApiWalletWithdrawalGateway({required this.api, required this.accessToken});

  final WalletApi api;
  final String accessToken;

  @override
  Future<List<BankAccount>> listBankAccounts() =>
      api.listBankAccounts(accessToken: accessToken);

  @override
  Future<ResolvedBankAccount> resolveBankAccount({
    required String accountNumber,
    required String bankCode,
  }) => api.resolveBankAccount(
    accessToken: accessToken,
    accountNumber: accountNumber,
    bankCode: bankCode,
  );

  @override
  Future<BankAccount> addBankAccount({
    required String bankCode,
    required String bankName,
    required String accountNumber,
  }) => api.addBankAccount(
    accessToken: accessToken,
    bankCode: bankCode,
    bankName: bankName,
    accountNumber: accountNumber,
  );

  @override
  Future<void> deleteBankAccount(String id) =>
      api.deleteBankAccount(accessToken: accessToken, id: id);

  @override
  Future<BankAccount> setDefaultBankAccount(String id) =>
      api.setDefaultBankAccount(accessToken: accessToken, id: id);

  @override
  Future<CustomerWithdrawal> requestWithdrawal({
    required String bankAccountId,
    required int amountKobo,
    required String idempotencyKey,
    required String pin,
  }) => api.requestWithdrawal(
    accessToken: accessToken,
    bankAccountId: bankAccountId,
    amountKobo: amountKobo,
    idempotencyKey: idempotencyKey,
    pin: pin,
  );

  @override
  Future<List<CustomerWithdrawal>> listWithdrawals() =>
      api.listWithdrawals(accessToken: accessToken);

  @override
  Future<bool> pinIsSet() => api.getPinStatus(accessToken: accessToken);

  @override
  Future<void> setPin(String pin) =>
      api.setPin(accessToken: accessToken, pin: pin);

  @override
  Future<void> changePin({
    required String currentPin,
    required String newPin,
  }) => api.changePin(
    accessToken: accessToken,
    currentPin: currentPin,
    newPin: newPin,
  );
}

/// In-memory gateway for mock mode and tests. Mirrors the server rules that
/// matter to the UI: first account becomes default, PIN required, idempotent
/// withdrawals per key.
class MockWalletWithdrawalGateway implements WalletWithdrawalGateway {
  MockWalletWithdrawalGateway({
    List<BankAccount>? accounts,
    String? pin,
    this.latency = const Duration(milliseconds: 300),
  }) : _accounts = [...(accounts ?? demoAccounts)],
       _pin = pin;

  static const demoAccounts = <BankAccount>[
    BankAccount(
      id: 'acct-1',
      bankCode: '058',
      bankName: 'Guaranty Trust Bank (GTBank)',
      accountNumber: '0123456789',
      accountName: 'Chidex Okafor',
      isDefault: true,
    ),
    BankAccount(
      id: 'acct-2',
      bankCode: '044',
      bankName: 'Access Bank',
      accountNumber: '0987654321',
      accountName: 'Chidex Okafor',
    ),
  ];

  final Duration latency;
  final List<BankAccount> _accounts;
  final List<CustomerWithdrawal> _withdrawals = [];
  final Map<String, CustomerWithdrawal> _byKey = {};
  String? _pin;
  int _seq = 0;

  Future<void> _wait() => Future<void>.delayed(latency);

  @override
  Future<List<BankAccount>> listBankAccounts() async {
    await _wait();
    return List.of(_accounts);
  }

  @override
  Future<ResolvedBankAccount> resolveBankAccount({
    required String accountNumber,
    required String bankCode,
  }) async {
    await _wait();
    return ResolvedBankAccount(
      accountNumber: accountNumber,
      accountName: 'Chidex Okafor',
    );
  }

  @override
  Future<BankAccount> addBankAccount({
    required String bankCode,
    required String bankName,
    required String accountNumber,
  }) async {
    await _wait();
    final account = BankAccount(
      id: 'acct-${DateTime.now().microsecondsSinceEpoch}',
      bankCode: bankCode,
      bankName: bankName,
      accountNumber: accountNumber,
      accountName: 'Chidex Okafor',
      isDefault: _accounts.isEmpty,
    );
    _accounts.add(account);
    return account;
  }

  @override
  Future<void> deleteBankAccount(String id) async {
    await _wait();
    final wasDefault = _accounts.any((a) => a.id == id && a.isDefault);
    _accounts.removeWhere((a) => a.id == id);
    if (wasDefault && _accounts.isNotEmpty) {
      _accounts[0] = _accounts[0].copyWith(isDefault: true);
    }
  }

  @override
  Future<BankAccount> setDefaultBankAccount(String id) async {
    await _wait();
    for (var i = 0; i < _accounts.length; i++) {
      _accounts[i] = _accounts[i].copyWith(isDefault: _accounts[i].id == id);
    }
    return _accounts.firstWhere(
      (a) => a.id == id,
      orElse: () => throw const ApiException(
        code: 'not_found',
        message: 'Bank account not found.',
      ),
    );
  }

  @override
  Future<CustomerWithdrawal> requestWithdrawal({
    required String bankAccountId,
    required int amountKobo,
    required String idempotencyKey,
    required String pin,
  }) async {
    await _wait();
    if (_pin == null) {
      throw const ApiException(
        code: 'pin_not_set',
        message: 'Set a transaction PIN first.',
      );
    }
    if (pin != _pin) {
      throw const ApiException(
        code: 'invalid_pin',
        message: 'Incorrect transaction PIN.',
      );
    }
    final existing = _byKey[idempotencyKey];
    if (existing != null) return existing;
    _seq++;
    final w = CustomerWithdrawal(
      id: 'wd-$_seq',
      reference: 'MOCK-WD-$_seq',
      bankAccountId: bankAccountId,
      amountKobo: amountKobo,
      status: WithdrawalStatus.processing,
      createdAt: DateTime.now(),
    );
    _byKey[idempotencyKey] = w;
    _withdrawals.insert(0, w);
    return w;
  }

  @override
  Future<List<CustomerWithdrawal>> listWithdrawals() async {
    await _wait();
    return List.of(_withdrawals);
  }

  @override
  Future<bool> pinIsSet() async {
    await _wait();
    return _pin != null;
  }

  @override
  Future<void> setPin(String pin) async {
    await _wait();
    if (_pin != null) {
      throw const ApiException(
        code: 'conflict',
        message: 'A transaction PIN is already set.',
      );
    }
    _pin = pin;
  }

  @override
  Future<void> changePin({
    required String currentPin,
    required String newPin,
  }) async {
    await _wait();
    if (currentPin != _pin) {
      throw const ApiException(
        code: 'invalid_pin',
        message: 'Incorrect transaction PIN.',
      );
    }
    _pin = newPin;
  }
}
