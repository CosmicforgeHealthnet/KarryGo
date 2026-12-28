import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../cfmeet/cfmeet_api.dart';
import '../state/call_controller.dart';
import '../chat_backend.dart';
import '../state/chat_hub.dart';
import '../state/chat_room_controller.dart';
import 'call_screen.dart';
import 'chat_design.dart';
import 'chat_media.dart';

/// One customer chat, WhatsApp-style: grouped bubbles, day separators,
/// swipe to reply, photos, voice notes, ticks and typing.
class ChatRoomScreen extends StatefulWidget {
  const ChatRoomScreen({
    super.key,
    required this.hub,
    required this.thread,
    this.initialMessage,
  });
  final ChatHub hub;
  final ChatThread thread;

  /// Sent once as soon as the chat opens (a rider's problem report).
  final String? initialMessage;

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen>
    with WidgetsBindingObserver {
  late final ChatRoomController c = ChatRoomController(
    session: widget.hub.session!,
    thread: widget.thread,
    inbox: widget.hub.inbox!,
  );
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.hub.inbox?.viewing = widget.thread.conversationId;
    c.addListener(_changed);
    c.open().then((_) {
      final first = widget.initialMessage;
      if (first != null && mounted) c.sendText(first);
    });
    widget.hub.calls?.addListener(_callChanged);
    _scroll.addListener(() {
      // The list is reversed: the top of history is at maxScrollExtent.
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) {
        c.loadOlder();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      c.setVisible(state == AppLifecycleState.resumed);

  void _changed() => setState(() {});

  CallPhase? _lastPhase;

  /// When a call ends, its outcome appears in the chat.
  void _callChanged() {
    final phase = widget.hub.calls?.phase;
    if (phase == CallPhase.ended && _lastPhase != CallPhase.ended) {
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (mounted) c.loadCalls();
      });
    }
    _lastPhase = phase;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final inbox = widget.hub.inbox;
    if (inbox?.viewing == widget.thread.conversationId) inbox?.viewing = null;
    widget.hub.calls?.removeListener(_callChanged);
    c.removeListener(_changed);
    c.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _call() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => CallScreen.outgoing(
          calls: widget.hub.calls!,
          thread: widget.thread,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final t = widget.thread;
    final place = t.displayPlace;
    final subtitle = c.otherTyping
        ? 'typing…'
        : [?place, t.title, if (!c.canSend) 'Ended'].join(' · ');
    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.bar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        toolbarHeight: 64,
        shape: Border(bottom: BorderSide(color: p.hairline)),
        iconTheme: IconThemeData(color: p.ink),
        title: Row(
          children: [
            ChatAvatar(
              name: t.counterpartName,
              photoUrl: t.counterpartPhotoUrl,
              size: 42,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    t.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.2,
                    ),
                  ),
                  const SizedBox(height: 1),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: Text(
                      subtitle,
                      key: ValueKey(subtitle),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: c.otherTyping ? p.accent : p.muted,
                        fontWeight: c.otherTyping
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (c.canCall && widget.hub.calls != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: IconButton(
                tooltip: 'Voice call',
                style: IconButton.styleFrom(
                  backgroundColor: p.tint,
                  fixedSize: const Size(42, 42),
                ),
                icon: Icon(Icons.call_rounded, color: p.accent, size: 21),
                onPressed: _call,
              ),
            ),
          const SizedBox(width: 8),
        ],
      ),
      // On tablets the conversation keeps a readable column.
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            children: [
              Expanded(child: _messages(p)),
              if (c.canSend)
                _Composer(controller: c)
              else
                _ReadOnlyBar(
                  cancelled: t.closeReason == 'CANCELLED',
                  copy: widget.hub.copy,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _messages(ChatPalette p) {
    if (c.loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    }
    if (c.error != null && c.messages.isEmpty) {
      return Center(
        child: Text(
          'Messages could not load.',
          style: TextStyle(color: p.muted),
        ),
      );
    }
    final items = _items();
    if (items.isEmpty) {
      return _EmptyRoom(
        name: widget.thread.displayName,
        open: c.canSend,
        copy: widget.hub.copy,
      );
    }
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      itemCount: items.length + (c.loadingOlder ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == items.length) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        return items[items.length - 1 - i];
      },
    );
  }

  /// Builds the timeline oldest first: day separators, sent messages, then
  /// this device's pending ones and the typing bubble.
  List<Widget> _items() {
    final out = <Widget>[];
    DateTime? lastDay;
    String? lastSender;
    var nextCall = 0;
    void dayFor(DateTime t) {
      final day = DateTime(t.year, t.month, t.day);
      if (lastDay != day) {
        out.add(_DaySeparator(label: chatDayLabel(t)));
        lastDay = day;
        lastSender = null;
      }
    }

    void callsBefore(DateTime? t) {
      while (nextCall < c.calls.length &&
          (t == null || !c.calls[nextCall].at.isAfter(t))) {
        final call = c.calls[nextCall++];
        dayFor(call.at);
        out.add(_CallLogRow(entry: call));
        lastSender = null;
      }
    }

    for (var i = 0; i < c.messages.length; i++) {
      final m = c.messages[i];
      callsBefore(m.createdAt);
      final day = DateTime(
        m.createdAt.year,
        m.createdAt.month,
        m.createdAt.day,
      );
      if (lastDay != day) {
        out.add(_DaySeparator(label: chatDayLabel(m.createdAt)));
        lastDay = day;
        lastSender = null;
      }
      if (m.announcement) {
        out.add(_SystemNotice(text: m.text));
        lastSender = null;
        continue;
      }
      final next = i + 1 < c.messages.length ? c.messages[i + 1] : null;
      final lastOfGroup =
          next == null || next.senderId != m.senderId || next.announcement;
      out.add(
        _SwipeToReply(
          key: ValueKey(m.id),
          enabled: c.canSend,
          onReply: () => c.setReply(m),
          child: _Bubble(
            controller: c,
            message: m,
            firstOfGroup: lastSender != m.senderId,
            lastOfGroup: lastOfGroup,
          ),
        ),
      );
      lastSender = m.senderId;
    }
    callsBefore(null);
    for (final o in c.outgoing) {
      out.add(
        _PendingBubble(
          controller: c,
          message: o,
          key: ValueKey(o.clientMessageId),
        ),
      );
    }
    if (c.otherTyping) out.add(const _TypingBubble());
    return out;
  }
}

// ---- timeline pieces ----

class _DaySeparator extends StatelessWidget {
  const _DaySeparator({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: p.ink.withValues(alpha: p.dark ? .10 : .06),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: p.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _SystemNotice extends StatelessWidget {
  const _SystemNotice({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 24),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.verified_user_outlined, size: 14, color: p.accent),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: p.muted,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Marks messages from Karryam Support, so nobody mistakes them for the
/// other side.
class _SupportLabel extends StatelessWidget {
  const _SupportLabel({required this.name, required this.padded});
  final String name;
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(padded ? 8 : 0, padded ? 4 : 0, 0, 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.verified_user_rounded, size: 14, color: p.accent),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: p.accent,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.controller,
    required this.message,
    required this.firstOfGroup,
    required this.lastOfGroup,
  });
  final ChatRoomController controller;
  final ChatMessage message;
  final bool firstOfGroup, lastOfGroup;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final mine = controller.mine(message);
    final attachmentId = message.attachmentIds.isEmpty
        ? null
        : message.attachmentIds.first;
    final attachment = attachmentId == null
        ? null
        : controller.attachments[attachmentId];
    final isPhoto = attachment?.kind == 'IMAGE';
    final isVoice = attachment?.kind == 'VOICE_NOTE';
    // The label the sender's app had to add is not shown under media.
    final caption = (isPhoto && message.text == 'Photo') || isVoice
        ? ''
        : message.text;
    final reply = controller.byId(message.replyToId);
    final support = mine ? null : controller.supportName(message);
    const r = Radius.circular(20);
    const tight = Radius.circular(6);
    final ink = mine ? p.mineInk : p.ink;
    final soft = mine ? p.mineMuted : p.muted;
    final radius = BorderRadius.only(
      topLeft: !mine && !firstOfGroup ? tight : r,
      topRight: mine && !firstOfGroup ? tight : r,
      bottomLeft: !mine && !lastOfGroup ? tight : r,
      bottomRight: mine && !lastOfGroup ? tight : r,
    );
    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          chatClock(message.createdAt),
          style: TextStyle(fontSize: 10.5, color: soft),
        ),
        if (mine) ...[
          const SizedBox(width: 3),
          TickIcon(controller.tickFor(message), size: 14, onBrand: true),
        ],
      ],
    );
    return Padding(
      padding: EdgeInsets.only(
        top: firstOfGroup ? 8 : 2,
        bottom: lastOfGroup ? 2 : 0,
      ),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: p.bubbleWidth(context)),
          child: GestureDetector(
            onLongPress: () => _actions(context),
            child: Container(
              padding: isPhoto
                  ? const EdgeInsets.all(4)
                  : const EdgeInsets.fromLTRB(14, 9, 12, 7),
              decoration: BoxDecoration(
                color: mine ? p.mineBubble : p.theirBubble,
                borderRadius: radius,
                boxShadow: p.dark || mine
                    ? null
                    : const [
                        BoxShadow(
                          color: Color(0x0F000000),
                          blurRadius: 6,
                          offset: Offset(0, 1),
                        ),
                      ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (support != null && firstOfGroup)
                    _SupportLabel(name: support, padded: isPhoto),
                  if (reply != null)
                    _ReplyQuote(
                      controller: controller,
                      message: reply,
                      onBrand: mine,
                    ),
                  if (isPhoto)
                    ChatPhoto(
                      controller: controller,
                      attachmentId: attachmentId!,
                      radius: 14,
                    )
                  else if (isVoice)
                    VoiceNotePlayer(
                      controller: controller,
                      attachment: attachment!,
                      mine: mine,
                    )
                  else if (attachmentId != null && attachment == null)
                    const SizedBox(
                      width: 160,
                      height: 40,
                      child: Center(
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                    ),
                  if (caption.isNotEmpty)
                    Padding(
                      padding: isPhoto
                          ? const EdgeInsets.fromLTRB(8, 6, 8, 0)
                          : EdgeInsets.zero,
                      child: Text(
                        caption,
                        style: TextStyle(
                          color: ink,
                          fontSize: 15.5,
                          height: 1.35,
                        ),
                      ),
                    ),
                  Padding(
                    padding: isPhoto
                        ? const EdgeInsets.fromLTRB(0, 4, 6, 2)
                        : const EdgeInsets.only(top: 2),
                    child: Align(
                      alignment: Alignment.bottomRight,
                      widthFactor: 1,
                      child: meta,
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

  void _actions(BuildContext context) {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (controller.canSend)
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Reply'),
                onTap: () {
                  Navigator.pop(sheet);
                  controller.setReply(message);
                },
              ),
            if (message.text.isNotEmpty && message.attachmentIds.isEmpty)
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copy'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: message.text));
                  Navigator.pop(sheet);
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _ReplyQuote extends StatelessWidget {
  const _ReplyQuote({
    required this.controller,
    required this.message,
    this.onClose,
    this.onBrand = false,
  });
  final ChatRoomController controller;
  final ChatMessage message;
  final VoidCallback? onClose;

  /// Inside your own (brand-coloured) bubble.
  final bool onBrand;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final kind = message.attachmentIds.isEmpty
        ? null
        : controller.attachments[message.attachmentIds.first]?.kind;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: onBrand
            ? Colors.white.withValues(alpha: .14)
            : p.ink.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border(
          left: BorderSide(color: onBrand ? p.mineInk : p.accent, width: 3),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  controller.senderName(message),
                  style: TextStyle(
                    color: onBrand ? p.mineInk : p.accent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  previewText(message.text, kind),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: onBrand ? p.mineMuted : p.muted,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          if (onClose != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Cancel reply',
              icon: Icon(Icons.close_rounded, size: 18, color: p.muted),
              onPressed: onClose,
            ),
        ],
      ),
    );
  }
}

class _PendingBubble extends StatelessWidget {
  const _PendingBubble({
    super.key,
    required this.controller,
    required this.message,
  });
  final ChatRoomController controller;
  final OutgoingMessage message;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final failed = message.state == OutgoingState.failed;
    final photo = message.kind == 'IMAGE' && message.bytes != null;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Align(
        alignment: Alignment.centerRight,
        child: GestureDetector(
          onTap: failed ? () => _failedMenu(context) : null,
          child: Opacity(
            opacity: failed ? 1 : 0.85,
            child: Container(
              constraints: BoxConstraints(maxWidth: p.bubbleWidth(context)),
              padding: photo
                  ? const EdgeInsets.all(4)
                  : const EdgeInsets.fromLTRB(14, 9, 12, 7),
              decoration: BoxDecoration(
                color: p.mineBubble,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (photo)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(
                        message.bytes!,
                        width: 220,
                        fit: BoxFit.cover,
                      ),
                    )
                  else if (message.kind == 'VOICE_NOTE')
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.mic_rounded, color: p.mineInk, size: 18),
                        const SizedBox(width: 6),
                        Text(
                          'Voice message · ${durationLabel(message.durationMs ?? 0)}',
                          style: TextStyle(color: p.mineInk),
                        ),
                      ],
                    )
                  else
                    Text(
                      message.text,
                      style: TextStyle(
                        color: p.mineInk,
                        fontSize: 15.5,
                        height: 1.35,
                      ),
                    ),
                  const SizedBox(height: 3),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (failed) ...[
                        Icon(
                          Icons.error_outline_rounded,
                          size: 14,
                          color: p.mineInk,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Not sent · tap to retry',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: p.mineInk,
                          ),
                        ),
                      ] else
                        Icon(
                          Icons.schedule_rounded,
                          size: 13,
                          color: p.mineMuted,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _failedMenu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: const Text('Try again'),
              onTap: () {
                Navigator.pop(sheet);
                controller.retry(message);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Delete'),
              onTap: () {
                Navigator.pop(sheet);
                controller.discard(message);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _TypingBubble extends StatefulWidget {
  const _TypingBubble();
  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble>
    with SingleTickerProviderStateMixin {
  late final _a = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: p.theirBubble,
            borderRadius: BorderRadius.circular(18),
          ),
          child: AnimatedBuilder(
            animation: _a,
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < 3; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2.5),
                    child: Opacity(
                      opacity: 0.35 + 0.65 * _pulse((_a.value - i * 0.18) % 1),
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: p.muted,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  double _pulse(double t) => t < 0.5 ? t * 2 : (1 - t) * 2;
}

/// Swipe a message right to reply to it.
class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({
    super.key,
    required this.child,
    required this.onReply,
    required this.enabled,
  });
  final Widget child;
  final VoidCallback onReply;
  final bool enabled;
  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  double _dx = 0;
  bool _armed = false;
  static const _trigger = 64.0;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final p = ChatPalette.of(context);
    return GestureDetector(
      onHorizontalDragUpdate: (d) {
        setState(() => _dx = (_dx + d.delta.dx).clamp(0, 90));
        if (!_armed && _dx >= _trigger) {
          _armed = true;
          HapticFeedback.lightImpact();
        }
      },
      onHorizontalDragEnd: (_) {
        if (_armed) widget.onReply();
        setState(() {
          _dx = 0;
          _armed = false;
        });
      },
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Opacity(
            opacity: (_dx / _trigger).clamp(0, 1),
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Icon(Icons.reply_rounded, color: p.accent, size: 22),
            ),
          ),
          AnimatedContainer(
            duration: Duration(milliseconds: _dx == 0 ? 180 : 0),
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(_dx, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

class _EmptyRoom extends StatelessWidget {
  const _EmptyRoom({
    required this.name,
    required this.open,
    required this.copy,
  });
  final String name;
  final bool open;
  final ChatCopy copy;
  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(36, 24, 36, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: p.tint,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        open
                            ? Icons.waving_hand_outlined
                            : Icons.chat_bubble_outline_rounded,
                        size: 32,
                        color: p.accent,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      open ? 'Say hello to $name' : 'No messages',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: p.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      open
                          ? copy.privacyNote
                          : 'This chat closed without any messages.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 14,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReadOnlyBar extends StatelessWidget {
  const _ReadOnlyBar({required this.cancelled, required this.copy});
  final bool cancelled;
  final ChatCopy copy;
  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
          decoration: BoxDecoration(
            color: p.bar,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: p.hairline),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: p.ink.withValues(alpha: p.dark ? .10 : .05),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.lock_outline_rounded,
                  size: 18,
                  color: p.muted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  cancelled ? copy.cancelledNote : copy.completedNote,
                  style: TextStyle(
                    color: p.muted,
                    fontSize: 13.5,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- composer ----

class _Composer extends StatefulWidget {
  const _Composer({required this.controller});
  final ChatRoomController controller;
  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _recorder = VoiceRecorderController();
  bool get _hasText => _text.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      widget.controller.composing(_text.text);
      setState(() {});
    });
    _recorder.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text;
    _text.clear();
    await widget.controller.sendText(text);
  }

  Future<void> _pick(ImageSource source) async {
    final file = await ImagePicker().pickImage(
      source: source,
      maxWidth: 2048,
      imageQuality: 82,
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    final type =
        file.mimeType ??
        (file.name.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg');
    if (!mounted) return;
    final caption = await showPhotoPreview(context, bytes);
    if (caption == null) return;
    await widget.controller.sendPhoto(bytes, type, file.name, caption: caption);
  }

  void _attach() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _AttachOption(
                icon: Icons.photo_camera_outlined,
                label: 'Camera',
                onTap: () {
                  Navigator.pop(sheet);
                  _pick(ImageSource.camera);
                },
              ),
              _AttachOption(
                icon: Icons.photo_library_outlined,
                label: 'Gallery',
                onTap: () {
                  Navigator.pop(sheet);
                  _pick(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _startRecording() async {
    HapticFeedback.mediumImpact();
    final ok = await _recorder.start();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Allow the microphone to send voice messages.'),
        ),
      );
    }
  }

  Future<void> _finishRecording() async {
    final note = await _recorder.stop();
    if (note != null) {
      await widget.controller.sendVoice(note.bytes, note.durationMs);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final c = widget.controller;
    final surface = p.bar;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        color: surface,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: c.replyTo == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                      child: _ReplyQuote(
                        controller: c,
                        message: c.replyTo!,
                        onClose: () => c.setReply(null),
                      ),
                    ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (_recorder.recording)
                  Expanded(child: _RecordingBar(recorder: _recorder))
                else ...[
                  IconButton(
                    tooltip: 'Send a photo',
                    icon: Icon(
                      Icons.add_circle_outline_rounded,
                      color: p.muted,
                    ),
                    onPressed: _attach,
                  ),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: p.dark
                            ? const Color(0xFF24272B)
                            : const Color(0xFFF4F5F3),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: p.hairline),
                      ),
                      child: TextField(
                        controller: _text,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 5,
                        maxLength: 4000,
                        textCapitalization: TextCapitalization.sentences,
                        style: TextStyle(color: p.ink, fontSize: 15.5),
                        decoration: InputDecoration(
                          hintText: 'Message',
                          counterText: '',
                          hintStyle: TextStyle(color: p.muted),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 11,
                          ),
                          suffixIcon: _hasText
                              ? null
                              : IconButton(
                                  tooltip: 'Take a photo',
                                  icon: Icon(
                                    Icons.photo_camera_outlined,
                                    color: p.muted,
                                    size: 22,
                                  ),
                                  onPressed: () => _pick(ImageSource.camera),
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                _SendButton(
                  mode: _recorder.recording
                      ? _SendMode.stopRecording
                      : (_hasText ? _SendMode.send : _SendMode.record),
                  onSend: _send,
                  onRecord: _startRecording,
                  onStopRecording: _finishRecording,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AttachOption extends StatelessWidget {
  const _AttachOption({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: p.accent),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(color: p.ink, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

enum _SendMode { send, record, stopRecording }

class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.mode,
    required this.onSend,
    required this.onRecord,
    required this.onStopRecording,
  });
  final _SendMode mode;
  final VoidCallback onSend, onRecord, onStopRecording;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final icon = switch (mode) {
      _SendMode.send => Icons.send_rounded,
      _SendMode.record => Icons.mic_rounded,
      _SendMode.stopRecording => Icons.send_rounded,
    };
    return Material(
      color: p.mineBubble,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: switch (mode) {
          _SendMode.send => onSend,
          _SendMode.record => onRecord,
          _SendMode.stopRecording => onStopRecording,
        },
        child: SizedBox(
          width: 46,
          height: 46,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            transitionBuilder: (child, a) =>
                ScaleTransition(scale: a, child: child),
            child: Icon(
              icon,
              key: ValueKey(icon),
              size: 21,
              color: Colors.white,
              semanticLabel: mode == _SendMode.record
                  ? 'Record a voice message'
                  : 'Send',
            ),
          ),
        ),
      ),
    );
  }
}

class _RecordingBar extends StatelessWidget {
  const _RecordingBar({required this.recorder});
  final VoiceRecorderController recorder;
  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Discard',
            icon: Icon(
              Icons.delete_outline_rounded,
              color: Theme.of(context).colorScheme.error,
            ),
            onPressed: recorder.cancel,
          ),
          const _RecDot(),
          const SizedBox(width: 8),
          Text(
            durationLabel(recorder.elapsed.inMilliseconds),
            style: TextStyle(
              color: p.ink,
              fontSize: 15,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: LiveWaveform(levels: recorder.levels, color: p.accent),
          ),
        ],
      ),
    );
  }
}

class _RecDot extends StatefulWidget {
  const _RecDot();
  @override
  State<_RecDot> createState() => _RecDotState();
}

class _RecDotState extends State<_RecDot> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);
  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(begin: 0.35, end: 1.0).animate(_a),
    child: Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.error,
        shape: BoxShape.circle,
      ),
    ),
  );
}

/// Colours chat needs beyond the shared theme.
abstract final class KarryamChatColors {
  static const pillDark = Color(0xFF1C2732);
  static const fieldDark = Color(0xFF1E2A35);
}

/// A call in the timeline: "Voice call · 2:31", "Missed voice call", "No
/// answer" or "Declined call", from this branch's point of view.
class _CallLogRow extends StatelessWidget {
  const _CallLogRow({required this.entry});
  final CallLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final error = Theme.of(context).colorScheme.error;
    final (IconData icon, String label, bool alarming) = entry.answered
        ? (
            entry.outbound
                ? Icons.call_made_rounded
                : Icons.call_received_rounded,
            'Voice call${entry.durationMs == null ? '' : ' · ${durationLabel(entry.durationMs!)}'}',
            false,
          )
        : entry.outbound
        ? (Icons.call_made_rounded, 'No answer', false)
        : entry.outcome == 'DECLINED'
        ? (Icons.call_end_rounded, 'Declined call', false)
        : (Icons.call_missed_rounded, 'Missed voice call', true);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: p.theirBubble,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: p.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: alarming ? error : p.accent),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: alarming ? error : p.ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                chatClock(entry.at),
                style: TextStyle(color: p.muted, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
