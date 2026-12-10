import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/commerce_delivery_handover_api.dart';
import 'widgets/commerce_widgets.dart';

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

  bool get _expired =>
      _deliveryCode?.expiresAt?.isBefore(DateTime.now()) ?? false;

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
    final expired = _expired;
    final canResend =
        !widget.vendorOwned && (expired || _error?.statusCode == 409);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: CommerceCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Your delivery code',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  if (code != null && !expired) ...[
                    Row(
                      children: [
                        Text(
                          code.code,
                          style: Theme.of(context).textTheme.headlineMedium
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: 6,
                              ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Copy code',
                          icon: const Icon(Icons.copy_rounded, size: 20),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: code.code));
                            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                              const SnackBar(
                                content: Text('Delivery code copied'),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Give this code to your rider only after you receive your order.',
                    ),
                    if (code.expiresAt != null)
                      Text(
                        'Expires ${TimeOfDay.fromDateTime(code.expiresAt!.toLocal()).format(context)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ] else if (expired)
                    Text(
                      widget.vendorOwned
                          ? 'This code has expired. Ask the vendor to resend it.'
                          : 'This code has expired. Request a new one.',
                    )
                  else if (_loading)
                    const Text('Loading your delivery code...')
                  else
                    Text(
                      _error?.statusCode == 404
                          ? 'Your code will appear when the rider has collected your order.'
                          : _error?.message ??
                                'Your delivery code could not be loaded.',
                    ),
                  if (canResend) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _resending ? null : _resend,
                      child: Text(
                        _resending ? 'Requesting…' : 'Request a new code',
                      ),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              tooltip: 'Refresh code',
              onPressed: _loading || _resending ? null : _load,
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
