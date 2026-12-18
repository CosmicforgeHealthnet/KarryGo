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
/// the other types it. "Show QR" opens a large QR for when one phone can
/// point at the other. Colours follow the app theme (dark mode included).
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
  bool _copied = false;
  Timer? _copiedReset;

  /// The deadline a renewal was last requested for, so an expired code asks
  /// for a new one once rather than on every tick.
  DateTime? _renewedFor;

  /// True only while an automatic renewal is in flight. If no new code
  /// arrives (refused, offline), the card stops waiting and says so.
  bool _renewing = false;
  Timer? _renewWait;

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
      _renewWait?.cancel();
      _renewing = false;
      _syncTicker();
    }
  }

  /// A code with a visible deadline has to actually count down, so the card
  /// drives its own tick and stops as soon as the deadline passes (or the
  /// widget goes away). When it passes and the holder can get a new code,
  /// the card asks for one itself: nobody should have to notice "expired"
  /// and press a button while a rider is waiting at the door.
  void _syncTicker() {
    _ticker?.cancel();
    _ticker = null;
    final expiresAt = widget.expiresAt;
    if (expiresAt == null) return;
    if (!expiresAt.isAfter(DateTime.now())) {
      _renewIfExpired();
      return;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      final deadline = widget.expiresAt;
      if (deadline == null || !deadline.isAfter(DateTime.now())) {
        _ticker?.cancel();
        _ticker = null;
        _renewIfExpired();
      }
    });
  }

  void _renewIfExpired() {
    final deadline = widget.expiresAt;
    final renew = widget.onResend;
    if (deadline == null || renew == null || _renewedFor == deadline) return;
    _renewedFor = deadline;
    // After the current frame: the parent's resend usually calls setState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _renewing = true);
      renew();
      _renewWait?.cancel();
      _renewWait = Timer(const Duration(seconds: 8), () {
        if (mounted) setState(() => _renewing = false);
      });
    });
  }

  void _requestNew() {
    _renewedFor = null;
    _renewIfExpired();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _copiedReset?.cancel();
    _renewWait?.cancel();
    super.dispose();
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    HapticFeedback.selectionClick();
    _copiedReset?.cancel();
    setState(() => _copied = true);
    _copiedReset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  void _showQr(String code) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.black.withValues(alpha: .72),
        pageBuilder: (context, animation, secondaryAnimation) =>
            _QrView(code: code),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = _CodePalette.of(context);
    final code = widget.code;
    final hasCode = !widget.isLoading && code != null && code.isNotEmpty;
    final expiresAt = widget.expiresAt;
    final expired = expiresAt != null && !expiresAt.isAfter(DateTime.now());
    final renewing = expired && _renewing;

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: palette.ink,
            ),
          ),
          if (widget.subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              widget.subtitle!,
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: palette.muted,
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (!hasCode)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
              ),
            )
          else ...[
            AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: expired ? .4 : 1,
              child: _CodeDigits(code: code),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _CardAction(
                    icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
                    label: _copied ? 'Copied' : 'Copy',
                    onTap: expired ? null : () => _copy(code),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _CardAction(
                    icon: Icons.qr_code_2_rounded,
                    label: 'Show QR',
                    onTap: expired ? null : () => _showQr(code),
                  ),
                ),
              ],
            ),
            if (expiresAt != null) ...[
              const SizedBox(height: 10),
              Center(
                child: _ExpiryLine(expiresAt: expiresAt, renewing: renewing),
              ),
            ],
          ],
          // A refused or failed renewal says why, with one way forward.
          if (!renewing &&
              (widget.errorMessage != null || (expired && hasCode))) ...[
            if (widget.errorMessage != null) ...[
              const SizedBox(height: 8),
              Center(
                child: Text(
                  widget.errorMessage!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: palette.muted,
                  ),
                ),
              ),
            ],
            if (widget.onResend != null)
              Center(
                child: TextButton(
                  onPressed: widget.canResend ? _requestNew : null,
                  child: Text(
                    widget.canResend
                        ? 'Get a new code'
                        : 'New code in ${widget.resendCooldownSeconds}s',
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// The code itself, as read-aloud digits: one tile per character so a
/// six-digit code is easy to read out, one semantics label for the whole row.
class _CodeDigits extends StatelessWidget {
  const _CodeDigits({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final palette = _CodePalette.of(context);
    final characters = code.split('');
    return Semantics(
      label: 'Verification code ${characters.join(' ')}',
      excludeSemantics: true,
      // Narrow phones still show six tiles on one line: the row scales down.
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final character in characters)
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: 46,
                  height: 58,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.tile,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    character,
                    style: TextStyle(
                      fontSize: 28,
                      height: 1.0,
                      fontWeight: FontWeight.w800,
                      color: palette.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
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

/// Neutral card colours that do not pick up the theme's tinted surfaces:
/// white with a hairline in light mode, a deep neutral grey in dark mode.
class _CodePalette {
  const _CodePalette._(this.card, this.border, this.tile, this.ink, this.muted);

  factory _CodePalette.of(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return dark
        ? const _CodePalette._(
            Color(0xFF1B2120),
            Color(0xFF2C3533),
            Color(0xFF262E2C),
            Color(0xFFF2F5F4),
            Color(0xFFA3AFAC),
          )
        : const _CodePalette._(
            Colors.white,
            Color(0xFFE3E9E7),
            Color(0xFFF3F6F5),
            Color(0xFF0F1B19),
            Color(0xFF5E6B68),
          );
  }

  final Color card, border, tile, ink, muted;
}

class _CardAction extends StatelessWidget {
  const _CardAction({required this.icon, required this.label, this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.primary.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Large QR on a white tile so the other phone can scan it from arm's length.
/// The QR is always dark on white, whatever the app theme.
class _QrView extends StatelessWidget {
  const _QrView({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final qr = (MediaQuery.sizeOf(context).shortestSide * .72).clamp(
      200.0,
      340.0,
    );
    const ink = Color(0xFF111111);
    return GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      behavior: HitTestBehavior.opaque,
      child: SafeArea(
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(28),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 22, 24, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Let them scan this',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 18),
                    QrImageView(
                      data: code,
                      size: qr,
                      padding: EdgeInsets.zero,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: ink,
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      code.split('').join(' '),
                      style: const TextStyle(
                        fontSize: 22,
                        letterSpacing: 2,
                        fontWeight: FontWeight.w800,
                        color: ink,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(foregroundColor: ink),
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExpiryLine extends StatelessWidget {
  const _ExpiryLine({required this.expiresAt, required this.renewing});

  final DateTime expiresAt;
  final bool renewing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = _CodePalette.of(context);
    final remaining = expiresAt.difference(DateTime.now());
    final expired = remaining <= Duration.zero;
    final String text;
    if (renewing) {
      text = 'Getting a new code…';
    } else if (expired) {
      text = 'This code has expired';
    } else {
      text = 'Expires in ${formatCountdown(remaining)}';
    }
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: expired && !renewing ? colors.error : palette.muted,
        fontFeatures: const [FontFeature.tabularFigures()],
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
