import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Displays a short-lived handover verification code (pickup or delivery):
/// the code as large grouped digits with a copy action, and a QR on its own
/// white tile so it scans in light and dark mode. Tapping the QR enlarges it.
///
/// Used on whichever side of the handover is *displaying* the code: the
/// driver's app for the pickup credential, the customer's app for the
/// delivery credential.
class CosmicforgeLogisticsVerificationCodeCard extends StatelessWidget {
  const CosmicforgeLogisticsVerificationCodeCard({
    super.key,
    required this.title,
    this.subtitle,
    this.code,
    this.expiresAt,
    this.isLoading = false,
    this.errorMessage,
    this.onResend,
    this.canResend = true,
    this.resendCooldownSeconds = 0,
  });

  final String title;
  final String? subtitle;

  /// The plaintext code to display. Null while still loading.
  final String? code;

  final DateTime? expiresAt;
  final bool isLoading;
  final String? errorMessage;

  /// Called when the user asks for a new code. Null hides the action.
  final VoidCallback? onResend;

  /// Whether the resend action is currently enabled (false while the
  /// server-side cooldown is active).
  final bool canResend;

  /// Seconds remaining before a resend is allowed.
  final int resendCooldownSeconds;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final value = code ?? '';
    final ready = !isLoading && value.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (ready && expiresAt != null)
                _ExpiryLabel(expiresAt: expiresAt!),
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 16),
          if (!ready)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ),
            )
          else
            Row(
              children: [
                _QrTile(data: value, size: 88),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _grouped(value),
                                style: TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 2,
                                  color: scheme.onSurface,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Copy code',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.copy_rounded,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: value));
                              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                const SnackBar(content: Text('Code copied')),
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Tap the QR to enlarge it',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          if (errorMessage != null) ...[
            const SizedBox(height: 12),
            Text(
              errorMessage!,
              style: TextStyle(fontSize: 13, color: scheme.error),
            ),
          ],
          if (onResend != null && ready && _expired) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: canResend ? onResend : null,
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                child: Text(
                  canResend ? 'Get a new code' : 'Getting a new code…',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  bool get _expired => expiresAt?.isBefore(DateTime.now()) ?? false;

  /// "750653" -> "750 653"; other lengths are shown as they are.
  static String _grouped(String code) =>
      code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;
}

/// The QR always renders dark modules on a white tile, which scanners need
/// regardless of the app's theme.
class _QrTile extends StatelessWidget {
  const _QrTile({required this.data, required this.size});

  final String data;
  final double size;

  static const _ink = Color(0xFF0F1A1C);

  static Widget _qr(String data, double size) => QrImageView(
    data: data,
    size: size,
    padding: EdgeInsets.zero,
    backgroundColor: Colors.white,
    eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: _ink),
    dataModuleStyle: const QrDataModuleStyle(
      dataModuleShape: QrDataModuleShape.square,
      color: _ink,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Enlarge QR code',
      child: GestureDetector(
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => Dialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: _qr(data, 260),
            ),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE3E8E7)),
          ),
          child: _qr(data, size),
        ),
      ),
    );
  }
}

/// A quiet countdown that updates every second.
class _ExpiryLabel extends StatefulWidget {
  const _ExpiryLabel({required this.expiresAt});

  final DateTime expiresAt;

  @override
  State<_ExpiryLabel> createState() => _ExpiryLabelState();
}

class _ExpiryLabelState extends State<_ExpiryLabel> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final remaining = widget.expiresAt.difference(DateTime.now());
    final expired = remaining.isNegative;
    final minutes = remaining.inMinutes;
    final seconds = (remaining.inSeconds % 60).toString().padLeft(2, '0');
    return Text(
      expired ? 'Renewing…' : 'Expires in $minutes:$seconds',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: scheme.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
