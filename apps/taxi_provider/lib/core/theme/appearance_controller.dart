import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets/karryam_icons.dart';
import '../widgets/karryam_kit.dart';

class AppearanceController extends ChangeNotifier {
  static const preferenceKey = 'taxi_appearance';
  ThemeMode _mode = ThemeMode.dark;
  ThemeMode get mode => _mode;
  bool _changed = false;
  bool _disposed = false;
  Future<void> _writes = Future.value();

  Future<void> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (_disposed || _changed) return;
      final saved = preferences.getString(preferenceKey);
      _mode = ThemeMode.values.firstWhere(
        (mode) => mode.name == saved,
        orElse: () => ThemeMode.dark,
      );
      notifyListeners();
    } catch (_) {
      /* Retain the dark default if storage is unavailable. */
    }
  }

  Future<bool> select(ThemeMode mode) {
    _changed = true;
    _mode = mode;
    notifyListeners();
    // Serialize rapid changes so the persisted preference matches the last tap.
    final result = _writes.then((_) async {
      try {
        final preferences = await SharedPreferences.getInstance();
        return await preferences.setString(preferenceKey, mode.name);
      } catch (_) {
        return false;
      }
    });
    _writes = result.then((_) {});
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope({
    super.key,
    required AppearanceController controller,
    required super.child,
  }) : super(notifier: controller);
  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}

class AppearanceSetting extends StatelessWidget {
  const AppearanceSetting({super.key});
  @override
  Widget build(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    return KarryamSegments<ThemeMode>(
      options: const {
        ThemeMode.light: 'Light',
        ThemeMode.dark: 'Dark',
        ThemeMode.system: 'System',
      },
      icons: const {
        ThemeMode.light: KarryamIcons.sun,
        ThemeMode.dark: KarryamIcons.moon,
        ThemeMode.system: KarryamIcons.monitor,
      },
      selected: controller.mode,
      onChanged: (mode) async {
        final saved = await controller.select(mode);
        if (!saved && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Appearance changed, but could not be saved. Please try again.',
              ),
            ),
          );
        }
      },
    );
  }
}
