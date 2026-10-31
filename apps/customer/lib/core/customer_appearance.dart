import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class CustomerAppearanceController extends ChangeNotifier {
  CustomerAppearanceController({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;
  static const _key = 'customer.appearance';
  ThemeMode _mode = ThemeMode.system;
  ThemeMode get mode => _mode;
  int _revision = 0;
  bool _disposed = false;
  Future<void> _pendingWrite = Future.value();
  Future<void> load() async {
    final revision = _revision;
    try {
      final saved = await _storage.read(key: _key);
      if (_disposed || revision != _revision) return;
      _mode = ThemeMode.values.firstWhere(
        (m) => m.name == saved,
        orElse: () => ThemeMode.system,
      );
      notifyListeners();
    } catch (_) {
      /* Storage may be unavailable in previews. */
    }
  }

  Future<bool> setMode(ThemeMode mode) async {
    if (_disposed) return false;
    _revision++;
    _mode = mode;
    notifyListeners();
    try {
      final write = _pendingWrite
          .catchError((_) {})
          .then((_) => _storage.write(key: _key, value: mode.name));
      _pendingWrite = write;
      await write;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class CustomerAppearance
    extends InheritedNotifier<CustomerAppearanceController> {
  const CustomerAppearance({
    super.key,
    required CustomerAppearanceController controller,
    required super.child,
  }) : super(notifier: controller);
  static CustomerAppearanceController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<CustomerAppearance>()
      ?.notifier;
}
