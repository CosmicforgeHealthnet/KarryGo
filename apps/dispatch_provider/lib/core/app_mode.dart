import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum AppMode { mock, live }

enum MockEntry { introduction, setup, dashboard }

/// Store builds always connect to the real account, including upgrades from a
/// debug installation that persisted a demo preference.
AppMode resolveAppMode({required bool releaseBuild, String? storedMode}) =>
    AppMode.live;

/// Real account connection. Old preview preferences are discarded at startup.
/// In-memory mock transports are available only through explicit test setup.
class AppModeConfig extends ChangeNotifier {
  AppModeConfig._();
  static final AppModeConfig instance = AppModeConfig._();

  static const _storageKey = 'app_mode_v1';

  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  static const _entryKey = 'dispatch_mock_entry_v2';
  static const _journeyKey = 'dispatch_mock_journey_v2';
  MockEntry _mockEntry = MockEntry.introduction;
  MockEntry get mockEntry => _mockEntry;
  Map<String, dynamic> _mockJourney = {};
  Map<String, dynamic> get mockJourney => Map.unmodifiable(_mockJourney);
  int _previewRevision = 0;
  int get previewRevision => _previewRevision;
  Future<void> _pendingSave = Future.value();

  bool _testMode = false;
  AppMode _current = AppMode.live;
  AppMode get current => _testMode && !kReleaseMode ? _current : AppMode.live;
  bool get isMock => current == AppMode.mock;
  bool get isLive => current == AppMode.live;

  /// Loads the persisted mode. Call this before runApp().
  Future<void> load() async {
    if (_testMode && !kReleaseMode) {
      await _pendingSave;
      return;
    }
    _current = AppMode.live;
    try {
      await _pendingSave;
      await _storage.delete(key: _entryKey);
      await _storage.delete(key: _journeyKey);
      await _storage.write(key: _storageKey, value: 'live');
    } catch (_) {
      /* Real accounts remain the default if storage is unavailable. */
    }
  }

  Future<void> setMode(AppMode mode, {MockEntry? mockEntry}) async {
    if ((!_testMode || kReleaseMode) && mode == AppMode.mock) return;
    final restartPreview = mode == AppMode.mock && mockEntry != null;
    if (_current == mode && !restartPreview) return;
    Future<void>? reset;
    if (restartPreview) {
      _mockEntry = mockEntry;
      reset = saveMockJourney({});
      _previewRevision++;
    }
    _current = mode;
    notifyListeners();
    try {
      await _storage.write(key: _storageKey, value: mode.name);
      await _storage.write(key: _entryKey, value: _mockEntry.name);
      await reset;
    } catch (_) {
      // Persist failure shouldn't break the UI — mode is already applied.
    }
  }

  Future<void> saveMockJourney(Map<String, dynamic> journey) {
    _mockJourney = Map.of(journey);
    final encoded = jsonEncode(journey);
    _pendingSave = _pendingSave.then((_) async {
      try {
        await _storage.write(key: _journeyKey, value: encoded);
      } catch (_) {}
    });
    return _pendingSave;
  }

  @visibleForTesting
  void resetMemoryForTesting() {
    _testMode = true;
    _pendingSave = Future.value();
    _mockJourney = {};
    _mockEntry = MockEntry.introduction;
    _current = AppMode.mock;
    _previewRevision = 0;
  }

  void toggle() {
    setMode(isMock ? AppMode.live : AppMode.mock);
  }
}
