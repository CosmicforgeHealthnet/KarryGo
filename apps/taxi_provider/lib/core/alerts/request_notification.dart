import 'dart:io' show Platform;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Puts a waiting ride request in the system tray.
///
/// The ringtone alone is not enough. A driver whose phone is in a pocket, or
/// who is on another screen, hears a sound with nothing to look at and no way
/// back to the Accept button before the 30 s window closes. This posts a
/// heads-up notification for the same window, tappable straight into the app.
///
/// It also owns the channel FCM uses. Without a declared channel Android files
/// pushes under `fcm_fallback_notification_channel` at DEFAULT importance --
/// silent, no banner -- so a request delivered while the app is killed never
/// surfaces. Declaring [channelId] here and naming it in the manifest's
/// `default_notification_channel_id` meta-data puts both paths on one HIGH
/// channel.
///
/// Every call is best-effort: a missing plugin (tests, desktop) or a refused
/// post must never stop the driver from receiving work.
class RequestNotification {
  RequestNotification({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  /// Must match `default_notification_channel_id` in AndroidManifest.xml.
  static const channelId = 'ride_requests';
  static const _channelName = 'Ride requests';
  static const _notificationId = 7301;

  final FlutterLocalNotificationsPlugin _plugin;
  bool _ready = false;

  static bool get _supported => Platform.isAndroid || Platform.isIOS;

  Future<void> _ensureReady() async {
    if (_ready) return;
    await _plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            channelId,
            _channelName,
            description: 'A passenger is waiting for you to accept.',
            importance: Importance.high,
            playSound: true,
            enableVibration: true,
          ),
        );
    _ready = true;
  }

  /// Shows (or replaces) the waiting-request notification. One id, so a second
  /// request updates the banner rather than stacking a queue the driver has to
  /// dismiss one by one.
  Future<void> show({required String title, required String body}) async {
    if (!_supported) return;
    try {
      await _ensureReady();
      await _plugin.show(
        _notificationId,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            _channelName,
            channelDescription: 'A passenger is waiting for you to accept.',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.call,
            // The ringtone is RequestAlert's job; a second sound would double up.
            playSound: false,
            enableVibration: false,
            // Cleared explicitly when the request is answered or expires, so it
            // cannot be swiped away while the offer is still live.
            ongoing: true,
            autoCancel: false,
          ),
          iOS: DarwinNotificationDetails(presentSound: false),
        ),
      );
    } catch (_) {
      // No plugin (tests) or the post was refused; the ringtone still plays.
    }
  }

  Future<void> cancel() async {
    if (!_supported) return;
    try {
      await _plugin.cancel(_notificationId);
    } catch (_) {}
  }
}
