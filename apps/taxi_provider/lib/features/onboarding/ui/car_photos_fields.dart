import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import 'photo_field.dart';

/// The three photos every car needs, picked but not yet uploaded.
class CarPhotos {
  const CarPhotos({this.front, this.back, this.side});

  final XFile? front;
  final XFile? back;
  final XFile? side;

  bool get isEmpty => front == null && back == null && side == null;

  CarPhotos copyWith({XFile? front, XFile? back, XFile? side}) => CarPhotos(
    front: front ?? this.front,
    back: back ?? this.back,
    side: side ?? this.side,
  );
}

/// Front, back and side photo fields with a short heading. An angle already
/// on file shows as done and can be replaced.
class CarPhotosFields extends StatelessWidget {
  const CarPhotosFields({
    super.key,
    required this.photos,
    required this.onChanged,
    this.frontOnFile = false,
    this.backOnFile = false,
    this.sideOnFile = false,
  });

  final CarPhotos photos;
  final ValueChanged<CarPhotos> onChanged;
  final bool frontOnFile;
  final bool backOnFile;
  final bool sideOnFile;

  /// Every angle is either picked or already on file.
  static bool complete(
    CarPhotos photos, {
    bool frontOnFile = false,
    bool backOnFile = false,
    bool sideOnFile = false,
  }) =>
      (photos.front != null || frontOnFile) &&
      (photos.back != null || backOnFile) &&
      (photos.side != null || sideOnFile);

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Photos of your car',
          style: KarryamType.size(
            18,
            weight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        SizedBox(height: 4.kp),
        Text(
          'Take them in good light so the whole car is in each photo.',
          style: KarryamType.size(15, color: tokens.textSecondary),
        ),
        SizedBox(height: 12.kp),
        PhotoField(
          label: 'Front of the car',
          icon: KarryamIcons.camera,
          file: photos.front,
          alreadyOnFile: frontOnFile,
          onPicked: (f) => onChanged(photos.copyWith(front: f)),
        ),
        SizedBox(height: 10.kp),
        PhotoField(
          label: 'Back of the car',
          icon: KarryamIcons.camera,
          file: photos.back,
          alreadyOnFile: backOnFile,
          onPicked: (f) => onChanged(photos.copyWith(back: f)),
        ),
        SizedBox(height: 10.kp),
        PhotoField(
          label: 'Side of the car',
          icon: KarryamIcons.camera,
          file: photos.side,
          alreadyOnFile: sideOnFile,
          onPicked: (f) => onChanged(photos.copyWith(side: f)),
        ),
      ],
    );
  }
}
