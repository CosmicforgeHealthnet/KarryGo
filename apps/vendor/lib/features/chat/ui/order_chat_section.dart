import 'package:flutter/material.dart';

import '../../onboarding/ui/setup_design.dart';
import '../../orders/ui/order_design.dart';
import '../state/chat_hub.dart';
import 'call_screen.dart';
import 'chat_design.dart';
import 'chat_room_screen.dart';

/// "Customer" on an order: message or call them, once the order's chat
/// exists (from acceptance). Closed orders keep a read-only way in.
class OrderChatSection extends StatelessWidget {
  const OrderChatSection({
    super.key,
    required this.hub,
    required this.vendorOrderId,
  });
  final ChatHub hub;
  final String vendorOrderId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: hub,
    builder: (context, _) {
      final thread = hub.inbox?.byOrder(vendorOrderId);
      if (thread == null) return const SizedBox.shrink();
      final p = ChatPalette.of(context);
      final unread = hub.inbox?.unread[thread.conversationId] ?? 0;
      return OrderSection(
        title: 'Customer',
        icon: Icons.person_outline_rounded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ChatAvatar(name: thread.customerName, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        thread.customerName,
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        thread.open
                            ? 'Chat and calls stay inside Karryam'
                            : 'Chat history · read-only',
                        style: TextStyle(color: p.muted, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      setupRoute<void>(
                        ChatRoomScreen(hub: hub, thread: thread),
                      ),
                    ),
                    icon: Badge(
                      isLabelVisible: unread > 0,
                      label: Text('$unread'),
                      child: const Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 19,
                      ),
                    ),
                    label: Text(thread.open ? 'Message' : 'View chat'),
                  ),
                ),
                if (thread.canCall && hub.calls != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          fullscreenDialog: true,
                          builder: (_) => CallScreen.outgoing(
                            calls: hub.calls!,
                            thread: thread,
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.call_outlined, size: 19),
                      label: const Text('Call'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    },
  );
}
