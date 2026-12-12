import 'package:flutter/foundation.dart';

class CustomerAppConfig {
  const CustomerAppConfig({
    required this.customerApiBaseUrl,
    required this.supportApiBaseUrl,
    required this.walletApiBaseUrl,
    required this.haulingApiBaseUrl,
    required this.dispatchApiBaseUrl,
    required this.taxiApiBaseUrl,
    required this.commerceApiBaseUrl,
    this.referralApiBaseUrl = defaultReferralApiBaseUrl,
    required this.notificationWsUrl,
    required this.googleMapsApiKey,
  });

  static const _gateway = 'https://api-gateway.staging.karryam.com';

  // Release builds default to the staging gateway. Debug builds default to this
  // dev machine's LAN IP so a physical phone on the same Wi-Fi reaches the
  // backend directly, with no `adb reverse` tunnels. Override any of these with
  // --dart-define when the host differs.
  static const defaultCustomerApiBaseUrl = kReleaseMode
      ? '$_gateway/api/v1/customer'
      : 'http://192.168.1.112:8101/api/v1/customer';
  static const defaultSupportApiBaseUrl = kReleaseMode
      ? '$_gateway/api/v1/support-disputes'
      : 'http://192.168.1.112:8107/api/v1/support-disputes';
  static const defaultWalletApiBaseUrl = kReleaseMode
      ? '$_gateway/api/v1/payment-wallet'
      : 'http://192.168.1.112:8105/api/v1/payment-wallet';
  static const defaultHaulingApiBaseUrl = kReleaseMode
      ? '$_gateway/api/v1/hauling'
      : 'http://192.168.1.112:8104/api/v1/hauling';
  static const defaultDispatchApiBaseUrl = kReleaseMode
      ? '$_gateway/api/v1/customer/dispatch'
      : 'http://192.168.1.112:8103/api/v1/customer/dispatch';
  static const defaultTaxiApiBaseUrl = kReleaseMode
      ? '$_gateway/api/v1/taxi'
      : 'http://192.168.1.112:8102/api/v1/taxi';
  static const defaultCommerceApiBaseUrl = kReleaseMode
      ? '$_gateway/api/v1/commerce'
      : 'http://192.168.1.112:8112/api/v1/commerce';
  static const defaultReferralApiBaseUrl = kReleaseMode
      ? '$_gateway/api/v1/referrals'
      : 'http://192.168.1.112:8114/api/v1/referrals';
  static const defaultNotificationWsUrl = kReleaseMode
      ? 'wss://api-gateway.staging.karryam.com/api/v1/notifications/ws'
      : 'ws://192.168.1.112:8106/api/v1/notifications/ws';
  // No default on purpose — a real key must always come from
  // --dart-define=GOOGLE_MAPS_API_KEY=... (never commit one here). PlacesApi
  // already surfaces a friendly MISSING_KEY error when this is empty.
  static const defaultGoogleMapsApiKey = '';

  /// Settings a store build cannot ship with: every backend must be public and
  /// encrypted, and the Maps key must be present. Empty means the config is
  /// fit for release.
  List<String> releaseProblems() {
    final problems = <String>[];
    void checkUrl(String name, String value, String secureScheme) {
      final uri = Uri.tryParse(value);
      if (uri == null || uri.scheme != secureScheme) {
        problems.add('$name must use $secureScheme://');
      } else if (_isPrivateHost(uri.host)) {
        problems.add('$name points at a local address (${uri.host})');
      }
    }

    checkUrl('CUSTOMER_API_BASE_URL', customerApiBaseUrl, 'https');
    checkUrl('SUPPORT_API_BASE_URL', supportApiBaseUrl, 'https');
    checkUrl('WALLET_API_BASE_URL', walletApiBaseUrl, 'https');
    checkUrl('HAULING_API_BASE_URL', haulingApiBaseUrl, 'https');
    checkUrl('DISPATCH_API_BASE_URL', dispatchApiBaseUrl, 'https');
    checkUrl('TAXI_API_BASE_URL', taxiApiBaseUrl, 'https');
    checkUrl('COMMERCE_API_BASE_URL', commerceApiBaseUrl, 'https');
    checkUrl('REFERRAL_API_BASE_URL', referralApiBaseUrl, 'https');
    checkUrl('NOTIFICATION_WS_URL', notificationWsUrl, 'wss');
    if (googleMapsApiKey.isEmpty) problems.add('GOOGLE_MAPS_API_KEY is not set');
    return problems;
  }

  static bool _isPrivateHost(String host) =>
      host == 'localhost' ||
      host.startsWith('127.') ||
      host.startsWith('10.') ||
      host.startsWith('192.168.') ||
      RegExp(r'^172\.(1[6-9]|2[0-9]|3[01])\.').hasMatch(host);

  factory CustomerAppConfig.fromEnvironment() {
    return const CustomerAppConfig(
      customerApiBaseUrl: String.fromEnvironment(
        'CUSTOMER_API_BASE_URL',
        defaultValue: defaultCustomerApiBaseUrl,
      ),
      supportApiBaseUrl: String.fromEnvironment(
        'SUPPORT_API_BASE_URL',
        defaultValue: defaultSupportApiBaseUrl,
      ),
      walletApiBaseUrl: String.fromEnvironment(
        'WALLET_API_BASE_URL',
        defaultValue: defaultWalletApiBaseUrl,
      ),
      haulingApiBaseUrl: String.fromEnvironment(
        'HAULING_API_BASE_URL',
        defaultValue: defaultHaulingApiBaseUrl,
      ),
      dispatchApiBaseUrl: String.fromEnvironment(
        'DISPATCH_API_BASE_URL',
        defaultValue: defaultDispatchApiBaseUrl,
      ),
      taxiApiBaseUrl: String.fromEnvironment(
        'TAXI_API_BASE_URL',
        defaultValue: defaultTaxiApiBaseUrl,
      ),
      commerceApiBaseUrl: String.fromEnvironment(
        'COMMERCE_API_BASE_URL',
        defaultValue: defaultCommerceApiBaseUrl,
      ),
      referralApiBaseUrl: String.fromEnvironment(
        'REFERRAL_API_BASE_URL',
        defaultValue: defaultReferralApiBaseUrl,
      ),
      notificationWsUrl: String.fromEnvironment(
        'NOTIFICATION_WS_URL',
        defaultValue: defaultNotificationWsUrl,
      ),
      googleMapsApiKey: String.fromEnvironment(
        'GOOGLE_MAPS_API_KEY',
        defaultValue: defaultGoogleMapsApiKey,
      ),
    );
  }

  final String customerApiBaseUrl;
  final String supportApiBaseUrl;
  final String walletApiBaseUrl;
  final String haulingApiBaseUrl;
  final String dispatchApiBaseUrl;

  /// Note this is the taxi service's whole API base; unlike the dispatch URL
  /// it carries no `/customer` segment, because taxi splits its customer and
  /// provider surfaces below this prefix.
  final String taxiApiBaseUrl;

  /// Vendor service customer commerce surface: shops, carts, checkout, orders.
  final String commerceApiBaseUrl;
  /// Referral programme: my invite code and dashboard.
  final String referralApiBaseUrl;
  final String notificationWsUrl;
  final String googleMapsApiKey;
}
