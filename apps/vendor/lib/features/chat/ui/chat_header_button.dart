import 'package:flutter/material.dart';

import '../../onboarding/ui/setup_design.dart';
import '../state/chat_hub.dart';
import 'chat_design.dart';
import 'chat_list_screen.dart';

/// The app-wide way into customer chats, with the unread count.
class ChatHeaderButton extends StatelessWidget {
  const ChatHeaderButton({super.key, required this.hub});
  final ChatHub hub;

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
                setupRoute<void>(ChatListScreen(hub: hub)),
              ),
        icon: Badge(
          isLabelVisible: unread > 0,
          backgroundColor: p.accent,
          textColor: p.dark ? const Color(0xFF06231F) : Colors.white,
          label: Text(unread > 99 ? '99+' : '$unread'),
          child: Icon(
            Icons.chat_bubble_outline_rounded,
            color: p.accent,
            size: 23,
          ),
        ),
      );
    },
  );
}
