import '../../../shared/design/customer_colors.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../profile_setup/ui/account_setup_widgets.dart';
import '../state/customer_auth_controller.dart';

class OtpVerificationScreen extends StatefulWidget {
  const OtpVerificationScreen({
    super.key,
    required this.controller,
    required this.state,
  });
  final CustomerAuthController controller;
  final CustomerAuthState state;
  @override
  State<OtpVerificationScreen> createState() => _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends State<OtpVerificationScreen> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  Timer? _timer;
  late DateTime _resendAt;
  int _seconds = 30;
  String? _submitted;
  bool _resending = false;
  bool get _complete => RegExp(r'^\d{6}$').hasMatch(_code.text);

  @override
  void initState() {
    super.initState();
    _seedCode();
    _resetCooldown();
  }

  void _seedCode() {
    _code.text = widget.controller.isMock ? widget.state.debugOtp ?? '' : '';
    _submitted = null;
  }

  void _resetCooldown() {
    _resendAt = DateTime.now().add(const Duration(seconds: 30));
    _seconds = 30;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final seconds =
          ((_resendAt.difference(DateTime.now()).inMilliseconds + 999) ~/ 1000)
              .clamp(0, 30);
      setState(() => _seconds = seconds);
      if (seconds == 0) timer.cancel();
    });
  }

  @override
  void didUpdateWidget(OtpVerificationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.challengeId != widget.state.challengeId) {
      _seedCode();
      _resetCooldown();
    }
    if (oldWidget.state.isLoading &&
        !widget.state.isLoading &&
        widget.state.error != null) {
      _submitted = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _verify() {
    if (!_complete || widget.state.isLoading || _submitted == _code.text) {
      return;
    }
    _submitted = _code.text;
    _focus.unfocus();
    widget.controller.verifyOtp(_code.text);
  }

  Future<void> _resend() async {
    if (_resending || widget.state.isLoading || _seconds > 0) return;
    setState(() => _resending = true);
    try {
      await widget.controller.resendOtp();
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  @override
  Widget build(BuildContext context) => AccountSetupScaffold(
    stage: 0,
    title:
        'Check your ${widget.state.identifierType == CustomerAuthIdentifierType.email ? 'email' : 'messages'}.',
    description: widget.controller.isMock
        ? 'Use the prefilled code to try account setup.'
        : 'Enter the six-digit code sent to ${widget.state.activeIdentifier}.',
    onBack: widget.controller.backToPhoneEntry,
    busy: widget.state.isLoading,
    action: ValueListenableBuilder<TextEditingValue>(
      valueListenable: _code,
      builder: (context, value, child) => SetupAction(
        label: 'Verify and continue',
        busy: widget.state.isLoading && !_resending,
        onPressed: _complete && !widget.state.isLoading ? _verify : null,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          decoration: BoxDecoration(
            color: customerColor(context, const Color(0xFFE8EFEB), role: CustomerColorRole.surface),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 46,
                height: 38,
                child: CustomPaint(
                  painter: _CodeEnvelope(
                    email:
                        widget.state.identifierType ==
                        CustomerAuthIdentifierType.email,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  widget.state.activeIdentifier,
                  style: TextStyle(
                    color: customerColor(
                      context,
                      setupInk,
                      role: CustomerColorRole.foreground,
                    ),
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    height: 1.5,
                  ),
                ),
              ),
              TextButton(
                onPressed: widget.state.isLoading
                    ? null
                    : widget.controller.backToPhoneEntry,
                child: Text(
                  'Change',
                  style: TextStyle(
                    color: customerColor(
                      context,
                      setupInk,
                      role: CustomerColorRole.foreground,
                    ),
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 32),
        AutofillGroup(
          child: SizedBox(
            height: 64,
            child: ListenableBuilder(
              listenable: Listenable.merge([_code, _focus]),
              builder: (context, child) => Stack(
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Row(
                        children: List.generate(
                          6,
                          (i) => Expanded(
                            child: Container(
                              margin: EdgeInsets.only(right: i == 5 ? 0 : 7),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: customerColor(context, Colors.white, role: CustomerColorRole.surface),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: customerColor(
                                    context,
                                    widget.state.error != null
                                        ? const Color(0xFFBC5341)
                                        : _focus.hasFocus &&
                                              i == _code.text.length.clamp(0, 5)
                                        ? setupTeal
                                        : const Color(0xFFDAE4DF),
                                    role: CustomerColorRole.border,
                                  ),
                                  width:
                                      _focus.hasFocus &&
                                          i == _code.text.length.clamp(0, 5)
                                      ? 1.8
                                      : 1,
                                ),
                              ),
                              child: Text(
                                i < _code.text.length ? _code.text[i] : '',
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 24,
                                  fontWeight: FontWeight.w700,
                                  color: customerColor(
                                    context,
                                    setupInk,
                                    role: CustomerColorRole.foreground,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: TextField(
                      controller: _code,
                      focusNode: _focus,
                      readOnly: widget.state.isLoading,
                      showCursor: false,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      style: TextStyle(
                        color: customerColor(
                          context,
                          Colors.transparent,
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                      cursorColor: Colors.transparent,
                      decoration: InputDecoration(
                        labelText: 'Verification code',
                        floatingLabelBehavior: FloatingLabelBehavior.never,
                        labelStyle: TextStyle(
                          color: customerColor(
                            context,
                            Colors.transparent,
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                        filled: true,
                        fillColor: customerColor(
                          context,
                          Colors.transparent,
                          role: CustomerColorRole.surface,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                      onChanged: (value) {
                        _submitted = null;
                        if (value.length == 6) _verify();
                      },
                      onSubmitted: (_) => _verify(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SetupError(setupErrorMessage(widget.state.error)),
        const SizedBox(height: 22),
        TextButton(
          onPressed: widget.state.isLoading || _seconds > 0 ? null : _resend,
          style: TextButton.styleFrom(
            foregroundColor: customerColor(
              context,
              setupInk,
              role: CustomerColorRole.foreground,
            ),
          ),
          child: Text(
            _resending
                ? 'Sending code...'
                : _seconds > 0
                ? 'Resend code in ${_seconds}s'
                : 'Resend code',
            style: const TextStyle(fontFamily: 'Inter', fontSize: 13),
          ),
        ),
        if (kDebugMode && widget.state.debugOtp != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              children: [
                Text(
                  'Test code',
                  style: TextStyle(
                    color: customerColor(
                      context,
                      Color(0xFF73858D),
                      role: CustomerColorRole.foreground,
                    ),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.state.debugOtp!,
                  style: TextStyle(
                    color: customerColor(
                      context,
                      setupInk,
                      role: CustomerColorRole.foreground,
                    ),
                    fontWeight: FontWeight.w700,
                    letterSpacing: 4,
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

class _CodeEnvelope extends CustomPainter {
  const _CodeEnvelope({required this.email});
  final bool email;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = setupInk
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (email) {
      final rect = Rect.fromLTWH(2, 6, size.width - 7, size.height - 10);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(6)),
        Paint()..color = Colors.white,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(6)),
        stroke,
      );
      canvas.drawPath(
        Path()
          ..moveTo(5, 10)
          ..lineTo(size.width / 2 - 1, 23)
          ..lineTo(size.width - 8, 10),
        stroke,
      );
    } else {
      final rect = Rect.fromLTWH(10, 1, 24, size.height - 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(6)),
        Paint()..color = Colors.white,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(6)),
        stroke,
      );
      canvas.drawLine(const Offset(19, 5), const Offset(25, 5), stroke);
      canvas.drawLine(
        Offset(20, size.height - 6),
        Offset(24, size.height - 6),
        stroke,
      );
    }
    canvas.drawCircle(
      Offset(size.width - 6, size.height - 7),
      9,
      Paint()..color = const Color(0xFFBFE8DC),
    );
    canvas.drawPath(
      Path()
        ..moveTo(size.width - 10, size.height - 7)
        ..lineTo(size.width - 7, size.height - 4)
        ..lineTo(size.width - 2, size.height - 10),
      stroke,
    );
  }

  @override
  bool shouldRepaint(_CodeEnvelope oldDelegate) => email != oldDelegate.email;
}
