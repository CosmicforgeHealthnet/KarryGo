import 'package:flutter/widgets.dart';

/// The developer preview entry (switch to Mock data, or open the Mock
/// controls). Shown as a Profile row in test builds instead of a floating
/// button, so screenshots stay clean. Absent in release builds.
class DevPreviewScope extends InheritedWidget {
  const DevPreviewScope({
    super.key,
    required this.mock,
    required this.open,
    required super.child,
  });

  /// True while the app runs on Mock data.
  final bool mock;

  /// Opens the Mock controls, or switches to Mock data when on Live.
  final VoidCallback open;

  static DevPreviewScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DevPreviewScope>();

  @override
  bool updateShouldNotify(DevPreviewScope old) => old.mock != mock;
}
