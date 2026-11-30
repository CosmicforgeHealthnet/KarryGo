import 'dart:async';
import 'dart:math';

import '../../../app/data/vendor_preferences.dart';
import '../cfmeet/cfmeet_api.dart';
import '../cfmeet/cfmeet_realtime.dart';
import '../data/chat_api.dart';
import '../models/chat_models.dart';

/// The branch's connection to CF Meet: a user token from Vendor Service
/// (which checks the staff member may manage the branch's orders), exchanged
/// for a chat device and a calling endpoint. Tokens are renewed a few minutes
/// before they expire, so a chat never breaks mid-conversation, and are only
/// ever held in memory.
class ChatSession {
  ChatSession({
    required this.branchId,
    required ChatSessionSource source,
    required VendorPreferences preferences,
    CfMeetApi? api,
  }) : _source = source,
       _preferences = preferences,
       api = api ?? CfMeetApi();

  final String branchId;
  final ChatSessionSource _source;
  final VendorPreferences _preferences;
  final CfMeetApi api;

  static const _renewBefore = Duration(minutes: 3);

  ChatUserToken? _user;
  ChatDevice? _device;
  CallingEndpoint? _calling;
  String? _installationId;
  Future<void>? _renewing;
  late final CfMeetRealtime realtime = CfMeetRealtime(api, clientToken);

  /// The branch's CF Meet id: messages from it are "mine".
  String? get principalId => _device?.principalId ?? _user?.userId;

  bool _fresh(DateTime? expiry) =>
      expiry != null && DateTime.now().add(_renewBefore).isBefore(expiry);

  Future<String> _installation() async {
    if (_installationId != null) return _installationId!;
    final key = 'vendor.chat.installation.$branchId';
    var id = await _preferences.read(key);
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id = List.generate(
        16,
        (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await _preferences.write(key, id);
    }
    return _installationId = id;
  }

  Future<ChatUserToken> _userToken() async {
    final current = _user;
    if (current != null && _fresh(current.expiresAt)) return current;
    return _user = await _source.issue(branchId);
  }

  /// A client token for chat routes, renewing the device when it is close to
  /// expiry. Concurrent callers share one renewal.
  Future<String> clientToken() async {
    final device = _device;
    if (device != null && _fresh(device.expiresAt)) return device.clientToken;
    await (_renewing ??= _renew().whenComplete(() => _renewing = null));
    return _device!.clientToken;
  }

  Future<void> _renew() async {
    final user = await _userToken();
    final installation = await _installation();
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
    final current = _calling;
    if (current != null && _fresh(current.expiresAt)) return current;
    final user = await _userToken();
    return _calling = await api.openCallingEndpoint(
      user.token,
      '${await _installation()}-call',
    );
  }

  Future<void> start() async {
    await clientToken();
    await realtime.start();
  }

  Future<void> close() async {
    await realtime.close();
    api.close();
  }
}

class ChatUserToken {
  ChatUserToken(this.token, this.userId, this.expiresAt);
  final String token, userId;
  final DateTime expiresAt;
}

/// Where the branch's CF Meet user token comes from: Vendor Service.
class ChatSessionSource {
  ChatSessionSource(this._api);
  final VendorChatApi _api;

  Future<ChatUserToken> issue(String branchId) async {
    final response = await _api.postChatSession(
      body: PostChatSessionRequest(branchId: branchId),
    );
    final data = response.object;
    return ChatUserToken(
      data['user_token'] as String,
      data['user_id'] as String,
      DateTime.parse(data['expires_at'] as String),
    );
  }
}
