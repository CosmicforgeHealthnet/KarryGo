import '../../../shared/design/customer_colors.dart';
import 'profile_design.dart';
import '../../mock/customer_mock_scope.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import '../../auth/data/customer_auth_api.dart';
import '../../auth/models/customer_auth_models.dart';

class EmergencyContactScreen extends StatefulWidget {
  const EmergencyContactScreen({
    super.key,
    required this.session,
    required this.api,
  });

  final CustomerSession session;
  final CustomerAuthApi api;

  @override
  State<EmergencyContactScreen> createState() => _EmergencyContactScreenState();
}

class _EmergencyContactScreenState extends State<EmergencyContactScreen> {
  List<EmergencyContact> _contacts = [];
  bool _loading = true;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final contacts = await widget.api.getEmergencyContacts(
        accessToken: widget.session.accessToken,
      );
      if (!mounted) return;
      setState(() {
        _contacts = contacts;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _delete(EmergencyContact contact) async {
    final confirmed = await showJourneyConfirm(
      context,
      title: 'Remove contact?',
      message: '${contact.name} will be removed from your emergency contacts.',
      action: 'Remove contact',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;

    try {
      await widget.api.deleteEmergencyContact(
        accessToken: widget.session.accessToken,
        id: contact.id,
      );
      if (!mounted) return;
      setState(() => _contacts.removeWhere((c) => c.id == contact.id));
      await showJourneyResponse(
        context,
        title: 'Emergency contact removed',
        message: 'This entry has been removed from your account.',
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      await showJourneyResponse(
        context,
        title: 'Could not remove entry',
        message: e.message,
        error: true,
      );
    }
  }

  Future<void> _openForm() async {
    final added = await Navigator.of(context).push<EmergencyContact>(
      ProfileRoute(
        builder: (_) => _EmergencyContactFormScreen(
          session: widget.session,
          api: widget.api,
        ),
      ),
    );
    if (added != null && mounted) {
      setState(() => _contacts.add(added));
      showJourneyToast(context, 'Emergency contact added.');
    }
  }

  @override
  Widget build(BuildContext context) => JourneyPage(
    title: 'Emergency contacts',
    subtitle: 'Add someone you trust who can be contacted in an emergency.',
    action: 'Add contact',
    onAction: _openForm,
    children: [
      if (_loading)
        Padding(
          padding: EdgeInsets.all(48),
          child: Center(
            child: CircularProgressIndicator(
              color: customerColor(
                context,
                journeyTeal,
                role: CustomerColorRole.surface,
              ),
            ),
          ),
        )
      else if (_error != null) ...[
        JourneyNotice(
          _error!.message,
          title: 'Contacts could not be loaded',
          tone: JourneyTone.error,
        ),
        JourneyButton(label: 'Try again', onPressed: _load),
      ] else if (_contacts.isEmpty)
        ProfileEmptyState(
          title: 'Someone you can count on',
          message:
              'Save a family member or friend so their contact details are easy to find.',
          action: 'Add a trusted contact',
          onAction: _openForm,
        )
      else
        for (final contact in _contacts)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: JourneyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: customerColor(
                            context,
                            const Color(0xFFEDF4EF),
                            role: CustomerColorRole.surface,
                          ),
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: const CustomerIcon(
                          CustomerSymbol.person,
                          size: 27,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          contact.name,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: customerColor(
                              context,
                              journeyInk,
                              role: CustomerColorRole.foreground,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    contact.phone,
                    style: customerTextStyle(context, journeyBody),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    contact.relationship,
                    style: TextStyle(
                      fontSize: 14,
                      color: customerColor(
                        context,
                        journeyMuted,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () => _delete(contact),
                    child: Text(
                      'Remove contact',
                      style: TextStyle(
                        color: customerColor(
                          context,
                          Color(0xFFA34B51),
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
    ],
  );
}

class _EmergencyContactFormScreen extends StatefulWidget {
  const _EmergencyContactFormScreen({required this.session, required this.api});
  final CustomerSession session;
  final CustomerAuthApi api;

  @override
  State<_EmergencyContactFormScreen> createState() =>
      _EmergencyContactFormScreenState();
}

class _EmergencyContactFormScreenState
    extends State<_EmergencyContactFormScreen> {
  final _nameCtrl = TextEditingController();
  bool _mockSeeded = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_mockSeeded && CustomerMockScope.maybeOf(context) != null) {
      _mockSeeded = true;
      _nameCtrl.text = 'Tobi Adeyemi';
      _phoneCtrl.text = '08023456789';
      _relationship = _relationships.first;
    }
  }

  final _phoneCtrl = TextEditingController();
  String? _relationship;
  bool _saving = false;
  ApiException? _error;

  static const _relationships = [
    'Mother',
    'Father',
    'Sibling',
    'Spouse',
    'Friend',
    'Other',
  ];

  bool get _canSave =>
      _nameCtrl.text.trim().isNotEmpty &&
      RegExp(
        r'^(?:\+?234|0)?[789][0-9]{9}$',
      ).hasMatch(_phoneCtrl.text.trim().replaceAll(RegExp(r'\s+'), '')) &&
      _relationship != null;

  @override
  void initState() {
    super.initState();
    _nameCtrl.addListener(() => setState(() {}));
    _phoneCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final digits = _phoneCtrl.text.trim().replaceAll(RegExp(r'\D'), '');
      final phone = digits.startsWith('234')
          ? '+$digits'
          : digits.startsWith('0')
          ? '+234${digits.substring(1)}'
          : '+234$digits';

      final contact = await widget.api.addEmergencyContact(
        accessToken: widget.session.accessToken,
        name: _nameCtrl.text.trim(),
        phone: phone,
        relationship: _relationship!,
      );
      if (mounted) Navigator.of(context).pop(contact);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => JourneyPage(
    title: 'Add a trusted contact',
    subtitle:
        'Choose someone who knows you well and can be reached when needed.',
    busy: _saving,
    children: [
      JourneyField(
        label: 'Full name',
        controller: _nameCtrl,
        hint: 'Enter their name',
        readOnly: _saving,
      ),
      JourneyField(
        label: 'Phone number',
        controller: _phoneCtrl,
        hint: '801 234 5678',
        keyboardType: TextInputType.phone,
        prefix: Padding(
          padding: EdgeInsets.all(14),
          child: Text(
            '\u{1F1F3}\u{1F1EC} +234',
            style: TextStyle(
              fontSize: 14,
              color: customerColor(
                context,
                journeyInk,
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
        ),
        readOnly: _saving,
      ),
      Text(
        'Relationship',
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: customerColor(
            context,
            journeyInk,
            role: CustomerColorRole.foreground,
          ),
        ),
      ),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: _relationship,
        isExpanded: true,
        decoration: InputDecoration(
          filled: true,
          fillColor: customerColor(
            context,
            Colors.white,
            role: CustomerColorRole.surface,
          ),
          contentPadding: const EdgeInsets.all(18),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(
              color: customerColor(
                context,
                Color(0xFFDCE5DF),
                role: CustomerColorRole.border,
              ),
            ),
          ),
        ),
        hint: const Text('Choose a relationship'),
        items: _relationships
            .map((r) => DropdownMenuItem(value: r, child: Text(r)))
            .toList(),
        onChanged: _saving
            ? null
            : (value) => setState(() => _relationship = value),
      ),
      const SizedBox(height: 24),
      if (_error != null)
        JourneyNotice(
          _error!.message,
          title: 'Contact not saved',
          tone: JourneyTone.error,
        ),
      JourneyButton(
        label: 'Save contact',
        busy: _saving,
        onPressed: _canSave && !_saving ? _save : null,
      ),
    ],
  );
}
