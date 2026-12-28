import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../auth/models/provider_auth_models.dart';
import '../../onboarding/data/onboarding_api.dart';
import '../../onboarding/ui/car_photos_fields.dart';

/// Adds or replaces the front, back and side photos of a car. An angle
/// already on file can be kept; any missing angle must be added.
///
/// Pops with the updated car when saved.
class VehiclePhotosScreen extends StatefulWidget {
  const VehiclePhotosScreen({
    super.key,
    required this.vehicle,
    required this.api,
  });

  final ProviderVehicle vehicle;
  final OnboardingApi api;

  @override
  State<VehiclePhotosScreen> createState() => _VehiclePhotosScreenState();
}

class _VehiclePhotosScreenState extends State<VehiclePhotosScreen> {
  CarPhotos _photos = const CarPhotos();
  String _progress = '';
  bool _saving = false;
  String? _error;

  bool get _frontOnFile => widget.vehicle.photoFrontUrl.trim().isNotEmpty;
  bool get _backOnFile => widget.vehicle.photoBackUrl.trim().isNotEmpty;
  bool get _sideOnFile => widget.vehicle.photoSideUrl.trim().isNotEmpty;

  bool get _canSave =>
      !_saving &&
      !_photos.isEmpty &&
      CarPhotosFields.complete(
        _photos,
        frontOnFile: _frontOnFile,
        backOnFile: _backOnFile,
        sideOnFile: _sideOnFile,
      );

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.api.setVehiclePhotos(
        widget.vehicle.id,
        front: _photos.front,
        back: _photos.back,
        side: _photos.side,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (mounted) Navigator.of(context).pop(saved);
    } on ApiException catch (e) {
      final detail = e.fields.isNotEmpty
          ? e.fields.map((f) => f.message).join(' ')
          : e.message;
      if (mounted) setState(() => _error = detail);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The photos could not be saved. Try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _progress = '';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final hasAny = _frontOnFile || _backOnFile || _sideOnFile;
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                28.kp,
                safe.top + 20.kp,
                28.kp,
                24.kp,
              ),
              children: [
                KarryamHeader(
                  hasAny ? 'Update photos' : 'Add photos',
                  subtitle: hasAny
                      ? 'Replace any photo that is out of date.'
                      : 'Add the front, back and side of your car.',
                ),
                SizedBox(height: 18.kp),
                CarPhotosFields(
                  photos: _photos,
                  frontOnFile: _frontOnFile,
                  backOnFile: _backOnFile,
                  sideOnFile: _sideOnFile,
                  onChanged: (p) => setState(() => _photos = p),
                ),
                if (_error != null) ...[
                  SizedBox(height: 14.kp),
                  KarryamNotice(_error!),
                ],
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              28.kp,
              4.kp,
              28.kp,
              safe.bottom + 40.kp,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_progress.isNotEmpty) ...[
                  Text(
                    _progress,
                    style: KarryamType.size(15, color: tokens.textSecondary),
                  ),
                  SizedBox(height: 10.kp),
                ],
                KarryamAction(
                  'Save photos',
                  busy: _saving,
                  onPressed: _canSave ? _save : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
