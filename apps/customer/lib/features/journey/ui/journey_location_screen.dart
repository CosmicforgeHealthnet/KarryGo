import '../../../shared/location_address.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../auth/models/customer_auth_models.dart';
import '../../hauling/data/places_api.dart';
import '../../hauling/ui/widgets/hauling_map_widget.dart';
import '../../profile/ui/saved_locations/saved_location_map_picker_screen.dart';

class JourneyLocationScreen extends StatefulWidget {
  const JourneyLocationScreen({
    super.key,
    required this.pickup,
    required this.dropoff,
    required this.pickupLat,
    required this.pickupLng,
    required this.dropoffLat,
    required this.dropoffLng,
    required this.placesApi,
    required this.onPickup,
    required this.onDropoff,
    required this.onContinue,
    required this.onBack,
    this.savedLoader,
    this.busy = false,
    this.error,
    this.delivery = false,
    this.truck = false,
  });
  final String pickup, dropoff;
  final double pickupLat, pickupLng, dropoffLat, dropoffLng;
  final PlacesApi placesApi;
  final void Function(String, double, double) onPickup, onDropoff;
  final VoidCallback onContinue, onBack;
  final Future<List<SavedLocation>> Function()? savedLoader;
  final bool busy, delivery, truck;
  final String? error;
  @override
  State<JourneyLocationScreen> createState() => _JourneyLocationScreenState();
}

class _JourneyLocationScreenState extends State<JourneyLocationScreen> {
  List<SavedLocation> _saved = [];
  String? _savedError;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final saved = await widget.savedLoader?.call();
      if (mounted) {
        setState(() {
          _saved = saved ?? [];
          _savedError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _savedError =
              'Your saved places could not be loaded. You can still search for an address.',
        );
      }
    }
  }

  Future<void> _pick(bool pickup) async {
    final lat = pickup ? widget.pickupLat : widget.dropoffLat;
    final lng = pickup ? widget.pickupLng : widget.dropoffLng;
    final result = await Navigator.push<SavedLocationPickResult>(
      context,
      MaterialPageRoute(
        builder: (_) => SavedLocationMapPickerScreen(
          placesApi: widget.placesApi,
          initialAddress: pickup ? widget.pickup : widget.dropoff,
          initialLatLng: lat == 0 && lng == 0 ? null : LatLng(lat, lng),
          // Your current location is a pickup, never a destination.
          allowCurrentLocation: pickup,
        ),
      ),
    );
    if (result == null || !mounted) return;
    (pickup ? widget.onPickup : widget.onDropoff)(
      result.address,
      result.latitude,
      result.longitude,
    );
  }

  Widget _stop(String label, String value, bool pickup) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    // A filled dot for where it starts, a ring for where it goes.
    leading: Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: .12),
        shape: BoxShape.circle,
      ),
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: pickup ? Theme.of(context).colorScheme.primary : null,
          border: Border.all(
            color: Theme.of(context).colorScheme.primary,
            width: 3,
          ),
        ),
      ),
    ),
    title: Text(
      label,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
    subtitle: Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Text(
        isReadableAddress(value) ? readableAddress(value) : 'Choose an address',
        style: TextStyle(
          fontSize: 16,
          height: 1.4,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    ),
    trailing: const CustomerIcon(CustomerSymbol.search, size: 18),
    onTap: widget.busy ? null : () => _pick(pickup),
  );
  @override
  Widget build(BuildContext context) {
    final ready =
        isReadableAddress(widget.pickup) &&
        isReadableAddress(widget.dropoff) &&
        (widget.pickupLat != 0 || widget.pickupLng != 0) &&
        (widget.dropoffLat != 0 || widget.dropoffLng != 0);
    return JourneyPage(
      title: widget.truck
          ? 'Book a truck'
          : widget.delivery
          ? 'Send a parcel'
          : 'Book a ride',
      subtitle: widget.delivery
          ? 'Choose pickup and delivery addresses.'
          : 'Choose pickup and destination addresses.',
      step: 1,
      steps: widget.truck ? 4 : 3,
      onBack: widget.onBack,
      action: widget.delivery ? 'Continue' : 'See available rides',
      onAction: ready ? widget.onContinue : null,
      busy: widget.busy,
      children: [
        Material(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _stop('Pickup', widget.pickup, true),
              const Divider(height: 1, indent: 52),
              _stop(
                widget.delivery ? 'Deliver to' : 'Destination',
                widget.dropoff,
                false,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: SizedBox(
            height: 220,
            child: HaulingMapWidget(
              pickupLatLng: widget.pickupLat == 0 && widget.pickupLng == 0
                  ? null
                  : LatLng(widget.pickupLat, widget.pickupLng),
              dropoffLatLng: widget.dropoffLat == 0 && widget.dropoffLng == 0
                  ? null
                  : LatLng(widget.dropoffLat, widget.dropoffLng),
              showControls: false,
            ),
          ),
        ),
        if (_saved.isNotEmpty) ...[
          const SizedBox(height: 28),
          const JourneyHeading('Saved places'),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final place in _saved)
                ActionChip(
                  avatar: const CustomerIcon(CustomerSymbol.pin, size: 19),
                  label: Text(
                    place.title,
                    style: const TextStyle(fontSize: 15),
                  ),
                  onPressed: widget.busy
                      ? null
                      : () => widget.onDropoff(
                          place.address,
                          place.latitude,
                          place.longitude,
                        ),
                ),
            ],
          ),
        ],
        if (_savedError != null) ...[
          const SizedBox(height: 18),
          JourneyNotice(_savedError!, tone: JourneyTone.warning),
          TextButton(
            onPressed: _load,
            child: const Text('Reload saved places'),
          ),
        ],
        if (widget.error != null) ...[
          const SizedBox(height: 18),
          JourneyNotice(widget.error!, tone: JourneyTone.error),
        ],
      ],
    );
  }
}
