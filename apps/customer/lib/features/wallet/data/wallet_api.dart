import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:http/http.dart' as http;

import '../models/wallet_models.dart';

class WalletApi {
  WalletApi({
    required ApiCoreConfig config,
    http.Client? client,
    this.onAuthFailure,
  }) : _config = config,
       _client = client ?? http.Client();

  final ApiCoreConfig _config;
  final http.Client _client;

  /// Called whenever a request fails with an authentication error (401 /
  /// unauthorized), to drive a global logout on session expiry/revocation.
  final void Function()? onAuthFailure;

  Future<WalletSummary> getWallet({required String accessToken}) async {
    final data = await _sendJson(
      'GET',
      '/wallets/me',
      accessToken: accessToken,
    );
    return WalletSummary.fromJson(data);
  }

  Future<List<WalletTransaction>> getTransactions({
    required String accessToken,
    int limit = 50,
  }) async {
    final data = await _sendJson(
      'GET',
      '/wallets/me/transactions?limit=$limit',
      accessToken: accessToken,
    );
    final raw = data['transactions'];
    if (raw is! List) return [];
    return raw
        .map(
          (e) =>
              WalletTransaction.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList();
  }

  Future<TopUpResult> createTopUp({
    required String accessToken,
    required String customerEmail,
    required int amountKobo,
    required String idempotencyKey,
    String currency = 'NGN',
  }) async {
    final data = await _sendJson(
      'POST',
      '/topups',
      accessToken: accessToken,
      body: {
        'customer_email': customerEmail,
        'amount_kobo': amountKobo,
        'currency': currency,
        'idempotency_key': idempotencyKey,
      },
    );
    return TopUpResult.fromJson(data);
  }

  /// Verifies a top-up directly with the backend (which checks Paystack and
  /// credits the wallet). Lets funding complete without waiting on the async
  /// Paystack webhook. Returns the updated wallet summary.
  Future<WalletSummary> verifyTopUp({
    required String accessToken,
    required String reference,
  }) async {
    await _sendJson(
      'POST',
      '/topups/$reference/verify',
      accessToken: accessToken,
    );
    return getWallet(accessToken: accessToken);
  }

  // ── Bank accounts + withdrawals ──────────────────────────────────────────

  Future<List<BankAccount>> listBankAccounts({
    required String accessToken,
  }) async {
    final data = await _sendJson(
      'GET',
      '/bank-accounts',
      accessToken: accessToken,
    );
    return _list(data['bank_accounts'], BankAccount.fromJson);
  }

  Future<ResolvedBankAccount> resolveBankAccount({
    required String accessToken,
    required String accountNumber,
    required String bankCode,
  }) async {
    final data = await _sendJson(
      'POST',
      '/bank-accounts/resolve',
      accessToken: accessToken,
      body: {'account_number': accountNumber, 'bank_code': bankCode},
    );
    return ResolvedBankAccount.fromJson(data);
  }

  Future<BankAccount> addBankAccount({
    required String accessToken,
    required String bankCode,
    required String bankName,
    required String accountNumber,
  }) async {
    final data = await _sendJson(
      'POST',
      '/bank-accounts',
      accessToken: accessToken,
      body: {
        'bank_code': bankCode,
        'bank_name': bankName,
        'account_number': accountNumber,
        'currency': 'NGN',
      },
    );
    return BankAccount.fromJson(data);
  }

  Future<void> deleteBankAccount({
    required String accessToken,
    required String id,
  }) async {
    await _sendJson('DELETE', '/bank-accounts/$id', accessToken: accessToken);
  }

  Future<BankAccount> setDefaultBankAccount({
    required String accessToken,
    required String id,
  }) async {
    final data = await _sendJson(
      'PUT',
      '/bank-accounts/$id/default',
      accessToken: accessToken,
    );
    return BankAccount.fromJson(data);
  }

  /// Reuse [idempotencyKey] when retrying the same attempt; use a new one for
  /// a new attempt.
  Future<CustomerWithdrawal> requestWithdrawal({
    required String accessToken,
    required String bankAccountId,
    required int amountKobo,
    required String idempotencyKey,
    required String pin,
  }) async {
    final data = await _sendJson(
      'POST',
      '/withdrawals',
      accessToken: accessToken,
      body: {
        'bank_account_id': bankAccountId,
        'amount_kobo': amountKobo,
        'currency': 'NGN',
        'idempotency_key': idempotencyKey,
        'pin': pin,
      },
    );
    return CustomerWithdrawal.fromJson(data);
  }

  Future<List<CustomerWithdrawal>> listWithdrawals({
    required String accessToken,
    int limit = 50,
  }) async {
    final data = await _sendJson(
      'GET',
      '/withdrawals?limit=$limit',
      accessToken: accessToken,
    );
    return _list(data['withdrawals'], CustomerWithdrawal.fromJson);
  }

  Future<bool> getPinStatus({required String accessToken}) async {
    final data = await _sendJson(
      'GET',
      '/pin/status',
      accessToken: accessToken,
    );
    return data['pin_set'] == true;
  }

  Future<void> setPin({
    required String accessToken,
    required String pin,
  }) async {
    await _sendJson(
      'POST',
      '/pin',
      accessToken: accessToken,
      body: {'pin': pin},
    );
  }

  Future<void> changePin({
    required String accessToken,
    required String currentPin,
    required String newPin,
  }) async {
    await _sendJson(
      'PUT',
      '/pin',
      accessToken: accessToken,
      body: {'current_pin': currentPin, 'new_pin': newPin},
    );
  }

  static List<T> _list<T>(
    Object? raw,
    T Function(Map<String, dynamic>) parse,
  ) {
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((e) => parse(Map<String, dynamic>.from(e)))
        .toList();
  }

  void close() => _client.close();

  Future<Map<String, dynamic>> _sendJson(
    String method,
    String path, {
    required String accessToken,
    Map<String, dynamic>? body,
  }) async {
    try {
      final uri = _config.uri(path);
      final headers = {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'Authorization': 'Bearer $accessToken',
      };

      final response = switch (method) {
        'GET' => await _client.get(uri, headers: headers),
        'POST' => await _client.post(
          uri,
          headers: headers,
          body: jsonEncode(body ?? const {}),
        ),
        'PUT' => await _client.put(
          uri,
          headers: headers,
          body: jsonEncode(body ?? const {}),
        ),
        'DELETE' => await _client.delete(uri, headers: headers),
        _ => throw UnsupportedError('Unsupported HTTP method: $method'),
      };

      final decoded = _decode(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException.fromErrorEnvelope(
          decoded,
          statusCode: response.statusCode,
        );
      }
      if (decoded['success'] != true) {
        throw ApiException.fromErrorEnvelope(
          decoded,
          statusCode: response.statusCode,
        );
      }
      final rawData = decoded['data'];
      if (rawData is Map) return Map<String, dynamic>.from(rawData);
      return const {};
    } on ApiException catch (error) {
      if (error.isAuthFailure) onAuthFailure?.call();
      rethrow;
    } catch (e) {
      throw ApiException.network(e);
    }
  }

  Map<String, dynamic> _decode(http.Response response) {
    if (response.body.isEmpty) return const {'success': true, 'data': {}};
    final decoded = jsonDecode(response.body);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return const {
      'success': false,
      'error': {'code': 'unknown', 'message': 'Something went wrong.'},
    };
  }
}
