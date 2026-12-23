import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';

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
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final useEmail = state.useEmail;
    final toggle = Row(
      children: [
        KarryamIcon(
          useEmail ? KarryamIcons.phone : KarryamIcons.mail,
          size: 20.kp,
          color: tokens.textSecondary,
        ),
        SizedBox(width: 12.kp),
        Flexible(
          child: Text(
            !kPhoneSignInEnabled
                ? 'Phone sign-in coming soon'
                : useEmail
                ? 'Use phone number instead'
                : 'Use email address instead',
            style: KarryamType.size(
              17,
              color: kPhoneSignInEnabled
                  ? tokens.accentText
                  : tokens.textSecondary,
            ),
          ),
        ),
      ],
    );
    return Scaffold(
      backgroundColor: tokens.canvas,
      // The car stays pinned to the screen; the form scrolls above the keyboard.
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // The car sits under the form and fades out at every edge.
          Positioned(
            left: 0,
            right: 0,
            bottom: safe.bottom + 40.kp,
            height: 300.kp,
            child: IgnorePointer(
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => const LinearGradient(
                  colors: [
                    Color(0x00000000),
                    Color(0xFF000000),
                    Color(0xFF000000),
                    Color(0x00000000),
                  ],
                  stops: [0, .12, .88, 1],
                ).createShader(bounds),
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x00000000),
                      Color(0xFF000000),
                      Color(0xFF000000),
                      Color(0x00000000),
                    ],
                    stops: [0, .3, .8, 1],
                  ).createShader(bounds),
                  child: Image.asset(
                    'assets/vehicles/toyota-front.png',
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            ),
          ),
          SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              28.kp,
              safe.top + 32.kp,
              28.kp,
              safe.bottom + MediaQuery.viewInsetsOf(context).bottom + 24.kp,
            ),
            child: KarryamReveal(
              offset: const Offset(0, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Image.asset(
                      'assets/branding/karryam-logo.png',
                      width: 190.kp,
                      semanticLabel: 'Karryam',
                    ),
                  ),
                  SizedBox(height: 40.kp),
                  Text(
                    'Drive with Karryam',
                    style: KarryamType.size(
                      19,
                      weight: FontWeight.w600,
                      color: tokens.accent,
                    ),
                  ),
                  SizedBox(height: 10.kp),
                  Text(
                    'Good to have\nyou here.',
                    style: KarryamType.h1(
                      tokens.textPrimary,
                    ).copyWith(fontSize: 38.kp),
                  ),
                  SizedBox(height: 12.kp),
                  Text(
                    useEmail
                        ? 'Sign in with the email address on your driver account.'
                        : 'Sign in with the phone number on your driver account.',
                    style: KarryamType.size(
                      19,
                      color: tokens.textSecondary,
                    ).copyWith(height: 1.5),
                  ),
                  SizedBox(height: 26.kp),
                  KarryamFieldBox(
                    label: useEmail ? 'Email address' : 'Phone number',
                    icon: useEmail ? KarryamIcons.mail : KarryamIcons.phone,
                    active: true,
                    child: TextField(
                      key: ValueKey(useEmail),
                      controller: useEmail ? _emailCtrl : _phoneCtrl,
                      keyboardType: useEmail
                          ? TextInputType.emailAddress
                          : TextInputType.phone,
                      autocorrect: false,
                      textInputAction: TextInputAction.go,
                      inputFormatters: useEmail
                          ? const []
                          : [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9+]'),
                              ),
                            ],
                      onSubmitted: (_) => _submit(),
                      cursorColor: tokens.accent,
                      style: KarryamType.size(
                        21,
                        weight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: useEmail
                            ? 'you@example.com'
                            : '+234 809 999 0001',
                        hintStyle: KarryamType.size(
                          21,
                          weight: FontWeight.w500,
                          color: tokens.textSecondary.withValues(alpha: .6),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: 18.kp),
                  if (kPhoneSignInEnabled)
                    InkWell(
                      onTap: state.isLoading
                          ? null
                          : () => widget.controller.setUseEmail(!useEmail),
                      child: toggle,
                    )
                  else
                    toggle,
                  if (state.error != null) ...[
                    SizedBox(height: 18.kp),
                    KarryamNotice(state.error!),
                  ],
                  SizedBox(height: 24.kp),
                  KarryamAction(
                    'Continue',
                    busy: state.isLoading,
                    onPressed: state.isLoading ? null : _submit,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
