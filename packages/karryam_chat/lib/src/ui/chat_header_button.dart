import 'package:flutter/material.dart';

import '../state/chat_hub.dart';
import 'chat_design.dart';
import 'chat_list_screen.dart';

/// The app-wide way into customer chats, with the unread count.
class ChatHeaderButton extends StatelessWidget {
  const ChatHeaderButton({
    super.key,
    required this.hub,
    this.color,
    this.icon = Icons.chat_bubble_outline_rounded,
    this.glyph,
  });
  final ChatHub hub;

  /// Icon colour; defaults to the chat accent. Pass white on coloured headers.
  final Color? color;

  /// The bubble icon, so an app can match its own header icon set.
  final IconData icon;

  /// Replaces [icon] with a custom drawn icon when set.
  final Widget? glyph;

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
          child: glyph ?? Icon(icon, color: color ?? p.accent, size: 23),
        ),
      );
    },
  );
}
