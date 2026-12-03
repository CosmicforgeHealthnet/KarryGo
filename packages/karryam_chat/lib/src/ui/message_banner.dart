import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/chat_hub.dart';
import '../state/chat_inbox_controller.dart';
import 'chat_design.dart';
import 'chat_room_screen.dart';

/// A new message shown at the top of the app while the person is on another
/// screen: who sent it and a preview. Tapping opens the chat; it goes away
/// on its own after a few seconds, or when swiped up.
class MessageBanner {
  OverlayEntry? _entry;
  Timer? _timer;

  void show(NavigatorState navigator, ChatAlert alert, ChatHub hub) {
    hide();
    final overlay = navigator.overlay;
    if (overlay == null) return;
    HapticFeedback.lightImpact();
    _entry = OverlayEntry(
      builder: (context) => _Banner(
        alert: alert,
        onOpen: () {
          hide();
          navigator.push(
            chatRoute<void>(ChatRoomScreen(hub: hub, thread: alert.thread)),
          );
        },
        onDismiss: hide,
      ),
    );
    overlay.insert(_entry!);
    _timer = Timer(const Duration(seconds: 4), hide);
  }

  void hide() {
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry = null;
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.alert,
    required this.onOpen,
    required this.onDismiss,
  });

  final ChatAlert alert;
  final VoidCallback onOpen, onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Positioned(
      left: 12,
      right: 12,
      top: MediaQuery.paddingOf(context).top + 8,
      child: Dismissible(
        key: const ValueKey('karryam-message-banner'),
        direction: DismissDirection.up,
        onDismissed: (_) => onDismiss(),
        child: Material(
          color: p.theirBubble,
          elevation: 6,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                children: [
                  Icon(Icons.chat_bubble_rounded, color: p.accent, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          alert.from,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.ink,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          alert.text.isEmpty ? 'New message' : alert.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
