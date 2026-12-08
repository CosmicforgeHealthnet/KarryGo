import 'package:flutter_test/flutter_test.dart';
import 'package:dispatch_provider/core/config.dart';

void main() {
  const staging = bool.fromEnvironment('VERIFY_STAGING_ENDPOINTS');
  test(
    'staging build uses the public gateway for every service',
    () {
      expect(AppConfig.apiBaseUrl, 'https://api-gateway.staging.karryam.com');
      expect(
        AppConfig.walletBaseUrl,
        'https://api-gateway.staging.karryam.com/api/v1/payment-wallet',
      );
      expect(
        AppConfig.notificationWsUrl,
        'wss://api-gateway.staging.karryam.com/api/v1/notifications/ws',
      );
      expect(
        AppConfig.supportBaseUrl,
        'https://api-gateway.staging.karryam.com/api/v1/support-disputes',
      );
    },
    skip: staging
        ? false
        : 'Run with config/staging.json and VERIFY_STAGING_ENDPOINTS=true.',
  );
}
