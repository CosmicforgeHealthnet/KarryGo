import '../../../../shared/design/customer_colors.dart';
import '../profile_design.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../auth/data/customer_auth_api.dart';
import '../../../auth/models/customer_auth_models.dart';
import '../../../hauling/data/places_api.dart';
import 'saved_location_form_screen.dart';

/// Figma 1777: list of saved locations with a "+ Add New" pill and
/// tappable cards. Tap a card to edit; long-press to delete.
class SavedLocationsScreen extends StatefulWidget {
  const SavedLocationsScreen({
    super.key,
    required this.session,
    required this.api,
    required this.placesApi,
  });

  final CustomerSession session;
  final CustomerAuthApi api;
  final PlacesApi placesApi;

  @override
  State<SavedLocationsScreen> createState() => _SavedLocationsScreenState();
}

class _SavedLocationsScreenState extends State<SavedLocationsScreen> {
  List<SavedLocation> _locations = [];
  bool _loading = true;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final locations = await widget.api.getSavedLocations(
        accessToken: widget.session.accessToken,
      );
      if (!mounted) return;
      setState(() {
        _locations = locations;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _openForm({SavedLocation? existing}) async {
    final result = await Navigator.of(context).push<Object>(
      ProfileRoute(
        builder: (_) => SavedLocationFormScreen(
          session: widget.session,
          api: widget.api,
          placesApi: widget.placesApi,
          existing: existing,
        ),
      ),
    );
    // Saved (pops a SavedLocation) or deleted (pops true) — either way reload.
    if (result != null && mounted) {
      showJourneyToast(
        context,
        result == true
            ? 'Place removed.'
            : existing == null
            ? 'Place saved. Ready for your next trip.'
            : 'Your place has been updated.',
      );
      _load();
    }
  }

  Future<void> _confirmDelete(SavedLocation location) async {
    final confirmed = await showJourneyConfirm(
      context,
      title: 'Remove this place?',
      message: '${location.title} will be removed from your saved places.',
      action: 'Remove place',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;

    try {
      await widget.api.deleteSavedLocation(
        accessToken: widget.session.accessToken,
        id: location.id,
      );
      if (!mounted) return;
      setState(() => _locations.removeWhere((l) => l.id == location.id));
      await showJourneyResponse(
        context,
        title: 'Place removed',
        message: 'This entry has been removed from your account.',
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      await showJourneyResponse(
        context,
        title: 'Could not remove entry',
        message: e.message,
        error: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) => JourneyPage(
    title: 'Your places.',
    subtitle:
        'Keep your usual stops close. Choose one whenever you book a trip or delivery.',
    onBack: () => Navigator.pop(context),
    action: 'Add a place',
    onAction: () => _openForm(),
    children: [
      if (_loading)
        Padding(
          padding: EdgeInsets.all(48),
          child: Center(
            child: CircularProgressIndicator(
              color: customerColor(
                context,
                journeyTeal,
                role: CustomerColorRole.surface,
              ),
            ),
          ),
        )
      else if (_error != null) ...[
        JourneyNotice(
          _error!.message,
          title: 'Your places could not be loaded',
          tone: JourneyTone.error,
        ),
        TextButton(onPressed: _load, child: const Text('Try again')),
      ] else if (_locations.isEmpty)
        ProfileEmptyState(
          places: true,
          title: 'Your favourite places, saved',
          message:
              'Add home, work or a regular stop to choose it faster next time.',
          action: 'Save your first place',
          onAction: () => _openForm(),
        )
      else ...[
        Row(
          children: [
            Expanded(
              child: Text(
                '${_locations.length} saved places',
                style: customerTextStyle(context, journeyBody),
              ),
            ),
            TextButton(onPressed: _load, child: const Text('Refresh')),
          ],
        ),
        for (final location in _locations)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: JourneyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: customerColor(
                            context,
                            const Color(0xFFE4F5EE),
                            role: CustomerColorRole.surface,
                          ),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: CustomerIcon(
                          location.title.toLowerCase().contains('home')
                              ? CustomerSymbol.home
                              : CustomerSymbol.pin,
                          size: 30,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          location.title,
                          style: customerTextStyle(
                            context,
                            journeyTitle,
                          ).copyWith(fontSize: 21),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove ${location.title}',
                        onPressed: () => _confirmDelete(location),
                        icon: const CustomerIcon(
                          CustomerSymbol.close,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    location.address,
                    style: customerTextStyle(context, journeyBody),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () => _openForm(existing: location),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Edit place', style: TextStyle(fontSize: 16)),
                        SizedBox(width: 10),
                        CustomerIcon(CustomerSymbol.arrow, size: 20),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ],
  );
}
