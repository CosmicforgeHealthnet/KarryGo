import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/driver_account_controller.dart';
import 'shell_theme.dart';

/// One sign-in for every service: a phone number (or email) and a code.
class DriverSignInScreen extends StatefulWidget {
  const DriverSignInScreen({super.key, required this.account});

  final DriverAccountController account;

  @override
  State<DriverSignInScreen> createState() => _DriverSignInScreenState();
}

class _DriverSignInScreenState extends State<DriverSignInScreen> {
  final _field = TextEditingController();

  @override
  void initState() {
    super.initState();
    _field.text = widget.account.identifier;
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() => widget.account.start(_field.text);

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final email = account.useEmail;
    return Scaffold(
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BrandHeader(tagline: 'Taxi, bike delivery and haulage.\nOne account for all of them.'),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Sign in',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: ShellColors.text),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    email
                        ? 'Enter the email address on your driver account. We will send you a code.'
                        : 'Enter the phone number you drive with. We will text you a code.',
                    style: const TextStyle(fontSize: 14, color: ShellColors.muted, height: 1.4),
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    key: const Key('sign-in-field'),
                    controller: _field,
                    enabled: !account.busy,
                    keyboardType: email ? TextInputType.emailAddress : TextInputType.phone,
                    autofillHints: [email ? AutofillHints.email : AutofillHints.telephoneNumber],
                    inputFormatters: email
                        ? null
                        : [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      hintText: email ? 'you@example.com' : '0801 234 5678',
                      prefixIcon: Icon(email ? Icons.mail_outline_rounded : Icons.phone_iphone_rounded),
                    ),
                  ),
                  if (account.error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      account.error!,
                      key: const Key('sign-in-error'),
                      style: const TextStyle(color: ShellColors.danger, fontSize: 13.5),
                    ),
                  ],
                  const SizedBox(height: 22),
                  FilledButton(
                    key: const Key('sign-in-submit'),
                    onPressed: account.busy ? null : _submit,
                    child: account.busy
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                          )
                        : const Text('Send code'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: account.busy
                        ? null
                        : () {
                            _field.clear();
                            account.setUseEmail(!email);
                          },
                    child: Text(email ? 'Use my phone number instead' : 'Use my email instead'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
