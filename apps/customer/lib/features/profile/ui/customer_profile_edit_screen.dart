import '../../../shared/design/customer_colors.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../shared/design/customer_journey.dart';
import 'customer_email_link_screen.dart';
import 'customer_profile_tab.dart';
import '../../auth/data/customer_auth_api.dart';
import '../../auth/models/customer_auth_models.dart';
import '../../media/data/media_upload_service.dart';

class CustomerProfileEditScreen extends StatefulWidget {
  const CustomerProfileEditScreen({
    super.key,
    required this.profile,
    required this.session,
    required this.api,
    required this.mediaUploadService,
    required this.onSaved,
  });

  final CustomerProfile profile;
  final CustomerSession session;
  final CustomerAuthApi api;
  final MediaUploadService mediaUploadService;
  final ValueChanged<CustomerProfile> onSaved;

  @override
  State<CustomerProfileEditScreen> createState() =>
      _CustomerProfileEditScreenState();
}

class _CustomerProfileEditScreenState extends State<CustomerProfileEditScreen> {
  late final TextEditingController _nameCtrl;
  late final String _initialName;
  bool _saving = false;
  bool _uploadingPhoto = false;
  String? _photoUrl;
  late String _email;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    _photoUrl = widget.profile.photoUrl;
    _email = widget.profile.email;
    _initialName =
        '${widget.profile.firstName ?? ''} ${widget.profile.lastName ?? ''}'
            .trim();
    _nameCtrl = TextEditingController(text: _initialName);
    _nameCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  bool get _isDirty => _nameCtrl.text.trim() != _initialName;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final fullName = _nameCtrl.text.trim();
      final spaceIdx = fullName.indexOf(' ');
      final firstName = spaceIdx == -1
          ? fullName
          : fullName.substring(0, spaceIdx);
      final lastName = spaceIdx == -1
          ? ''
          : fullName.substring(spaceIdx + 1).trim();

      final updated = await widget.api.updateProfile(
        accessToken: widget.session.accessToken,
        firstName: firstName,
        lastName: lastName,
      );
      if (!mounted) return;
      widget.onSaved(updated);
      showJourneyToast(context, 'Personal details saved.');
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _saving = false;
      });
    }
  }

  Future<void> _linkEmail() async {
    final updated = await openEmailLinkFlow(
      context,
      api: widget.api,
      accessToken: widget.session.accessToken,
      currentEmail: _email,
    );
    if (updated == null || !mounted) return;
    widget.onSaved(updated);
    setState(() => _email = updated.email);
    showJourneyToast(context, 'Email address verified.');
  }

  Future<void> _changePhoto() async {
    setState(() => _uploadingPhoto = true);
    try {
      final result = await widget.mediaUploadService.pickAndUpload(
        source: ImageSource.gallery,
        purpose: 'profile_photo',
        ownerId: widget.profile.id,
      );
      if (!mounted) return;
      if (result == null) {
        setState(() => _uploadingPhoto = false);
        return;
      }
      await widget.api.saveProfilePhotoUrl(
        accessToken: widget.session.accessToken,
        photoUrl: result.url,
        assetId: result.id,
      );
      if (!mounted) return;
      final updated = await widget.api.getProfile(
        accessToken: widget.session.accessToken,
      );
      if (!mounted) return;
      widget.onSaved(updated);
      showJourneyToast(context, 'Profile photo updated.');
      setState(() {
        _photoUrl = result.url;
        _uploadingPhoto = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingPhoto = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to upload photo. Try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => JourneyPage(
    title: 'Personal details',
    subtitle: 'Keep your name and profile photo up to date.',
    busy: _saving || _uploadingPhoto,
    children: [
      JourneyCard(
        child: Column(
          children: [
            if (_uploadingPhoto)
              Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(
                  color: customerColor(context, journeyTeal, role: CustomerColorRole.surface),
                ),
              )
            else
              CustomerProfileAvatar(photoUrl: _photoUrl),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: _saving || _uploadingPhoto ? null : _changePhoto,
              child: const Text('Change photo'),
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      JourneyField(
        label: 'Full name',
        controller: _nameCtrl,
        hint: 'Enter your full name',
      ),
      const SizedBox(height: 24),
      JourneyCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Sign-in details',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: customerColor(
                  context,
                  journeyInk,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (widget.profile.phone.isNotEmpty) ...[
              Text(
                'Phone number',
                style: customerTextStyle(context, journeyBody),
              ),
              const SizedBox(height: 6),
              SelectableText(
                widget.profile.phone,
                style: TextStyle(
                  fontSize: 16,
                  color: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            Text(
              'Email address',
              style: customerTextStyle(context, journeyBody),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _email.isEmpty
                      ? Text(
                          'Add an email for receipts and card payments.',
                          style: customerTextStyle(
                            context,
                            journeyBody,
                          ).copyWith(fontSize: 14),
                        )
                      : SelectableText(
                          _email,
                          style: TextStyle(
                            fontSize: 16,
                            color: customerColor(
                              context,
                              journeyInk,
                              role: CustomerColorRole.foreground,
                            ),
                          ),
                        ),
                ),
                const SizedBox(width: 12),
                OutlinedButton(
                  key: const Key('profile-email-link'),
                  onPressed: _saving || _uploadingPhoto ? null : _linkEmail,
                  child: Text(_email.isEmpty ? 'Add email' : 'Change'),
                ),
              ],
            ),
          ],
        ),
      ),
      if (_error != null) ...[
        const SizedBox(height: 20),
        JourneyNotice(
          _error!.message,
          title: 'Changes not saved',
          tone: JourneyTone.error,
        ),
      ],
      const SizedBox(height: 28),
      JourneyButton(
        label: 'Save changes',
        busy: _saving,
        onPressed:
            _isDirty &&
                _nameCtrl.text.trim().isNotEmpty &&
                !_saving &&
                !_uploadingPhoto
            ? _save
            : null,
      ),
    ],
  );
}
