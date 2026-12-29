import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:karryam_driver_host/karryam_driver_host.dart';
import 'package:image_picker/image_picker.dart';
import 'package:karryam_chat/karryam_chat.dart';

import '../../../core/theme/appearance_controller.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import 'vehicle_art.dart';
import 'vehicle_detail_screen.dart';
import '../../../core/widgets/karryam_ui.dart' show humanize;
import '../../../core/widgets/trip_action_sheet.dart';
import '../../fuel/fuel_prompt.dart';
import '../../referrals/ui/referral_screen.dart';

import '../../../app/driver_services.dart';
import '../../auth/data/provider_auth_api.dart';
import '../../auth/models/provider_auth_models.dart';
import '../../auth/state/provider_auth_controller.dart';
import '../../home/state/provider_home_controller.dart';
import '../../notifications/ui/notifications_screen.dart';
import '../../onboarding/ui/add_vehicle_screen.dart';
import '../../onboarding/ui/onboarding_screen.dart';
import '../../onboarding/ui/verification_screen.dart';
import '../../support/ui/help_screen.dart';
import '../../wallet/ui/wallet_screen.dart';

/// Driver profile: who they are, what they drive, and whether they take
/// packages.
class ProviderProfileScreen extends StatefulWidget {
  const ProviderProfileScreen({
    super.key,
    required this.authApi,
    required this.authController,
    required this.homeController,
    required this.services,
  });

  final ProviderAuthApi authApi;
  final ProviderAuthController authController;
  final ProviderHomeController homeController;
  final DriverServices services;

  @override
  State<ProviderProfileScreen> createState() => _ProviderProfileScreenState();
}

class _ProviderProfileScreenState extends State<ProviderProfileScreen> {
  List<ProviderVehicle> _vehicles = [];
  bool _loadingVehicles = true;
  bool _savingPhoto = false;

  @override
  void initState() {
    super.initState();
    _loadVehicles();
  }

  Future<void> _loadVehicles() async {
    final token = widget.authController.state.accessToken;
    if (token == null) {
      setState(() => _loadingVehicles = false);
      return;
    }
    setState(() {
      _loadingVehicles = true;
      _vehicleError = null;
    });
    try {
      final vehicles = await widget.authApi.listVehicles(accessToken: token);
      if (!mounted) return;
      setState(() {
        _vehicles = vehicles;
        _loadingVehicles = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingVehicles = false;
        _vehicleError = error.message;
      });
    }
  }

  /// Picks a photo, uploads it through the taxi service, and saves it on the
  /// driver's profile.
  ///
  /// The upload goes to POST /provider/uploads with purpose profile_photo, so
  /// the file is forwarded under the service's own media credentials and none
  /// ships in this app. Saving is a normal profile update: first_name is
  /// required by the endpoint, so the current name is sent alongside the photo
  /// rather than the photo alone, which would be refused.
  Future<void> _changePhoto() async {
    if (_savingPhoto) return;
    final source = await _pickPhotoSource();
    if (source == null || !mounted) return;

    final XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: source,
        // The avatar renders at 64px. Full-resolution camera photos are several
        // MB and would push past the service's 10 MB cap for no visible gain.
        maxWidth: 1080,
        maxHeight: 1080,
        imageQuality: 85,
      );
    } catch (_) {
      if (mounted) _notify('That photo could not be opened. Try another.');
      return;
    }
    if (file == null || !mounted) return;

    final provider = widget.authController.state.provider;
    if (provider == null) return;

    setState(() => _savingPhoto = true);
    try {
      final uploaded = await widget.services.onboarding.uploadPhoto(
        file,
        'profile_photo',
      );
      final updated = await widget.services.onboarding.saveProfile({
        'first_name': provider.firstName,
        'last_name': provider.lastName,
        'profile_photo_url': uploaded.url,
        'photo_asset_id': uploaded.id,
      });
      if (!mounted) return;
      // Push it into the session so every screen showing the driver — not just
      // this one — picks the new photo up.
      widget.authController.applyProviderUpdate(updated);
      setState(() => _savingPhoto = false);
      _notify('Profile photo updated.');
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _savingPhoto = false);
      _notify(error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _savingPhoto = false);
      _notify('Your photo could not be uploaded. Try again.');
    }
  }

  Future<ImageSource?> _pickPhotoSource() => showKarryamChoice<ImageSource>(
    context,
    title: 'Profile photo',
    options: const [ImageSource.camera, ImageSource.gallery],
    label: (s) =>
        s == ImageSource.camera ? 'Take a photo' : 'Choose from gallery',
    icon: (s) =>
        s == ImageSource.camera ? KarryamIcons.camera : KarryamIcons.image,
  );

  void _notify(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _confirmLogout() async {
    final confirmed = await showTripActionSheet<bool>(
      context,
      (sheetContext) => TripActionSheet(
        icon: KarryamIcons.logout,
        iconColor: KarryamDesignTokens.of(sheetContext).danger,
        title: 'Sign out?',
        description: 'You will stop receiving trips until you sign in again.',
        action: 'Sign out',
        onAction: () => Navigator.of(sheetContext).pop(true),
        secondary: KarryamAction(
          'Cancel',
          kind: KarryamButtonKind.soft,
          onPressed: () => Navigator.of(sheetContext).pop(false),
        ),
      ),
    );
    if (confirmed == true) {
      widget.homeController.stop();
      // Hang up first, while the server can still be told.
      if (mounted) await ChatHubScope.maybeOf(context)?.hangUpCalls();
      await widget.authController.logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.authController.state.provider;
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final homeError = widget.homeController.state.error;
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: RefreshIndicator(
        color: tokens.accent,
        onRefresh: _loadVehicles,
        child: ListView(
          // The bottom inset already includes the floating navigation.
          padding: EdgeInsets.fromLTRB(
            28.kp,
            safe.top + 28.kp,
            28.kp,
            safe.bottom + 24.kp,
          ),
          children: [
            if (provider != null) ...[
              _DriverPass(
                provider: provider,
                onEditPhoto: _changePhoto,
                savingPhoto: _savingPhoto,
              ),
              _section('Your account', top: 26),
              KarryamListRows(rowPadding: 13, [
                KarryamRowData(
                  icon: KarryamIcons.shieldcheck,
                  title: 'Verification',
                  subtitle: driverCleared(provider)
                      ? 'Cleared to drive'
                      : 'Still being checked',
                  subtitleColor: driverCleared(provider)
                      ? tokens.accentText
                      : tokens.warning,
                  onTap: () => _open(
                    VerificationScreen(
                      auth: widget.authController,
                      onUpdateDetails: _openEditDetails,
                    ),
                  ),
                ),
                KarryamRowData(
                  icon: KarryamIcons.wallet,
                  title: 'Wallet',
                  onTap: () => _open(WalletScreen(api: widget.services.wallet)),
                ),
                KarryamRowData(
                  icon: KarryamIcons.fuel,
                  title: 'Report fuel price',
                  onTap: () => showFuelPriceSheet(
                    context,
                    report: widget.homeController.reportFuelPrice,
                  ),
                ),
                KarryamRowData(
                  icon: KarryamIcons.gift,
                  title: 'Refer & earn',
                  onTap: () => _open(
                    ReferralScreen(
                      api: widget.services.referrals,
                      wallet: widget.services.wallet,
                    ),
                  ),
                ),
                KarryamRowData(
                  icon: KarryamIcons.file,
                  title: 'Details and documents',
                  onTap: _openEditDetails,
                ),
                KarryamRowData(
                  icon: KarryamIcons.bell,
                  title: 'Notifications',
                  onTap: () =>
                      _open(NotificationsScreen(taxi: widget.services.taxi)),
                ),
                KarryamRowData(
                  icon: KarryamIcons.help,
                  title: 'Help and support',
                  onTap: () => _open(HelpScreen(api: widget.services.support)),
                ),
              ]),
              _section('Personal details'),
              KarryamListRows(rowPadding: 14, [
                KarryamRowData(
                  icon: KarryamIcons.user,
                  title: provider.fullName,
                  onTap: _openEditDetails,
                ),
                KarryamRowData(
                  icon: KarryamIcons.mail,
                  title: provider.email.isEmpty
                      ? 'No email address'
                      : provider.email,
                  titleColor: provider.email.isEmpty
                      ? tokens.textSecondary
                      : null,
                  onTap: _openEditDetails,
                ),
                KarryamRowData(
                  icon: KarryamIcons.phone,
                  title: provider.phone.isEmpty
                      ? 'No phone number'
                      : _maskPhone(provider.phone),
                  titleColor: provider.phone.isEmpty
                      ? tokens.textSecondary
                      : null,
                  onTap: _openEditDetails,
                ),
              ]),
            ],
            _section('Your vehicles'),
            if (_loadingVehicles)
              Padding(
                padding: EdgeInsets.all(24.kp),
                child: Center(
                  child: CircularProgressIndicator(color: tokens.accent),
                ),
              )
            else if (_vehicleError != null) ...[
              KarryamNotice(_vehicleError!),
              SizedBox(height: 10.kp),
              KarryamAction(
                'Try again',
                kind: KarryamButtonKind.soft,
                height: 56,
                onPressed: _loadVehicles,
              ),
            ] else ...[
              if (_vehicles.isEmpty)
                KarryamCard(
                  padding: EdgeInsets.symmetric(
                    horizontal: 20.kp,
                    vertical: 18.kp,
                  ),
                  child: Text(
                    'No car registered yet. You need an active car before you can go online.',
                    style: KarryamType.size(
                      16,
                      color: tokens.textSecondary,
                    ).copyWith(height: 1.45),
                  ),
                ),
              for (var i = 0; i < _vehicles.length; i++) ...[
                if (i > 0) SizedBox(height: 10.kp),
                _VehiclePass(
                  vehicle: _vehicles[i],
                  onTap: () => _openVehicle(_vehicles[i]),
                ),
              ],
              SizedBox(height: 10.kp),
              KarryamCard(
                onTap: () async {
                  final added = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) =>
                          AddVehicleScreen(api: widget.services.onboarding),
                    ),
                  );
                  if (added == true) _loadVehicles();
                },
                padding: EdgeInsets.symmetric(
                  horizontal: 20.kp,
                  vertical: 16.kp,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 30.kp,
                      height: 30.kp,
                      decoration: BoxDecoration(
                        color: tokens.accent,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: KarryamIcon(
                        KarryamIcons.plus,
                        size: 18.kp,
                        color: tokens.onAccent,
                        strokeWidth: 3,
                      ),
                    ),
                    SizedBox(width: 14.kp),
                    Text(
                      'Add a car',
                      style: KarryamType.size(
                        19,
                        weight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            SizedBox(height: 12.kp),
            KarryamCard(
              padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 16.kp),
              child: Row(
                children: [
                  KarryamIcon(
                    KarryamIcons.box,
                    size: 26.kp,
                    color: tokens.textSecondary,
                  ),
                  SizedBox(width: 14.kp),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Parcel deliveries',
                          style: KarryamType.size(
                            19,
                            weight: FontWeight.w500,
                            color: tokens.textPrimary,
                          ),
                        ),
                        SizedBox(height: 2.kp),
                        Text(
                          provider?.acceptsParcels == true
                              ? 'Open to parcel requests'
                              : 'Passenger rides only',
                          style: KarryamType.size(
                            15,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: 12.kp),
                  Semantics(
                    toggled: provider?.acceptsParcels ?? false,
                    label: 'Parcel deliveries',
                    child: KarryamToggle(
                      value: provider?.acceptsParcels ?? false,
                      onChanged: (v) {
                        if (!_savingPreference) _setParcels(v);
                      },
                    ),
                  ),
                ],
              ),
            ),
            _section('Appearance'),
            const AppearanceSetting(),
            if (homeError != null) ...[
              SizedBox(height: 10.kp),
              KarryamNotice(homeError),
            ],
            SizedBox(height: 12.kp),
            if (DriverModeHostScope.maybeOf(context) case final host?) ...[
              KarryamCard(
                onTap: host.leave,
                padding: EdgeInsets.symmetric(
                  horizontal: 20.kp,
                  vertical: 18.kp,
                ),
                child: Row(
                  children: [
                    KarryamIcon(
                      KarryamIcons.swap,
                      size: 24.kp,
                      color: tokens.accent,
                    ),
                    SizedBox(width: 14.kp),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            DriverHostCopy.switchService,
                            style: KarryamType.size(
                              19,
                              weight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            DriverHostCopy.switchServiceHint,
                            style: KarryamType.size(
                              14,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 12.kp),
            ],
            KarryamCard(
              onTap: _confirmLogout,
              padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 18.kp),
              child: Row(
                children: [
                  KarryamIcon(
                    KarryamIcons.logout,
                    size: 24.kp,
                    color: tokens.danger,
                  ),
                  SizedBox(width: 14.kp),
                  Text(
                    'Sign out',
                    style: KarryamType.size(
                      19,
                      weight: FontWeight.w500,
                      color: tokens.danger,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _savingPreference = false;
  String? _vehicleError;
  Future<void> _setParcels(bool value) async {
    setState(() => _savingPreference = true);
    try {
      await widget.homeController.setAcceptsParcels(value);
    } finally {
      if (mounted) setState(() => _savingPreference = false);
    }
  }

  void _open(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  Future<void> _openVehicle(ProviderVehicle vehicle) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VehicleDetailScreen(
          vehicle: vehicle,
          api: widget.services.onboarding,
          onContactSupport: () =>
              _open(HelpScreen(api: widget.services.support)),
        ),
      ),
    );
    // The photo may have changed.
    if (mounted) _loadVehicles();
  }

  void _openEditDetails() => _open(
    OnboardingScreen(
      api: widget.services.onboarding,
      auth: widget.authController,
      editing: true,
    ),
  );

  Widget _section(String text, {double top = 24}) => Padding(
    padding: EdgeInsets.only(top: top.kp, bottom: 12.kp),
    child: Text(
      text,
      style: KarryamType.h3(
        KarryamDesignTokens.of(context).textPrimary,
      ).copyWith(fontSize: 22.kp),
    ),
  );
}

/// "+2348031230142" -> "+234 80 •••• 0142": enough to recognise, not to read
/// over a shoulder.
String _maskPhone(String phone) {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  if (phone.startsWith('+234') && digits.length == 13) {
    return '+234 ${digits.substring(3, 5)} •••• ${digits.substring(9)}';
  }
  return phone;
}

/// Centred driver header: photo, name, rating and trips, then what they
/// drive and whether the account is active.
class _DriverPass extends StatelessWidget {
  const _DriverPass({
    required this.provider,
    required this.onEditPhoto,
    required this.savingPhoto,
  });
  final TaxiProvider provider;
  final VoidCallback onEditPhoto;
  final bool savingPhoto;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final rated = provider.rating > 0;
    final active = provider.isActive;
    return Column(
      children: [
        Semantics(
          button: true,
          label: provider.profilePhotoUrl?.isNotEmpty == true
              ? 'Change profile photo'
              : 'Add a profile photo',
          child: GestureDetector(
            onTap: savingPhoto ? null : onEditPhoto,
            child: SizedBox.square(
              dimension: 124.kp,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  KarryamAvatar(
                    size: 124,
                    ring: true,
                    photoUrl: provider.profilePhotoUrl,
                    initial: provider.initial,
                  ),
                  // Covers the avatar while the upload is in flight, so a
                  // second tap cannot start a competing upload.
                  if (savingPhoto)
                    Positioned.fill(
                      child: ClipOval(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: .55),
                          child: Center(
                            child: SizedBox.square(
                              dimension: 24.kp,
                              child: const CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    // The badge is what says the avatar can be changed.
                    Positioned(
                      right: -4.kp,
                      bottom: -2.kp,
                      child: Container(
                        width: 42.kp,
                        height: 42.kp,
                        decoration: BoxDecoration(
                          color: tokens.surfaceRaised,
                          shape: BoxShape.circle,
                          border: Border.all(color: tokens.canvas, width: 2),
                        ),
                        alignment: Alignment.center,
                        child: KarryamIcon(
                          KarryamIcons.camera,
                          size: 20.kp,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        SizedBox(height: 18.kp),
        Text(
          provider.fullName,
          textAlign: TextAlign.center,
          style: KarryamType.h2(tokens.textPrimary),
        ),
        SizedBox(height: 6.kp),
        Text.rich(
          TextSpan(
            children: [
              if (rated) ...[
                TextSpan(
                  text: '★ ',
                  style: TextStyle(color: tokens.warning),
                ),
                TextSpan(text: provider.rating.toStringAsFixed(2)),
              ] else
                const TextSpan(text: 'No ratings yet'),
              TextSpan(
                text:
                    ' · ${_groupThousands(provider.totalTrips)} '
                    '${provider.totalTrips == 1 ? 'trip' : 'trips'}',
              ),
            ],
          ),
          textAlign: TextAlign.center,
          style: KarryamType.size(18, color: tokens.textSecondary),
        ),
        SizedBox(height: 14.kp),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10.kp,
          runSpacing: 8.kp,
          children: [
            KarryamTag(
              provider.acceptsParcels ? 'Rides & parcels' : 'Rides',
              kind: KarryamChipKind.neutral,
              leading: KarryamIcon(
                KarryamIcons.car,
                size: 18.kp,
                color: tokens.textPrimary,
              ),
            ),
            KarryamTag(
              active ? 'Active' : humanize(provider.accountStatus),
              kind: active ? KarryamChipKind.mint : KarryamChipKind.red,
              leading: KarryamDot(active ? tokens.accent : tokens.danger),
            ),
          ],
        ),
      ],
    );
  }
}

/// "1240" -> "1,240".
String _groupThousands(int value) {
  final digits = value.abs().toString();
  final out = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Vehicle card: make and model with the plate as a badge, then colour,
/// class and status, with the car drawn into the corner.
class _VehiclePass extends StatelessWidget {
  const _VehiclePass({required this.vehicle, this.onTap});
  final ProviderVehicle vehicle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final name = [
      vehicle.make,
      vehicle.model,
    ].where((p) => p.trim().isNotEmpty).join(' ');
    final facts = [
      if (vehicle.color.isNotEmpty) vehicle.color,
      humanize(vehicle.vehicleClass),
      humanize(vehicle.status),
    ];
    // At least the board's 104 px, taller when large text needs it.
    return KarryamCard(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: 104.kp),
        child: Stack(
          children: [
            Positioned(
              right: -30.kp,
              bottom: -6.kp,
              width: 180.kp,
              height: 72.kp,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => RadialGradient(
                  center: const Alignment(.1, .1),
                  radius: .7,
                  colors: const [Color(0xFF000000), Color(0x00000000)],
                  stops: const [.6, 1],
                  transform: _StretchX(bounds.width / bounds.height),
                ).createShader(bounds),
                child: VehicleArt(photoUrl: vehicle.displayPhotoUrl),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20.kp, 18.kp, 20.kp, 18.kp),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          name.isEmpty ? humanize(vehicle.vehicleClass) : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: KarryamType.size(
                            20,
                            weight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      if (vehicle.plateNumber.isNotEmpty) ...[
                        SizedBox(width: 10.kp),
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: 8.kp,
                            vertical: 4.kp,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.accent,
                            borderRadius: BorderRadius.circular(7.kp),
                          ),
                          child: Text(
                            vehicle.plateNumber,
                            style: KarryamType.size(
                              13,
                              weight: FontWeight.w600,
                              color: tokens.onAccent,
                            ).copyWith(letterSpacing: .6.kp),
                          ),
                        ),
                      ],
                    ],
                  ),
                  SizedBox(height: 8.kp),
                  Text(
                    facts.join(' · '),
                    style: KarryamType.size(16, color: tokens.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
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
