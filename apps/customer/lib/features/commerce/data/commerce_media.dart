import 'package:flutter/widgets.dart';

/// Turns catalogue media references into loadable image requests.
///
/// Only two kinds of reference are ever loaded: absolute `https` URLs, and
/// app-relative commerce media paths (`/api/v1/commerce/media/<ref>`), which
/// are fetched from the configured commerce API origin with the customer's
/// bearer token. Plain `http` URLs and anything else are refused.
class CommerceMedia {
  CommerceMedia._();

  static const mediaPathPrefix = '/api/v1/commerce/media/';

  static Uri? _origin;
  static String? Function()? _token;

  static void configure({
    required String apiBaseUrl,
    required String? Function() accessToken,
  }) {
    final base = Uri.tryParse(apiBaseUrl);
    _origin = base == null || !base.hasAuthority
        ? null
        : Uri(scheme: base.scheme, host: base.host, port: base.port);
    _token = accessToken;
  }

  static bool isLoadable(String ref) => resolve(ref) != null;

  static ({String url, Map<String, String>? headers})? resolve(String ref) {
    final trimmed = ref.trim();
    if (trimmed.startsWith('https://')) {
      final uri = Uri.tryParse(trimmed);
      return uri == null || uri.host.isEmpty
          ? null
          : (url: trimmed, headers: null);
    }
    if (!trimmed.startsWith(mediaPathPrefix)) return null;
    final origin = _origin;
    if (origin == null) return null;
    final token = _token?.call();
    return (
      url: origin.resolve(trimmed).toString(),
      headers: token == null || token.isEmpty
          ? null
          : {'Authorization': 'Bearer $token'},
    );
  }

  /// First reference that may be loaded, or null.
  static String? firstLoadable(Iterable<String> refs) {
    for (final ref in refs) {
      if (isLoadable(ref)) return ref;
    }
    return null;
  }

  static Widget image(
    String ref, {
    required Widget fallback,
    BoxFit fit = BoxFit.cover,
    double? width,
    double? height,
    String? semanticLabel,
  }) {
    final source = resolve(ref);
    if (source == null) return fallback;
    return Image.network(
      source.url,
      headers: source.headers,
      fit: fit,
      width: width,
      height: height,
      semanticLabel: semanticLabel,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
