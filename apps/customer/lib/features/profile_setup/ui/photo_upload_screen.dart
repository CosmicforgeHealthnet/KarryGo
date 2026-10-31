import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../auth/state/customer_auth_controller.dart';
import 'account_setup_widgets.dart';

class PhotoUploadScreen extends StatelessWidget {
  const PhotoUploadScreen({
    super.key,
    required this.controller,
    required this.state,
  });
  final CustomerAuthController controller;
  final CustomerAuthState state;

  Future<void> _choose(BuildContext context) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      backgroundColor: customerColor(
        context,
        setupPaper,
        role: CustomerColorRole.surface,
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Add your photo',
                style: TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w700,
                  color: customerColor(
                    context,
                    setupInk,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.photo_camera_outlined,
                  color: customerColor(
                    context,
                    setupInk,
                    role: CustomerColorRole.foreground,
                  ),
                ),
                title: const Text('Take a photo'),
                onTap: () => Navigator.pop(context, ImageSource.camera),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.photo_library_outlined,
                  color: customerColor(
                    context,
                    setupInk,
                    role: CustomerColorRole.foreground,
                  ),
                ),
                title: const Text('Choose from photos'),
                onTap: () => Navigator.pop(context, ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
    if (source != null) await controller.uploadProfilePhoto(source);
  }

  String get _initials => [state.profileFirstName, state.profileLastName]
      .where((part) => part.trim().isNotEmpty)
      .map((part) => String.fromCharCode(part.trim().runes.first).toUpperCase())
      .join();

  Widget _placeholder(BuildContext context, {bool failed = false}) =>
      ColoredBox(
        color: customerColor(context, const Color(0xFFE6EEE8), role: CustomerColorRole.surface),
        child: Center(
          child: Text(
            failed ? 'Photo unavailable' : _initials,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Inter',
              color: customerColor(
                context,
                setupInk,
                role: CustomerColorRole.foreground,
              ),
              fontSize: failed ? 13 : 58,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );

  Widget _photo(BuildContext context) {
    final url = state.profilePhotoUrl;
    if (url == null) return _placeholder(context);
    if (controller.isMock) return Image.asset(url, fit: BoxFit.cover);
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stack) =>
          _placeholder(context, failed: true),
      loadingBuilder: (context, child, progress) => progress == null
          ? child
          : const Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: setupTeal,
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) => AccountSetupScaffold(
    stage: 2,
    title: 'A face to your name.',
    description:
        'A photo makes it easier to recognise you at pickup. You can add one later.',
    onBack: controller.goToProfileDetails,
    busy: state.isLoading,
    action: SetupAction(
      label: state.hasProfilePhoto ? 'Continue' : 'Skip for now',
      onPressed: state.isLoading ? null : controller.completePhotoUpload,
    ),
    child: Column(
      children: [
        const SizedBox(height: 12),
        Center(
          child: SizedBox(
            width: 220,
            height: 240,
            child: Stack(
              children: [
                Positioned(
                  right: 0,
                  top: 0,
                  width: 84,
                  height: 84,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: customerColor(context, const Color(0xFFDAD3EF), role: CustomerColorRole.surface),
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  bottom: 0,
                  width: 84,
                  height: 84,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: customerColor(context, const Color(0xFFC8EAE0), role: CustomerColorRole.surface),
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                ),
                Positioned.fill(
                  left: 10,
                  top: 10,
                  right: 10,
                  bottom: 10,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(38),
                    child: _photo(context),
                  ),
                ),
                if (state.isLoading)
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: customerColor(context, setupPaper.withValues(alpha: .85), role: CustomerColorRole.surface),
                        borderRadius: BorderRadius.circular(38),
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(
                              strokeWidth: 2,
                              color: customerColor(context, setupTeal, role: CustomerColorRole.surface),
                            ),
                            SizedBox(height: 14),
                            Text(
                              'Uploading photo...',
                              style: TextStyle(
                                color: customerColor(
                                  context,
                                  setupInk,
                                  role: CustomerColorRole.foreground,
                                ),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        OutlinedButton(
          onPressed: state.isLoading ? null : () => _choose(context),
          style: OutlinedButton.styleFrom(
            foregroundColor: customerColor(
              context,
              setupInk,
              role: CustomerColorRole.foreground,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 15),
            side: BorderSide(
              color: customerColor(
                context,
                Color(0xFFB6C8C0),
                role: CustomerColorRole.border,
              ),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          child: Text(
            state.hasProfilePhoto ? 'Change photo' : 'Add photo',
            style: const TextStyle(
              fontFamily: 'Inter',
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (state.hasProfilePhoto)
          TextButton(
            onPressed: state.isLoading ? null : controller.removeProfilePhoto,
            child: Text(
              'Remove photo',
              style: TextStyle(
                fontFamily: 'Inter',
                color: Theme.of(context).brightness == Brightness.dark
                    ? Theme.of(context).colorScheme.error
                    : const Color(0xFFA34B51),
              ),
            ),
          ),
        SetupError(setupErrorMessage(state.error)),
        if (controller.isMock)
          Padding(
            padding: EdgeInsets.only(top: 16),
            child: Text(
              'Mock uses a sample photo.',
              style: TextStyle(
                color: customerColor(
                  context,
                  Color(0xFF73858D),
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 12,
              ),
            ),
          ),
      ],
    ),
  );
}
