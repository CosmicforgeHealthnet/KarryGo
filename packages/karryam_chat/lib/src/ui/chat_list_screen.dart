import 'package:flutter/material.dart';

import '../state/chat_hub.dart';
import '../chat_backend.dart';
import '../state/chat_inbox_controller.dart';
import 'chat_design.dart';
import 'chat_room_screen.dart';

/// Every chat of the account, open ones first, newest activity on
/// top.
class ChatListScreen extends StatelessWidget {
  const ChatListScreen({super.key, required this.hub});
  final ChatHub hub;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final inbox = hub.inbox;
    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.canvas,
        surfaceTintColor: Colors.transparent,
        title: const Text('Messages'),
      ),
      body: inbox == null
          ? _ChatUnavailable(message: hub.copy.unavailable)
          : ListenableBuilder(
              listenable: inbox,
              builder: (context, _) {
                if (inbox.loading && inbox.threads.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: ChatListSkeleton(),
                  );
                }
                if (inbox.threads.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: inbox.refresh,
                    child: ListView(
                      children: [
                        _EmptyChats(
                          failed: inbox.error != null,
                          copy: hub.copy,
                        ),
                      ],
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: inbox.refresh,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: inbox.threads.length,
                    separatorBuilder: (_, _) => Padding(
                      padding: const EdgeInsets.only(left: 80),
                      child: Divider(height: 1, color: p.hairline),
                    ),
                    itemBuilder: (context, i) => _ChatTile(
                      hub: hub,
                      thread: inbox.threads[i],
                      inbox: inbox,
                      onTap: () => Navigator.push(
                        context,
                        chatRoute<void>(
                          ChatRoomScreen(hub: hub, thread: inbox.threads[i]),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({
    required this.hub,
    required this.thread,
    required this.inbox,
    required this.onTap,
  });
  final ChatHub hub;
  final ChatThread thread;
  final ChatInboxController inbox;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final last = inbox.lastMessage[thread.conversationId];
    final unread = inbox.unread[thread.conversationId] ?? 0;
    final mine = last != null && last.senderId == inbox.session.principalId;
    final when = last?.createdAt ?? thread.closedAt;
    final kind = last == null || last.attachmentIds.isEmpty
        ? null
        : (last.text == 'Voice message' ? 'VOICE_NOTE' : 'IMAGE');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            ChatAvatar(
              name: thread.counterpartName,
              photoUrl: thread.counterpartPhotoUrl,
              size: 48,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          thread.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.ink,
                            fontSize: 16,
                            fontWeight: unread > 0
                                ? FontWeight.w700
                                : FontWeight.w600,
                          ),
                        ),
                      ),
                      if (when != null)
                        Text(
                          chatListTime(when),
                          style: TextStyle(
                            fontSize: 12,
                            color: unread > 0 ? p.accent : p.muted,
                            fontWeight: unread > 0
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      _OrderChip(thread: thread),
                      const SizedBox(width: 8),
                      if (mine) ...[
                        Icon(Icons.done_all_rounded, size: 15, color: p.muted),
                        const SizedBox(width: 4),
                      ],
                      if (kind == 'IMAGE')
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.photo_outlined,
                            size: 15,
                            color: p.muted,
                          ),
                        ),
                      if (kind == 'VOICE_NOTE')
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.mic_none_rounded,
                            size: 15,
                            color: p.muted,
                          ),
                        ),
                      Expanded(
                        child: Text(
                          last == null
                              ? (thread.open
                                    ? hub.copy.startHint
                                    : 'No messages')
                              : previewText(last.text, kind),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: unread > 0 ? p.ink : p.muted,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      if (unread > 0) _UnreadBadge(count: unread),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderChip extends StatelessWidget {
  const _OrderChip({required this.thread});
  final ChatThread thread;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final label = thread.open
        ? thread.title.replaceFirst('Order ', '')
        : (thread.closeReason == 'CANCELLED' ? 'Cancelled' : 'Completed');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: thread.open
            ? p.accent.withValues(alpha: 0.12)
            : p.muted.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: thread.open ? p.accent : p.muted,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(left: 8),
      constraints: const BoxConstraints(minWidth: 22),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: p.accent,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: p.dark ? const Color(0xFF06231F) : Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _EmptyChats extends StatelessWidget {
  const _EmptyChats({required this.failed, required this.copy});
  final bool failed;
  final ChatCopy copy;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 96, 32, 32),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(
              failed ? Icons.cloud_off_rounded : Icons.forum_outlined,
              color: p.accent,
              size: 32,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            failed ? 'Chats could not load' : 'No chats yet',
            style: TextStyle(
              color: p.ink,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            failed ? 'Pull down to try again.' : copy.emptyList,
            textAlign: TextAlign.center,
            style: TextStyle(color: p.muted, fontSize: 14, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _ChatUnavailable extends StatelessWidget {
  const _ChatUnavailable({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(message, style: TextStyle(color: p.muted, fontSize: 15)),
      ),
    );
  }
}
