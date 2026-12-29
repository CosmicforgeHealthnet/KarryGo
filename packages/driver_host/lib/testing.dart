/// A [DriverModeHost] for tests of a hosted mode. Not for app code.
library;

import 'dart:async';

import 'karryam_driver_host.dart';

class FakeDriverModeHost implements DriverModeHost {
  FakeDriverModeHost({
    required this.serviceLine,
    this.providerId = 'provider-1',
    Map<String, dynamic> Function(int n)? signIn,
  }) : _signIn = signIn ?? ((_) => const {});

  @override
  final String serviceLine;
  final String providerId;
  final Map<String, dynamic> Function(int n) _signIn;

  /// When set, the next grant throws it.
  Object? failNextGrant;

  /// Every grant asked for, as whether it asked for a renewal.
  final List<bool> grants = [];
  final List<String?> leaves = [];
  int signOuts = 0;

  /// The access token of grant number [n] (from 1).
  static String tokenFor(int n) => 'mode-token-$n';

  @override
  Future<ModeGrant> grant({bool renew = false}) async {
    grants.add(renew);
    final failure = failNextGrant;
    if (failure != null) {
      failNextGrant = null;
      throw failure;
    }
    final n = grants.length;
    final token = tokenFor(n);
    return ModeGrant(
      serviceLine: serviceLine,
      providerId: providerId,
      accessToken: token,
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      signIn: {
        ..._signIn(n),
        'access_token': token,
        'refresh_token': '',
        'token_type': 'Bearer',
        'expires_in': 3600,
        'expires_in_seconds': 3600,
      },
    );
  }

  @override
  void leave({String? message}) => leaves.add(message);

  @override
  Future<void> signOut() async => signOuts++;
}
