import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/provider_auth_controller.dart';

/// Whether a driver may sign in or sign up with a phone number.
///
/// Off for now: a phone code can only arrive by SMS, and the platform has no
/// SMS provider, so every phone sign-in ends at an OTP screen whose code
/// never arrives. The control stays visible but greyed, because hiding it
/// would leave drivers who expect phone sign-in with no explanation. Flip
/// this to true once an SMS sender exists.
const bool kPhoneSignInEnabled = false;

/// Driver sign-in with a phone number or an email address. Email codes
/// arrive by email; phone codes need an SMS provider the platform does not
/// have yet, so email is the dependable option for now.
class PhoneEntryScreen extends StatefulWidget {
  const PhoneEntryScreen({super.key, required this.controller});

  final ProviderAuthController controller;

  @override
  State<PhoneEntryScreen> createState() => _PhoneEntryScreenState();
}

class _PhoneEntryScreenState extends State<PhoneEntryScreen> {
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _phoneCtrl.text = widget.controller.state.phone;
    _emailCtrl.text = widget.controller.state.email;
    if (!kPhoneSignInEnabled && !widget.controller.state.useEmail) {
      // After the first frame: setUseEmail notifies listeners, and notifying
      // during initState would rebuild a tree that is still being built.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.setUseEmail(true);
      });
    }
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (widget.controller.state.isLoading) return;
    if (widget.controller.state.useEmail) {
      widget.controller.startEmailAuth(_emailCtrl.text);
      return;
    }
    final raw = _phoneCtrl.text.trim();
    if (raw.isEmpty) {
      widget.controller.startAuth(raw);
      return;
    }
    // The service normalises to +234 itself, but sending a bare local number
    // makes the round trip depend on that; normalise the obvious case here.
    final phone = raw.startsWith('0')
        ? '+234${raw.substring(1)}'
        : (raw.startsWith('+') ? raw : '+234$raw');
    widget.controller.startAuth(phone);
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.controller.state;

    return KarryamBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(24),
            child: KarryamReveal(
              offset: const Offset(0, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: 40),
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: .85, end: 1),
                    duration: KarryamMotion.of(context, KarryamMotion.emphasis),
                    curve: KarryamMotion.pop,
                    builder: (context, scale, child) =>
                        Transform.scale(scale: scale, child: child),
                    child: Container(
                      height: 150,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: KarryamColors.ink,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Image.asset(
                        'assets/branding/karryam-logo.png',
                        width: 205,
                      ),
                    ),
                  ),
                  SizedBox(height: 24),
                  KarryamScreenHeader(
                    eyebrow: 'Drive with Karryam',
                    title: 'Good to have you here.',
                    subtitle: state.useEmail
                        ? 'Sign in with the email address on your driver account.'
                        : 'Sign in with the phone number on your driver account.',
                  ),
                  SizedBox(height: 28),
                  TextField(
                    key: ValueKey(state.useEmail),
                    controller: state.useEmail ? _emailCtrl : _phoneCtrl,
                    keyboardType: state.useEmail
                        ? TextInputType.emailAddress
                        : TextInputType.phone,
                    autocorrect: false,
                    inputFormatters: state.useEmail
                        ? const []
                        : [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9+]'),
                            ),
                          ],
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      hintText: state.useEmail
                          ? 'you@example.com'
                          : '+234 809 999 0001',
                      filled: true,
                      fillColor: KarryamColors.of(context).card,
                      prefixIcon: Icon(
                        state.useEmail
                            ? Icons.mail_rounded
                            : Icons.phone_rounded,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: KarryamColors.of(context).border,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: KarryamColors.of(context).border,
                        ),
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: (state.isLoading || !kPhoneSignInEnabled)
                          ? null
                          : () =>
                                widget.controller.setUseEmail(!state.useEmail),
                      child: Text(
                        !kPhoneSignInEnabled
                            ? 'Phone sign-in coming soon'
                            : state.useEmail
                            ? 'Use phone number instead'
                            : 'Use email address instead',
                        style: kPhoneSignInEnabled
                            ? null
                            : TextStyle(
                                color: KarryamColors.of(context).textMuted,
                              ),
                      ),
                    ),
                  ),
                  if (state.error != null) ...[
                    SizedBox(height: 14),
                    _ErrorBanner(message: state.error!),
                  ],
                  SizedBox(height: 28),
                  KarryamButton(
                    label: 'Continue',
                    busy: state.isLoading,
                    onPressed: state.isLoading ? null : _submit,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: KarryamColors.of(context).dangerSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: KarryamColors.of(context).danger,
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: KarryamColors.of(context).danger,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
