import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../app/data/vendor_preferences.dart';
import '../../../core/state/vendor_scope.dart';
import '../data/chat_api.dart';
import 'call_controller.dart';
import 'chat_inbox_controller.dart';
import 'chat_session.dart';

/// Chat for whichever branch is selected. It starts when a branch is chosen,
/// switches cleanly when the branch changes, and stops on sign-out, so there
/// is only ever one live connection and it always belongs to the right
/// branch.
class ChatHub extends ChangeNotifier {
  ChatHub({
    required VendorScope scope,
    required VendorChatApi api,
    required VendorPreferences preferences,
  }) : _scope = scope,
       _api = api,
       _preferences = preferences {
    _scope.addListener(_scopeChanged);
  }

  final VendorScope _scope;
  final VendorChatApi _api;
  final VendorPreferences _preferences;

  ChatSession? session;
  ChatInboxController? inbox;
  CallController? calls;
  bool _enabled = false;

  /// Total unread messages, for badges.
  int get unread => inbox?.totalUnread ?? 0;

  /// Turned on after sign-in, off on sign-out.
  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    _scopeChanged();
  }

  void _scopeChanged() {
    final branch = _enabled ? _scope.branchId : null;
    if (branch == session?.branchId) return;
    unawaited(_switchTo(branch));
  }

  Future<void> _switchTo(String? branchId) async {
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
    if (branchId == null) return;

    final next = ChatSession(
      branchId: branchId,
      source: ChatSessionSource(_api),
      preferences: _preferences,
    );
    final nextInbox = ChatInboxController(session: next, api: _api);
    final nextCalls = CallController(
      session: next,
      api: _api,
      inbox: nextInbox,
    );
    session = next;
    inbox = nextInbox..addListener(notifyListeners);
    calls = nextCalls..addListener(notifyListeners);
    notifyListeners();
    await nextInbox.start();
    if (session == next) await nextCalls.start();
  }

  @override
  void dispose() {
    _scope.removeListener(_scopeChanged);
    unawaited(_switchTo(null));
    super.dispose();
  }
}
