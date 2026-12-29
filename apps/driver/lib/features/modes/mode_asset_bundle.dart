import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

/// Lets a mode find its own images inside Karryam Driver.
///
/// Each mode asks for its images by the plain path it uses as an app of its
/// own (`assets/brand/logo.png`). As a package of this app, those files are
/// bundled under `packages/<mode>/assets/brand/logo.png`. Put above a mode,
/// this bundle adds the prefix; keys already naming a package, and the
/// app-wide manifests, pass through untouched.
class ModeAssetBundle extends AssetBundle {
  ModeAssetBundle(this.package, {AssetBundle? parent})
    : _parent = parent ?? rootBundle;

  /// The mode's Dart package name, for example `taxi_provider`.
  final String package;
  final AssetBundle _parent;

  /// Files the build writes for the whole app, never per package.
  static const _appWide = {
    'AssetManifest.bin',
    'AssetManifest.bin.json',
    'AssetManifest.json',
    'FontManifest.json',
    'NOTICES',
    'NOTICES.Z',
  };

  /// The key [key] is stored under in the app's bundle.
  String keyFor(String key) {
    if (key.startsWith('packages/') || _appWide.contains(key)) return key;
    return 'packages/$package/$key';
  }

  @override
  Future<ByteData> load(String key) => _parent.load(keyFor(key));

  @override
  Future<ui.ImmutableBuffer> loadBuffer(String key) =>
      _parent.loadBuffer(keyFor(key));

  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      _parent.loadString(keyFor(key), cache: cache);

  @override
  Future<T> loadStructuredData<T>(
    String key,
    Future<T> Function(String value) parser,
  ) => _parent.loadStructuredData(keyFor(key), parser);

  @override
  Future<T> loadStructuredBinaryData<T>(
    String key,
    FutureOr<T> Function(ByteData data) parser,
  ) => _parent.loadStructuredBinaryData(keyFor(key), parser);

  @override
  void evict(String key) => _parent.evict(keyFor(key));

  @override
  void clear() => _parent.clear();

  @override
  String toString() => 'ModeAssetBundle($package)';
}
