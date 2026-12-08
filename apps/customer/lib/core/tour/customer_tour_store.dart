import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persists the "first-login guided tour seen" flag in secure storage, matching
/// the storage backend the customer app already uses for its session.
class SecureCustomerTourStore implements TourStore {
  SecureCustomerTourStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static String _key(String tourId) => 'customer.tour.seen.$tourId';

  @override
  Future<bool> hasSeen(String tourId) async {
    final value = await _storage.read(key: _key(tourId));
    return value == 'true';
  }

  @override
  Future<void> markSeen(String tourId) {
    return _storage.write(key: _key(tourId), value: 'true');
  }

  @override
  Future<void> reset(String tourId) {
    return _storage.delete(key: _key(tourId));
  }
}
