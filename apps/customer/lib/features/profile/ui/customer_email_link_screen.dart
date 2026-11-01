import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../shared/design/customer_colors.dart';
import '../../../shared/design/customer_icons.dart';
import '../../../shared/design/customer_journey.dart';
import '../../auth/data/customer_auth_api.dart';
import '../../auth/models/customer_auth_models.dart';

/// Opens the add / change email flow. Resolves to the updated customer once
/// the email is verified, or null if the customer backs out.
Future<CustomerProfile?> openEmailLinkFlow(
  BuildContext context, {
  required CustomerAuthApi api,
  required String accessToken,
  String currentEmail = '',
}) => Navigator.of(context).push<CustomerProfile>(
  MaterialPageRoute<CustomerProfile>(
    builder: (_) => CustomerEmailLinkScreen(
      api: api,
      accessToken: accessToken,
      currentEmail: currentEmail,
    ),
  ),
);

/// Shown when a card top-up needs an email the customer has not added yet.
/// Resolves to true when the customer chooses to add one.
Future<bool> showAddEmailForCardSheet(
  BuildContext context,
) => showJourneyConfirm(
  context,
  title: 'Add an email to pay by card',
  message:
      'Card and bank payments send your receipt to an email address. Add and '
      'verify one to continue.',
  action: 'Add email',
);

enum _EmailLinkStep { email, code, done }

class CustomerEmailLinkScreen extends StatefulWidget {
  const CustomerEmailLinkScreen({
    super.key,
    required this.api,
    required this.accessToken,
    this.currentEmail = '',
  });

  final CustomerAuthApi api;
  final String accessToken;
  final String currentEmail;

  @override
  State<CustomerEmailLinkScreen> createState() =>
      _CustomerEmailLinkScreenState();
}

class _CustomerEmailLinkScreenState extends State<CustomerEmailLinkScreen> {
  static final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  _EmailLinkStep _step = _EmailLinkStep.email;
  bool _busy = false;
  String? _error;
  String? _challengeId;
  String? _debugOtp;
  String _email = '';
  CustomerProfile? _updated;

  bool get _changing => widget.currentEmail.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _emailCtrl.addListener(() => setState(() {}));
    _codeCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  String get _typedEmail => _emailCtrl.text.trim().toLowerCase();

  bool get _emailValid => _emailPattern.hasMatch(_typedEmail);

  bool get _codeValid => RegExp(r'^\d{6}$').hasMatch(_codeCtrl.text.trim());

  Future<void> _sendCode() async {
    final email = _typedEmail;
    if (email == widget.currentEmail.toLowerCase()) {
      setState(() => _error = 'This is already the email on your account.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.startEmailLink(
        accessToken: widget.accessToken,
        email: email,
      );
      if (!mounted) return;
      setState(() {
        _email = email;
        _challengeId = result.challengeId;
        _debugOtp = result.debugOtp;
        _codeCtrl.clear();
        _step = _EmailLinkStep.code;
        _busy = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _busy = false;
      });
    }
  }

  Future<void> _verify() async {
    final challengeId = _challengeId;
    if (challengeId == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final updated = await widget.api.verifyEmailLink(
        accessToken: widget.accessToken,
        email: _email,
        challengeId: challengeId,
        otp: _codeCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _updated = updated;
        _step = _EmailLinkStep.done;
        _busy = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.fields.isNotEmpty ? e.fields.first.message : e.message;
        _busy = false;
      });
    }
  }

  void _back() {
    if (_step == _EmailLinkStep.code) {
      setState(() {
        _step = _EmailLinkStep.email;
        _error = null;
      });
      return;
    }
    Navigator.of(context).pop(_updated);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _step != _EmailLinkStep.code,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _back();
    },
    child: switch (_step) {
      _EmailLinkStep.email => _emailStep(context),
      _EmailLinkStep.code => _codeStep(context),
      _EmailLinkStep.done => _doneStep(context),
    },
  );

  Widget _errorNotice() => _error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 4),
          child: JourneyNotice(
            _error!,
            title: 'Please check',
            tone: JourneyTone.error,
          ),
        );

  Widget _emailStep(BuildContext context) => JourneyPage(
    title: _changing ? 'Change your email' : 'Add your email',
    subtitle:
        'We will send a 6-digit code to confirm it is yours. Receipts and card '
        'payments use this address.',
    step: 1,
    onBack: _back,
    busy: _busy,
    action: 'Send code',
    onAction: _emailValid ? _sendCode : null,
    children: [
      if (_changing) ...[
        Text(
          'Current email: ${widget.currentEmail}',
          style: customerTextStyle(context, journeyBody),
        ),
        const SizedBox(height: 16),
      ],
      JourneyField(
        label: 'Email address',
        controller: _emailCtrl,
        hint: 'you@example.com',
        keyboardType: TextInputType.emailAddress,
      ),
      _errorNotice(),
    ],
  );

  Widget _codeStep(BuildContext context) => JourneyPage(
    title: 'Enter the code',
    subtitle: 'We sent a 6-digit code to $_email.',
    step: 2,
    onBack: _back,
    busy: _busy,
    action: 'Verify email',
    onAction: _codeValid ? _verify : null,
    children: [
      JourneyField(
        label: 'Verification code',
        controller: _codeCtrl,
        hint: '6-digit code',
        keyboardType: TextInputType.number,
      ),
      if (kDebugMode && _debugOtp != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: JourneyCard(
            child: Column(
              children: [
                Text(
                  'Test code',
                  style: customerTextStyle(
                    context,
                    journeyBody,
                  ).copyWith(fontSize: 12),
                ),
                const SizedBox(height: 6),
                Text(
                  _debugOtp!,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontWeight: FontWeight.w700,
                    letterSpacing: 4,
                    color: customerColor(
                      context,
                      journeyInk,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      _errorNotice(),
      TextButton(
        onPressed: _busy ? null : _sendCode,
        child: const Text('Send a new code'),
      ),
    ],
  );

  Widget _doneStep(BuildContext context) => JourneyPage(
    title: 'Email verified',
    subtitle: '${_updated?.email ?? _email} is now on your account.',
    step: 3,
    onBack: _back,
    action: 'Done',
    onAction: _back,
    children: const [
      SizedBox(height: 12),
      Center(child: CustomerOutcomeArt()),
    ],
  );
}
