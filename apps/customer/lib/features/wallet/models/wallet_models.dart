class WalletSummary {
  const WalletSummary({
    required this.ownerType,
    required this.ownerID,
    required this.currency,
    required this.availableKobo,
    required this.escrowKobo,
    required this.pendingKobo,
  });

  final String ownerType;
  final String ownerID;
  final String currency;

  /// Spendable balance.
  final int availableKobo;

  /// Funds held in escrow against active jobs.
  final int escrowKobo;

  /// Funds reserved by pending withdrawals/refunds/settlements.
  final int pendingKobo;

  /// Spendable balance in naira (major unit).
  double get balanceNaira => availableKobo / 100;

  double get escrowNaira => escrowKobo / 100;

  double get pendingNaira => pendingKobo / 100;

  String get formattedBalance => _formatNaira(availableKobo);

  String get formattedEscrow => _formatNaira(escrowKobo);

  String get formattedPending => _formatNaira(pendingKobo);

  factory WalletSummary.fromJson(Map<String, dynamic> json) {
    return WalletSummary(
      ownerType: json['owner_type']?.toString() ?? '',
      ownerID: json['owner_id']?.toString() ?? '',
      currency: json['currency']?.toString() ?? 'NGN',
      availableKobo: _int(json['available_kobo']),
      escrowKobo: _int(json['escrow_kobo']),
      pendingKobo: _int(json['pending_kobo']),
    );
  }

  static int _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}

/// Adds thousands separators to a plain numeric string like "204000.00".
String _thousands(String number) {
  return number.replaceAllMapped(
    RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]},',
  );
}

String _formatNaira(int kobo) {
  return '₦${_thousands((kobo / 100).toStringAsFixed(2))}';
}

/// Display status for a transaction, matching the mockup's chip styles.
enum WalletTxnStatus {
  pending,
  success,
  failed;

  String get label => switch (this) {
    WalletTxnStatus.pending => 'Pending',
    WalletTxnStatus.success => 'Successful',
    WalletTxnStatus.failed => 'Failed',
  };
}

class WalletTransaction {
  const WalletTransaction({
    required this.reference,
    required this.type,
    required this.side,
    required this.amountKobo,
    required this.currency,
    required this.description,
    required this.createdAt,
  });

  final String reference;

  /// Ledger transaction type, e.g. `topup`, `payment`, `refund`.
  final String type;

  /// Ledger side from the wallet owner's perspective: `credit` or `debit`.
  final String side;
  final int amountKobo;
  final String currency;
  final String description;
  final DateTime createdAt;

  double get amountNaira => amountKobo / 100;

  bool get isCredit => side == 'credit';

  String get formattedAmount {
    final sign = isCredit ? '+' : '-';
    final abs = amountNaira.abs();
    return '$sign₦${_thousands(abs.toStringAsFixed(2))}';
  }

  /// Friendly title derived from the ledger transaction type.
  String get title => switch (type) {
    'paystack_charge_success' => 'Wallet Top-up',
    'wallet_payment_hold' => 'Payment',
    'job_settlement' => 'Job Settlement',
    'wallet_refund_processed' || 'refund_processed' => 'Refund',
    'refund_reserved' => 'Refund Pending',
    'refund_failed' => 'Refund Failed',
    'withdrawal_paid' => 'Withdrawal',
    'withdrawal_reserved' => 'Withdrawal Pending',
    'withdrawal_reversed' || 'withdrawal_cancelled' => 'Withdrawal Reversed',
    _ => isCredit ? 'Credit' : 'Payment',
  };

  /// Display status derived from the transaction type, matching the mockup's
  /// pending / success / failed chip.
  WalletTxnStatus get status => switch (type) {
    'refund_reserved' || 'withdrawal_reserved' => WalletTxnStatus.pending,
    'refund_failed' => WalletTxnStatus.failed,
    'withdrawal_reversed' || 'withdrawal_cancelled' => WalletTxnStatus.failed,
    _ => WalletTxnStatus.success,
  };

  factory WalletTransaction.fromJson(Map<String, dynamic> json) {
    return WalletTransaction(
      reference: json['reference']?.toString() ?? '',
      type: json['transaction_type']?.toString() ?? '',
      side: json['side']?.toString() ?? '',
      amountKobo: _int(json['amount_kobo']),
      currency: json['currency']?.toString() ?? 'NGN',
      description: json['memo']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  static int _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}

/// Formats a kobo amount as a naira string with thousands separators, e.g.
/// `₦204,000.00`. Shared by wallet UI that works in kobo.
String formatKobo(int kobo) => _formatNaira(kobo);

/// A bank account the customer has linked for withdrawals
/// (payment-wallet-service `GET /bank-accounts`).
class BankAccount {
  const BankAccount({
    required this.id,
    required this.bankName,
    required this.accountNumber,
    required this.accountName,
    this.bankCode = '',
    this.currency = 'NGN',
    this.status = 'active',
    this.isDefault = false,
  });

  final String id;
  final String bankCode;
  final String bankName;
  final String accountNumber;
  final String accountName;
  final String currency;
  final String status;
  final bool isDefault;

  factory BankAccount.fromJson(Map<String, dynamic> j) => BankAccount(
    id: j['id']?.toString() ?? '',
    bankCode: j['bank_code']?.toString() ?? '',
    bankName: j['bank_name']?.toString() ?? '',
    accountNumber: j['account_number']?.toString() ?? '',
    accountName: j['account_name']?.toString() ?? '',
    currency: j['currency']?.toString() ?? 'NGN',
    status: j['status']?.toString() ?? 'active',
    isDefault: j['is_default'] == true,
  );

  BankAccount copyWith({bool? isDefault}) => BankAccount(
    id: id,
    bankCode: bankCode,
    bankName: bankName,
    accountNumber: accountNumber,
    accountName: accountName,
    currency: currency,
    status: status,
    isDefault: isDefault ?? this.isDefault,
  );

  /// Masked number for list display, e.g. `•••• 4321`.
  String get maskedNumber {
    if (accountNumber.length <= 4) return accountNumber;
    return '•••• ${accountNumber.substring(accountNumber.length - 4)}';
  }
}

/// Result of `POST /bank-accounts/resolve` (Paystack name lookup).
class ResolvedBankAccount {
  const ResolvedBankAccount({
    required this.accountNumber,
    required this.accountName,
  });
  final String accountNumber;
  final String accountName;

  factory ResolvedBankAccount.fromJson(Map<String, dynamic> j) =>
      ResolvedBankAccount(
        accountNumber: j['account_number']?.toString() ?? '',
        accountName: j['account_name']?.toString() ?? '',
      );
}

enum WithdrawalStatus {
  pending('Pending'),
  processing('Processing'),
  requiresOtp('Awaiting bank'),
  paid('Paid'),
  failed('Failed'),
  reversed('Reversed');

  const WithdrawalStatus(this.label);
  final String label;

  static WithdrawalStatus parse(String? raw) => switch (raw) {
    'processing' => WithdrawalStatus.processing,
    'requires_otp' => WithdrawalStatus.requiresOtp,
    'paid' => WithdrawalStatus.paid,
    'failed' => WithdrawalStatus.failed,
    'reversed' => WithdrawalStatus.reversed,
    _ => WithdrawalStatus.pending,
  };

  bool get isInFlight =>
      this == WithdrawalStatus.pending ||
      this == WithdrawalStatus.processing ||
      this == WithdrawalStatus.requiresOtp;

  WalletTxnStatus get chip => switch (this) {
    WithdrawalStatus.paid => WalletTxnStatus.success,
    WithdrawalStatus.failed ||
    WithdrawalStatus.reversed => WalletTxnStatus.failed,
    _ => WalletTxnStatus.pending,
  };
}

/// A withdrawal (`POST /withdrawals`, `GET /withdrawals`).
class CustomerWithdrawal {
  const CustomerWithdrawal({
    required this.id,
    required this.reference,
    required this.bankAccountId,
    required this.amountKobo,
    required this.status,
    this.currency = 'NGN',
    this.failureReason,
    this.createdAt,
  });

  final String id;
  final String reference;
  final String bankAccountId;
  final int amountKobo;
  final String currency;
  final WithdrawalStatus status;
  final String? failureReason;
  final DateTime? createdAt;

  factory CustomerWithdrawal.fromJson(Map<String, dynamic> j) {
    final reason = j['failure_reason']?.toString();
    return CustomerWithdrawal(
      id: j['id']?.toString() ?? '',
      reference: j['reference']?.toString() ?? '',
      bankAccountId: j['bank_account_id']?.toString() ?? '',
      amountKobo: (j['amount_kobo'] as num? ?? 0).toInt(),
      currency: j['currency']?.toString() ?? 'NGN',
      status: WithdrawalStatus.parse(j['status']?.toString()),
      failureReason: (reason == null || reason.isEmpty) ? null : reason,
      createdAt: DateTime.tryParse(
        j['created_at']?.toString() ?? '',
      )?.toLocal(),
    );
  }
}

/// A Nigerian bank for the add-bank-account picker. Codes are the standard
/// CBN/Paystack codes used by the resolve endpoint (copied from the truck
/// provider app).
class NigerianBank {
  const NigerianBank(this.name, this.code);
  final String name;
  final String code;
}

const nigerianBanks = <NigerianBank>[
  NigerianBank('Access Bank', '044'),
  NigerianBank('Citibank', '023'),
  NigerianBank('Ecobank', '050'),
  NigerianBank('Fidelity Bank', '070'),
  NigerianBank('First Bank of Nigeria', '011'),
  NigerianBank('First City Monument Bank (FCMB)', '214'),
  NigerianBank('Guaranty Trust Bank (GTBank)', '058'),
  NigerianBank('Heritage Bank', '030'),
  NigerianBank('Keystone Bank', '082'),
  NigerianBank('Polaris Bank', '076'),
  NigerianBank('Providus Bank', '101'),
  NigerianBank('Stanbic IBTC Bank', '221'),
  NigerianBank('Standard Chartered Bank', '068'),
  NigerianBank('Sterling Bank', '232'),
  NigerianBank('Union Bank', '032'),
  NigerianBank('United Bank for Africa (UBA)', '033'),
  NigerianBank('Unity Bank', '215'),
  NigerianBank('Wema Bank', '035'),
  NigerianBank('Zenith Bank', '057'),
];

/// A funding payment provider option shown on the Fund Wallet screen.
enum WalletPaymentProvider {
  paystackCard('Debit/Credit Card', 'Pay with your card via Paystack'),
  bankTransfer('Bank Transfer', 'Pay via bank transfer');

  const WalletPaymentProvider(this.label, this.subtitle);

  final String label;
  final String subtitle;
}

class TopUpResult {
  const TopUpResult({
    required this.reference,
    required this.authorizationUrl,
    required this.amountKobo,
  });

  final String reference;
  final String authorizationUrl;
  final int amountKobo;

  factory TopUpResult.fromJson(Map<String, dynamic> json) {
    return TopUpResult(
      reference: json['reference']?.toString() ?? '',
      authorizationUrl: json['authorization_url']?.toString() ?? '',
      amountKobo: _int(json['amount_kobo']),
    );
  }

  static int _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}
