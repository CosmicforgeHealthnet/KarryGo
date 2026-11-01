import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/app_routes.dart';
import '../state/customer_auth_controller.dart';

const _ink = Color(0xFF092339);
const _accent = Color(0xFF00BFAE);

class PhoneEntryScreen extends StatefulWidget {
  const PhoneEntryScreen({
    super.key,
    required this.controller,
    required this.state,
  });
  final CustomerAuthController controller;
  final CustomerAuthState state;
  @override
  State<PhoneEntryScreen> createState() => _PhoneEntryScreenState();
}

class _PhoneEntryScreenState extends State<PhoneEntryScreen> {
  late final TextEditingController _phoneController;
  late final TextEditingController _emailController;
  late final TextEditingController _inviteController;
  bool _showInvite = false;
  late CustomerAuthIdentifierType _identifierType;
  bool get _email => _identifierType == CustomerAuthIdentifierType.email;
  TextEditingController get _active =>
      _email ? _emailController : _phoneController;
  bool get _valid => _email
      ? RegExp(
          r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
        ).hasMatch(_emailController.text.trim())
      : RegExp(
          r'^\+234[0-9]{10}$',
        ).hasMatch(_normalizedPhone(_phoneController.text));

  @override
  void initState() {
    super.initState();
    _identifierType = widget.state.identifierType;
    _phoneController = TextEditingController(
      text: widget.state.phone.startsWith('+234')
          ? widget.state.phone.substring(4)
          : widget.state.phone,
    );
    _emailController = TextEditingController(text: widget.state.email);
    _inviteController = TextEditingController(
      text: widget.controller.referralCode,
    );
    _showInvite = _inviteController.text.isNotEmpty;
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _emailController.dispose();
    _inviteController.dispose();
    super.dispose();
  }

  void _continue() {
    if (!_valid || widget.state.isLoading) return;
    FocusScope.of(context).unfocus();
    widget.controller.setReferralCode(_inviteController.text);
    widget.controller.startAuth(
      type: _identifierType,
      value: _email
          ? _emailController.text.trim()
          : _normalizedPhone(_phoneController.text),
    );
  }

  void _switchMethod() {
    FocusScope.of(context).unfocus();
    setState(
      () => _identifierType = _email
          ? CustomerAuthIdentifierType.phone
          : CustomerAuthIdentifierType.email,
    );
    widget.controller.dismissError();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final error =
        _fieldError(widget.state.error, _email ? 'email' : 'phone') ??
        _fieldError(widget.state.error, 'identifier') ??
        widget.state.error?.message;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          (Theme.of(context).brightness == Brightness.dark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Theme.of(
                  context,
                ).scaffoldBackgroundColor,
              ),
      child: Scaffold(
        key: const ValueKey(CustomerAppRoutes.phoneEntry),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, viewport) => SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 28),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (viewport.maxHeight - 56).clamp(
                    0,
                    double.infinity,
                  ),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: AutofillGroup(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              ClipRect(
                                child: SizedBox(
                                  width: 42,
                                  height: 42 * 304 / 371,
                                  child: OverflowBox(
                                    alignment: Alignment.centerLeft,
                                    minWidth: 42 * 1221 / 371,
                                    maxWidth: 42 * 1221 / 371,
                                    child: Image.asset(
                                      'assets/branding/karryam-logo.png',
                                      width: 42 * 1221 / 371,
                                      excludeFromSemantics: true,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Karryam',
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 30,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -.8,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 44),
                          const Text(
                            'Sign in to Karryam',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 27,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.7,
                            ),
                          ),
                          const SizedBox(height: 28),
                          _SignInMethodSwitch(
                            selected: _identifierType,
                            enabled: !widget.state.isLoading,
                            onChanged: (type) {
                              if (_identifierType != type) _switchMethod();
                            },
                          ),
                          const SizedBox(height: 24),
                          Text(
                            _email ? 'Email address' : 'Phone number',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            key: ValueKey(_identifierType),
                            controller: _active,
                            enabled: !widget.state.isLoading,
                            keyboardType: _email
                                ? TextInputType.emailAddress
                                : TextInputType.phone,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _continue(),
                            autofillHints: _email
                                ? const [AutofillHints.email]
                                : const [AutofillHints.telephoneNumberNational],
                            autocorrect: false,
                            enableSuggestions: false,
                            inputFormatters: _email
                                ? null
                                : [
                                    FilteringTextInputFormatter.allow(
                                      RegExp(r'[0-9+]'),
                                    ),
                                    LengthLimitingTextInputFormatter(15),
                                  ],
                            style: const TextStyle(fontSize: 17),
                            decoration: InputDecoration(
                              hintText: _email
                                  ? 'you@example.com'
                                  : '801 234 5678',
                              prefixIcon: _email
                                  ? null
                                  : Padding(
                                      padding: const EdgeInsets.only(
                                        left: 16,
                                        right: 12,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          SizedBox(
                                            width: 24,
                                            height: 16,
                                            child: Row(
                                              children: const [
                                                Expanded(
                                                  child: ColoredBox(
                                                    color: Color(0xFF008751),
                                                    child: SizedBox.expand(),
                                                  ),
                                                ),
                                                Expanded(
                                                  child: ColoredBox(
                                                    color: Colors.white,
                                                    child: SizedBox.expand(),
                                                  ),
                                                ),
                                                Expanded(
                                                  child: ColoredBox(
                                                    color: Color(0xFF008751),
                                                    child: SizedBox.expand(),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          const Text(
                                            '+234',
                                            style: TextStyle(fontSize: 16),
                                          ),
                                        ],
                                      ),
                                    ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 18,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (!_showInvite)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: widget.state.isLoading
                                    ? null
                                    : () => setState(() => _showInvite = true),
                                child: const Text('Have an invite code?'),
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: TextField(
                                controller: _inviteController,
                                enabled: !widget.state.isLoading,
                                textCapitalization: TextCapitalization.characters,
                                autocorrect: false,
                                enableSuggestions: false,
                                inputFormatters: [
                                  FilteringTextInputFormatter.allow(
                                    RegExp(r'[A-Za-z0-9-]'),
                                  ),
                                  LengthLimitingTextInputFormatter(24),
                                ],
                                decoration: InputDecoration(
                                  labelText: 'Invite code (optional)',
                                  helperText: 'Only applies to new accounts.',
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 16,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                              ),
                            ),
                          if (error != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  error,
                                  style: TextStyle(
                                    fontSize: 14,
                                    height: 1.5,
                                    color: scheme.error,
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(height: 24),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _active,
                            builder: (context, value, child) => SizedBox(
                              height: 56,
                              child: FilledButton(
                                onPressed: _valid && !widget.state.isLoading
                                    ? _continue
                                    : null,
                                style: FilledButton.styleFrom(
                                  backgroundColor: _accent,
                                  foregroundColor: _ink,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: widget.state.isLoading
                                    ? const SizedBox.square(
                                        dimension: 21,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: _ink,
                                        ),
                                      )
                                    : const Text(
                                        'Send verification code',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'We’ll send a code to verify it’s you.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SignInMethodSwitch extends StatelessWidget {
  const _SignInMethodSwitch({
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  final CustomerAuthIdentifierType selected;
  final bool enabled;
  final ValueChanged<CustomerAuthIdentifierType> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? scheme.surfaceContainerHighest : const Color(0xFFEAF0EE),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedAlign(
                duration: duration,
                curve: Curves.easeOutCubic,
                alignment: selected == CustomerAuthIdentifierType.phone
                    ? AlignmentDirectional.centerStart
                    : AlignmentDirectional.centerEnd,
                child: FractionallySizedBox(
                  widthFactor: .5,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF123C38) : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: scheme.primary.withValues(
                          alpha: dark ? .35 : .12,
                        ),
                      ),
                      boxShadow: dark
                          ? null
                          : const [
                              BoxShadow(
                                color: Color(0x10092339),
                                blurRadius: 8,
                                offset: Offset(0, 2),
                              ),
                            ],
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (final type in CustomerAuthIdentifierType.values)
                  Expanded(
                    child: Semantics(
                      selected: selected == type,
                      child: TextButton(
                        onPressed: enabled ? () => onChanged(type) : null,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          foregroundColor: selected == type
                              ? (dark
                                    ? scheme.onSurface
                                    : const Color(0xFF00685F))
                              : scheme.onSurfaceVariant,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          textStyle: const TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: Text(
                          type == CustomerAuthIdentifierType.phone
                              ? 'Phone'
                              : 'Email',
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _normalizedPhone(String phone) {
  final value = phone.replaceAll(RegExp(r'\s+'), '').trim();
  if (value.startsWith('+')) return value;
  if (value.startsWith('0')) return '+234${value.substring(1)}';
  return '+234$value';
}

String? _fieldError(ApiException? error, String field) {
  if (error == null) return null;
  for (final entry in error.fields) {
    if (entry.field == field) return entry.message;
  }
  return null;
}
