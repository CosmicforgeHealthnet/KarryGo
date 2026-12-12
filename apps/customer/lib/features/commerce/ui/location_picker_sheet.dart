import '../../profile/ui/saved_locations/saved_location_map_picker_screen.dart';
import '../../../shared/location_address.dart';
import '../../../shared/design/customer_colors.dart';
import '../../mock/customer_mock_scope.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../auth/models/customer_auth_models.dart';
import '../../profile/ui/saved_locations/saved_location_form_screen.dart';
import '../state/commerce_controller.dart';
import 'commerce_scope.dart';
import 'widgets/commerce_widgets.dart';

/// Lets the customer choose where to shop for: a saved address, their current
/// position, or a new address saved to their profile.
Future<BrowseLocation?> showLocationPicker(
  BuildContext context,
  CommerceScope scope,
) {
  return showModalBottomSheet<BrowseLocation>(
    context: context,
    isScrollControlled: true,
    backgroundColor: customerColor(
      context,
      Colors.white,
      role: CustomerColorRole.surface,
    ),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _LocationPicker(scope: scope),
  );
}

BrowseLocation browseLocationFor(SavedLocation saved) => BrowseLocation(
  latitude: saved.latitude,
  longitude: saved.longitude,
  label: saved.title.isNotEmpty ? saved.title : saved.address,
  savedLocationId: saved.id,
);

class _LocationPicker extends StatefulWidget {
  const _LocationPicker({required this.scope});

  final CommerceScope scope;

  @override
  State<_LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends State<_LocationPicker> {
  late Future<List<SavedLocation>> _saved = widget.scope.controller
      .loadSavedLocations();
  bool _locating = false;
  String? _error;

  Future<void> _useCurrentLocation() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      if (CustomerMockScope.maybeOf(context) != null) {
        Navigator.of(context).pop(
          const BrowseLocation(
            latitude: 6.4474,
            longitude: 3.4723,
            label: 'Lekki, Lagos',
            savedLocationId: 'home',
          ),
        );
        return;
      }
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw 'Turn on location services to use your current location.';
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw 'Allow location access to use your current location.';
      }
      final position = await Geolocator.getCurrentPosition();
      String? label;
      try {
        label = await widget.scope.placesApi.reverseGeocode(
          position.latitude,
          position.longitude,
        );
      } catch (_) {
        // Keep the real GPS pin when address lookup is unavailable.
      }
      if (!mounted) return;
      final session = widget.scope.controller.session;
      if (session == null) return;
      final saved = await Navigator.of(context).push<Object?>(
        MaterialPageRoute(
          builder: (_) => SavedLocationFormScreen(
            session: session,
            api: widget.scope.authApi,
            placesApi: widget.scope.placesApi,
            initialLocation: SavedLocationPickResult(
              address: label != null && isReadableAddress(label) ? label : '',
              latitude: position.latitude,
              longitude: position.longitude,
            ),
          ),
        ),
      );
      if (!mounted) return;
      if (saved is SavedLocation) {
        Navigator.of(context).pop(browseLocationFor(saved));
      }
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is String ? error : 'Could not get your location.',
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _chooseSaved(SavedLocation location) async {
    if (isReadableAddress(location.address)) {
      Navigator.of(context).pop(browseLocationFor(location));
      return;
    }
    final session = widget.scope.controller.session;
    if (session == null) return;
    final saved = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (_) => SavedLocationFormScreen(
          session: session,
          api: widget.scope.authApi,
          placesApi: widget.scope.placesApi,
          existing: location,
        ),
      ),
    );
    if (mounted && saved is SavedLocation) {
      Navigator.of(context).pop(browseLocationFor(saved));
    }
  }

  Future<void> _addAddress() async {
    final session = widget.scope.controller.session;
    if (session == null) return;
    final saved = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (_) => SavedLocationFormScreen(
          session: session,
          api: widget.scope.authApi,
          placesApi: widget.scope.placesApi,
        ),
      ),
    );
    if (!mounted) return;
    if (saved is SavedLocation) {
      Navigator.of(context).pop(browseLocationFor(saved));
    } else {
      final savedLocations = widget.scope.controller.loadSavedLocations();
      setState(() {
        _saved = savedLocations;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.75,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Deliver to',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: _locating
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        Icons.my_location,
                        color: customerColor(
                          context,
                          CustomerFigmaColors.primary,
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                title: const Text('Use my current location'),
                onTap: _locating ? null : _useCurrentLocation,
              ),
              if (_error != null) InlineError(_error!),
              const Divider(),
              Flexible(
                child: FutureBuilder<List<SavedLocation>>(
                  future: _saved,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: CommerceMessage.loading(),
                      );
                    }
                    final locations = snapshot.data ?? const <SavedLocation>[];
                    if (locations.isEmpty) {
                      return Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'No saved addresses yet.',
                          style: TextStyle(
                            color: customerColor(
                              context,
                              CustomerFigmaColors.muted,
                              role: CustomerColorRole.foreground,
                            ),
                          ),
                        ),
                      );
                    }
                    return ListView(
                      shrinkWrap: true,
                      children: [
                        for (final location in locations)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              Icons.bookmark_outline,
                              color: customerColor(
                                context,
                                CustomerFigmaColors.primary,
                                role: CustomerColorRole.foreground,
                              ),
                            ),
                            title: Text(
                              location.title.isNotEmpty
                                  ? location.title
                                  : location.address,
                            ),
                            subtitle: Text(
                              location.address,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => _chooseSaved(location),
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              FigmaSecondaryButton(
                label: 'Add a new address',
                onPressed: _addAddress,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
