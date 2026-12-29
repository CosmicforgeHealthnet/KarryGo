import '../../../../shared/location_address.dart';
import '../../../../shared/design/customer_colors.dart';
import '../profile_design.dart';
import '../../../mock/customer_mock_scope.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../auth/data/customer_auth_api.dart';
import '../../../auth/models/customer_auth_models.dart';
import '../../../hauling/data/places_api.dart';
import 'saved_location_map_picker_screen.dart';

/// Figma 1778 (empty) / 1782+1786 (filled): add or edit a saved location.
/// Pass [existing] to edit; otherwise creates a new location.
class SavedLocationFormScreen extends StatefulWidget {
  const SavedLocationFormScreen({
    super.key,
    required this.session,
    required this.api,
    required this.placesApi,
    this.existing,
    this.initialLocation,
  });

  final CustomerSession session;
  final CustomerAuthApi api;
  final PlacesApi placesApi;
  final SavedLocation? existing;
  final SavedLocationPickResult? initialLocation;

  @override
  State<SavedLocationFormScreen> createState() =>
      _SavedLocationFormScreenState();
}

class _SavedLocationFormScreenState extends State<SavedLocationFormScreen> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _descriptionCtrl;

  String _address = '';
  double _latitude = 0;
  double _longitude = 0;
  bool _saving = false;
  bool _deleting = false;
  String? _error;

  bool get _isEdit => widget.existing != null;

  bool get _hasPin => !(_latitude == 0 && _longitude == 0);

  bool get _canSave =>
      !_saving &&
      !_deleting &&
      _titleCtrl.text.trim().isNotEmpty &&
      isReadableAddress(_address) &&
      _hasPin;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final mock = widget.placesApi is MockPlacesApi;
    final initial = widget.initialLocation;
    _titleCtrl = TextEditingController(
      text:
          existing?.title ??
          (initial != null
              ? _placeName(initial.address)
              : mock
              ? 'Gym'
              : ''),
    );
    _addressCtrl = TextEditingController(
      text:
          existing?.address ??
          initial?.address ??
          (mock ? '12 Admiralty Way, Lekki, Lagos' : ''),
    );
    _descriptionCtrl = TextEditingController(
      text: existing?.description ?? (mock ? 'Main entrance' : ''),
    );
    _address =
        existing?.address ??
        initial?.address ??
        (mock ? '12 Admiralty Way, Lekki, Lagos' : '');
    if (!isReadableAddress(_address)) {
      _address = '';
      _addressCtrl.clear();
    }
    _latitude = existing?.latitude ?? initial?.latitude ?? (mock ? 6.4474 : 0);
    _longitude =
        existing?.longitude ?? initial?.longitude ?? (mock ? 3.4723 : 0);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _addressCtrl.dispose();
    _descriptionCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickLocation() async {
    final result = await Navigator.of(context).push<SavedLocationPickResult>(
      ProfileRoute(
        builder: (_) => SavedLocationMapPickerScreen(
          placesApi: widget.placesApi,
          initialAddress: _address.isEmpty ? null : _address,
          initialLatLng: (_latitude == 0 && _longitude == 0)
              ? null
              : LatLng(_latitude, _longitude),
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _address = result.address;
      _addressCtrl.text = result.address;
      _latitude = result.latitude;
      _longitude = result.longitude;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final existing = widget.existing;
      final SavedLocation saved;
      if (existing == null) {
        saved = await widget.api.addSavedLocation(
          accessToken: widget.session.accessToken,
          title: _titleCtrl.text.trim(),
          address: _address,
          latitude: _latitude,
          longitude: _longitude,
          description: _descriptionCtrl.text.trim(),
        );
      } else {
        saved = await widget.api.updateSavedLocation(
          accessToken: widget.session.accessToken,
          id: existing.id,
          title: _titleCtrl.text.trim(),
          address: _address,
          latitude: _latitude,
          longitude: _longitude,
          description: _descriptionCtrl.text.trim(),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null) return;

    final confirmed = await showJourneyConfirm(
      context,
      title: 'Remove this place?',
      message: '${existing.title} will be removed from your saved places.',
      action: 'Remove place',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      await widget.api.deleteSavedLocation(
        accessToken: widget.session.accessToken,
        id: existing.id,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => JourneyPage(
    title: widget.initialLocation != null
        ? 'Confirm delivery address'
        : _isEdit
        ? 'A familiar place.'
        : 'Somewhere you know.',
    subtitle:
        'Give this place a name. We will keep the address ready for your next booking.',
    onBack: _saving || _deleting ? null : () => Navigator.pop(context),
    action: _isEdit ? 'Save changes' : 'Save place',
    onAction: _canSave ? _save : null,
    busy: _saving || _deleting,
    children: [
      JourneyCard(
        onTap: _saving || _deleting ? null : _pickLocation,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CustomerIcon(CustomerSymbol.pin, size: 58),
            const SizedBox(height: 24),
            Text(
              _hasPin ? 'Right here.' : 'Find this place',
              style: customerTextStyle(
                context,
                journeyTitle,
              ).copyWith(fontSize: 25),
            ),
            const SizedBox(height: 12),
            Text(
              _address.isNotEmpty
                  ? _address
                  : _hasPin
                  ? 'Enter the street address below for this map pin.'
                  : 'Search for an address or choose a spot on the map.',
              style: customerTextStyle(context, journeyBody),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Text(
                  'Choose on map',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: customerColor(
                      context,
                      journeyInk,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
                SizedBox(width: 12),
                CustomerIcon(CustomerSymbol.arrow),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 26),
      JourneyField(
        label: 'Name this place',
        hint: 'Home, work or your favourite stop',
        controller: _titleCtrl,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 20),
      JourneyField(
        label: 'Street address',
        hint: 'House number, street and area',
        controller: _addressCtrl,
        onChanged: (value) => setState(() => _address = value.trim()),
      ),
      const SizedBox(height: 20),
      JourneyField(
        label: 'Finding you (optional)',
        hint: 'An entrance, landmark or apartment number',
        controller: _descriptionCtrl,
        maxLines: 3,
      ),
      const SizedBox(height: 24),
      const JourneyNotice(
        'Choose the exact spot on the map so your driver knows where to meet you.',
      ),
      if (_error != null) ...[
        const SizedBox(height: 18),
        JourneyNotice(_error!, tone: JourneyTone.error),
      ],
      if (_isEdit)
        Padding(
          padding: const EdgeInsets.only(top: 20),
          child: TextButton(
            onPressed: _saving || _deleting ? null : _delete,
            child: Text(
              'Remove this place',
              style: TextStyle(
                fontSize: 16,
                color: customerColor(
                  context,
                  Color(0xFF9D352F),
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// A short name for a place saved from where the customer is: the first part
/// of its address ("12 Admiralty Way"), or empty for them to name it.
String _placeName(String address) {
  final first = address.split(',').first.trim();
  return first.length >= 3 ? first : '';
}
