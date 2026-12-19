import 'package:flutter/material.dart';

import '../chat_backend.dart';
import '../state/chat_hub.dart';
import 'call_screen.dart';
import 'chat_design.dart';
import 'chat_hub_scope.dart';
import 'chat_room_screen.dart';

/// Who the other side of a driver's or rider's chat is.
String chatRoleLabel(String kind) => switch (kind) {
  'CUSTOMER_RIDER' || 'CUSTOMER_DRIVER' => 'Customer',
  'FLEET_DRIVER' => 'Fleet',
  _ => 'Vendor',
};

/// A driver's live chats for the job in hand: the customer, the vendor or the
/// fleet, each with Message and Call. Only open chats show, and a driver only
/// has chats for work they currently carry, so this is exactly who to
/// contact now. Phone numbers are never shown. Shows nothing when there is
/// no chat.
class ChatContactsCard extends StatelessWidget {
  const ChatContactsCard({super.key, this.margin});

  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final hub = ChatHubScope.maybeOf(context);
    if (hub == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final threads = [
          for (final t in hub.inbox?.threads ?? const <ChatThread>[])
            if (t.open) t,
        ];
        if (threads.isEmpty) return const SizedBox.shrink();
        final p = ChatPalette.of(context);
        return Container(
          margin: margin ?? const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
          decoration: BoxDecoration(
            color: p.theirBubble,
            border: Border.all(color: p.hairline),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Contact',
                style: TextStyle(
                  color: p.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                'Chat and calls stay inside Karryam',
                style: TextStyle(color: p.muted, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              for (final thread in threads)
                _ContactRow(hub: hub, thread: thread),
            ],
          ),
        );
      },
    );
  }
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
    final role = chatRoleLabel(thread.kind);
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
                  '$role · ${thread.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.muted, fontSize: 12.5),
                ),
              ],
            ),
          ),
          IconButton.filledTonal(
            tooltip: 'Message ${role.toLowerCase()}',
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
