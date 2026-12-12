import 'package:flutter/material.dart';
import 'package:karryam_chat/karryam_chat.dart';

/// Message and call buttons for one order's chat. Shows nothing until the
/// chat exists (vendor acceptance, rider assignment); after the order closes
/// it keeps a read-only way into the history. Phone numbers never show.
class OrderChatActions extends StatelessWidget {
  const OrderChatActions({
    super.key,
    required this.reference,
    required this.kind,
    this.label,
  });

  final String reference, kind;

  /// The full-width button's label; without one the buttons are compact
  /// icons, for a card row.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final hub = ChatHubScope.maybeOf(context);
    if (hub == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final thread = hub.inbox?.byReference(reference, kind: kind);
        if (thread == null) return const SizedBox.shrink();
        final unread = hub.inbox?.unread[thread.conversationId] ?? 0;
        final calls = hub.calls;
        void open() => Navigator.push(
          context,
          chatRoute<void>(ChatRoomScreen(hub: hub, thread: thread)),
        );
        void call() => Navigator.push(
          context,
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => CallScreen.outgoing(calls: calls!, thread: thread),
          ),
        );
        final canCall = thread.canCall && calls != null;
        final chatIcon = Badge(
          isLabelVisible: unread > 0,
          label: Text(unread > 99 ? '99+' : '$unread'),
          child: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
        );

        final text = label;
        if (text == null) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton.filledTonal(
                tooltip: thread.open ? 'Message' : 'View chat',
                onPressed: open,
                icon: chatIcon,
              ),
              if (canCall)
                IconButton.filledTonal(
                  tooltip: 'Call',
                  onPressed: call,
                  icon: const Icon(Icons.call_outlined, size: 20),
                ),
            ],
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: open,
                  icon: chatIcon,
                  label: Text(
                    thread.open ? text : 'View chat',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (canCall) ...[
                const SizedBox(width: 8),
                IconButton.outlined(
                  tooltip: 'Call',
                  onPressed: call,
                  icon: const Icon(Icons.call_outlined, size: 20),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
