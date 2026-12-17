import 'dart:async';
import 'dart:math';

import '../cfmeet/cfmeet_api.dart';
import '../cfmeet/cfmeet_realtime.dart';
import '../chat_backend.dart';

/// One account's connection to CF Meet: a user token from the app's own
/// Karryam service (which checks who the person is), exchanged for a chat
/// device and a calling endpoint. Tokens are renewed a few minutes before
/// they expire, so a chat never breaks mid-conversation, and are only ever
/// held in memory.
class ChatSession {
  ChatSession({
    required this.backend,
    required ChatStorage storage,
    CfMeetApi? api,
  }) : _storage = storage,
       api = api ?? CfMeetApi();

  final ChatBackend backend;
  final ChatStorage _storage;
  final CfMeetApi api;

  static const _renewBefore = Duration(minutes: 3);

  ChatGrant? _grant;
  ChatDevice? _device;
  CallingEndpoint? _calling;
  String? _installationId;
  Future<void>? _renewing;
  bool _closed = false;

  void _ensureOpen() {
    if (_closed) throw StateError("Chat session is closed");
  }

  late final CfMeetRealtime realtime = CfMeetRealtime(api, clientToken);

  /// This account's CF Meet id: messages from it are "mine".
  String? get principalId => _device?.principalId ?? _grant?.userId;

  bool _fresh(DateTime? expiry) =>
      expiry != null && DateTime.now().add(_renewBefore).isBefore(expiry);

  Future<String> _installation() async {
    if (_installationId != null) return _installationId!;
    final key = 'karryam.chat.installation.${backend.accountKey}';
    var id = await _storage.read(key);
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id = List.generate(
        16,
        (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await _storage.write(key, id);
    }
    return _installationId = id;
  }

  Future<ChatGrant> _userToken() async {
    final current = _grant;
    if (current != null && _fresh(current.expiresAt)) return current;
    return _grant = await backend.issue();
  }

  /// A client token for chat routes, renewing the device when it is close to
  /// expiry. Concurrent callers share one renewal.
  Future<String> clientToken() async {
    _ensureOpen();
    final device = _device;
    if (device != null && _fresh(device.expiresAt)) return device.clientToken;
    await (_renewing ??= _renew().whenComplete(() => _renewing = null));
    _ensureOpen();
    return _device!.clientToken;
  }

  Future<void> _renew() async {
    final user = await _userToken();
    _ensureOpen();
    final installation = await _installation();
    _ensureOpen();
    try {
      _device = await api.openChatDevice(
        user.token,
        installation,
        renewDeviceId: _device?.deviceId,
      );
    } on CfMeetException catch (e) {
      // A device that can no longer be renewed is replaced by a new one.
      if (e.status != 404 || _device == null) rethrow;
      _device = await api.openChatDevice(user.token, installation);
    }
  }

  /// The device's calling endpoint, used to place and receive calls.
  Future<CallingEndpoint> callingEndpoint() async {
    _ensureOpen();
    final current = _calling;
    if (current != null && _fresh(current.expiresAt)) return current;
    final user = await _userToken();
    _ensureOpen();
    final installation = await _installation();
    _ensureOpen();
    return _calling = await api.openCallingEndpoint(
      user.token,
      '$installation-call',
    );
  }

  Future<void> start() async {
    await clientToken();
    if (!_closed) await realtime.start();
  }

  Future<void> close() async {
    _closed = true;
    await realtime.close();
    api.close();
  }
}
