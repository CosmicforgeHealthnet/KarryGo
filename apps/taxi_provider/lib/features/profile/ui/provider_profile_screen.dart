import 'package:karryam_chat/karryam_chat.dart';
import '../../fuel/fuel_prompt.dart';
import '../../referrals/ui/referral_screen.dart';
import '../../../core/theme/appearance_controller.dart';
import '../../../core/widgets/karryam_ui.dart';
import '../../../core/theme/karryam_theme.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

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

  Future<ImageSource?> _pickPhotoSource() => showModalBottomSheet<ImageSource>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.of(sheetContext).pop(ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.of(sheetContext).pop(ImageSource.gallery),
          ),
        ],
      ),
    ),
  );

  void _notify(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Sign out?'),
        content: Text('You will stop receiving trips until you sign in again.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              'Sign out',
              style: TextStyle(color: KarryamColors.of(context).danger),
            ),
          ),
        ],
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
    final colors = KarryamColors.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadVehicles,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
            children: [
              if (provider != null) ...[
                _DriverPass(
                  provider: provider,
                  onEditPhoto: _changePhoto,
                  savingPhoto: _savingPhoto,
                ),
                _section('Your account'),
                _panel(
                  Column(
                    children: [
                      _menu(
                        Icons.verified_user_outlined,
                        'Verification',
                        driverCleared(provider)
                            ? 'Cleared to drive'
                            : 'See what is still being checked',
                        () => _open(
                          VerificationScreen(
                            auth: widget.authController,
                            onUpdateDetails: _openEditDetails,
                          ),
                        ),
                      ),
                      _menu(
                        Icons.account_balance_wallet_outlined,
                        'Wallet',
                        'Balance, bank accounts and withdrawals',
                        () => _open(WalletScreen(api: widget.services.wallet)),
                      ),
                      _menu(
                        Icons.local_gas_station_outlined,
                        'Report fuel price',
                        'What you paid per litre today',
                        () => showFuelPriceSheet(
                          context,
                          report: widget.homeController.reportFuelPrice,
                        ),
                      ),
                      _menu(
                        Icons.card_giftcard_rounded,
                        'Refer & earn',
                        'Your code, referrals and rewards',
                        () => _open(
                          ReferralScreen(
                            api: widget.services.referrals,
                            wallet: widget.services.wallet,
                          ),
                        ),
                      ),
                      _menu(
                        Icons.badge_outlined,
                        'Details and documents',
                        'Licence, ID, safety contacts and photo',
                        _openEditDetails,
                      ),
                      _menu(
                        Icons.notifications_none_rounded,
                        'Notifications',
                        'Past ride offers and updates',
                        () => _open(
                          NotificationsScreen(taxi: widget.services.taxi),
                        ),
                      ),
                      _menu(
                        Icons.support_agent_outlined,
                        'Help and support',
                        'Questions, chat and reporting a problem',
                        () => _open(HelpScreen(api: widget.services.support)),
                      ),
                    ],
                  ),
                ),
                _section('Personal details'),
                _panel(
                  Column(
                    children: [
                      _detail(
                        Icons.person_outline,
                        'Full name',
                        provider.fullName,
                      ),
                      _detail(
                        Icons.phone_outlined,
                        'Registered phone',
                        provider.phone,
                      ),
                      _detail(
                        Icons.alternate_email,
                        'Email address',
                        provider.email.isEmpty
                            ? 'Not provided'
                            : provider.email,
                      ),
                    ],
                  ),
                ),
              ],
              _section('Your vehicles'),
              if (_loadingVehicles)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_vehicleError != null)
                _panel(
                  Column(
                    children: [
                      Text(_vehicleError!),
                      TextButton(
                        onPressed: _loadVehicles,
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                )
              else ...[
                if (_vehicles.isEmpty)
                  _panel(
                    const Text(
                      'No vehicle registered yet. You need an active vehicle before you can go online.',
                    ),
                  ),
                for (final vehicle in _vehicles)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _VehiclePass(vehicle: vehicle),
                  ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final added = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) =>
                            AddVehicleScreen(api: widget.services.onboarding),
                      ),
                    );
                    if (added == true) _loadVehicles();
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add a car'),
                ),
              ],
              _section('App settings'),
              const AppearanceSetting(),
              _section('How you work'),
              _panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Parcel deliveries',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        provider?.acceptsParcels == true
                            ? 'Open to parcel requests'
                            : 'Passenger rides only',
                      ),
                      value: provider?.acceptsParcels ?? false,
                      onChanged: _savingPreference ? null : _setParcels,
                    ),
                    const Text(
                      'Choose whether to receive package delivery requests alongside passenger rides.',
                      style: TextStyle(fontSize: 13, height: 1.5),
                    ),
                    if (widget.homeController.state.error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          widget.homeController.state.error!,
                          style: TextStyle(color: colors.danger),
                        ),
                      ),
                    const Divider(height: 28),
                    Row(
                      children: [
                        Icon(
                          Icons.verified_user_outlined,
                          size: 18,
                          color: colors.primarySoft,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Pickup and handover codes protect each delivery.',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (provider != null) ...[
                _section('Account standing'),
                _panel(
                  Column(
                    children: [
                      _detail(
                        Icons.shield_outlined,
                        'Account status',
                        _status(provider.accountStatus),
                      ),
                      _detail(
                        Icons.fact_check_outlined,
                        'Onboarding',
                        _status(provider.onboardingStatus),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              OutlinedButton(
                onPressed: _confirmLogout,
                child: Text('Sign out', style: TextStyle(color: colors.danger)),
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: KarryamColors.ink,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  children: [
                    Image.asset('assets/branding/karryam-logo.png', width: 116),
                    const SizedBox(height: 12),
                    const Text(
                      'Movement intelligence.\nA brighter tomorrow.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFFB5B5B5), fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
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

  void _openEditDetails() => _open(
    OnboardingScreen(
      api: widget.services.onboarding,
      auth: widget.authController,
      editing: true,
    ),
  );

  Widget _menu(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: onTap,
  );

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 14),
    child: Text(
      text,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    ),
  );
  Widget _panel(Widget child) =>
      KarryamPanel(padding: const EdgeInsets.all(18), child: child);
  Widget _detail(IconData icon, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: KarryamDesignTokens.of(context).glassFillStrong,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, size: 20),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: KarryamColors.of(context).textMuted,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 5),
              Text(value, style: const TextStyle(fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      ],
    ),
  );
}

String _status(String value) {
  if (value.trim().isEmpty) return 'Not available';
  return value
      .replaceAll('_', ' ')
      .split(' ')
      .map(
        (word) => word.isEmpty
            ? ''
            : word[0].toUpperCase() + word.substring(1).toLowerCase(),
      )
      .join(' ');
}

/// Centred driver header: photo, name, rating and trips, then the account
/// facts that decide whether they can drive today.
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
    final text = Theme.of(context).textTheme;
    final rated = provider.rating > 0;
    final secondary = text.bodyMedium?.copyWith(color: tokens.textSecondary);
    return Column(
      children: [
        Semantics(
          button: true,
          label: provider.profilePhotoUrl?.isNotEmpty == true
              ? 'Change profile photo'
              : 'Add a profile photo',
          child: GestureDetector(
            onTap: savingPhoto ? null : onEditPhoto,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 112,
                  height: 112,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: tokens.glassGradient,
                    border: Border.all(color: tokens.glassBorder),
                  ),
                  child: ClipOval(
                    child: provider.profilePhotoUrl?.isNotEmpty == true
                        ? Image.network(
                            provider.profilePhotoUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => _initial(tokens),
                          )
                        : _initial(tokens),
                  ),
                ),
                // Covers the avatar while the upload is in flight, so a
                // second tap cannot start a competing upload and the driver
                // can see the photo has not been saved yet.
                if (savingPhoto)
                  Positioned.fill(
                    child: ClipOval(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: .55),
                        child: const Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  // The camera badge is the only affordance saying the avatar
                  // is editable; without it the tap target is invisible.
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: tokens.accent,
                        shape: BoxShape.circle,
                        border: Border.all(color: tokens.canvas, width: 3),
                      ),
                      child: Icon(
                        Icons.photo_camera_outlined,
                        size: 14,
                        color: tokens.onAccent,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SizedBox(height: tokens.space16),
        Text(
          provider.fullName,
          textAlign: TextAlign.center,
          style: text.headlineSmall,
        ),
        SizedBox(height: tokens.space4),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            if (rated)
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '★ ',
                      style: TextStyle(color: tokens.warning),
                    ),
                    TextSpan(text: provider.rating.toStringAsFixed(2)),
                  ],
                ),
                style: secondary,
              )
            else
              Text('No ratings yet', style: secondary),
            Text('•', style: secondary),
            Text(
              '${_groupThousands(provider.totalTrips)} '
              '${provider.totalTrips == 1 ? 'trip' : 'trips'}',
              style: secondary,
            ),
          ],
        ),
        SizedBox(height: tokens.space20),
        Row(
          children: [
            Expanded(
              child: _fact(
                tokens,
                text,
                provider.acceptsParcels ? 'Rides & parcels' : 'Rides',
                'Service',
              ),
            ),
            SizedBox(width: tokens.space8),
            Expanded(
              child: _fact(
                tokens,
                text,
                _status(provider.accountStatus),
                'Account',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _fact(
    KarryamDesignTokens tokens,
    TextTheme text,
    String value,
    String label,
  ) => KarryamGlass(
    padding: EdgeInsets.all(tokens.space16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: text.bodySmall?.copyWith(color: tokens.textSecondary),
        ),
        SizedBox(height: tokens.space4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.titleMedium?.copyWith(fontWeight: FontWeight.w500),
        ),
      ],
    ),
  );

  Widget _initial(KarryamDesignTokens tokens) => Container(
    color: tokens.accentSurface,
    alignment: Alignment.center,
    child: Text(
      provider.initial,
      style: TextStyle(
        color: tokens.accentText,
        fontSize: 36,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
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

/// Vehicle card: make and model with the plate as a badge, class and colour
/// underneath, and the registration details on demand.
class _VehiclePass extends StatelessWidget {
  const _VehiclePass({required this.vehicle});
  final ProviderVehicle vehicle;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final text = Theme.of(context).textTheme;
    final name = [
      vehicle.make,
      vehicle.model,
    ].where((p) => p.trim().isNotEmpty).join(' ');
    final facts = [
      humanize(vehicle.vehicleClass),
      if (vehicle.color.isNotEmpty) vehicle.color,
      '${vehicle.seats} seats',
    ];
    return KarryamGlass(
      padding: EdgeInsets.fromLTRB(
        tokens.space20,
        tokens.space20,
        tokens.space20,
        tokens.space4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          name.isEmpty ? humanize(vehicle.vehicleClass) : name,
                          style: text.titleLarge?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (vehicle.plateNumber.isNotEmpty)
                          KarryamPlateBadge(vehicle.plateNumber),
                      ],
                    ),
                    SizedBox(height: tokens.space8),
                    Text(
                      facts.join('  •  '),
                      style: text.bodyMedium?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: tokens.space12),
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: tokens.accentSurface,
                  borderRadius: BorderRadius.circular(tokens.radiusSmall),
                ),
                child: Icon(
                  Icons.directions_car_filled_rounded,
                  color: tokens.accentText,
                ),
              ),
            ],
          ),
          SizedBox(height: tokens.space12),
          KarryamChip(
            _status(vehicle.status),
            tone: vehicle.status == 'active'
                ? KarryamTone.good
                : KarryamTone.neutral,
          ),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Vehicle registration', style: text.bodyMedium),
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Vehicle class'),
                  subtitle: Text(vehicle.vehicleClass),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Status'),
                  subtitle: Text(_status(vehicle.status)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
