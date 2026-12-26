import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'vendor_theme.dart';

class VendorAppearance extends ChangeNotifier {
  VendorAppearance({FlutterSecureStorage? storage})
    : storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage storage;
  ThemeMode mode = ThemeMode.light;
  String? error;
  bool saving = false, disposed = false;
  void emit() {
    if (!disposed) notifyListeners();
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    try {
      final saved = await storage.read(key: 'vendor.appearance');
      mode =
          ThemeMode.values.where((m) => m.name == saved).firstOrNull ??
          ThemeMode.light;
    } catch (_) {
      mode = ThemeMode.light;
    }
    emit();
  }

  Future<void> select(ThemeMode choice) async {
    if (saving || choice == mode) return;
    final previous = mode;
    mode = choice;
    saving = true;
    error = null;
    emit();
    try {
      await storage.write(key: 'vendor.appearance', value: choice.name);
    } catch (_) {
      mode = previous;
      error = 'Appearance could not be saved. Try again.';
    } finally {
      saving = false;
      emit();
    }
  }
}

class AppearanceScope extends InheritedNotifier<VendorAppearance> {
  const AppearanceScope({
    super.key,
    required VendorAppearance controller,
    required super.child,
  }) : super(notifier: controller);
  static VendorAppearance? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}

Future<void> showAppearance(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (context) {
    final controller = AppearanceScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final brightness = switch (controller.mode) {
          ThemeMode.system => MediaQuery.platformBrightnessOf(context),
          ThemeMode.light => Brightness.light,
          ThemeMode.dark => Brightness.dark,
        };
        return AnimatedTheme(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 260),
          curve: Curves.easeInOutCubic,
          data: vendorTheme(brightness: brightness),
          child: Builder(
            builder: (context) => Material(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .85,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 36,
                        height: 4,
                        margin: const EdgeInsets.symmetric(vertical: 16),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.outline,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const AppearancePicker(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  },
);

class AppearancePicker extends StatelessWidget {
  const AppearancePicker({super.key});
  @override
  Widget build(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
    final muted = dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
    final line = dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
    final teal = dark ? const Color(0xFF00A3A3) : const Color(0xFF009595);
    final tint = dark ? const Color(0xFF103A3A) : const Color(0xFFDDF5F5);
    const aqua = Color(0xFF00A3A3);
    const options = [
      (
        ThemeMode.system,
        'System',
        Icons.brightness_auto_outlined,
        'Match your phone',
      ),
      (ThemeMode.light, 'Light', Icons.light_mode_outlined, 'Bright and clear'),
      (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined, 'Easier in low light'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Appearance',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          const SizedBox(height: 18),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: line),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (var i = 0; i < options.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 68, color: line),
                    InkWell(
                      onTap: controller.saving
                          ? null
                          : () => controller.select(options[i].$1),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: tint,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(options[i].$3, size: 19, color: teal),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    options[i].$2,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    options[i].$4,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: controller.mode == options[i].$1
                                    ? aqua
                                    : Colors.transparent,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: controller.mode == options[i].$1
                                      ? aqua
                                      : line,
                                  width: 2,
                                ),
                              ),
                              child: controller.mode == options[i].$1
                                  ? const Icon(
                                      Icons.check_rounded,
                                      size: 14,
                                      color: Colors.white,
                                    )
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (controller.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                controller.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }
}
