import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../models/provider_auth_models.dart';
import '../state/provider_auth_controller.dart';

/// How long before the driver may ask for another code.
const Duration kOtpResendCooldown = Duration(seconds: 60);

/// OTP confirmation. In debug builds against a service running with
/// TAXI_OTP_DEBUG=true the code is shown on screen, matching the customer and
/// truck apps — it is never present in a release build or a real deployment.
class OtpScreen extends StatefulWidget {
  const OtpScreen({super.key, required this.controller});

  final ProviderAuthController controller;

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  static const _length = 6;
  final _otpCtrl = TextEditingController();
  final _focus = FocusNode();
  Timer? _ticker;
  OtpChallenge? _challenge;
  DateTime _sentAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _otpCtrl.addListener(() => setState(() {}));
    _challenge = widget.controller.state.challenge;
    widget.controller.addListener(_onAuth);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _remaining > Duration.zero) setState(() {});
    });
  }

  /// A resent code restarts the countdown and clears what was typed.
  void _onAuth() {
    final next = widget.controller.state.challenge;
    if (next != null && !identical(next, _challenge)) {
      _challenge = next;
      _sentAt = DateTime.now();
      _otpCtrl.clear();
    }
  }

  Duration get _remaining {
    final left = kOtpResendCooldown - DateTime.now().difference(_sentAt);
    return left.isNegative ? Duration.zero : left;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onAuth);
    _ticker?.cancel();
    _otpCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _verify() {
    if (widget.controller.state.isLoading) return;
    widget.controller.verifyOtp(_otpCtrl.text);
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.controller.state;
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final debugOtp = state.challenge?.debugOtp;
    final digits = _otpCtrl.text;
    final remaining = _remaining;
    final complete = digits.length == _length;

    return Scaffold(
      backgroundColor: tokens.canvas,
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          28.kp,
          safe.top + 20.kp,
          28.kp,
          safe.bottom + 24.kp,
        ),
        child: KarryamReveal(
          offset: const Offset(0, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KarryamHeader('', onBack: widget.controller.backToPhoneEntry),
              SizedBox(height: 20.kp),
              Center(
                child: KarryamHalo(
                  child: KarryamIcon(
                    state.useEmail ? KarryamIcons.mail : KarryamIcons.phone,
                    size: 54.kp,
                    color: tokens.accent,
                    strokeWidth: 1.8,
                  ),
                ),
              ),
              SizedBox(height: 24.kp),
              Text(
                'Verification',
                textAlign: TextAlign.center,
                style: KarryamType.size(
                  18,
                  weight: FontWeight.w600,
                  color: tokens.accent,
                ),
              ),
              SizedBox(height: 8.kp),
              Text(
                'Enter your code',
                textAlign: TextAlign.center,
                style: KarryamType.h1(tokens.textPrimary),
              ),
              SizedBox(height: 10.kp),
              Text.rich(
                TextSpan(
                  text: 'We sent a 6-digit code to\n',
                  children: [
                    TextSpan(
                      text: state.destination,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
                style: KarryamType.size(
                  19,
                  color: tokens.textSecondary,
                ).copyWith(height: 1.5),
              ),
              if (kDebugMode && debugOtp != null) ...[
                SizedBox(height: 18.kp),
                KarryamCard(
                  radius: 18,
                  color: tokens.accent.withValues(alpha: .12),
                  padding: EdgeInsets.symmetric(vertical: 12.kp),
                  child: Column(
                    children: [
                      Text(
                        'Your OTP code',
                        style: KarryamType.size(
                          15,
                          color: tokens.textSecondary,
                        ),
                      ),
                      SizedBox(height: 2.kp),
                      Text(
                        debugOtp,
                        style: KarryamType.size(
                          28,
                          weight: FontWeight.w800,
                          color: tokens.accentText,
                        ).copyWith(letterSpacing: 6.kp),
                      ),
                    ],
                  ),
                ),
              ],
              SizedBox(height: 30.kp),
              // The boxes show what is typed into an invisible field, so the
              // system keyboard, paste and SMS autofill all still work.
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _focus.requestFocus,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: KarryamCodeBoxes(
                        length: _length,
                        digits: digits,
                        boxWidth: 64,
                        boxHeight: 72,
                        gap: 10,
                        error: state.error != null,
                      ),
                    ),
                    Positioned.fill(
                      child: Opacity(
                        opacity: 0,
                        child: TextField(
                          controller: _otpCtrl,
                          focusNode: _focus,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          maxLength: _length,
                          showCursor: false,
                          enableInteractiveSelection: false,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onSubmitted: (_) => _verify(),
                          decoration: const InputDecoration(
                            counterText: '',
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (state.error != null) ...[
                SizedBox(height: 18.kp),
                KarryamNotice(state.error!),
              ],
              SizedBox(height: 30.kp),
              KarryamAction(
                'Verify',
                busy: state.isLoading,
                onPressed: state.isLoading || !complete ? null : _verify,
              ),
              SizedBox(height: 20.kp),
              Center(
                child: remaining > Duration.zero
                    ? Text.rich(
                        TextSpan(
                          text: 'Resend code in ',
                          children: [
                            TextSpan(
                              text:
                                  '${remaining.inMinutes}:${(remaining.inSeconds % 60).toString().padLeft(2, '0')}',
                              style: TextStyle(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        style: KarryamType.size(
                          17,
                          color: tokens.textSecondary,
                        ),
                      )
                    : TextButton(
                        onPressed: state.isLoading
                            ? null
                            : widget.controller.resendCode,
                        child: Text(
                          'Resend code',
                          style: KarryamType.size(
                            17,
                            weight: FontWeight.w600,
                            color: tokens.accentText,
                          ),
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
