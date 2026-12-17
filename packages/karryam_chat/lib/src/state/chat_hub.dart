import 'dart:async';

import 'package:flutter/foundation.dart';

import '../chat_backend.dart';
import 'call_controller.dart';
import 'chat_inbox_controller.dart';
import 'chat_session.dart';

/// Chat for whichever account the app is signed in as. The app connects it
/// (a branch is chosen, a customer signs in) and disconnects it (sign-out, a
/// different branch), so there is only ever one live connection and it
/// always belongs to the right account.
class ChatHub extends ChangeNotifier {
  ChatHub({required ChatStorage storage, this.copy = const ChatCopy()})
    : _storage = storage;

  final ChatStorage _storage;

  /// The words for this app's side of the chat.
  final ChatCopy copy;

  ChatSession? session;
  ChatInboxController? inbox;
  CallController? calls;
  Future<void> _switching = Future.value();
  bool _disposed = false;

  /// Total unread messages, for badges.
  int get unread => inbox?.totalUnread ?? 0;

  /// The connected account, if any.
  String? get accountKey => session?.backend.accountKey;

  /// Starts chat for [backend]'s account, or stops it when null. Connecting
  /// the account that is already connected does nothing.
  Future<void> connect(ChatBackend? backend) {
    if (_disposed) return Future.value();
    if (backend?.accountKey == accountKey &&
        (backend == null) == (session == null)) {
      return _switching;
    }
    return _switching = _switching.then((_) => _switchTo(backend));
  }

  Future<void> _switchTo(ChatBackend? backend) async {
    if (_disposed) return;
    final oldSession = session, oldInbox = inbox, oldCalls = calls;
    session = null;
    inbox = null;
    calls = null;
    notifyListeners();
    oldInbox?.removeListener(notifyListeners);
    oldCalls?.removeListener(notifyListeners);
    await oldCalls?.close();
    oldCalls?.dispose();
    oldInbox?.dispose();
    await oldSession?.close();
    if (_disposed || backend == null) return;

    final next = ChatSession(backend: backend, storage: _storage);
    final nextInbox = ChatInboxController(session: next);
    final nextCalls = CallController(session: next, inbox: nextInbox);
    session = next;
    inbox = nextInbox..addListener(notifyListeners);
    calls = nextCalls..addListener(notifyListeners);
    notifyListeners();
    await nextInbox.start();
    if (!_disposed && session == next) await nextCalls.start();
  }

  /// Hangs up a live call while the account can still tell the server. Apps
  /// call this first when signing out or deleting the account, before the
  /// sign-in is cleared; otherwise the other side would stay on the call.
  Future<void> hangUpCalls() async {
    final calls = this.calls;
    if (calls != null && calls.busy) await calls.hangUp(reason: 'Signed out');
  }

  @override
  void dispose() {
    _disposed = true;
    final oldSession = session, oldInbox = inbox, oldCalls = calls;
    session = null;
    inbox = null;
    calls = null;
    oldInbox?.removeListener(notifyListeners);
    oldCalls?.removeListener(notifyListeners);
    oldInbox?.dispose();
    if (oldCalls != null) {
      unawaited(oldCalls.close());
      oldCalls.dispose();
    }
    if (oldSession != null) unawaited(oldSession.close());
    super.dispose();
  }
}
