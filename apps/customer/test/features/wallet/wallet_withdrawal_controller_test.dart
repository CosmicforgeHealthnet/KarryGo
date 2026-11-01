import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/wallet/data/wallet_api.dart';
import 'package:customer/features/wallet/data/wallet_withdrawal_gateway.dart';
import 'package:customer/features/wallet/models/wallet_models.dart';
import 'package:customer/features/wallet/state/wallet_withdrawal_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FlakyGateway extends MockWalletWithdrawalGateway {
  _FlakyGateway() : super(pin: '1234', latency: Duration.zero);
  final keys = <String>[];
  int failuresLeft = 1;

  @override
  Future<CustomerWithdrawal> requestWithdrawal({
    required String bankAccountId,
    required int amountKobo,
    required String idempotencyKey,
    required String pin,
  }) {
    keys.add(idempotencyKey);
    if (failuresLeft-- > 0) {
      throw ApiException.network(Exception('offline'));
    }
    return super.requestWithdrawal(
      bankAccountId: bankAccountId,
      amountKobo: amountKobo,
      idempotencyKey: idempotencyKey,
      pin: pin,
    );
  }
}

Future<void> _pin(WalletWithdrawalController c, String pin) async {
  for (final d in pin.split('')) {
    c.appendPin(d);
  }
  await Future<void>.delayed(const Duration(milliseconds: 10));
}

void main() {
  group('WalletWithdrawalController', () {
    WalletWithdrawalController make({String? pin, int available = 500000}) =>
        WalletWithdrawalController(
          gateway: MockWalletWithdrawalGateway(pin: pin, latency: Duration.zero),
          availableKobo: available,
        );

    test('validates amount against minimum and balance', () async {
      final c = make();
      await c.load();
      c.setAmount('200');
      expect(c.amountKobo, 20000);
      expect(c.amountValid, isTrue);
      c.setAmount('20');
      expect(c.amountValid, isFalse);
      c.setAmount('6000');
      c.confirmAmount();
      expect(c.amountError, isNotNull);
    });

    test('loads accounts and preselects the default', () async {
      final c = make();
      await c.load();
      expect(c.bankAccounts, hasLength(2));
      expect(c.selectedAccount?.id, 'acct-1');
      expect(c.pinSet, isFalse);
    });

    test('creates + confirms a PIN when none is set, then submits', () async {
      final c = make();
      await c.load();
      c.setAmount('1000');
      await c.startAuthorize();
      expect(c.status, WalletWithdrawalStatus.authorize);
      expect(c.pinPhase, WalletPinPhase.create);
      await _pin(c, '1234');
      expect(c.pinPhase, WalletPinPhase.confirm);
      await _pin(c, '1234');
      expect(c.status, WalletWithdrawalStatus.success);
      expect(c.result?.amountKobo, 100000);
    });

    test('mismatched confirmation restarts PIN creation', () async {
      final c = make();
      await c.load();
      c.setAmount('1000');
      await c.startAuthorize();
      await _pin(c, '1234');
      await _pin(c, '9999');
      expect(c.pinPhase, WalletPinPhase.create);
      expect(c.pinError, isNotNull);
    });

    test('wrong PIN stays on the gate with an error', () async {
      final c = make(pin: '1234');
      await c.load();
      c.setAmount('1000');
      await c.startAuthorize();
      expect(c.pinPhase, WalletPinPhase.enter);
      await _pin(c, '0000');
      expect(c.status, WalletWithdrawalStatus.authorize);
      expect(c.pinError, contains('Incorrect'));
      await _pin(c, '1234');
      expect(c.status, WalletWithdrawalStatus.success);
    });

    test('retry of the same attempt reuses the idempotency key', () async {
      final g = _FlakyGateway();
      final c = WalletWithdrawalController(gateway: g, availableKobo: 500000);
      await c.load();
      c.setAmount('1000');
      await c.startAuthorize();
      await _pin(c, '1234');
      expect(c.status, WalletWithdrawalStatus.enterAmount);
      expect(c.amountError, isNotNull);
      await c.startAuthorize();
      await _pin(c, '1234');
      expect(c.status, WalletWithdrawalStatus.success);
      expect(g.keys, hasLength(2));
      expect(g.keys[0], g.keys[1]);
    });

    test('changing the amount starts a new attempt', () async {
      final c = make(pin: '1234');
      await c.load();
      c.setAmount('1000');
      await c.startAuthorize();
      final first = c.idempotencyKey;
      c.back();
      c.setAmount('1500');
      await c.startAuthorize();
      expect(c.idempotencyKey, isNot(first));
    });
  });

  group('WalletApi withdrawal contract', () {
    test('sends the documented paths and bodies', () async {
      final calls = <http.Request>[];
      final client = MockClient((req) async {
        calls.add(req);
        final path = req.url.path;
        Object data = {};
        if (path.endsWith('/bank-accounts') && req.method == 'GET') {
          data = {
            'bank_accounts': [
              {
                'id': 'b1',
                'bank_code': '058',
                'bank_name': 'GTBank',
                'account_number': '0123456789',
                'account_name': 'Ada',
                'is_default': true,
              },
            ],
          };
        } else if (path.endsWith('/withdrawals') && req.method == 'POST') {
          data = {
            'id': 'w1',
            'reference': 'ref',
            'bank_account_id': 'b1',
            'amount_kobo': 100000,
            'status': 'requires_otp',
          };
        } else if (path.endsWith('/withdrawals')) {
          data = {
            'withdrawals': [
              {
                'id': 'w1',
                'amount_kobo': 100000,
                'status': 'failed',
                'failure_reason': 'Bank declined',
                'created_at': '2026-10-01T10:00:00Z',
              },
            ],
          };
        } else if (path.endsWith('/pin/status')) {
          data = {'pin_set': true};
        }
        return http.Response(
          jsonEncode({'success': true, 'data': data}),
          200,
        );
      });
      final api = WalletApi(
        config: const ApiCoreConfig(baseUrl: 'http://x/api/v1/payment-wallet'),
        client: client,
      );
      final accounts = await api.listBankAccounts(accessToken: 't');
      expect(accounts.single.isDefault, isTrue);
      final w = await api.requestWithdrawal(
        accessToken: 't',
        bankAccountId: 'b1',
        amountKobo: 100000,
        idempotencyKey: 'k1',
        pin: '1234',
      );
      expect(w.status, WithdrawalStatus.requiresOtp);
      final history = await api.listWithdrawals(accessToken: 't');
      expect(history.single.status, WithdrawalStatus.failed);
      expect(history.single.failureReason, 'Bank declined');
      expect(await api.getPinStatus(accessToken: 't'), isTrue);
      await api.setDefaultBankAccount(accessToken: 't', id: 'b1');
      await api.deleteBankAccount(accessToken: 't', id: 'b1');

      final post = calls.firstWhere(
        (r) => r.method == 'POST' && r.url.path.endsWith('/withdrawals'),
      );
      expect(jsonDecode(post.body), {
        'bank_account_id': 'b1',
        'amount_kobo': 100000,
        'currency': 'NGN',
        'idempotency_key': 'k1',
        'pin': '1234',
      });
      expect(post.headers['Authorization'], 'Bearer t');
      expect(calls[2].url.query, 'limit=50');
      expect(
        calls.any(
          (r) => r.method == 'PUT' && r.url.path.endsWith('/b1/default'),
        ),
        isTrue,
      );
      expect(
        calls.any((r) => r.method == 'DELETE' && r.url.path.endsWith('/b1')),
        isTrue,
      );
    });
  });
}
