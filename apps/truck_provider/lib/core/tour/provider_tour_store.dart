import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists the "first-login guided tour seen" flag in shared preferences,
/// matching the storage backend the truck-provider app already uses.
class PrefsProviderTourStore implements TourStore {
  static String _key(String tourId) => 'tp_tour_seen_$tourId';

  @override
  Future<bool> hasSeen(String tourId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key(tourId)) ?? false;
  }

  @override
  Future<void> markSeen(String tourId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(tourId), true);
  }

  @override
  Future<void> reset(String tourId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(tourId));
  }
}
