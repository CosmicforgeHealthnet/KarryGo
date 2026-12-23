import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';

/// Asks whether to take or choose a photo, then picks one. Null when the
/// driver backs out.
Future<XFile?> pickDocumentPhoto(BuildContext context) async {
  final source = await showKarryamChoice<ImageSource>(
    context,
    title: 'Add a photo',
    options: const [ImageSource.camera, ImageSource.gallery],
    label: (s) =>
        s == ImageSource.camera ? 'Take a photo' : 'Choose from gallery',
    icon: (s) =>
        s == ImageSource.camera ? KarryamIcons.camera : KarryamIcons.image,
  );
  if (source == null) return null;
  // Scaled down so a document photo stays well under the 10 MB limit.
  return ImagePicker().pickImage(
    source: source,
    maxWidth: 1800,
    imageQuality: 80,
  );
}

/// What a document photo row says beneath its title.
String photoStatus(XFile? file, bool alreadyOnFile) => file != null
    ? 'Added'
    : alreadyOnFile
    ? 'On file. Tap to replace'
    : 'Take or upload a photo';

/// One document photo as a field: a tick once chosen or already on file.
class PhotoField extends StatelessWidget {
  const PhotoField({
    super.key,
    required this.label,
    required this.file,
    required this.onPicked,
    this.alreadyOnFile = false,
    this.icon = KarryamIcons.clip,
  });

  final String label;
  final XFile? file;
  final ValueChanged<XFile> onPicked;
  final bool alreadyOnFile;
  final KarryamIconData icon;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final done = file != null || alreadyOnFile;
    return Semantics(
      button: true,
      label: '$label. ${photoStatus(file, alreadyOnFile)}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () async {
          final picked = await pickDocumentPhoto(context);
          if (picked != null) onPicked(picked);
        },
        child: ExcludeSemantics(
          child: Container(
            constraints: BoxConstraints(minHeight: 68.kp),
            padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 14.kp),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(18.kp),
              border: Border.all(color: tokens.border),
            ),
            child: Row(
              children: [
                KarryamIcon(icon, size: 24.kp, color: tokens.textSecondary),
                SizedBox(width: 12.kp),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: KarryamType.size(
                          19,
                          weight: FontWeight.w500,
                          color: tokens.textPrimary,
                        ),
                      ),
                      if (file == null) ...[
                        SizedBox(height: 3.kp),
                        Text(
                          photoStatus(file, alreadyOnFile),
                          style: KarryamType.size(
                            15,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(width: 12.kp),
                done
                    ? const KarryamCheckBadge(size: 30)
                    : KarryamIcon(
                        KarryamIcons.chevr,
                        size: 22.kp,
                        color: tokens.textSecondary,
                      ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
