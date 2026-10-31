import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/commerce_api.dart';
import '../models/orders.dart';
import 'commerce_controller.dart';

/// Live view of one order: status, arrival time, replacements waiting for the
/// customer, and problem reports. Polls while the order is still moving.
class CommerceOrderController extends ChangeNotifier {
  CommerceOrderController({
    required CommerceController commerce,
    required this.orderId,
    this.pollInterval = const Duration(seconds: 8),
  }) : _commerce = commerce;

  final CommerceController _commerce;
  final String orderId;
  final Duration pollInterval;

  CommerceApi get _api => _commerce.api;

  ParentOrder? _order;
  OrderEta? _eta;
  List<SubstitutionCase> _cases = const [];
  List<OrderSupportCase> _problems = const [];
  bool _loading = false;
  bool _acting = false;
  String? _error;
  Timer? _timer;
  bool _refreshing = false;
  bool _disposed = false;

  ParentOrder? get order => _order;
  OrderEta? get eta => _eta;
  List<SubstitutionCase> get openCases =>
      _cases.where((c) => c.needsDecision).toList(growable: false);
  List<OrderSupportCase> get problems => _problems;
  bool get loading => _loading;
  bool get acting => _acting;
  String? get error => _error;

  Future<void> start() async {
    _loading = true;
    _notify();
    await refresh();
    _loading = false;
    _notify();
    _timer ??= Timer.periodic(pollInterval, (_) {
      if (_order?.isTerminal ?? false) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      refresh();
    });
  }

  Future<void> refresh() async {
    final token = _commerce.accessToken();
    if (token == null || _refreshing) return;
    _refreshing = true;
    try {
      final order = await _api.getOrder(accessToken: token, orderId: orderId);
      _order = order;
      _error = null;
      final results = await Future.wait<Object?>([
        _api
            .getOrderEta(accessToken: token, orderId: orderId)
            .then<Object?>((v) => v, onError: (_) => null),
        _api
            .listSubstitutionCases(accessToken: token)
            .then<Object?>((v) => v, onError: (_) => null),
        _api
            .listProblems(accessToken: token, orderId: orderId)
            .then<Object?>((v) => v, onError: (_) => null),
      ]);
      if (results[0] is OrderEta) _eta = results[0] as OrderEta;
      if (results[1] is List<SubstitutionCase>) {
        _cases = (results[1] as List<SubstitutionCase>)
            .where((c) => c.parentOrderId == orderId)
            .toList();
      }
      if (results[2] is List<OrderSupportCase>) {
        _problems = results[2] as List<OrderSupportCase>;
      }
    } catch (error) {
      _error = CommerceController.errorMessage(error);
    } finally {
      _refreshing = false;
      _notify();
    }
  }

  /// The name of an order line, for showing what a replacement is about.
  String lineName(String lineId) {
    for (final vendorOrder in _order?.vendorOrders ?? const <VendorOrder>[]) {
      for (final line in vendorOrder.lines) {
        if (line.id == lineId) return line.name;
      }
    }
    return 'An item';
  }

  Future<bool> cancelVendorOrder(VendorOrder vendorOrder) => _act(
    (token) => _api.cancelVendorOrder(
      accessToken: token,
      vendorOrder: vendorOrder,
      idempotencyKey: CommerceApi.newIdempotencyKey(),
      reasonCode: 'CUSTOMER_CHANGED_MIND',
    ),
  );

  Future<bool> decideCase(
    SubstitutionCase substitutionCase, {
    required bool accept,
  }) => _act(
    (token) => _api.decideSubstitutionCase(
      accessToken: token,
      substitutionCase: substitutionCase,
      accept: accept,
      idempotencyKey: CommerceApi.newIdempotencyKey(),
    ),
  );

  Future<SubstitutionProposal?> loadProposal(String proposalId) async {
    final token = _commerce.accessToken();
    if (token == null) return null;
    try {
      return await _api.getSubstitution(
        accessToken: token,
        proposalId: proposalId,
      );
    } catch (error) {
      _error = CommerceController.errorMessage(error);
      _notify();
      return null;
    }
  }

  Future<bool> decideProposal(
    SubstitutionProposal proposal, {
    required bool approve,
  }) => _act(
    (token) => _api.decideSubstitution(
      accessToken: token,
      proposal: proposal,
      approve: approve,
      idempotencyKey: CommerceApi.newIdempotencyKey(),
    ),
  );

  Future<bool> reportProblem({
    required VendorOrder vendorOrder,
    required SupportCategory category,
    required String description,
    required List<String> lineIds,
  }) => _act(
    (token) => _api.reportProblem(
      accessToken: token,
      orderId: orderId,
      vendorOrderId: vendorOrder.id,
      category: category,
      description: description,
      lineIds: lineIds,
      idempotencyKey: CommerceApi.newIdempotencyKey(),
    ),
  );

  Future<bool> _act(Future<Object?> Function(String token) action) async {
    final token = _commerce.accessToken();
    if (token == null || _acting) return false;
    _acting = true;
    _error = null;
    _notify();
    try {
      await action(token);
      await refresh();
      unawaited(_commerce.loadOrders());
      return true;
    } catch (error) {
      _error = CommerceController.errorMessage(error);
      return false;
    } finally {
      _acting = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
