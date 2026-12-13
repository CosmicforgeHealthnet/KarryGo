import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../auth/state/customer_auth_controller.dart';
import '../data/notification_api.dart';
import '../data/push_registration_service.dart';
import '../models/app_notification.dart';

/// Drives the in-app notification feed and the realtime websocket connection.
///
/// On [start] it loads the REST feed, mints a realtime token, and opens a
/// websocket to notification-service. Each pushed message is prepended to the
/// feed. A dropped socket reconnects with exponential backoff; the realtime
/// token is re-minted on each (re)connect, covering expiry. [stop] tears
/// everything down (call on logout).
///
/// When [fetchRealtimeToken] returns null (proxy endpoint returned 404 —
/// customer-service not configured with CUSTOMER_NOTIFICATION_BASE_URL),
/// [_connect] treats this as a permanent "unavailable" signal and returns
/// without scheduling a reconnect. The feed REST endpoint and the booking
/// poll remain the fallback.
class NotificationController extends ChangeNotifier {
  NotificationController({
    required NotificationApi api,
    required CustomerAuthController authController,
    required String wsUrl,
    PushRegistrationService? pushRegistration,
  }) : _api = api,
       _auth = authController,
       _wsUrl = wsUrl,
       _pushRegistration = pushRegistration;

  final NotificationApi _api;
  final CustomerAuthController _auth;
  final String _wsUrl;

  /// Optional FCM device-token registration. Null until Firebase is configured.
  final PushRegistrationService? _pushRegistration;

  final List<AppNotification> _notifications = [];
  List<AppNotification> get notifications => List.unmodifiable(_notifications);

  bool _loading = false;
  bool get isLoading => _loading;

  String? _error;
  String? get error => _error;

  int _unread = 0;
  int get unreadCount => _unread;

  static const _lastSeenKey = 'customer.notifications.last_seen';
  static const _storage = FlutterSecureStorage();

  DateTime? _unreadCutoff;

  /// Whether [item] should render with unread styling: it arrived after the
  /// previous Alerts-tab visit (see [openFeed]).
  bool isUnread(AppNotification item) {
    final cutoff = _unreadCutoff;
    return cutoff == null || item.createdAt.isAfter(cutoff);
  }

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  bool _started = false;
  bool _disposed = false;
  int _feedRequest = 0;

  String? _accessToken() => _auth.state.session?.accessToken;

  /// Loads the feed, registers for push, and opens the realtime connection.
  /// Idempotent.
  Future<void> start() async {
    if (_disposed || _started) return;
    _started = true;
    await loadFeed();
    await _registerForPush();
    await _connect();
  }

  Future<void> _registerForPush() async {
    if (_disposed || !_started) return;
    final registration = _pushRegistration;
    final token = _accessToken();
    if (registration == null || token == null) return;
    await registration.register(accessToken: token);
  }

  /// Tears down the realtime connection and clears state. Call on logout.
  /// Safe to call when already stopped (no-op), so it can be driven from a
  /// build method without emitting a notification mid-build.
  void stop() {
    // Discard delayed reads even when a feed was loaded without start().
    _feedRequest++;
    _loading = false;
    _error = null;
    if (!_started && _channel == null && _notifications.isEmpty) return;
    _started = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _socketSub?.cancel();
    _socketSub = null;
    _channel?.sink.close();
    _channel = null;
    _notifications.clear();
    _unread = 0;
    if (!_disposed) {
      // Defer to avoid notifying during a build (stop() may be called from a
      // build method when the user logs out).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
    }
  }

  /// Reloads the REST feed.
  Future<void> loadFeed() async {
    final token = _accessToken();
    if (_disposed || token == null) return;
    final request = ++_feedRequest;
    bool current() =>
        !_disposed && request == _feedRequest && token == _accessToken();
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final items = await _api.listNotifications(accessToken: token);
      if (!current()) return;
      _notifications
        ..clear()
        ..addAll(items);
      // Deliberately leave _unread alone: it counts live pushes since the tab
      // was last opened, and is cleared only by markAllRead (tab open) — a
      // background reload must not silently eat the badge.
    } catch (error) {
      if (!current()) return;
      _error = 'Could not load notifications.';
      if (kDebugMode) debugPrint('notification feed error: $error');
    } finally {
      if (current()) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  /// Marks the feed as read (e.g. when the notifications tab is opened).
  void markAllRead() {
    if (_disposed || _unread == 0) return;
    _unread = 0;
    notifyListeners();
  }

  /// Handles an Alerts-tab visit: items newer than the previous visit render
  /// as unread for the whole visit, the persisted last-seen marker advances,
  /// the live-push badge clears, and the feed reloads.
  ///
  /// Persistence is best-effort — when secure storage is unavailable (e.g.
  /// widget tests without the plugin) everything simply renders as unread.
  Future<void> openFeed() async {
    if (_disposed) return;
    if (_auth.isMock) {
      _unreadCutoff = DateTime.now();
      markAllRead();
      await loadFeed();
      return;
    }
    try {
      final stored = await _storage.read(key: _lastSeenKey);
      final millis = stored == null ? null : int.tryParse(stored);
      _unreadCutoff = DateTime.fromMillisecondsSinceEpoch(millis ?? 0);
      await _storage.write(
        key: _lastSeenKey,
        value: DateTime.now().millisecondsSinceEpoch.toString(),
      );
    } catch (error) {
      if (kDebugMode) {
        debugPrint('notification last-seen storage error: $error');
      }
    }
    markAllRead();
    await loadFeed();
  }

  // ─── Realtime ────────────────────────────────────────────────────────────

  Future<void> _connect() async {
    if (_disposed || !_started || _auth.isMock) return;
    final token = _accessToken();
    if (token == null) return;

    try {
      // fetchRealtimeToken returns null when the proxy endpoint returns 404
      // (customer-service not configured with CUSTOMER_NOTIFICATION_BASE_URL).
      // Treat null as a permanent signal — no reconnect; rely on polling.
      final realtime = await _api.fetchRealtimeToken(accessToken: token);
      if (realtime == null ||
          !realtime.isValid ||
          _disposed ||
          !_started ||
          token != _accessToken()) {
        return;
      }

      final uri = Uri.parse(
        '$_wsUrl?token=${Uri.encodeComponent(realtime.token)}',
      );
      final channel = WebSocketChannel.connect(uri);
      _channel = channel;
      _socketSub = channel.stream.listen(
        _onSocketMessage,
        onDone: _scheduleReconnect,
        onError: (_) => _scheduleReconnect(),
        cancelOnError: true,
      );
      _reconnectAttempts = 0;
    } catch (error) {
      if (kDebugMode) debugPrint('notification socket connect error: $error');
      _scheduleReconnect();
    }
  }

  void _onSocketMessage(dynamic raw) {
    if (_disposed || !_started) return;
    if (raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final message = AppNotification.fromJson(
        Map<String, dynamic>.from(decoded),
      );
      if (message.title.isEmpty && message.body.isEmpty) return;
      _notifications.insert(0, message);
      _unread += 1;
      notifyListeners();
    } catch (error) {
      if (kDebugMode) debugPrint('notification socket decode error: $error');
    }
  }

  void _scheduleReconnect() {
    _socketSub?.cancel();
    _socketSub = null;
    _channel = null;
    if (_disposed || !_started) return;
    _reconnectAttempts = (_reconnectAttempts + 1).clamp(1, 6);
    final delaySeconds = 1 << (_reconnectAttempts - 1); // 1,2,4,8,16,32
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), _connect);
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
