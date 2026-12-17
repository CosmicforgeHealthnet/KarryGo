import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/auth/models/customer_auth_models.dart';
import '../../features/support/data/support_api.dart';
import '../../features/support/ui/new_complaint_screen.dart';

/// Gives any screen the support client and the signed-in session, so trip
/// screens can raise SOS and reports without threading them through every
/// booking controller.
class CustomerSupportScope extends InheritedWidget {
  const CustomerSupportScope({
    super.key,
    required this.supportApi,
    required this.session,
    required super.child,
  });

  final SupportApi supportApi;
  final CustomerSession? Function() session;

  static CustomerSupportScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CustomerSupportScope>();

  @override
  bool updateShouldNotify(CustomerSupportScope oldWidget) =>
      supportApi != oldWidget.supportApi || session != oldWidget.session;
}

const _emergencyNumber = '112';

void _notify(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// Opens the dialler for [phone]. Says so when the driver's number is not
/// available yet instead of silently doing nothing.
Future<void> callPhone(BuildContext context, String? phone) async {
  final number = phone?.trim() ?? '';
  if (number.isEmpty) {
    _notify(context, 'The number is not available yet.');
    return;
  }
  if (!await launchUrl(Uri(scheme: 'tel', path: number))) {
    if (context.mounted) _notify(context, 'Could not open the phone app.');
  }
}

/// Opens the system share sheet with the trip details.
Future<void> shareTrip(BuildContext context, String text) async {
  final box = context.findRenderObject() as RenderBox?;
  await SharePlus.instance.share(
    ShareParams(
      text: text,
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    ),
  );
}

/// Confirms, alerts the support team with the trip and location, then dials
/// the emergency number. The call is never blocked by the alert failing.
Future<void> triggerSos(
  BuildContext context, {
  required String serviceType,
  String? bookingReference,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Emergency'),
      content: const Text(
        'We will alert our safety team with your trip and location, then call '
        '$_emergencyNumber.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFC62828),
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Call for help'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  final scope = CustomerSupportScope.maybeOf(context);
  final session = scope?.session();
  if (scope != null && session != null) {
    // Best-effort and not awaited before dialling: help comes first.
    () async {
      Position? position;
      try {
        position = await Geolocator.getLastKnownPosition();
      } catch (_) {}
      try {
        await scope.supportApi.sendSos(
          accessToken: session.accessToken,
          serviceType: serviceType,
          description: bookingReference == null
              ? 'SOS from the app'
              : 'SOS during booking $bookingReference',
          latitude: position?.latitude,
          longitude: position?.longitude,
        );
      } catch (_) {}
    }();
  }
  if (!await launchUrl(Uri(scheme: 'tel', path: _emergencyNumber))) {
    if (context.mounted)
      _notify(context, 'Could not open the phone app. Dial $_emergencyNumber.');
  }
}

/// Opens a support complaint already tied to this booking.
Future<void> reportTripProblem(
  BuildContext context, {
  required String serviceType,
  required String bookingReference,
}) async {
  final scope = CustomerSupportScope.maybeOf(context);
  final session = scope?.session();
  if (scope == null || session == null) {
    _notify(context, 'Please sign in again to contact support.');
    return;
  }
  final created = await Navigator.of(context).push<Object?>(
    MaterialPageRoute(
      builder: (_) => NewComplaintScreen(
        session: session,
        supportApi: scope.supportApi,
        initialServiceType: serviceType,
        initialBookingReference: bookingReference,
      ),
    ),
  );
  if (created != null && context.mounted) {
    _notify(context, 'Thanks. Our support team will get back to you.');
  }
}
