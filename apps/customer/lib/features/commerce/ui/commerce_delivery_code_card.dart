import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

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
  bool _loading = false;
  bool _resending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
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
    setState(() {
      _deliveryCode = code;
      _error = null;
    });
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
      if (mounted) {
        setState(
          () => _error = error.statusCode == 429
              ? const CommerceDeliveryCodeException(
                  429,
                  'No more new codes for this delivery. When your rider arrives, they can confirm it with Karryam support.',
                )
              : error,
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = const CommerceDeliveryCodeException(
            0,
            'A new code could not be requested. Check your connection.',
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
    final qr = code?.qrToken ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CosmicforgeLogisticsVerificationCodeCard(
            title: 'Your delivery code',
            subtitle:
                'Give this code to your rider only after you receive your order.',
            code: code?.code,
            expiresAt: code?.expiresAt,
            isLoading: loadingFirst || (_resending && code == null),
            errorMessage: _error?.message,
            onResend: widget.vendorOwned ? null : _resend,
            canResend: !_resending,
          ),
          if (qr.isNotEmpty)
            Align(
              child: TextButton.icon(
                onPressed: () => _showQr(qr),
                icon: const Icon(Icons.qr_code_2_rounded),
                label: const Text('Show as QR code'),
              ),
            ),
        ],
      ),
    );
  }

  void _showQr(String token) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Let your rider scan this',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                'Only after you have your order.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              // Always dark on white so any camera reads it, in dark mode too.
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: QrImageView(
                  data: token,
                  size: 220,
                  backgroundColor: Colors.white,
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: Colors.black,
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: Colors.black,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
