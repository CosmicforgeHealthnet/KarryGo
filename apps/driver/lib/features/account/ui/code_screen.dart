import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/driver_account_controller.dart';
import 'shell_theme.dart';

/// Entering the sign-in code.
class DriverCodeScreen extends StatefulWidget {
  const DriverCodeScreen({super.key, required this.account});

  final DriverAccountController account;

  @override
  State<DriverCodeScreen> createState() => _DriverCodeScreenState();
}

class _DriverCodeScreenState extends State<DriverCodeScreen> {
  static const _length = 6;
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    if (_code.text.length == _length) widget.account.verify(_code.text);
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: ShellColors.canvas,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: account.busy ? null : account.backToSignIn,
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          children: [
            const Text(
              'Enter your code',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: ShellColors.text),
            ),
            const SizedBox(height: 6),
            Text(
              'We sent a $_length-digit code to ${account.identifier}.',
              style: const TextStyle(fontSize: 14, color: ShellColors.muted, height: 1.4),
            ),
            // A development server returns the code, so it can be read off
            // the screen while testing. Never shown in a release build.
            if (kDebugMode && account.debugOtp != null) ...[
              const SizedBox(height: 16),
              Container(
                key: const Key('debug-otp'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ShellColors.successSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Development code: ${account.debugOtp}',
                  style: const TextStyle(color: ShellColors.success, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 22),
            TextField(
              key: const Key('code-field'),
              controller: _code,
              enabled: !account.busy,
              autofocus: true,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              textAlign: TextAlign.center,
              maxLength: _length,
              style: const TextStyle(fontSize: 26, letterSpacing: 12, fontWeight: FontWeight.w700),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(counterText: '', hintText: '------'),
              onChanged: (value) {
                if (value.length == _length) _submit();
              },
            ),
            if (account.error != null) ...[
              const SizedBox(height: 12),
              Text(
                account.error!,
                key: const Key('code-error'),
                style: const TextStyle(color: ShellColors.danger, fontSize: 13.5),
              ),
            ],
            const SizedBox(height: 22),
            FilledButton(
              key: const Key('code-submit'),
              onPressed: account.busy ? null : _submit,
              child: account.busy
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                    )
                  : const Text('Verify'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: account.busy
                  ? null
                  : () {
                      _code.clear();
                      account.resendCode();
                    },
              child: const Text('Send a new code'),
            ),
          ],
        ),
      ),
    );
  }
}
