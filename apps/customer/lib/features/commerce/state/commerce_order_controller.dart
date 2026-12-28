import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/foundation.dart';

import '../data/commerce_api.dart';
import '../models/checkout.dart';
import '../models/orders.dart';
import 'commerce_controller.dart';

/// Live view of one order: status, arrival time, replacements waiting for the
/// customer, and problem reports. Polls while the order is still moving.
class CommerceOrderController extends ChangeNotifier {
  CommerceOrderController({
    required CommerceController commerce,
    required this.orderId,
    this.pollInterval = const Duration(seconds: 8),
    this.changePollInterval = const Duration(seconds: 2),
  }) : _commerce = commerce;

  final CommerceController _commerce;
  final String orderId;
  final Duration pollInterval;
  final Duration changePollInterval;

  CommerceApi get _api => _commerce.api;

  ParentOrder? _order;
  OrderEta? _eta;
  List<SubstitutionCase> _cases = const [];
  List<OrderSupportCase> _problems = const [];
  List<SubstitutionProposal> _proposals = const [];
  CommercialChange? _change;
  String? _changeSessionId;
  bool _changing = false;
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

  /// Pending replacement proposals for one shortage case.
  List<SubstitutionProposal> proposalsFor(SubstitutionCase substitutionCase) =>
      _proposals
          .where(
            (p) =>
                p.pending &&
                !p.expired &&
                (p.caseId == substitutionCase.id ||
                    (p.caseId.isEmpty &&
                        p.orderLineId == substitutionCase.orderLineId)),
          )
          .toList(growable: false);

  /// A delivery or replacement change waiting for the customer, if any.
  CommercialChange? get change => _change;
  bool get changing => _changing;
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
        _api
            .listOrderSubstitutions(accessToken: token, orderId: orderId)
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
      if (results[3] is List<SubstitutionProposal>) {
        _proposals = results[3] as List<SubstitutionProposal>;
      } else if (openCases.isNotEmpty) {
        // Order-level listing unavailable: fall back to each open case.
        final perCase = await Future.wait(
          openCases.map(
            (c) => _api
                .listCaseProposals(accessToken: token, caseId: c.id)
                .catchError((_) => const <SubstitutionProposal>[]),
          ),
        );
        _proposals = perCase.expand((p) => p).toList(growable: false);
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

  Future<bool> answerShopDelivery(
    VendorOrder vendorOrder, {
    required bool received,
    String note = '',
  }) => _act(
    (token) => _api.answerShopDelivery(
      accessToken: token,
      vendorOrder: vendorOrder,
      idempotencyKey: CommerceApi.newIdempotencyKey(),
      received: received,
      note: note,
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

  /// Approves or rejects a replacement. A price change makes vendor-service
  /// answer 409 `commercial_change_approval_required`; the linked change is
  /// then loaded so the customer can approve the new price.
  Future<bool> decideReplacement(
    SubstitutionProposal proposal, {
    required bool approve,
  }) async {
    final token = _commerce.accessToken();
    if (token == null || _acting) return false;
    _acting = true;
    _error = null;
    _notify();
    try {
      await _api.decideSubstitution(
        accessToken: token,
        proposal: proposal,
        approve: approve,
        idempotencyKey: CommerceApi.newIdempotencyKey(),
      );
      await refresh();
      return true;
    } on ApiException catch (error) {
      final changeId = error.details['commercial_change_id']?.toString();
      if (error.code == 'commercial_change_approval_required' &&
          changeId != null &&
          changeId.isNotEmpty) {
        _change = await _pollChange(token, changeId);
        return false;
      }
      _error = error.message;
      return false;
    } catch (error) {
      _error = CommerceController.errorMessage(error);
      return false;
    } finally {
      _acting = false;
      _notify();
    }
  }

  /// Reprices the order for a new address and/or delivery speed. The change
  /// is ready for a decision when [change] is awaiting approval.
  Future<bool> requestDeliveryChange({
    String? savedLocationId,
    required DeliverySpeed speed,
  }) async {
    final order = _order;
    final token = _commerce.accessToken();
    if (order == null || token == null || _changing) return false;
    _changing = true;
    _error = null;
    _change = null;
    _notify();
    try {
      final prepared = await _commerce.prepareDeliveryChange(
        order,
        savedLocationId: savedLocationId,
        speed: speed,
      );
      _changeSessionId = prepared.session.id;
      final requested = await _api.requestChange(
        accessToken: token,
        orderId: orderId,
        sessionId: prepared.session.id,
        planId: prepared.plan.id,
        idempotencyKey: CommerceApi.newIdempotencyKey(),
      );
      _change = requested.awaitingApproval || requested.closed
          ? requested
          : await _pollChange(token, requested.id);
      if (_change?.awaitingApproval != true) {
        await _releaseChangeSession();
        _error ??= 'This change could not be priced. Please try again.';
        return false;
      }
      return true;
    } catch (error) {
      await _releaseChangeSession();
      _error = CommerceController.errorMessage(error);
      return false;
    } finally {
      _changing = false;
      _notify();
    }
  }

  /// Approves (paying or refunding the difference) or rejects [change].
  Future<bool> decideChange({required bool approve}) async {
    final change = _change;
    final token = _commerce.accessToken();
    if (change == null || token == null || _changing) return false;
    _changing = true;
    _error = null;
    _notify();
    try {
      final decided = await _api.decideChange(
        accessToken: token,
        change: change,
        approve: approve,
        idempotencyKey: CommerceApi.newIdempotencyKey(),
      );
      // On approval the server settles the replacement checkout itself.
      if (!approve) await _releaseChangeSession();
      _changeSessionId = null;
      _change = decided.closed || decided.approved ? null : decided;
      await refresh();
      unawaited(_commerce.loadOrders());
      return true;
    } catch (error) {
      _error = CommerceController.errorMessage(error);
      return false;
    } finally {
      _changing = false;
      _notify();
    }
  }

  void dismissChange() {
    _change = null;
    unawaited(_releaseChangeSession());
    _notify();
  }

  Future<CommercialChange?> _pollChange(String token, String changeId) async {
    for (var attempt = 0; attempt < 10 && !_disposed; attempt++) {
      try {
        final change = await _api.getChange(
          accessToken: token,
          orderId: orderId,
          changeId: changeId,
        );
        if (!change.pricing) return change;
      } on ApiException catch (error) {
        if (error.statusCode == 404) return null;
      }
      await Future<void>.delayed(changePollInterval);
    }
    return null;
  }

  Future<void> _releaseChangeSession() async {
    final sessionId = _changeSessionId;
    _changeSessionId = null;
    if (sessionId != null) await _commerce.releaseDeliveryChange(sessionId);
  }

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
