import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../auth/state/customer_auth_controller.dart';
import 'account_setup_widgets.dart';

class ProfileDetailsScreen extends StatefulWidget {
  const ProfileDetailsScreen({
    super.key,
    required this.controller,
    required this.state,
  });
  final CustomerAuthController controller;
  final CustomerAuthState state;
  @override
  State<ProfileDetailsScreen> createState() => _ProfileDetailsScreenState();
}

class _ProfileDetailsScreenState extends State<ProfileDetailsScreen> {
  late final TextEditingController _first;
  late final TextEditingController _last;
  @override
  void initState() {
    super.initState();
    _first = TextEditingController(text: widget.state.profileFirstName);
    _last = TextEditingController(text: widget.state.profileLastName);
  }

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    super.dispose();
  }

  void _continue() {
    if (_first.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    widget.controller.completeProfileDetails(
      firstName: _first.text,
      lastName: _last.text,
      email: widget.state.email,
    );
  }

  @override
  Widget build(BuildContext context) => AccountSetupScaffold(
    stage: 1,
    title: 'What should we call you?',
    description:
        'Add your name so drivers and delivery partners know who to look for.',
    action: ValueListenableBuilder<TextEditingValue>(
      valueListenable: _first,
      builder: (context, value, child) => SetupAction(
        label: 'Continue',
        onPressed: value.text.trim().isEmpty ? null : _continue,
      ),
    ),
    child: AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _first,
            decoration: setupField(context, 'First name', hint: 'Ada'),
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.givenName],
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _last,
            decoration: setupField(
              context,
              'Last name (optional)',
              hint: 'Okafor',
            ),
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _continue(),
            autofillHints: const [AutofillHints.familyName],
          ),
          const SizedBox(height: 28),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              color: customerColor(context, const Color(0xFFEAF0EC), role: CustomerColorRole.surface),
              borderRadius: BorderRadius.circular(20),
            ),
            child: SetupSummary(
              label: widget.state.email.isNotEmpty
                  ? 'Verified email'
                  : 'Verified phone number',
              value: widget.state.email.isNotEmpty
                  ? widget.state.email
                  : widget.state.phone,
            ),
          ),
          SetupError(setupErrorMessage(widget.state.error)),
        ],
      ),
    ),
  );
}
