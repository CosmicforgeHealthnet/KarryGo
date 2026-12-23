import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/karryam_ui.dart';
import '../../../core/widgets/trip_action_sheet.dart';
import '../data/support_api.dart';

/// Emergency options during a trip: call 112, or alert Karryam support with
/// the driver's location (it goes to the top of their queue).
Future<void> showSosSheet(
  BuildContext context, {
  required SupportApi api,
  required String tripId,
}) {
  return showTripActionSheet<void>(
    context,
    (_) => _SosSheet(api: api, tripId: tripId),
  );
}

class _SosSheet extends StatefulWidget {
  const _SosSheet({required this.api, required this.tripId});
  final SupportApi api;
  final String tripId;

  @override
  State<_SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<_SosSheet> {
  bool _sending = false;
  bool _sent = false;
  bool _callFailed = false;
  bool _sharedLocation = false;

  Future<void> _call() async {
    final opened = await launchUrl(
      Uri(scheme: 'tel', path: '112'),
    ).catchError((_) => false);
    if (!opened && mounted) {
      setState(() => _callFailed = true);
    }
  }

  Future<void> _alert() async {
    setState(() => _sending = true);
    double? lat, lng;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const LocationServiceDisabledException();
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          timeLimit: Duration(seconds: 8),
        ),
      );
      lat = pos.latitude;
      lng = pos.longitude;
    } catch (_) {
      // Send the alert without a location rather than not at all.
    }
    try {
      await widget.api.sos(
        description: 'Driver SOS during trip ${widget.tripId}',
        lat: lat,
        lng: lng,
      );
      if (mounted) {
        setState(() {
          _sent = true;
          _sharedLocation = lat != null && lng != null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) showApiError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return TripActionSheet(
      icon: KarryamIcons.shieldalert,
      iconColor: tokens.danger,
      iconSize: 40,
      haloSize: 100,
      title: 'Are you in danger?',
      action: 'Call emergency services (112)',
      actionIcon: KarryamIcons.phone,
      onAction: _call,
      description: _callFailed
          ? 'Could not open the phone app. Dial 112 directly.'
          : 'Your trip details and location are shared when you call.',
      secondary: _sent
          ? KarryamCard(
              radius: 24,
              padding: EdgeInsets.all(18.kp),
              child: Text(
                _sharedLocation
                    ? 'Karryam support has your alert and location.'
                    : 'Karryam support has your alert. Your location was unavailable.',
                textAlign: TextAlign.center,
                style: KarryamType.size(17, color: tokens.textPrimary),
              ),
            )
          : KarryamAction(
              _sending ? 'Sending alert…' : 'Alert Karryam support',
              kind: KarryamButtonKind.soft,
              icon: KarryamIcons.headset,
              busy: _sending,
              onPressed: _sending ? null : _alert,
            ),
      showClose: true,
    );
  }
}
