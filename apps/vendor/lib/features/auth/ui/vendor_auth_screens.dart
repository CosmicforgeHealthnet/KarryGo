import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/config/nigerian_phone.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../../core/widgets/vendor_widgets.dart';

class VendorSignInScreen extends StatefulWidget {
  const VendorSignInScreen({
    super.key,
    required this.runtime,
    required this.onSettings,
  });
  final VendorRuntime runtime;
  final VoidCallback onSettings;
  @override
  State<VendorSignInScreen> createState() => _VendorSignInScreenState();
}

class _VendorSignInScreenState extends State<VendorSignInScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _phone, _email;
  late bool _useEmail;
  bool _registering = false;
  VendorRuntime get runtime => widget.runtime;
  @override
  void initState() {
    super.initState();
    _useEmail = runtime.useEmail;
    final draft = runtime.registrationDraft;
    _registering = draft != null;
    _phone = TextEditingController(
      text: !runtime.useEmail && runtime.identifier.isNotEmpty
          ? (normalizeNigerianPhone(runtime.identifier)?.substring(4) ??
                runtime.identifier)
          : runtime.mode == VendorDataMode.mock
          ? '8012345678'
          : '',
    );
    _email = TextEditingController(
      text: runtime.useEmail && runtime.identifier.isNotEmpty
          ? runtime.identifier
          : runtime.mode == VendorDataMode.mock
          ? 'owner@example.com'
          : '',
    );
  }

  @override
  void dispose() {
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  void _submit() {
    if (!runtime.canRequest || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    runtime.start(
      _useEmail ? _email.text : normalizeNigerianPhone(_phone.text)!,
      email: _useEmail,
      registration: _registering ? <String, dynamic>{} : null,
    );
  }

  @override
  Widget build(BuildContext context) => VendorScreenFrame(
    onBack: null,
    body: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SignInIntro(registering: _registering),
            const SizedBox(height: 12),
            Text(
              _registering
                  ? 'Enter your phone number or email. We’ll send you a code.'
                  : 'Use the phone number or email you signed up with.',
              style: TextStyle(
                fontSize: 15,
                height: 1.45,
                color: KarryamColors.gray.forInk(context),
              ),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F3F4).forSurface(context),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _MethodTab(
                      label: 'Phone number',
                      selected: !_useEmail,
                      onTap: runtime.busy
                          ? null
                          : () => setState(() => _useEmail = false),
                    ),
                  ),
                  Expanded(
                    child: _MethodTab(
                      label: 'Email address',
                      selected: _useEmail,
                      onTap: runtime.busy
                          ? null
                          : () => setState(() => _useEmail = true),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            TextFormField(
              key: ValueKey(_useEmail),
              controller: _useEmail ? _email : _phone,
              enabled: !runtime.busy,
              keyboardType: _useEmail
                  ? TextInputType.emailAddress
                  : TextInputType.phone,
              textInputAction: TextInputAction.done,
              autofillHints: [
                _useEmail ? AutofillHints.email : AutofillHints.telephoneNumber,
              ],
              autocorrect: false,
              decoration: InputDecoration(
                hintText: _useEmail ? 'you@yourbusiness.com' : '801 234 5678',
                prefixIcon: _useEmail
                    ? null
                    : const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '\u{1F1F3}\u{1F1EC}',
                              style: TextStyle(fontSize: 22),
                            ),
                            SizedBox(width: 8),
                            Text(
                              '+234',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            SizedBox(width: 8),
                          ],
                        ),
                      ),
              ),
              validator: (value) {
                final contact = value?.trim() ?? '';
                if (_useEmail) {
                  return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(contact)
                      ? null
                      : 'Enter a valid email address.';
                }
                return normalizeNigerianPhone(contact) != null
                    ? null
                    : 'Enter a valid Nigerian phone number.';
              },
              onFieldSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 10),
            Text(
              _useEmail
                  ? 'We’ll send a code to this email.'
                  : 'With or without the first zero.',
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: KarryamColors.gray.forInk(context),
              ),
            ),
            if (runtime.error != null) ...[
              const SizedBox(height: 20),
              InlineNotice(
                message: runtime.error!,
                error: true,
                onRetry: runtime.canRetry ? runtime.retry : null,
              ),
            ],
          ],
        ),
      ),
    ),
    footer: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PrimaryAction(
          key: const Key('send-code'),
          label: runtime.retrySeconds > 0
              ? 'Try again in ${runtime.retrySeconds}s'
              : runtime.busy
              ? 'Sending code…'
              : _registering
              ? 'Continue'
              : 'Send code',
          busy: runtime.busy,
          onPressed: runtime.canRequest ? _submit : null,
        ),
        const SizedBox(height: 14),
        TextButton(
          onPressed: runtime.busy
              ? null
              : () => setState(() {
                  _registering = !_registering;
                  runtime.error = null;
                }),
          child: Text(
            _registering
                ? 'Already have an account? Sign in'
                : 'New to Karryam? Create account',
          ),
        ),
      ],
    ),
  );
}

class _MethodTab extends StatelessWidget {
  const _MethodTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: Material(
      color: (selected ? Colors.white : Colors.transparent).forSurface(context),
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: (selected ? KarryamColors.tealInk : KarryamColors.gray)
                  .forInk(context),
            ),
          ),
        ),
      ),
    ),
  );
}

class VendorCodeScreen extends StatefulWidget {
  const VendorCodeScreen({
    super.key,
    required this.runtime,
    required this.onSettings,
  });
  final VendorRuntime runtime;
  final VoidCallback onSettings;
  @override
  State<VendorCodeScreen> createState() => _VendorCodeScreenState();
}

class _VendorCodeScreenState extends State<VendorCodeScreen> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  String? _challenge;
  String? _lastTestCode;
  bool _autoSent = false;
  String? get _testCode => widget.runtime.testVerificationCode;

  VendorRuntime get runtime => widget.runtime;
  @override
  void initState() {
    super.initState();
    _challenge = runtime.auth.challenge?.challengeId;
    _lastTestCode = _testCode;
    _code.text = _testCode ?? '';
    _code.addListener(_update);
    _focus.addListener(_update);
  }

  void _update() {
    if (!mounted) return;
    setState(() {});
    // Check the code as soon as all six digits are in, once per code. A
    // filled-in test code still waits for a tap.
    if (_code.text.length < 6) {
      _autoSent = false;
    } else if (!_autoSent && _testCode == null && !runtime.busy) {
      _autoSent = true;
      unawaited(_submit());
    }
  }

  @override
  void didUpdateWidget(covariant VendorCodeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final challenge = runtime.auth.challenge?.challengeId;
    final testCode = _testCode;
    if (_challenge != challenge || _lastTestCode != testCode) {
      _challenge = challenge;
      _lastTestCode = testCode;
      _code.text = testCode ?? '';
    }
  }

  @override
  void dispose() {
    _code.removeListener(_update);
    _focus.removeListener(_update);
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_code.text.length != 6 || !runtime.canRequest || runtime.codeExpired) {
      return;
    }
    FocusScope.of(context).unfocus();
    await runtime.verify(_code.text);
    if (runtime.page == VendorPage.signedIn) {
      TextInput.finishAutofillContext(shouldSave: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final expired = runtime.codeExpired;
    final seconds = runtime.remainingSeconds;
    final timer =
        '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    return VendorScreenFrame(
      onBack: runtime.busy ? null : runtime.editContact,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AccessArtwork(
                expired
                    ? Icons.schedule_rounded
                    : runtime.useEmail
                    ? Icons.mail_outline_rounded
                    : Icons.lock_outline_rounded,
              ),
              const SizedBox(height: 24),
              Text(
                expired ? 'Code expired' : 'Enter your code',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.5,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 8),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: expired
                          ? 'Request a new code for '
                          : 'We sent a 6-digit code to ',
                    ),
                    TextSpan(
                      text: runtime.maskedIdentifier,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: KarryamColors.navy.forInk(context),
                      ),
                    ),
                  ],
                ),
                style: TextStyle(
                  fontSize: 15,
                  height: 1.45,
                  color: KarryamColors.gray.forInk(context),
                ),
              ),
              const SizedBox(height: 28),
              SizedBox(
                height: 58,
                child: Stack(
                  children: [
                    ExcludeSemantics(
                      child: Row(
                        children: List.generate(
                          6,
                          (i) => Expanded(
                            child: Container(
                              margin: EdgeInsets.only(right: i == 5 ? 0 : 8),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color:
                                    (_focus.hasFocus && i == _code.text.length
                                            ? KarryamColors.mint
                                            : Colors.white)
                                        .forSurface(context),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color:
                                      (_focus.hasFocus && i == _code.text.length
                                              ? KarryamColors.tealInk
                                              : KarryamColors.border)
                                          .forOutline(context),
                                  width:
                                      _focus.hasFocus && i == _code.text.length
                                      ? 2
                                      : 1,
                                ),
                              ),
                              child: Text(
                                i < _code.text.length ? _code.text[i] : '',
                                style: const TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: TextField(
                        key: const Key('otp-input'),
                        controller: _code,
                        focusNode: _focus,
                        enabled: !runtime.busy && !expired,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.done,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        style: TextStyle(
                          color: Colors.transparent.forInk(context),
                          fontSize: 24,
                        ),
                        cursorColor: Colors.transparent.forInk(context),
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: '6-digit verification code',
                          floatingLabelBehavior: FloatingLabelBehavior.never,
                          labelStyle: TextStyle(
                            color: Colors.transparent.forInk(context),
                          ),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                        ),
                        onSubmitted: (_) => _submit(),
                      ),
                    ),
                  ],
                ),
              ),
              if (runtime.error != null) ...[
                const SizedBox(height: 16),
                InlineNotice(
                  message: runtime.error!,
                  error: true,
                  onRetry: runtime.canRetry ? runtime.retry : null,
                ),
              ],
              if (!expired) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Code expires in $timer',
                        style: TextStyle(
                          fontSize: 13,
                          color: KarryamColors.gray.forInk(context),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: runtime.canRequest ? runtime.resend : null,
                      child: Text(
                        runtime.retrySeconds > 0
                            ? 'Try again in ${runtime.retrySeconds}s'
                            : 'Resend code',
                      ),
                    ),
                  ],
                ),
              ],
              if (_testCode != null && !expired)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: InlineNotice(
                    message:
                        'Test code: $_testCode. Filled in for staging testing.',
                  ),
                ),
            ],
          ),
        ),
      ),
      footer: PrimaryAction(
        key: const Key('verify-code'),
        label: runtime.busy
            ? 'Checking…'
            : expired
            ? 'Send a new code'
            : 'Verify and continue',
        busy: runtime.busy,
        onPressed: runtime.canRequest && (expired || _code.text.length == 6)
            ? expired
                  ? runtime.resend
                  : _submit
            : null,
      ),
    );
  }
}

class VendorChoiceScreen extends StatelessWidget {
  const VendorChoiceScreen({
    super.key,
    required this.runtime,
    required this.onSettings,
  });
  final VendorRuntime runtime;
  final VoidCallback onSettings;
  @override
  Widget build(BuildContext context) => VendorScreenFrame(
    onBack: runtime.busy ? null : runtime.editContact,
    body: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AccessArtwork(Icons.shopping_bag_outlined),
          const SizedBox(height: 24),
          const Text(
            'Choose a business',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: -.5,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'You work with more than one business. Pick the one to open.',
            style: TextStyle(
              fontSize: 15,
              height: 1.45,
              color: KarryamColors.gray.forInk(context),
            ),
          ),
          const SizedBox(height: 28),
          for (final (index, id) in runtime.auth.availableVendorIds.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Semantics(
                selected: runtime.selectedVendorId == id,
                button: true,
                child: Material(
                  color:
                      (runtime.selectedVendorId == id
                              ? KarryamColors.mint
                              : Colors.white)
                          .forSurface(context),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(17),
                    side: BorderSide(
                      color:
                          (runtime.selectedVendorId == id
                                  ? KarryamColors.tealInk
                                  : KarryamColors.border)
                              .forOutline(context),
                      width: runtime.selectedVendorId == id ? 2 : 1,
                    ),
                  ),
                  child: InkWell(
                    onTap: runtime.busy ? null : () => runtime.selectVendor(id),
                    borderRadius: BorderRadius.circular(17),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          const FeatureBadge(
                            Icons.shopping_bag_outlined,
                            size: 44,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  runtime.auth.vendorNames[id] ??
                                      'Business ${index + 1}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            runtime.selectedVendorId == id
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            size: 20,
                            color:
                                (runtime.selectedVendorId == id
                                        ? KarryamColors.tealInk
                                        : KarryamColors.gray)
                                    .forInk(context),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (runtime.error != null) ...[
            const SizedBox(height: 16),
            InlineNotice(
              message: runtime.error!,
              error: true,
              onRetry: runtime.canRetry ? runtime.retry : null,
            ),
          ],
        ],
      ),
    ),
    footer: PrimaryAction(
      label: runtime.busy ? 'Signing you in…' : 'Continue',
      busy: runtime.busy,
      onPressed:
          runtime.canRequest &&
              runtime.selectedVendorId != null &&
              !runtime.codeExpired
          ? runtime.chooseVendor
          : null,
    ),
  );
}

class VendorSessionScreen extends StatelessWidget {
  const VendorSessionScreen({
    super.key,
    required this.runtime,
    required this.onSettings,
    this.denied = false,
  });
  final VendorRuntime runtime;
  final VoidCallback onSettings;
  final bool denied;
  @override
  Widget build(BuildContext context) => VendorScreenFrame(
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            Container(
              width: 156,
              height: 156,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color:
                      (denied
                              ? KarryamColors.error.withValues(alpha: .22)
                              : const Color(0xFFCCF3F3))
                          .forOutline(context),
                ),
              ),
              alignment: Alignment.center,
              child: AccessArtwork(
                denied
                    ? runtime.suspended
                          ? Icons.lock_outline_rounded
                          : Icons.person_outline_rounded
                    : Icons.check_rounded,
                size: 106,
                color: (denied ? KarryamColors.error : KarryamColors.teal)
                    .forInk(context),
              ),
            ),
            const SizedBox(height: 32),
            Text(
              denied
                  ? runtime.suspended
                        ? 'Your access is paused'
                        : runtime.noBusinessAccess
                        ? 'No business found'
                        : 'You can’t sign in here'
                  : 'Welcome back',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -.5,
                height: 1.15,
              ),
            ),
            if (denied) ...[
              const SizedBox(height: 12),
              Text(
                runtime.noBusinessAccess
                    ? '${runtime.maskedIdentifier} isn’t linked to a business yet. '
                          'Create your business, or sign in with the number or '
                          'email you signed up with.'
                    : runtime.error ??
                          'Ask your business owner to check your access.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.45,
                  color: KarryamColors.gray.forInk(context),
                ),
              ),
            ],
            if (!denied && runtime.mode == VendorDataMode.mock)
              const Padding(
                padding: EdgeInsets.only(top: 24),
                child: InlineNotice(
                  message: 'Mock session · No server request was made.',
                ),
              ),
          ],
        ),
      ),
    ),
    footer: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (denied && runtime.noBusinessAccess) ...[
          PrimaryAction(
            label: 'Create your business',
            onPressed: runtime.busy ? null : runtime.createAccount,
          ),
          TextButton(
            onPressed: runtime.busy ? null : runtime.editContact,
            child: const Text('Use a different number or email'),
          ),
        ] else if (denied)
          PrimaryAction(
            label: 'Use another account',
            onPressed: runtime.editContact,
          )
        else
          TextButton(
            onPressed: runtime.busy ? null : runtime.signOut,
            child: const Text('Sign out'),
          ),
      ],
    ),
  );
}

class VendorConnectionScreen extends StatelessWidget {
  const VendorConnectionScreen({
    super.key,
    required this.runtime,
    required this.onSettings,
  });
  final VendorRuntime runtime;
  final VoidCallback onSettings;
  @override
  Widget build(BuildContext context) => VendorScreenFrame(
    onBack: runtime.busy ? null : runtime.editContact,
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            const AccessArtwork(Icons.wifi_off_rounded, size: 108),
            const SizedBox(height: 30),
            Text(
              'Let’s reconnect.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineLarge,
            ),
            const SizedBox(height: 16),
            Text(
              runtime.error ??
                  'We couldn’t complete your request. Check your connection and try again.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    ),
    footer: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PrimaryAction(
          label: 'Try again',
          busy: runtime.busy,
          onPressed: runtime.canRetry ? runtime.retry : null,
        ),
        const SizedBox(height: 14),
        const Text(
          'Your details are kept while you retry.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12),
        ),
      ],
    ),
  );
}

class _SignInIntro extends StatelessWidget {
  const _SignInIntro({this.registering = false});
  final bool registering;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 132,
    child: Stack(
      children: [
        Positioned(
          right: 0,
          top: 0,
          child: Container(
            width: 80,
            height: 116,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: Colors.white.forSurface(context),
              borderRadius: BorderRadius.circular(60),
              boxShadow: [
                BoxShadow(
                  color: (KarryamColors.navy.withValues(
                    alpha: .07,
                  )).forInk(context),
                  blurRadius: 24,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(60),
              child: Image.asset(
                'assets/onboarding/vendor-welcome.png',
                fit: BoxFit.cover,
                alignment: const Alignment(0, -.6),
                excludeFromSemantics: true,
              ),
            ),
          ),
        ),
        Positioned(
          right: 0,
          top: 94,
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: KarryamColors.teal.forSurface(context),
              shape: BoxShape.circle,
              border: Border.all(
                color: KarryamColors.canvas.forOutline(context),
                width: 4,
              ),
            ),
            child: const Icon(Icons.storefront_outlined, size: 19),
          ),
        ),
        Positioned(
          left: 0,
          top: 10,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: registering ? 'Create your\n' : 'Sign in to\n',
                    ),
                    TextSpan(
                      text: registering ? 'Karryam account' : 'Karryam',
                      style: TextStyle(
                        color: KarryamColors.tealInk.forInk(context),
                      ),
                    ),
                  ],
                ),
                style: Theme.of(context).textTheme.headlineLarge!.copyWith(
                  fontSize: 28,
                  letterSpacing: -.5,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
