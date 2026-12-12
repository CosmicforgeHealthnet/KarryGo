import 'package:flutter/material.dart';

import '../state/chat_hub.dart';
import 'chat_design.dart';
import 'chat_list_screen.dart';

/// The app-wide way into customer chats, with the unread count.
class ChatHeaderButton extends StatelessWidget {
  const ChatHeaderButton({super.key, required this.hub, this.color});
  final ChatHub hub;

  /// Icon colour; defaults to the chat accent. Pass white on coloured headers.
  final Color? color;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: hub,
    builder: (context, _) {
      final p = ChatPalette.of(context);
      final unread = hub.unread;
      return IconButton(
        tooltip: unread > 0 ? 'Messages, $unread unread' : 'Messages',
        onPressed: hub.inbox == null
            ? null
            : () => Navigator.push(
                context,
                chatRoute<void>(ChatListScreen(hub: hub)),
              ),
        icon: Badge(
          isLabelVisible: unread > 0,
          // Unread counts are red in every app.
          backgroundColor: const Color(0xFFE5484D),
          textColor: Colors.white,
          label: Text(unread > 99 ? '99+' : '$unread'),
          child: Icon(
            Icons.chat_bubble_outline_rounded,
            color: color ?? p.accent,
            size: 23,
          ),
        ),
      );
    },
  );
}
