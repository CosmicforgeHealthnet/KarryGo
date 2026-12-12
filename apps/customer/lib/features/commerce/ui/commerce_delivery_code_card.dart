import 'dart:async';

import 'package:flutter/material.dart';

import '../data/commerce_delivery_handover_api.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';

/// Shows the receiver's delivery code only while the rider is carrying the
/// order. Pickup credentials remain in the vendor/provider handover screens.
class CommerceDeliveryCodeCard extends StatefulWidget {
  const CommerceDeliveryCodeCard({
    super.key,
    required this.missionRef,
    required this.accessToken,
    required this.apiBaseUrl,
    this.vendorOwned = false,
    this.api,
  });

  final String missionRef;
  final String? Function() accessToken;
  final String apiBaseUrl;
  final bool vendorOwned;
  final CommerceDeliveryHandoverApi? api;

  @override
  State<CommerceDeliveryCodeCard> createState() =>
      _CommerceDeliveryCodeCardState();
}

class _CommerceDeliveryCodeCardState extends State<CommerceDeliveryCodeCard> {
  late final CommerceDeliveryHandoverApi _api =
      widget.api ??
      CommerceDeliveryHandoverApi(dispatchApiBaseUrl: widget.apiBaseUrl);
  CommerceDeliveryCode? _deliveryCode;
  CommerceDeliveryCodeException? _error;
  Timer? _expiryTimer;
  bool _loading = false;
  bool _resending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final token = widget.accessToken();
    if (token == null || token.isEmpty) {
      setState(() {
        _error = const CommerceDeliveryCodeException(
          401,
          'Sign in again to view your delivery code.',
        );
        _deliveryCode = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final code = widget.vendorOwned
          ? await _api.getVendorOwnedCode(
              missionRef: widget.missionRef,
              accessToken: token,
            )
          : await _api.getPlatformCode(
              missionRef: widget.missionRef,
              accessToken: token,
            );
      if (!mounted) return;
      _setCode(code);
    } on CommerceDeliveryCodeException catch (error) {
      if (!mounted) return;
      setState(() {
        _deliveryCode = null;
        _error = error;
      });
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _deliveryCode = null;
          _error = const CommerceDeliveryCodeException(
            0,
            'The delivery service took too long to respond. Try again.',
          );
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _deliveryCode = null;
          _error = const CommerceDeliveryCodeException(
            0,
            'Your delivery code could not be loaded. Check your connection and try again.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setCode(CommerceDeliveryCode code) {
    _expiryTimer?.cancel();
    setState(() {
      _deliveryCode = code;
      _error = null;
    });
    final expiry = code.expiresAt;
    if (expiry != null && expiry.isAfter(DateTime.now())) {
      _expiryTimer = Timer(expiry.difference(DateTime.now()), _renewExpired);
    } else if (expiry != null) {
      _renewExpired();
    }
  }

  // Codes expire after a few minutes, often before the rider arrives. A
  // platform code is renewed for the customer instead of asking them to.
  DateTime? _lastAutoRenew;

  void _renewExpired() {
    if (!mounted) return;
    final now = DateTime.now();
    final recent =
        _lastAutoRenew != null &&
        now.difference(_lastAutoRenew!) < const Duration(seconds: 30);
    if (widget.vendorOwned || recent) {
      setState(() {});
      return;
    }
    _lastAutoRenew = now;
    _resend();
  }

  Future<void> _resend() async {
    final token = widget.accessToken();
    if (token == null || token.isEmpty || _resending) return;
    setState(() {
      _resending = true;
      _error = null;
    });
    try {
      final code = await _api.resendPlatformCode(
        missionRef: widget.missionRef,
        accessToken: token,
      );
      if (mounted) _setCode(code);
    } on CommerceDeliveryCodeException catch (error) {
      if (mounted) setState(() => _error = error);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = const CommerceDeliveryCodeException(
            0,
            'A new code could not be requested. Try again shortly.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _deliveryCode;
    final loadingFirst = code == null && (_loading || _error == null);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: CosmicforgeLogisticsVerificationCodeCard(
        title: 'Your delivery code',
        subtitle:
            'Give this code to your rider only after you receive your order.',
        code: code?.code,
        expiresAt: code?.expiresAt,
        isLoading: loadingFirst || (_resending && code == null),
        errorMessage: code == null ? _error?.message : null,
        onResend: widget.vendorOwned ? null : _resend,
        canResend: !_resending,
      ),
    );
  }
}
