import 'dart:io';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/taxi_side_art.dart';
import '../../auth/models/provider_auth_models.dart';
import '../../auth/state/provider_auth_controller.dart';
import '../data/onboarding_api.dart';
import 'car_photos_fields.dart';
import 'photo_field.dart';

/// New-driver setup: about you, licence and ID, your car, safety contacts and
/// a profile photo. Everything is saved together at the end, because the
/// first profile save is what marks the account as set up.
///
/// With [editing] it updates an existing account's details and documents
/// (no vehicle step) and pops when saved.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.api,
    required this.auth,
    this.editing = false,
  });

  final OnboardingApi api;
  final ProviderAuthController auth;
  final bool editing;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late final TaxiProvider? _p = widget.auth.state.provider;
  int _step = 0;
  bool _saving = false;
  String? _error;
  String _progress = '';

  // About you
  late final _first = TextEditingController(text: _p?.firstName);
  late final _last = TextEditingController(text: _p?.lastName);
  late final _email = TextEditingController(text: _p?.email);
  late final _phone = TextEditingController(text: _p?.phone);
  late final _state = TextEditingController(text: _p?.locationState);
  late final _city = TextEditingController(text: _p?.locationCity);
  // Licence and ID
  late final _licence = TextEditingController(text: _p?.driverLicenseNumber);
  late final _expiry = TextEditingController(text: _p?.licenseExpiryDate);
  XFile? _licencePhoto, _idPhoto, _regPhoto, _profilePhoto;
  // Car
  List<VehicleClassOption> _classes = const [];
  VehicleClassOption? _class;
  final _plate = TextEditingController();
  final _make = TextEditingController();
  final _model = TextEditingController();
  final _color = TextEditingController();
  final _year = TextEditingController();
  CarPhotos _carPhotos = const CarPhotos();
  // Safety
  late final _gName = TextEditingController(text: _p?.guarantorName);
  late final _gPhone = TextEditingController(text: _p?.guarantorPhone);
  late final _eName = TextEditingController(text: _p?.emergencyContactName);
  late final _ePhone = TextEditingController(text: _p?.emergencyContactPhone);
  late final _eRelation = TextEditingController(
    text: _p?.emergencyContactRelationship,
  );

  List<String> get _titles => [
    'About you',
    'Licence and ID',
    if (!widget.editing) 'Your car',
    'Safety contacts',
    'Profile photo',
  ];

  String get _current => _titles[_step];

  @override
  void initState() {
    super.initState();
    for (final c in [
      _first,
      _last,
      _email,
      _phone,
      _state,
      _city,
      _licence,
      _expiry,
      _plate,
      _make,
      _model,
      _color,
      _year,
      _gName,
      _gPhone,
      _eName,
      _ePhone,
      _eRelation,
    ]) {
      c.addListener(() => setState(() {}));
    }
    if (!widget.editing) {
      widget.api.vehicleClasses().then((classes) {
        if (mounted) setState(() => _classes = classes);
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    for (final c in [
      _first,
      _last,
      _email,
      _phone,
      _state,
      _city,
      _licence,
      _expiry,
      _plate,
      _make,
      _model,
      _color,
      _year,
      _gName,
      _gPhone,
      _eName,
      _ePhone,
      _eRelation,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// What is still missing on the current step, or null when it is complete.
  String? get _missing {
    String? need(bool ok, String what) => ok ? null : what;
    bool filled(TextEditingController c) => c.text.trim().isNotEmpty;
    return switch (_current) {
      'About you' =>
        need(
              filled(_first) && filled(_last),
              'Enter your first and last name.',
            ) ??
            need(
              filled(_state) && filled(_city),
              'Enter the state and city you drive in.',
            ) ??
            need(
              filled(_email) || filled(_phone),
              'Add a phone number or email.',
            ),
      'Licence and ID' =>
        need(
              filled(_licence) && filled(_expiry),
              'Enter your licence number and expiry date.',
            ) ??
            need(
              _licencePhoto != null || (_p?.driverLicenseUrl ?? '').isNotEmpty,
              'Add a photo of your driver licence.',
            ) ??
            need(
              _idPhoto != null || (_p?.govIdUrl ?? '').isNotEmpty,
              'Add a photo of your government ID.',
            ),
      'Your car' =>
        need(_class != null, 'Choose your vehicle class.') ??
            need(filled(_plate), 'Enter the plate number.') ??
            need(
              _regPhoto != null || (_p?.vehicleRegUrl ?? '').isNotEmpty,
              'Add a photo of the vehicle registration.',
            ) ??
            need(
              CarPhotosFields.complete(_carPhotos),
              'Add photos of the front, back and side of your car.',
            ),
      'Safety contacts' =>
        need(
              filled(_gName) && filled(_gPhone),
              'Add a guarantor and their phone number.',
            ) ??
            need(
              filled(_eName) && filled(_ePhone),
              'Add an emergency contact and their phone number.',
            ),
      _ => null,
    };
  }

  /// Normalizes a Nigerian phone to +234XXXXXXXXXX so the backend accepts it.
  String _normalizePhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^\d+]'), '');
    if (digits.startsWith('+234') && digits.length == 14) return digits;
    if (digits.startsWith('234') && digits.length == 13) return '+$digits';
    if (digits.startsWith('0') && digits.length == 11) {
      return '+234${digits.substring(1)}';
    }
    // 10 digits without a leading zero (e.g. 8012345678) — common local entry.
    if (!digits.startsWith('0') &&
        !digits.startsWith('+') &&
        digits.length == 10) {
      return '+234$digits';
    }
    return raw.trim();
  }

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: DateTime(now.year + 15),
      initialDate:
          DateTime.tryParse(_expiry.text) ?? now.add(const Duration(days: 365)),
      helpText: 'Licence expiry date',
    );
    if (picked != null) {
      _expiry.text =
          '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    }
  }

  Future<void> _next() async {
    if (_step < _titles.length - 1) {
      setState(() => _step++);
      return;
    }
    await _finish();
  }

  Future<void> _finish() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      Future<String> upload(XFile? f, String purpose, String label) async {
        if (f == null) return '';
        setState(() => _progress = 'Uploading $label…');
        return (await widget.api.uploadPhoto(f, purpose)).url;
      }

      final licenceUrl = await upload(
        _licencePhoto,
        'document_file',
        'your licence',
      );
      final idUrl = await upload(_idPhoto, 'document_file', 'your ID');
      final regUrl = await upload(
        _regPhoto,
        'document_file',
        'the vehicle registration',
      );
      var photoId = '', photoUrl = '';
      if (_profilePhoto != null) {
        setState(() => _progress = 'Uploading your photo…');
        final photo = await widget.api.uploadPhoto(
          _profilePhoto!,
          'profile_photo',
        );
        photoId = photo.id;
        photoUrl = photo.url;
      }

      setState(() => _progress = 'Saving your details…');
      String t(TextEditingController c) => c.text.trim();
      final rawPhone = t(_phone);
      final phone = _normalizePhone(rawPhone);
      final provider = await widget.api.saveProfile({
        'first_name': t(_first),
        'last_name': t(_last),
        if (t(_email) != (_p?.email ?? '')) 'email': t(_email),
        if (phone != (_p?.phone ?? '')) 'phone': phone,
        'location_state': t(_state),
        'location_city': t(_city),
        'service_type': 'taxi',
        'driver_license_number': t(_licence),
        'license_expiry_date': t(_expiry),
        'driver_license_url': licenceUrl,
        'gov_id_url': idUrl,
        'vehicle_reg_url': regUrl,
        'guarantor_name': t(_gName),
        'guarantor_phone': t(_gPhone),
        'emergency_contact_name': t(_eName),
        'emergency_contact_phone': t(_ePhone),
        'emergency_contact_relationship': t(_eRelation),
        'profile_photo_url': photoUrl,
        'photo_asset_id': photoId,
      });

      if (!widget.editing && _class != null) {
        setState(() => _progress = 'Adding your car…');
        final car = await widget.api.addVehicle(
          vehicleClass: _class!.value,
          plateNumber: t(_plate).toUpperCase(),
          seats: _class!.maxPassengers,
          make: t(_make),
          model: t(_model),
          color: t(_color),
          year: int.tryParse(t(_year)),
        );
        // A retry finds the same car again (same plate), so failing here
        // and trying again never adds it twice.
        if (!car.hasPhotos) {
          await widget.api.setVehiclePhotos(
            car.id,
            front: _carPhotos.front,
            back: _carPhotos.back,
            side: _carPhotos.side,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          );
        }
      }
      // Replacing the session's driver ends onboarding: the app moves on to
      // the home screen by itself.
      widget.auth.applyProviderUpdate(provider);
      if (widget.editing && mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      final detail = e.fields.isNotEmpty
          ? e.fields.map((f) => f.message).join(' ')
          : e.message;
      if (mounted) setState(() => _error = detail);
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _progress = '';
        });
      }
    }
  }

  /// "2029-05-14" -> "14 May 2029"; anything else is shown as typed.
  static String _expiryLabel(String raw) {
    final d = DateTime.tryParse(raw);
    if (d == null) return raw;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  Future<void> _choose(
    String title,
    List<String> options,
    TextEditingController target,
  ) async {
    final picked = await showKarryamChoice<String>(
      context,
      title: title,
      options: options,
      label: (o) => o,
      selected: target.text.trim(),
    );
    if (picked != null) target.text = picked;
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

  Future<void> _pick(ValueChanged<XFile> onPicked) async {
    final picked = await pickDocumentPhoto(context);
    if (picked != null) setState(() => onPicked(picked));
  }

  void _back() {
    if (_saving) return;
    if (_step > 0) {
      setState(() => _step--);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final missing = _missing;
    final last = _step == _titles.length - 1;
    final showBack = widget.editing || _step > 0;
    final note = _error ?? (_saving ? _progress : missing);
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) setState(() => _step--);
      },
      child: Scaffold(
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
                    widget.editing
                        ? 'Update your details'
                        : 'Set up your account',
                    back: showBack,
                    center: !showBack,
                    onBack: _back,
                  ),
                  SizedBox(height: 18.kp),
                  KarryamStepBars(done: _step + 1, total: _titles.length),
                  ..._stepTitle(tokens),
                  ..._fields(tokens),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                28.kp,
                4.kp,
                28.kp,
                safe.bottom + (!widget.editing && _step == 0 ? 8 : 40).kp,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (note != null) ...[
                    _error != null
                        ? KarryamNotice(note)
                        : Text(
                            note,
                            textAlign: TextAlign.center,
                            style: KarryamType.size(
                              15,
                              color: tokens.textSecondary,
                            ),
                          ),
                    SizedBox(height: 12.kp),
                  ],
                  KarryamAction(
                    last ? (widget.editing ? 'Save' : 'Finish') : 'Continue',
                    busy: _saving,
                    onPressed: missing == null && !_saving ? _next : null,
                  ),
                  // A driver who signed in with the wrong account can leave.
                  if (!widget.editing && _step == 0)
                    KarryamAction(
                      'Sign out',
                      kind: KarryamButtonKind.text,
                      height: 56,
                      fontSize: 18,
                      onPressed: _saving ? null : widget.auth.logout,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The step's heading. The first three steps carry an icon tile.
  List<Widget> _stepTitle(KarryamDesignTokens tokens) {
    final icon = switch (_current) {
      'About you' => KarryamIcons.user,
      'Licence and ID' => KarryamIcons.idcard,
      'Your car' => KarryamIcons.car,
      _ => null,
    };
    final count = Text(
      'Step ${_step + 1} of ${_titles.length}',
      style: KarryamType.size(16, color: tokens.textSecondary),
    );
    final title = Text(_current, style: KarryamType.h2(tokens.textPrimary));
    if (icon == null) {
      return [SizedBox(height: 22.kp), count, SizedBox(height: 2.kp), title];
    }
    return [
      SizedBox(height: 26.kp),
      Row(
        children: [
          Container(
            width: 60.kp,
            height: 60.kp,
            decoration: BoxDecoration(
              color: tokens.accent.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(18.kp),
              border: Border.all(color: tokens.accent.withValues(alpha: .3)),
            ),
            alignment: Alignment.center,
            child: KarryamIcon(icon, size: 30.kp, color: tokens.accent),
          ),
          SizedBox(width: 16.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                count,
                SizedBox(height: 2.kp),
                title,
              ],
            ),
          ),
        ],
      ),
    ];
  }

  Widget _gap([double px = 12]) => SizedBox(height: px.kp);

  Widget _picker({
    required String label,
    required String value,
    required String hint,
    required VoidCallback onTap,
  }) {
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
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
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

  List<Widget> _fields(KarryamDesignTokens tokens) {
    switch (_current) {
      case 'About you':
        return [
          _gap(24),
          KarryamTextInput(
            controller: _first,
            label: 'First name',
            textCapitalization: TextCapitalization.words,
          ),
          _gap(),
          KarryamTextInput(
            controller: _last,
            label: 'Last name',
            textCapitalization: TextCapitalization.words,
          ),
          _gap(),
          KarryamTextInput(
            controller: _phone,
            label: 'Phone number',
            hint: '0803 123 4567',
            keyboardType: TextInputType.phone,
          ),
          _gap(),
          KarryamTextInput(
            controller: _email,
            label: 'Email address',
            keyboardType: TextInputType.emailAddress,
          ),
          _gap(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _picker(
                  label: 'State',
                  value: _state.text.trim(),
                  hint: 'Lagos',
                  onTap: () => _choose('State', kNigerianStates, _state),
                ),
              ),
              SizedBox(width: 12.kp),
              Expanded(
                child: KarryamTextInput(
                  controller: _city,
                  label: 'City',
                  hint: 'Ikeja',
                  textCapitalization: TextCapitalization.words,
                ),
              ),
            ],
          ),
        ];
      case 'Licence and ID':
        final licenceOnFile = (_p?.driverLicenseUrl ?? '').isNotEmpty;
        final idOnFile = (_p?.govIdUrl ?? '').isNotEmpty;
        KarryamRowData doc(
          KarryamIconData icon,
          String title,
          XFile? file,
          bool onFile,
          ValueChanged<XFile> set,
        ) {
          final done = file != null || onFile;
          return KarryamRowData(
            icon: icon,
            title: title,
            subtitle: photoStatus(file, onFile),
            subtitleColor: file != null ? tokens.accentText : null,
            trailing: done ? const KarryamCheckBadge() : null,
            onTap: () => _pick(set),
          );
        }

        return [
          _gap(24),
          KarryamTextInput(
            controller: _licence,
            label: 'Driver licence number',
            textCapitalization: TextCapitalization.characters,
          ),
          _gap(),
          Semantics(
            button: true,
            label: 'Licence expiry date, ${_expiryLabel(_expiry.text)}',
            child: ExcludeSemantics(
              child: KarryamFieldBox(
                label: 'Licence expiry date',
                onTap: _pickExpiry,
                trailing: KarryamIcon(
                  KarryamIcons.calendar,
                  size: 24.kp,
                  color: tokens.textSecondary,
                ),
                child: Text(
                  _expiry.text.isEmpty
                      ? 'Choose a date'
                      : _expiryLabel(_expiry.text),
                  style: KarryamType.size(
                    21,
                    weight: FontWeight.w500,
                    color: _expiry.text.isEmpty
                        ? tokens.textSecondary.withValues(alpha: .6)
                        : tokens.textPrimary,
                  ),
                ),
              ),
            ),
          ),
          _gap(22),
          KarryamListRows(rowPadding: 20, [
            doc(
              KarryamIcons.idcard,
              'Driver licence',
              _licencePhoto,
              licenceOnFile,
              (f) => _licencePhoto = f,
            ),
            doc(
              KarryamIcons.camera,
              'Government ID',
              _idPhoto,
              idOnFile,
              (f) => _idPhoto = f,
            ),
          ]),
          _gap(10),
          Text(
            'NIN slip, international passport or voter card.',
            style: KarryamType.size(15, color: tokens.textSecondary),
          ),
        ];
      case 'Your car':
        return [
          _gap(6),
          SizedBox(
            height: 150.kp,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              // An ellipse 60% of the box each way, solid to 70% of it.
              shaderCallback: (bounds) => RadialGradient(
                radius: .6,
                colors: const [Color(0xFF000000), Color(0x00000000)],
                stops: const [.7, 1],
                transform: _StretchX(bounds.width / bounds.height),
              ).createShader(bounds),
              child: const TaxiSideArt(),
            ),
          ),
          _gap(4),
          _picker(
            label: 'Vehicle class',
            value: _class?.label ?? '',
            hint: _classes.isEmpty ? 'Loading…' : 'Choose',
            onTap: _classes.isEmpty ? () {} : _chooseClass,
          ),
          _gap(10),
          KarryamTextInput(
            controller: _plate,
            label: 'Plate number',
            hint: 'LND 123 AB',
            textCapitalization: TextCapitalization.characters,
          ),
          _gap(10),
          Row(
            children: [
              Expanded(
                child: KarryamTextInput(
                  controller: _make,
                  label: 'Make',
                  hint: 'Toyota',
                  textCapitalization: TextCapitalization.words,
                ),
              ),
              SizedBox(width: 10.kp),
              Expanded(
                child: KarryamTextInput(
                  controller: _model,
                  label: 'Model',
                  hint: 'Corolla',
                  textCapitalization: TextCapitalization.words,
                ),
              ),
            ],
          ),
          _gap(10),
          Row(
            children: [
              Expanded(
                child: _picker(
                  label: 'Colour',
                  value: _color.text.trim(),
                  hint: 'Silver',
                  onTap: () => _choose('Colour', kCarColours, _color),
                ),
              ),
              SizedBox(width: 10.kp),
              Expanded(
                child: _picker(
                  label: 'Year',
                  value: _year.text.trim(),
                  hint: '2019',
                  onTap: () => _choose('Year', [
                    for (var y = DateTime.now().year; y >= 1995; y--) '$y',
                  ], _year),
                ),
              ),
            ],
          ),
          _gap(10),
          PhotoField(
            label: 'Vehicle registration papers',
            file: _regPhoto,
            alreadyOnFile: (_p?.vehicleRegUrl ?? '').isNotEmpty,
            onPicked: (f) => setState(() => _regPhoto = f),
          ),
          _gap(18),
          CarPhotosFields(
            photos: _carPhotos,
            onChanged: (p) => setState(() => _carPhotos = p),
          ),
        ];
      case 'Safety contacts':
        return [
          _gap(18),
          _SafetyPanel(
            icon: KarryamIcons.user,
            title: 'Guarantor',
            children: [
              _SubInput(label: 'Full name', controller: _gName),
              _SubInput(
                label: 'Phone number',
                controller: _gPhone,
                phone: true,
              ),
            ],
          ),
          _gap(),
          _SafetyPanel(
            icon: KarryamIcons.users,
            title: 'Emergency contact',
            children: [
              _SubInput(label: 'Full name', controller: _eName),
              _SubInput(
                label: 'Phone number',
                controller: _ePhone,
                phone: true,
              ),
              _SubInput(
                label: 'Relationship',
                controller: _eRelation,
                onTap: () =>
                    _choose('Relationship', kRelationships, _eRelation),
              ),
            ],
          ),
        ];
      default:
        final onFile = _p?.profilePhotoUrl ?? '';
        return [
          _gap(8),
          Text(
            'Passengers see your photo when you arrive.',
            style: KarryamType.size(
              18,
              color: tokens.textSecondary,
            ).copyWith(height: 1.5),
          ),
          _gap(40),
          Center(
            child: Semantics(
              button: true,
              label: 'Add a profile photo',
              child: GestureDetector(
                onTap: () => _pick((f) => _profilePhoto = f),
                child: SizedBox.square(
                  dimension: 270.kp,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      KarryamAvatar(
                        size: 270,
                        ring: true,
                        photoUrl: onFile,
                        initial: _first.text.trim().isEmpty
                            ? ''
                            : _first.text.trim()[0].toUpperCase(),
                      ),
                      if (_profilePhoto != null)
                        Positioned.fill(
                          child: ClipOval(
                            child: Image.file(
                              File(_profilePhoto!.path),
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      Positioned(
                        // The canvas ring sits outside the 66px badge.
                        right: 0,
                        bottom: 4.kp,
                        child: Container(
                          width: 78.kp,
                          height: 78.kp,
                          decoration: BoxDecoration(
                            color: tokens.accent,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: tokens.canvas,
                              width: 6.kp,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: KarryamIcon(
                            KarryamIcons.camera,
                            size: 30.kp,
                            color: tokens.onAccent,
                            strokeWidth: 2.2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          _gap(34),
          Text(
            'Profile photo (optional)',
            textAlign: TextAlign.center,
            style: KarryamType.size(
              22,
              weight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          _gap(8),
          Text(
            'Use a clear, recent photo of your face.',
            textAlign: TextAlign.center,
            style: KarryamType.size(17, color: tokens.textSecondary),
          ),
        ];
    }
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

/// A titled card holding one person's contact fields.
class _SafetyPanel extends StatelessWidget {
  const _SafetyPanel({
    required this.icon,
    required this.title,
    required this.children,
  });

  final KarryamIconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return KarryamCard(
      padding: EdgeInsets.all(20.kp),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              KarryamIcon(icon, size: 24.kp, color: tokens.accent),
              SizedBox(width: 12.kp),
              Text(
                title,
                style: KarryamType.size(
                  21,
                  weight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
            ],
          ),
          ...children,
        ],
      ),
    );
  }
}

/// A compact field inside a [_SafetyPanel]: label above, canvas-coloured box.
class _SubInput extends StatelessWidget {
  const _SubInput({
    required this.label,
    required this.controller,
    this.phone = false,
    this.onTap,
  });

  final String label;
  final TextEditingController controller;
  final bool phone;

  /// Makes it a picker instead of a text field.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final style = KarryamType.size(
      20,
      weight: FontWeight.w500,
      color: tokens.textPrimary,
    );
    final Widget value = onTap != null
        ? Text(
            controller.text.trim().isEmpty ? 'Choose' : controller.text.trim(),
            style: controller.text.trim().isEmpty
                ? style.copyWith(
                    color: tokens.textSecondary.withValues(alpha: .6),
                  )
                : style,
          )
        : TextField(
            controller: controller,
            keyboardType: phone ? TextInputType.phone : TextInputType.name,
            textCapitalization: phone
                ? TextCapitalization.none
                : TextCapitalization.words,
            cursorColor: tokens.accent,
            style: style,
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              contentPadding: EdgeInsets.zero,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              hintText: phone ? '0803 123 4567' : null,
              hintStyle: style.copyWith(
                color: tokens.textSecondary.withValues(alpha: .6),
              ),
            ),
          );
    final box = Container(
      constraints: BoxConstraints(minHeight: 58.kp),
      padding: EdgeInsets.symmetric(horizontal: 16.kp, vertical: 10.kp),
      decoration: BoxDecoration(
        color: tokens.canvas,
        borderRadius: BorderRadius.circular(18.kp),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          if (phone) ...[
            KarryamIcon(
              KarryamIcons.phone,
              size: 20.kp,
              color: tokens.textSecondary,
            ),
            SizedBox(width: 12.kp),
          ],
          Expanded(child: value),
          if (onTap != null)
            KarryamIcon(
              KarryamIcons.chevd,
              size: 22.kp,
              color: tokens.textSecondary,
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(top: 14.kp, bottom: 6.kp),
          child: Text(
            label,
            style: KarryamType.size(15, color: tokens.textSecondary),
          ),
        ),
        if (onTap == null)
          box
        else
          Semantics(
            button: true,
            label: '$label, ${controller.text}',
            child: GestureDetector(
              onTap: onTap,
              behavior: HitTestBehavior.opaque,
              child: ExcludeSemantics(child: box),
            ),
          ),
      ],
    );
  }
}

/// The 36 states and the FCT, for the state picker.
const kNigerianStates = [
  'Abia', 'Abuja (FCT)', 'Adamawa', 'Akwa Ibom', 'Anambra', 'Bauchi', //
  'Bayelsa', 'Benue', 'Borno', 'Cross River', 'Delta', 'Ebonyi', 'Edo', //
  'Ekiti', 'Enugu', 'Gombe', 'Imo', 'Jigawa', 'Kaduna', 'Kano', 'Katsina', //
  'Kebbi', 'Kogi', 'Kwara', 'Lagos', 'Nasarawa', 'Niger', 'Ogun', 'Ondo', //
  'Osun', 'Oyo', 'Plateau', 'Rivers', 'Sokoto', 'Taraba', 'Yobe', 'Zamfara',
];

const kCarColours = [
  'Black', 'White', 'Silver', 'Grey', 'Blue', 'Red', 'Green', //
  'Gold', 'Brown', 'Other',
];

const kRelationships = [
  'Spouse', 'Parent', 'Brother', 'Sister', 'Child', 'Relative', //
  'Friend', 'Other',
];
