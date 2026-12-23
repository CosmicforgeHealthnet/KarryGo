import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../data/onboarding_api.dart';
import 'onboarding_screen.dart' show kCarColours;
import 'car_photos_fields.dart';

/// Registers another car. Pops `true` when added.
class AddVehicleScreen extends StatefulWidget {
  const AddVehicleScreen({super.key, required this.api});
  final OnboardingApi api;

  @override
  State<AddVehicleScreen> createState() => _AddVehicleScreenState();
}

class _AddVehicleScreenState extends State<AddVehicleScreen> {
  List<VehicleClassOption> _classes = const [];
  VehicleClassOption? _class;
  final _plate = TextEditingController();
  final _make = TextEditingController();
  final _model = TextEditingController();
  final _color = TextEditingController();
  CarPhotos _photos = const CarPhotos();
  String _progress = '';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _plate.addListener(() => setState(() {}));
    _color.addListener(() => setState(() {}));
    widget.api.vehicleClasses().then(
      (c) => mounted ? setState(() => _classes = c) : null,
      onError: (e) => mounted
          ? setState(() => _error = e is ApiException ? e.message : '$e')
          : null,
    );
  }

  @override
  void dispose() {
    for (final c in [_plate, _make, _model, _color]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final car = await widget.api.addVehicle(
        vehicleClass: _class!.value,
        plateNumber: _plate.text.trim().toUpperCase(),
        seats: _class!.maxPassengers,
        make: _make.text.trim(),
        model: _model.text.trim(),
        color: _color.text.trim(),
      );
      // Trying again after a failed upload finds the same car (same
      // plate), so it is never added twice.
      if (!car.hasPhotos) {
        await widget.api.setVehiclePhotos(
          car.id,
          front: _photos.front,
          back: _photos.back,
          side: _photos.side,
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      final detail = e.fields.isNotEmpty
          ? e.fields.map((f) => f.message).join(' ')
          : e.message;
      if (mounted) setState(() => _error = detail);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'The photos could not be uploaded. Tap Add car to try again.',
        );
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

  Future<void> _chooseClass() async {
    final picked = await showKarryamChoice<VehicleClassOption>(
      context,
      title: 'Vehicle class',
      options: _classes,
      label: (c) => '${c.label} · up to ${c.maxPassengers} passengers',
      selected: _class,
    );
    if (picked != null) setState(() => _class = picked);
  }

  Future<void> _chooseColour() async {
    final picked = await showKarryamChoice<String>(
      context,
      title: 'Colour',
      options: kCarColours,
      label: (c) => c,
      selected: _color.text,
    );
    if (picked != null) _color.text = picked;
  }

  Widget _picker(String label, String value, String hint, VoidCallback onTap) {
    final tokens = KarryamDesignTokens.of(context);
    return Semantics(
      button: true,
      label: '$label, ${value.isEmpty ? 'not chosen' : value}',
      child: ExcludeSemantics(
        child: KarryamFieldBox(
          label: label,
          chevron: true,
          onTap: onTap,
          child: Text(
            value.isEmpty ? hint : value,
            style: KarryamType.size(
              21,
              weight: FontWeight.w500,
              color: value.isEmpty
                  ? tokens.textSecondary.withValues(alpha: .6)
                  : tokens.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final gap = SizedBox(height: 10.kp);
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
                const KarryamHeader(
                  'Add a car',
                  arrow: true,
                  center: true,
                  subtitle: 'New cars are reviewed before use.',
                ),
                SizedBox(height: 10.kp),
                SizedBox(
                  height: 170.kp,
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) => RadialGradient(
                      radius: .6,
                      colors: const [Color(0xFF000000), Color(0x00000000)],
                      stops: const [.7, 1],
                      transform: _StretchX(
                        bounds.width / bounds.height * 62 / 60,
                      ),
                    ).createShader(bounds),
                    child: Image.asset(
                      'assets/vehicles/honda.png',
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
                SizedBox(height: 6.kp),
                _picker(
                  'Vehicle class',
                  _class?.label ?? '',
                  _classes.isEmpty ? 'Loading…' : 'Choose',
                  _classes.isEmpty ? () {} : _chooseClass,
                ),
                gap,
                KarryamTextInput(
                  controller: _plate,
                  label: 'Plate number',
                  hint: 'LND 123 AB',
                  textCapitalization: TextCapitalization.characters,
                ),
                gap,
                KarryamTextInput(
                  controller: _make,
                  label: 'Make (optional)',
                  hint: 'Toyota',
                  textCapitalization: TextCapitalization.words,
                ),
                gap,
                KarryamTextInput(
                  controller: _model,
                  label: 'Model (optional)',
                  hint: 'Corolla',
                  textCapitalization: TextCapitalization.words,
                ),
                gap,
                _picker(
                  'Colour (optional)',
                  _color.text,
                  'Choose',
                  _chooseColour,
                ),
                gap,
                SizedBox(height: 18.kp),
                CarPhotosFields(
                  photos: _photos,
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
                    style: KarryamType.size(
                      15,
                      color: KarryamDesignTokens.of(context).textSecondary,
                    ),
                  ),
                  SizedBox(height: 10.kp),
                ],
                KarryamAction(
                  'Add car',
                  busy: _saving,
                  onPressed:
                      _class == null ||
                          _plate.text.trim().isEmpty ||
                          !CarPhotosFields.complete(_photos) ||
                          _saving
                      ? null
                      : _save,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Widens a radial gradient into an ellipse that follows its box.
class _StretchX extends GradientTransform {
  const _StretchX(this.factor);
  final double factor;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    final c = bounds.center;
    return Matrix4.identity()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..scaleByDouble(factor, 1, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
  }
}
