import 'package:flutter/material.dart';

import 'package:karryam_chat/karryam_chat.dart';

/// The customer on an order: their photo and name, with round Message and
/// Call buttons, once the order's chat exists (from acceptance). Closed
/// orders keep a read-only way in. [OrderChatSection.preview] draws the same
/// row for sample orders, without a real chat behind it.
class OrderChatSection extends StatelessWidget {
  const OrderChatSection({
    super.key,
    required ChatHub this.hub,
    required this.vendorOrderId,
    this.fallbackPhotoUrl,
  }) : previewName = null,
       previewPhoto = null,
       onPreview = null;

  /// The same row for a sample order; taps call [onPreview].
  const OrderChatSection.preview({
    super.key,
    required String name,
    required VoidCallback this.onPreview,
    String? photoUrl,
  }) : hub = null,
       fallbackPhotoUrl = null,
       vendorOrderId = '',
       previewName = name,
       previewPhoto = photoUrl;

  final ChatHub? hub;
  final String vendorOrderId;
  final String? previewName, previewPhoto;

  /// The order's own customer photo, used when the chat has none.
  final String? fallbackPhotoUrl;
  final VoidCallback? onPreview;

  @override
  Widget build(BuildContext context) {
    final preview = previewName;
    if (preview != null) {
      return _ContactRow(
        name: preview,
        photoUrl: previewPhoto,
        note: 'Customer',
        onMessage: onPreview!,
        onCall: onPreview,
      );
    }
    final hub = this.hub!;
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final thread = hub.inbox?.byReference(
          vendorOrderId,
          kind: 'CUSTOMER_VENDOR',
        );
        if (thread == null) return const SizedBox.shrink();
        final unread = hub.inbox?.unread[thread.conversationId] ?? 0;
        return _ContactRow(
          name: thread.displayName,
          // The chat's photo when it can load, else the order's own.
          photoUrl: resolveChatPhoto(thread.counterpartPhotoUrl) != null
              ? thread.counterpartPhotoUrl
              : fallbackPhotoUrl,
          note: thread.open ? 'Customer' : 'Customer · chat closed',
          unread: unread,
          onMessage: () => Navigator.push(
            context,
            chatRoute<void>(ChatRoomScreen(hub: hub, thread: thread)),
          ),
          onCall: thread.canCall && hub.calls != null
              ? () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    fullscreenDialog: true,
                    builder: (_) =>
                        CallScreen.outgoing(calls: hub.calls!, thread: thread),
                  ),
                )
              : null,
        );
      },
    );
  }
}

class _ContactRow extends StatelessWidget {
  const _ContactRow({
    required this.name,
    required this.note,
    required this.onMessage,
    this.photoUrl,
    this.unread = 0,
    this.onCall,
  });
  final String name, note;
  final String? photoUrl;
  final int unread;
  final VoidCallback onMessage;
  final VoidCallback? onCall;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final teal = dark ? const Color(0xFF00A3A3) : const Color(0xFF009595);
    final tint = dark ? const Color(0xFF103A3A) : const Color(0xFFDDF5F5);
    Widget round(
      IconData icon,
      String tip,
      VoidCallback onTap, {
      int badge = 0,
    }) => Tooltip(
      message: tip,
      child: Material(
        color: tint,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: Badge(
                isLabelVisible: badge > 0,
                label: Text('$badge'),
                child: Icon(icon, size: 21, color: teal),
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          ChatAvatar(name: name, photoUrl: photoUrl, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(note, style: TextStyle(color: p.muted, fontSize: 12.5)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          round(
            Icons.chat_bubble_outline_rounded,
            'Message',
            onMessage,
            badge: unread,
          ),
          if (onCall != null) ...[
            const SizedBox(width: 10),
            round(Icons.call_outlined, 'Call', onCall!),
          ],
        ],
      ),
    );
  }
}
