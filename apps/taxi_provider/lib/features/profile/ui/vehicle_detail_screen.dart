import 'package:flutter/material.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/karryam_ui.dart';
import '../../auth/models/provider_auth_models.dart';
import '../../onboarding/data/onboarding_api.dart';
import 'vehicle_art.dart';
import 'vehicle_photos_screen.dart';

/// One of the driver's cars: what it is, its plate and whether it can take
/// trips. The details are read only: a car is checked when it is added, so
/// changes go through support. The driver keeps front, back and side photos
/// of the car up to date here; until there are any, a drawn taxi stands in.
///
/// Pops with true when the photos changed, so the caller can reload.
class VehicleDetailScreen extends StatefulWidget {
  const VehicleDetailScreen({
    super.key,
    required this.vehicle,
    this.api,
    this.onContactSupport,
  });

  final ProviderVehicle vehicle;

  /// Saves the car's photos. Photo controls are hidden when null.
  final OnboardingApi? api;

  /// Opens Help & support. Hidden when null.
  final VoidCallback? onContactSupport;

  @override
  State<VehicleDetailScreen> createState() => _VehicleDetailScreenState();
}

class _VehicleDetailScreenState extends State<VehicleDetailScreen> {
  late ProviderVehicle _vehicle = widget.vehicle;
  bool _changed = false;

  @override
  void didUpdateWidget(VehicleDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vehicle != widget.vehicle) _vehicle = widget.vehicle;
  }

  Future<void> _editPhotos() async {
    final api = widget.api;
    if (api == null) return;
    final saved = await Navigator.of(context).push<ProviderVehicle>(
      MaterialPageRoute(
        builder: (_) => VehiclePhotosScreen(vehicle: _vehicle, api: api),
      ),
    );
    if (saved == null || !mounted) return;
    setState(() {
      _vehicle = saved;
      _changed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final vehicle = _vehicle;
    final onContactSupport = widget.onContactSupport;
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final makeModel = [
      vehicle.make,
      vehicle.model,
    ].where((p) => p.trim().isNotEmpty).join(' ');
    final title = makeModel.isEmpty
        ? humanize(vehicle.vehicleClass)
        : makeModel;

    KarryamRowData fact(KarryamIconData icon, String label, String value) =>
        KarryamRowData(
          icon: icon,
          title: label,
          titleColor: tokens.textSecondary,
          showChevron: false,
          trailing: Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: KarryamType.size(
                18,
                weight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
          ),
        );

    return Scaffold(
      backgroundColor: tokens.canvas,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          28.kp,
          safe.top + 20.kp,
          28.kp,
          safe.bottom + 32.kp,
        ),
        children: [
          KarryamHeader(
            'Your car',
            onBack: () => Navigator.of(context).pop(_changed),
          ),
          SizedBox(height: 18.kp),
          KarryamCard(
            padding: EdgeInsets.fromLTRB(22.kp, 18.kp, 22.kp, 22.kp),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (vehicle.displayPhotoUrl.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20.kp),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ColoredBox(
                        color: tokens.surfaceRaised,
                        child: VehicleArt(photoUrl: vehicle.displayPhotoUrl),
                      ),
                    ),
                  )
                else
                  SizedBox(
                    height: 120.kp,
                    child: const VehicleArt(photoUrl: ''),
                  ),
                if (vehicle.displayPhotoUrl.isNotEmpty) ...[
                  SizedBox(height: 10.kp),
                  Row(
                    children: [
                      for (final (label, url) in [
                        ('Front', vehicle.photoFrontUrl),
                        ('Side', vehicle.photoSideUrl),
                        ('Back', vehicle.photoBackUrl),
                      ]) ...[
                        if (label != 'Front') SizedBox(width: 8.kp),
                        Expanded(
                          child: _Angle(label: label, url: url),
                        ),
                      ],
                    ],
                  ),
                ],
                if (widget.api != null) ...[
                  SizedBox(height: 14.kp),
                  KarryamAction(
                    vehicle.displayPhotoUrl.isEmpty
                        ? 'Add photos'
                        : 'Update photos',
                    kind: KarryamButtonKind.soft,
                    icon: KarryamIcons.camera,
                    height: 52,
                    onPressed: _editPhotos,
                  ),
                  if (!vehicle.hasPhotos) ...[
                    SizedBox(height: 10.kp),
                    const KarryamNotice(
                      'Add photos of the front, back and side of this car.',
                    ),
                  ],
                ],
                SizedBox(height: 16.kp),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KarryamType.h2(tokens.textPrimary),
                ),
                SizedBox(height: 10.kp),
                Wrap(
                  spacing: 10.kp,
                  runSpacing: 8.kp,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (vehicle.plateNumber.trim().isNotEmpty)
                      KarryamPlate(vehicle.plateNumber, fontSize: 16),
                    KarryamTag(
                      vehicle.isActive ? 'Active' : humanize(vehicle.status),
                      kind: vehicle.isActive
                          ? KarryamChipKind.mint
                          : KarryamChipKind.neutral,
                      fontSize: 15,
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: 12.kp),
          KarryamNotice(
            vehicle.isActive
                ? 'This car can take trips.'
                : 'This car can’t take trips until it is active again.',
            error: !vehicle.isActive,
          ),
          Padding(
            padding: EdgeInsets.only(top: 24.kp, bottom: 12.kp),
            child: Text(
              'Details',
              style: KarryamType.h3(
                tokens.textPrimary,
              ).copyWith(fontSize: 22.kp),
            ),
          ),
          KarryamListRows(rowPadding: 14, [
            if (vehicle.make.trim().isNotEmpty)
              fact(KarryamIcons.car, 'Make', vehicle.make.trim()),
            if (vehicle.model.trim().isNotEmpty)
              fact(KarryamIcons.car, 'Model', vehicle.model.trim()),
            if (vehicle.year != null)
              fact(KarryamIcons.calendar, 'Year', '${vehicle.year}'),
            if (vehicle.color.trim().isNotEmpty)
              fact(KarryamIcons.image, 'Colour', vehicle.color.trim()),
            fact(KarryamIcons.gauge, 'Class', humanize(vehicle.vehicleClass)),
            if (vehicle.seats > 0)
              fact(KarryamIcons.users, 'Seats', '${vehicle.seats}'),
            if (vehicle.plateNumber.trim().isNotEmpty)
              fact(KarryamIcons.idcard, 'Plate number', vehicle.plateNumber),
            if (vehicle.createdAt case final added?)
              fact(KarryamIcons.clock, 'Added', _date(added)),
          ]),
          if (onContactSupport != null) ...[
            SizedBox(height: 12.kp),
            KarryamListRows(rowPadding: 14, [
              KarryamRowData(
                icon: KarryamIcons.help,
                title: 'Something wrong here?',
                subtitle: 'Contact support to change your car details',
                onTap: onContactSupport,
              ),
            ]),
          ],
        ],
      ),
    );
  }
}

/// One labelled photo of the car, or a placeholder when that angle is
/// missing.
class _Angle extends StatelessWidget {
  const _Angle({required this.label, required this.url});

  final String label;
  final String url;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final has = url.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12.kp),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: ColoredBox(
              color: tokens.surfaceRaised,
              child: has
                  ? VehicleArt(photoUrl: url)
                  : Center(
                      child: KarryamIcon(
                        KarryamIcons.camera,
                        size: 22.kp,
                        color: tokens.textSecondary,
                      ),
                    ),
            ),
          ),
        ),
        SizedBox(height: 6.kp),
        Text(
          has ? label : '$label · missing',
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: KarryamType.size(14, color: tokens.textSecondary),
        ),
      ],
    );
  }
}

/// "14 Dec 2026".
String _date(DateTime at) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final local = at.toLocal();
  return '${local.day} ${months[local.month - 1]} ${local.year}';
}
