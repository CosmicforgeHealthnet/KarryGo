import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../../core/config/customer_app_config.dart';
import 'widgets/commerce_widgets.dart';

/// The code the customer gives the vendor's own rider at the door, read live
/// from Dispatch (only the order's receiver can read it). Shown while the
/// rider is on the way; never stored on the phone.
class OwnRiderDeliveryCode extends StatefulWidget {
  const OwnRiderDeliveryCode({
    super.key,
    required this.missionRef,
    required this.accessToken,
  });

  final String missionRef;
  final String? Function() accessToken;

  @override
  State<OwnRiderDeliveryCode> createState() => _OwnRiderDeliveryCodeState();
}

class _OwnRiderDeliveryCodeState extends State<OwnRiderDeliveryCode> {
  String? _code;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = widget.accessToken();
    if (token == null || token.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final base = CustomerAppConfig.fromEnvironment().dispatchApiBaseUrl;
      final uri = Uri.parse(
        '$base/vendor-owned/missions/${Uri.encodeComponent(widget.missionRef)}/delivery-code',
      );
      final response = await http
          .get(
            uri,
            headers: {
              'Accept': 'application/json',
              'Authorization': 'Bearer $token',
            },
          )
          .timeout(const Duration(seconds: 15));
      final body = jsonDecode(response.body);
      final otp = body is Map && body['data'] is Map
          ? (body['data'] as Map)['otp']
          : null;
      if (!mounted) return;
      setState(() {
        if (response.statusCode == 200 && otp is String && otp.isNotEmpty) {
          _code = otp;
        } else {
          _code = null;
          _error = response.statusCode == 404
              ? 'Your delivery code will appear when the rider is on the way.'
              : 'Your delivery code could not be loaded.';
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Your delivery code could not be loaded.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: CommerceCard(
        child: Row(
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
                  if (_code != null) ...[
                    Text(
                      _code!,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 6,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Give this code to the rider at your door. Only share it once you have your order.',
                    ),
                  ] else
                    Text(_error ?? 'Loading your delivery code...'),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Refresh code',
              onPressed: _loading ? null : _load,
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
