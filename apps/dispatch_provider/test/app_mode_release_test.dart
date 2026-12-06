import 'package:flutter_test/flutter_test.dart';
import 'package:dispatch_provider/core/app_mode.dart';

void main() {
  test(
    'release installs always use live even with persisted demo settings',
    () {
      for (final saved in <String?>[null, 'mock', 'live', '', 'invalid']) {
        expect(
          resolveAppMode(releaseBuild: true, storedMode: saved),
          AppMode.live,
          reason: 'Store builds must not restore demo data: $saved',
        );
      }
    },
  );

  test('debug builds retain deliberate demo and live selections', () {
    expect(
      resolveAppMode(releaseBuild: false, storedMode: 'live'),
      AppMode.live,
    );
    for (final saved in <String?>[null, 'mock', '', 'invalid']) {
      expect(
        resolveAppMode(releaseBuild: false, storedMode: saved),
        AppMode.mock,
      );
    }
  });
}
