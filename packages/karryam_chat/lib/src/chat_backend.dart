/// What an app supplies to the shared chat: how it reaches its own Karryam
/// service (which authenticates the person and asks communication-service),
/// where it keeps a device id, and the words for its side of the chat.
library;

/// A short-lived CF Meet user token for this device, issued by the app's own
/// Karryam service.
class ChatGrant {
  ChatGrant({
    required this.token,
    required this.userId,
    required this.expiresAt,
  });
  final String token, userId;
  final DateTime expiresAt;
}

/// A call the app's service placed: the CF Meet call and the caller's own
/// call session, which the device exchanges for its media credential.
class PlacedCall {
  PlacedCall({required this.callId, this.sessionId});
  final String callId;
  final String? sessionId;
}

/// One chat as its participant sees it.
class ChatThread {
  ChatThread({
    required this.threadId,
    required this.reference,
    required this.kind,
    required this.title,
    required this.state,
    required this.conversationId,
    required this.canMessage,
    required this.canCall,
    required this.counterpartName,
    this.counterpartRole = '',
    this.closedAt,
    this.closeReason,
    this.counterpartUserId = '',
    this.supportNames = const {},
    this.counterpartPhotoUrl,
  });

  /// Reads the `counterpart_user_id` and `support` fields every Karryam
  /// service adds to a thread row.
  static ({String counterpartUserId, Map<String, String> supportNames})
  supportFromJson(Map<String, dynamic> j) {
    final names = <String, String>{};
    for (final s in (j['support'] as List? ?? const [])) {
      if (s is Map && s['user_id'] is String) {
        names[s['user_id'] as String] =
            '${s['display_name'] ?? 'Karryam Support'}';
      }
    }
    return (
      counterpartUserId: '${j['counterpart_user_id'] ?? ''}',
      supportNames: names,
    );
  }

  /// The order, delivery or booking the chat is about.
  final String reference;
  final String threadId, kind, title, state, conversationId;
  final String counterpartName, counterpartRole;
  final bool canMessage, canCall;
  final DateTime? closedAt;
  final String? closeReason;

  /// The other side's CF Meet user: only their typing and read receipts
  /// count. Empty from older servers.
  final String counterpartUserId;

  /// Karryam Support agents who joined, by CF Meet user, for labelling
  /// their messages.
  final Map<String, String> supportNames;

  bool get open => state == 'OPEN';

  /// The other side's photo or logo, when their service sends one.
  final String? counterpartPhotoUrl;

  /// The name to show, with a repeated business name removed:
  /// "Mama Put - Mama Put - Lekki" reads "Mama Put - Lekki".
  String get displayName => chatDisplayName(counterpartName).name;

  /// The branch part of a business name ("Lekki"), when there is one.
  String? get displayPlace => chatDisplayName(counterpartName).place;
}

/// Splits "Business - Business - Branch" into the business once and the
/// branch, so a name never repeats.
({String name, String? place}) chatDisplayName(String raw) {
  final parts = <String>[];
  for (final part in raw.split(' - ')) {
    final t = part.trim();
    if (t.isNotEmpty && !parts.any((p) => p.toLowerCase() == t.toLowerCase())) {
      parts.add(t);
    }
  }
  if (parts.isEmpty) return (name: raw.trim(), place: null);
  if (parts.length == 1) return (name: parts.first, place: null);
  return (name: parts.first, place: parts.sublist(1).join(' · '));
}

/// The app's own Karryam service, which checks who the person is and what
/// they may do, then asks communication-service.
abstract class ChatBackend {
  /// Who is chatting in this app: a branch, a customer, a rider. Keeps device
  /// ids and caches apart per account.
  String get accountKey;

  Future<ChatGrant> issue();
  Future<List<ChatThread>> threads();
  Future<PlacedCall> placeCall(
    String threadId, {
    required String endpointId,
    required String requestKey,
  });
  Future<void> endCall(String callId);
}

/// Small persistent storage for the device's installation id.
abstract class ChatStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// The words that depend on which side of the chat the app is on.
class ChatCopy {
  const ChatCopy({
    this.emptyList = 'Your chats about orders and deliveries show here.',
    this.startHint = 'Say hello',
    this.privacyNote =
        'Messages and calls stay inside Karryam. Phone numbers are never shared.',
    this.completedNote =
        'This order is complete, so the chat is now read-only.',
    this.cancelledNote =
        'This order was cancelled, so the chat is now read-only.',
    this.fallbackName = 'Karryam user',
    this.unavailable = 'Chat is connecting. Pull down to try again.',
  });

  /// Vendor app wording.
  static const vendor = ChatCopy(
    emptyList:
        'When you accept an order, you can chat with that customer here.',
    startHint: 'Say hello to your customer',
    fallbackName: 'Customer',
    unavailable: 'Choose a branch to see its chats.',
  );

  /// Rider wording: chats with the customer and the vendor of a delivery.
  static const rider = ChatCopy(
    emptyList:
        'When you take a job, you can chat here with the customer, the vendor or your fleet.',
    startHint: 'Send a message',
    completedNote: 'This delivery is complete, so the chat is now read-only.',
    cancelledNote: 'This delivery was cancelled, so the chat is now read-only.',
    fallbackName: 'Karryam',
  );

  /// Customer app wording.
  static const customer = ChatCopy(
    emptyList:
        'When a vendor accepts your order, or a rider or driver takes your delivery or ride, you can chat with them here.',
    startHint: 'Send a message',
    fallbackName: 'Karryam',
  );

  final String emptyList,
      startHint,
      privacyNote,
      completedNote,
      cancelledNote,
      fallbackName,
      unavailable;
}
