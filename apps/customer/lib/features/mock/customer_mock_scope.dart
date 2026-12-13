import 'package:flutter/material.dart';
import '../hauling/data/places_api.dart';
import 'customer_mock_backend.dart';
import 'package:image_picker/image_picker.dart';
import '../media/data/media_upload_service.dart';
import '../media/models/media_upload_result.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';

class CustomerMockScope extends InheritedWidget {
  const CustomerMockScope({
    super.key,
    required this.backend,
    required super.child,
  });
  final CustomerMockBackend backend;
  static CustomerMockBackend? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CustomerMockScope>()?.backend;
  @override
  bool updateShouldNotify(CustomerMockScope oldWidget) =>
      backend != oldWidget.backend;
}

class MockPlacesApi extends PlacesApi {
  const MockPlacesApi() : super(apiKey: 'mock');
  @override
  Future<List<PlaceSuggestion>> autocomplete(String query) async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    return [
      PlaceSuggestion(
        placeId: 'home',
        description: query.trim().isEmpty
            ? '12 Admiralty Way, Lekki, Lagos'
            : '$query, Lekki, Lagos',
      ),
      const PlaceSuggestion(
        placeId: 'work',
        description: '14 Akin Adesola Street, Victoria Island, Lagos',
      ),
    ];
  }

  @override
  Future<({double lat, double lng})?> getLatLng(String placeId) async =>
      placeId == 'work'
      ? (lat: 6.4281, lng: 3.4219)
      : (lat: 6.4474, lng: 3.4723);
  @override
  Future<String?> reverseGeocode(double lat, double lng) async =>
      '12 Admiralty Way, Lekki, Lagos';
}

Future<void> showCustomerMockControls(
  BuildContext context,
  CustomerMockBackend backend, {
  VoidCallback? onRefresh,
  VoidCallback? onReplay,
  VoidCallback? onLive,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: AnimatedBuilder(
      animation: backend,
      builder: (context, _) => SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Developer preview',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'All data stays on this device. No real bookings or payments are made.',
              ),
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.science_outlined),
                title: Text('Mock Data Mode'),
                subtitle: Text('Using the isolated local backend'),
                trailing: Icon(Icons.check_circle_outline),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    label: const Text('Populated'),
                    onPressed: () => backend.update(() {
                      backend.empty = false;
                      backend.offline = false;
                      backend.unavailable = false;
                      backend.lowBalance = false;
                      backend.latency = const Duration(milliseconds: 450);
                      backend.failNextService = null;
                    }),
                  ),
                  ActionChip(
                    label: const Text('Empty lists'),
                    onPressed: () => backend.update(() {
                      backend.empty = true;
                      backend.offline = false;
                      backend.unavailable = false;
                      backend.lowBalance = false;
                      backend.latency = const Duration(milliseconds: 450);
                      backend.failNextService = null;
                    }),
                  ),
                  ActionChip(
                    label: const Text('Slow loading'),
                    onPressed: () => backend.update(() {
                      backend.empty = false;
                      backend.offline = false;
                      backend.latency = const Duration(seconds: 8);
                      backend.failNextService = null;
                    }),
                  ),
                  ActionChip(
                    label: const Text('Commerce error'),
                    onPressed: () => backend.update(() {
                      backend.offline = false;
                      backend.latency = const Duration(milliseconds: 450);
                      backend.failNextService = 'commerce';
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Offline'), subtitle: const Text('Simulate loss of network connection'), value: backend.offline, onChanged: (v) => backend.update(() => backend.offline = v)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Empty lists'),
                subtitle: const Text(
                  'Trips, stores, notifications and transactions',
                ),
                value: backend.empty,
                onChanged: (v) => backend.update(() => backend.empty = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('No availability'),
                subtitle: const Text(
                  'No drivers, closed stores or unavailable stock',
                ),
                value: backend.unavailable,
                onChanged: (v) => backend.update(() => backend.unavailable = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Low wallet balance'),
                value: backend.lowBalance,
                onChanged: (v) => backend.update(() => backend.lowBalance = v),
              ),
              DropdownButtonFormField<String>(
                initialValue: backend.failNextService,
                decoration: const InputDecoration(
                  labelText: 'Fail the next request',
                ),
                items: [
                  for (final service in [
                    'customer',
                    'taxi',
                    'dispatch',
                    'hauling',
                    'commerce',
                    'wallet',
                    'media',
                    'support',
                  ])
                    DropdownMenuItem(value: service, child: Text(service)),
                ],
                onChanged: (value) =>
                    backend.update(() => backend.failNextService = value),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  backend.advanceTrips();
                  onRefresh?.call();
                  Navigator.pop(context);
                },
                child: const Text('Advance trips and orders'),
              ),
              OutlinedButton(
                onPressed: backend.orders.isEmpty
                    ? null
                    : () {
                        backend.requestReplacement();
                        Navigator.pop(context);
                      },
                child: const Text('Simulate an unavailable order item'),
              ),
              TextButton(
                onPressed: () {
                  onRefresh?.call();
                  Navigator.pop(context);
                },
                child: const Text('Apply and refresh'),
              ),
              if (onReplay != null)
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    onReplay();
                  },
                  child: const Text('Restart onboarding'),
                ),
              if (onLive != null)
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    onLive();
                  },
                  child: const Text('Switch to Live'),
                ),
            ],
          ),
        ),
      ),
    ),
  ),
);

class MockRouteMap extends StatelessWidget {
  const MockRouteMap({super.key});
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF1c1e22)
        : const Color(0xFFEBF0E9),
    child: CustomPaint(
      painter: _RoutePainter(
        dark: Theme.of(context).brightness == Brightness.dark,
      ),
      child: const SizedBox.expand(),
    ),
  );
}

class _RoutePainter extends CustomPainter {
  const _RoutePainter({required this.dark});
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..strokeCap = StrokeCap.round;
    for (var i = -2; i < 12; i++) {
      canvas.drawLine(
        Offset(i * 70.0, -40),
        Offset(i * 70.0 + 130, size.height + 40),
        p
          ..color = dark ? const Color(0xFF35473C) : Colors.white
          ..strokeWidth = 12,
      );
      canvas.drawLine(
        Offset(0, i * 90.0),
        Offset(size.width, i * 90.0 - 60),
        p
          ..color = dark ? const Color(0xFF35473C) : Colors.white
          ..strokeWidth = 9,
      );
    }
    final route = Path()
      ..moveTo(size.width * .28, size.height * .65)
      ..lineTo(size.width * .22, size.height * .43)
      ..lineTo(size.width * .65, size.height * .38)
      ..lineTo(size.width * .72, size.height * .22);
    canvas.drawPath(
      route,
      p
        ..color = const Color(0xFF00BFAE)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6,
    );
    p.style = PaintingStyle.fill;
    for (final point in [
      Offset(size.width * .28, size.height * .65),
      Offset(size.width * .72, size.height * .22),
    ]) {
      canvas.drawCircle(point, 10, p..color = const Color(0xFF092339));
      canvas.drawCircle(point, 4, p..color = Colors.white);
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width * .46, size.height * .40),
          width: 25,
          height: 15,
        ),
        const Radius.circular(5),
      ),
      p..color = const Color(0xFF092339),
    );
  }

  @override
  bool shouldRepaint(_RoutePainter oldDelegate) => dark != oldDelegate.dark;
}

class MockMediaUploadService extends MediaUploadService {
  MockMediaUploadService({required super.api, required this.backend});
  final CustomerMockBackend backend;
  @override
  bool get isSimulated => true;
  @override
  Future<MediaUploadResult?> pickAndUpload({
    required String ownerId,
    required String purpose,
    required ImageSource source,
  }) => _upload();
  @override
  Future<MediaUploadResult> uploadFromBytes({
    required String ownerId,
    required String purpose,
    required String filename,
    required List<int> bytes,
    String contentType = 'image/jpeg',
  }) => _upload();
  Future<MediaUploadResult> _upload() async {
    await Future<void>.delayed(backend.latency);
    if (backend.failNextService == 'media') {
      backend.failNextService = null;
      throw const ApiException(
        code: ApiErrorCode.unknown,
        message: 'Your photo could not be uploaded. Please try again.',
      );
    }
    return const MediaUploadResult(
      id: 'mock-photo',
      url: 'mock://profile-photo',
    );
  }
}
