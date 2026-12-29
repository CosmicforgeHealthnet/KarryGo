/// Where Karryam Driver's own backends live. The modes keep their own
/// settings (TAXI_API_BASE_URL, DISPATCH_API_BASE_URL, HAULING_API_BASE_URL
/// and so on), which the same `--dart-define` flags still set.
///
/// The defaults are this dev machine's LAN address, like the other driver
/// apps, so a phone on the same Wi-Fi reaches the backend with a plain
/// `flutter run`.
class DriverConfig {
  const DriverConfig({
    required this.driverApiBaseUrl,
    required this.walletApiBaseUrl,
  });

  factory DriverConfig.fromEnvironment() => const DriverConfig(
    driverApiBaseUrl: String.fromEnvironment(
      'DRIVER_API_BASE_URL',
      defaultValue: 'http://192.168.1.112:8117/api/v1/driver',
    ),
    walletApiBaseUrl: String.fromEnvironment(
      'PAYMENT_WALLET_API_BASE_URL',
      defaultValue: 'http://192.168.1.112:8105/api/v1/payment-wallet',
    ),
  );

  /// The driver account: sign-in, the driver's services and mode tokens.
  final String driverApiBaseUrl;

  /// payment-wallet-service, for the combined balance.
  final String walletApiBaseUrl;
}
