import 'package:flutter/foundation.dart';

import '../../../core/data/driver_client.dart';

/// The driver's wallet (payment-wallet `GET /provider/earnings`).
@immutable
class WalletBalance {
  const WalletBalance({
    required this.availableKobo,
    required this.pendingKobo,
    this.referralKobo = 0,
  });
  final int availableKobo;
  final int pendingKobo;

  /// Referral earnings, withdrawn separately from trip earnings.
  final int referralKobo;

  factory WalletBalance.fromJson(Map<String, dynamic> j) => WalletBalance(
    availableKobo: (j['available_kobo'] as num? ?? 0).toInt(),
    pendingKobo: (j['pending_kobo'] as num? ?? 0).toInt(),
    referralKobo: (j['referral_kobo'] as num? ?? 0).toInt(),
  );
}

/// A saved payout bank account.
@immutable
class BankAccount {
  const BankAccount({
    required this.id,
    required this.bankName,
    required this.accountNumber,
    required this.accountName,
    required this.isDefault,
  });
  final String id;
  final String bankName;
  final String accountNumber;
  final String accountName;
  final bool isDefault;

  /// "GTBank •••• 6789".
  String get masked {
    final n = accountNumber;
    final tail = n.length > 4 ? n.substring(n.length - 4) : n;
    return '$bankName •••• $tail';
  }

  factory BankAccount.fromJson(Map<String, dynamic> j) => BankAccount(
    id: j['id'] as String? ?? '',
    bankName: j['bank_name'] as String? ?? '',
    accountNumber: j['account_number'] as String? ?? '',
    accountName: j['account_name'] as String? ?? '',
    isDefault: j['is_default'] == true,
  );
}

/// One movement on the driver's earnings balance
/// (payment-wallet `GET /provider/transactions`).
@immutable
class WalletTransaction {
  const WalletTransaction({
    required this.reference,
    required this.type,
    required this.credit,
    required this.amountKobo,
    this.createdAt,
  });

  final String reference;

  /// The ledger transaction type, e.g. `job_settlement`, `withdrawal_reserved`.
  final String type;

  /// Money in (a credit to the driver's balance) rather than out.
  final bool credit;
  final int amountKobo;
  final DateTime? createdAt;

  factory WalletTransaction.fromJson(Map<String, dynamic> j) =>
      WalletTransaction(
        reference: j['reference'] as String? ?? '',
        type: j['transaction_type'] as String? ?? '',
        credit: j['side'] == 'credit',
        amountKobo: (j['amount_kobo'] as num? ?? 0).toInt(),
        createdAt: DateTime.tryParse(
          j['created_at'] as String? ?? '',
        )?.toLocal(),
      );
}

/// The driver's money: balance, payout accounts, transaction PIN and
/// withdrawals. payment-wallet accepts the taxi driver's own sign-in.
class WalletApi {
  WalletApi(this._client);
  final DriverClient _client;

  Future<WalletBalance> balance() async =>
      WalletBalance.fromJson(await _client.getMap('/provider/earnings'));

  List<NigerianBank>? _banks;

  /// Every bank Paystack can pay out to, A to Z. Kept for the session once
  /// loaded: the list changes rarely and is a few hundred entries.
  Future<List<NigerianBank>> banks() async {
    final cached = _banks;
    if (cached != null) return cached;
    final banks =
        asList(await _client.get('/provider/banks'), 'banks')
            .map(NigerianBank.fromJson)
            .where((b) => b.name.isNotEmpty && b.code.isNotEmpty)
            .toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
    return _banks = banks;
  }

  Future<List<BankAccount>> bankAccounts() async => asList(
    await _client.get('/provider/bank-accounts'),
    'bank_accounts',
  ).map(BankAccount.fromJson).toList();

  /// The latest movements on the earnings balance, newest first.
  Future<List<WalletTransaction>> transactions({int limit = 5}) async => asList(
    await _client.get('/provider/transactions', query: {'limit': '$limit'}),
    'transactions',
  ).map(WalletTransaction.fromJson).toList();

  /// Looks up the account holder's name for an account number.
  Future<String> resolveAccountName({
    required String bankCode,
    required String accountNumber,
  }) async {
    final data = asMap(
      await _client.post('/provider/bank-accounts/resolve', {
        'bank_code': bankCode,
        'account_number': accountNumber,
      }),
    );
    return data['account_name'] as String? ?? '';
  }

  Future<void> addBankAccount({
    required NigerianBank bank,
    required String accountNumber,
  }) => _client.post('/provider/bank-accounts', {
    'bank_code': bank.code,
    'bank_name': bank.name,
    'account_number': accountNumber,
    'currency': 'NGN',
  });

  Future<void> removeBankAccount(String id) =>
      _client.delete('/provider/bank-accounts/$id');

  Future<void> setDefault(String id) =>
      _client.put('/provider/bank-accounts/$id/default');

  Future<bool> hasPin() async =>
      (await _client.getMap('/provider/pin/status'))['pin_set'] == true;

  Future<void> setPin(String pin) =>
      _client.post('/provider/pin', {'pin': pin});

  /// Requests a payout. [idempotencyKey] must stay the same if the driver
  /// retries the same withdrawal, so a repeated tap cannot pay out twice.
  /// [referral] pays out referral earnings instead of trip earnings.
  Future<String> withdraw({
    required String bankAccountId,
    required int amountKobo,
    required String pin,
    required String idempotencyKey,
    bool referral = false,
  }) async {
    final data = asMap(
      await _client.post(
        referral ? '/provider/referral-withdrawals' : '/provider/withdrawals',
        {
          'bank_account_id': bankAccountId,
          'amount_kobo': amountKobo,
          'currency': 'NGN',
          'idempotency_key': idempotencyKey,
          'pin': pin,
        },
      ),
    );
    return data['status'] as String? ?? 'pending';
  }
}

/// A Nigerian bank the driver can be paid into, from Paystack's bank list
/// (served by payment-wallet). The code is what the resolve and recipient
/// endpoints expect.
@immutable
class NigerianBank {
  const NigerianBank(this.name, this.code);
  final String name;
  final String code;

  factory NigerianBank.fromJson(Map<String, dynamic> j) => NigerianBank(
    ((j['name'] as String?) ?? '').trim(),
    ((j['code'] as String?) ?? '').trim(),
  );

  @override
  bool operator ==(Object other) => other is NigerianBank && other.code == code;

  @override
  int get hashCode => code.hashCode;
}
