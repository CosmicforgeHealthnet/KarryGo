import 'package:flutter/material.dart';
import 'package:karryam_chat/karryam_chat.dart';

/// The rider's ways to reach the customer and the branch about one delivery.
/// Each row shows once its chat exists; after the delivery ends it opens the
/// read-only history. Phone numbers are never shown.
class RiderChatContacts extends StatelessWidget {
  const RiderChatContacts({
    super.key,
    required this.hub,
    required this.missionId,
  });
  final ChatHub hub;
  final String missionId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: hub,
    builder: (context, _) {
      final inbox = hub.inbox;
      final threads = [
        for (final kind in const ['CUSTOMER_RIDER', 'VENDOR_RIDER'])
          ?inbox?.byReference(missionId, kind: kind),
      ];
      if (threads.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          children: [
            for (final thread in threads) _ContactRow(hub: hub, thread: thread),
          ],
        ),
      );
    },
  );
}

class _ContactRow extends StatelessWidget {
  const _ContactRow({required this.hub, required this.thread});
  final ChatHub hub;
  final ChatThread thread;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final unread = hub.inbox?.unread[thread.conversationId] ?? 0;
    final calls = hub.calls;
    final role = thread.kind == 'CUSTOMER_RIDER' ? 'Customer' : 'Branch';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          ChatAvatar(
            name: thread.counterpartName,
            photoUrl: thread.counterpartPhotoUrl,
            size: 40,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  thread.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  thread.open ? role : '$role · read-only',
                  style: TextStyle(color: p.muted, fontSize: 12.5),
                ),
              ],
            ),
          ),
          IconButton.filledTonal(
            tooltip: thread.open
                ? 'Message ${role.toLowerCase()}'
                : 'View chat',
            onPressed: () => Navigator.push(
              context,
              chatRoute<void>(ChatRoomScreen(hub: hub, thread: thread)),
            ),
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text(unread > 99 ? '99+' : '$unread'),
              child: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
            ),
          ),
          if (thread.canCall && calls != null)
            IconButton.filledTonal(
              tooltip: 'Call ${role.toLowerCase()}',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) =>
                      CallScreen.outgoing(calls: calls, thread: thread),
                ),
              ),
              icon: const Icon(Icons.call_outlined, size: 20),
            ),
        ],
      ),
    );
  }
}
