import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../cosmicforge_logistics_ui_kit.dart';

/// Displays a short-lived handover verification code (pickup or delivery).
///
/// Used on whichever side of the handover is *displaying* the code: the
/// driver's app for the pickup credential, the customer's app for the
/// delivery credential.
///
/// The digits are the hero, not the QR. In practice the two parties are
/// standing at a kerb and the person holding the code reads it out while
/// the other types it; scanning only works when one phone can comfortably
/// point at the other, which is the exception rather than the rule. The QR
/// stays available underneath for when it does.
///
/// Earlier revisions rendered the digits with [CosmicforgeLogisticsOtpInput]
/// -- an *entry* widget. Six empty-looking outlined circles read as "type
/// something here" rather than "read this out", which is the opposite of
/// what this card is for, so the digits now use their own display-only
/// treatment.
class CosmicforgeLogisticsVerificationCodeCard extends StatefulWidget {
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

  /// Called when the user taps "Resend code". Null hides the action.
  final VoidCallback? onResend;

  /// Whether the resend action is currently enabled (false while the
  /// server-side cooldown is active).
  final bool canResend;

  /// Seconds remaining before a resend is allowed, shown next to a disabled
  /// resend action.
  final int resendCooldownSeconds;

  @override
  State<CosmicforgeLogisticsVerificationCodeCard> createState() =>
      _CosmicforgeLogisticsVerificationCodeCardState();
}

class _CosmicforgeLogisticsVerificationCodeCardState
    extends State<CosmicforgeLogisticsVerificationCodeCard> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(
    covariant CosmicforgeLogisticsVerificationCodeCard oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expiresAt != widget.expiresAt) {
      _syncTicker();
    }
  }

  /// The countdown used to be computed in `build` with no timer behind it,
  /// so "Expires in 14m 05s" simply froze until something unrelated rebuilt
  /// the tree -- it could sit on a stale value for minutes, or tick
  /// backwards and forwards as other rebuilds landed. A code with a visible
  /// deadline has to actually count down, so the card drives its own tick
  /// and stops as soon as the deadline passes (or the widget goes away).
  void _syncTicker() {
    _ticker?.cancel();
    _ticker = null;
    final expiresAt = widget.expiresAt;
    if (expiresAt == null || !expiresAt.isAfter(DateTime.now())) {
      return;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      final deadline = widget.expiresAt;
      if (deadline == null || !deadline.isAfter(DateTime.now())) {
        _ticker?.cancel();
        _ticker = null;
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Code copied'), duration: Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.code;
    final hasCode = !widget.isLoading && code != null && code.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(CosmicforgeLogisticsSpacing.md),
      decoration: BoxDecoration(
        color: CosmicforgeLogisticsColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CosmicforgeLogisticsColors.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: CosmicforgeLogisticsColors.text,
            ),
          ),
          if (widget.subtitle != null) ...[
            const SizedBox(height: CosmicforgeLogisticsSpacing.xxs),
            Text(
              widget.subtitle!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: CosmicforgeLogisticsColors.textMuted,
              ),
            ),
          ],
          const SizedBox(height: CosmicforgeLogisticsSpacing.md),
          if (!hasCode)
            const Padding(
              padding: EdgeInsets.symmetric(
                vertical: CosmicforgeLogisticsSpacing.lg,
              ),
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
            )
          else ...[
            _CodeDigits(code: code, onCopy: () => _copy(code)),
            if (widget.expiresAt != null) ...[
              const SizedBox(height: CosmicforgeLogisticsSpacing.sm),
              _ExpiryPill(expiresAt: widget.expiresAt!),
            ],
            const SizedBox(height: CosmicforgeLogisticsSpacing.md),
            const _ScanDivider(),
            const SizedBox(height: CosmicforgeLogisticsSpacing.sm),
            QrImageView(
              data: code,
              size: 104,
              padding: EdgeInsets.zero,
              backgroundColor: Colors.white,
            ),
          ],
          if (widget.errorMessage != null) ...[
            const SizedBox(height: CosmicforgeLogisticsSpacing.sm),
            CosmicforgeLogisticsFieldError(message: widget.errorMessage!),
          ],
          if (widget.onResend != null) ...[
            const SizedBox(height: CosmicforgeLogisticsSpacing.xs),
            // A bare TextButton inherited whatever the host app's theme gave
            // it, which on a light card rendered as pale grey -- an enabled
            // action that looked disabled. The states are now explicit.
            TextButton(
              onPressed: widget.canResend ? widget.onResend : null,
              style: TextButton.styleFrom(
                foregroundColor: CosmicforgeLogisticsColors.info,
                disabledForegroundColor: CosmicforgeLogisticsColors.textMuted,
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(
                widget.canResend
                    ? 'Resend code'
                    : 'Resend in ${widget.resendCooldownSeconds}s',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The code itself, as read-aloud digits.
///
/// Each character gets its own tile so a six-digit code is easy to read out
/// without losing your place, and the whole row carries one semantics label
/// so a screen reader announces the code rather than six loose numbers.
class _CodeDigits extends StatelessWidget {
  const _CodeDigits({required this.code, required this.onCopy});

  final String code;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final characters = code.split('');
    return Semantics(
      label: 'Verification code ${characters.join(' ')}',
      excludeSemantics: true,
      button: true,
      // A GestureDetector rather than an InkWell: ink is painted on the
      // nearest ancestor Material, which here sits behind the card's opaque
      // background, so a ripple would never be seen. The snackbar is the
      // feedback.
      child: GestureDetector(
        onTap: onCopy,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            children: [
              // Narrow phones still have to show six tiles on one line, so
              // the row shrinks to fit rather than overflowing.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final character in characters)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: 44,
                        height: 56,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: CosmicforgeLogisticsColors.primaryTint,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: CosmicforgeLogisticsColors.primarySoft,
                          ),
                        ),
                        child: Text(
                          character,
                          style: const TextStyle(
                            fontSize: 28,
                            height: 1.0,
                            fontWeight: FontWeight.w800,
                            color: CosmicforgeLogisticsColors.primary,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: CosmicforgeLogisticsSpacing.xxs),
              const Text(
                'Tap to copy',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: CosmicforgeLogisticsColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Separates the digits from the QR, and says what the QR is for -- without
/// it the code appears twice with nothing explaining why.
class _ScanDivider extends StatelessWidget {
  const _ScanDivider();

  @override
  Widget build(BuildContext context) {
    const line = Expanded(
      child: Divider(color: CosmicforgeLogisticsColors.border, height: 1),
    );
    return const Row(
      children: [
        line,
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: CosmicforgeLogisticsSpacing.xs,
          ),
          child: Text(
            'or let them scan',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: CosmicforgeLogisticsColors.textMuted,
            ),
          ),
        ),
        line,
      ],
    );
  }
}

class _ExpiryPill extends StatelessWidget {
  const _ExpiryPill({required this.expiresAt});

  final DateTime expiresAt;

  @override
  Widget build(BuildContext context) {
    final remaining = expiresAt.difference(DateTime.now());
    final expired = remaining.isNegative;
    // Under a minute left is worth flagging: the holder may need to resend
    // before the other party has finished typing.
    final urgent = !expired && remaining.inSeconds <= 60;

    final Color foreground;
    final Color background;
    if (expired) {
      foreground = CosmicforgeLogisticsColors.danger;
      background = CosmicforgeLogisticsColors.dangerSoft;
    } else if (urgent) {
      foreground = CosmicforgeLogisticsColors.danger;
      background = CosmicforgeLogisticsColors.warningSoft;
    } else {
      foreground = CosmicforgeLogisticsColors.textMuted;
      background = CosmicforgeLogisticsColors.surface;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            expired ? Icons.error_outline_rounded : Icons.schedule_rounded,
            size: 13,
            color: foreground,
          ),
          const SizedBox(width: 5),
          Text(
            expired
                ? 'This code has expired'
                : 'Expires in ${formatCountdown(remaining)}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: foreground,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders a countdown as `m:ss` past a minute, `Ns` below it.
///
/// Zero-padded seconds matter here: an unpadded "14m 5s" shrinks to "14m
/// 10s" and back, so the label visibly jitters once a second.
@visibleForTesting
String formatCountdown(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final minutes = total ~/ 60;
  final seconds = total % 60;
  if (minutes > 0) {
    return '${minutes}m ${seconds.toString().padLeft(2, '0')}s';
  }
  return '${seconds}s';
}
