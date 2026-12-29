import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/driver_models.dart';

/// Keeps the driver signed in across launches, and remembers the mode they
/// were in so the app reopens there.
abstract interface class DriverSessionStore {
  Future<DriverTokens?> readTokens();
  Future<void> writeTokens(DriverTokens tokens);
  Future<DriverLine?> readLastMode();
  Future<void> writeLastMode(DriverLine? line);

  /// Forgets everything (signing out).
  Future<void> clear();
}

class SecureDriverSessionStore implements DriverSessionStore {
  SecureDriverSessionStore()
    : _storage = const FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true),
      );

  static const _sessionKey = 'karryam_driver.session';
  static const _lastModeKey = 'karryam_driver.last_mode';

  final FlutterSecureStorage _storage;

  // Every read and write is best-effort: an unreadable keychain must not
  // brick the app, it only costs a sign-in.

  @override
  Future<DriverTokens?> readTokens() async {
    try {
      final raw = await _storage.read(key: _sessionKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return DriverTokens.fromStorage(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeTokens(DriverTokens tokens) async {
    try {
      await _storage.write(key: _sessionKey, value: jsonEncode(tokens.toStorage()));
    } catch (_) {}
  }

  @override
  Future<DriverLine?> readLastMode() async {
    try {
      return DriverLine.fromWire(await _storage.read(key: _lastModeKey));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeLastMode(DriverLine? line) async {
    try {
      if (line == null) {
        await _storage.delete(key: _lastModeKey);
      } else {
        await _storage.write(key: _lastModeKey, value: line.wire);
      }
    } catch (_) {}
  }

  @override
  Future<void> clear() async {
    try {
      await Future.wait([
        _storage.delete(key: _sessionKey),
        _storage.delete(key: _lastModeKey),
      ]);
    } catch (_) {}
  }
}

/// In-memory store for tests.
class MemoryDriverSessionStore implements DriverSessionStore {
  DriverTokens? tokens;
  DriverLine? lastMode;

  @override
  Future<DriverTokens?> readTokens() async => tokens;

  @override
  Future<void> writeTokens(DriverTokens value) async => tokens = value;

  @override
  Future<DriverLine?> readLastMode() async => lastMode;

  @override
  Future<void> writeLastMode(DriverLine? line) async => lastMode = line;

  @override
  Future<void> clear() async {
    tokens = null;
    lastMode = null;
  }
}
