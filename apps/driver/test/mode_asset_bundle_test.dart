import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karryam_driver/features/modes/mode_asset_bundle.dart';

void main() {
  final bundle = ModeAssetBundle('truck_provider', parent: _NoBundle());

  test("a mode's own asset is looked up inside its package", () {
    expect(
      bundle.keyFor('assets/figma/user.svg'),
      'packages/truck_provider/assets/figma/user.svg',
    );
  });

  test('a package asset is left as it is', () {
    expect(
      bundle.keyFor('packages/karryam_chat/assets/ping.mp3'),
      'packages/karryam_chat/assets/ping.mp3',
    );
  });

  test('the app-wide manifests are not prefixed', () {
    for (final key in const [
      'AssetManifest.bin',
      'AssetManifest.bin.json',
      'AssetManifest.json',
      'FontManifest.json',
      'NOTICES',
      'NOTICES.Z',
    ]) {
      expect(bundle.keyFor(key), key);
    }
  });
}

class _NoBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) => throw UnimplementedError();

  @override
  Future<T> loadStructuredData<T>(String key, Future<T> Function(String value) parser) =>
      throw UnimplementedError();
}
