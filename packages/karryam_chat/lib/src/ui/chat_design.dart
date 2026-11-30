import 'package:flutter/material.dart';

import '../state/chat_room_controller.dart';

/// Chat's visual language, derived from the Karryam theme so light and dark
/// modes both work: the branch's own bubbles in brand teal, the customer's on
/// the raised surface.
class ChatPalette {
  ChatPalette.of(BuildContext context)
    : scheme = Theme.of(context).colorScheme,
      dark = Theme.of(context).brightness == Brightness.dark;

  final ColorScheme scheme;
  final bool dark;

  Color get canvas => dark ? ChatBrand.darkCanvas : const Color(0xFFF3F6F4);
  Color get mineBubble =>
      dark ? const Color(0xFF0F4A44) : const Color(0xFFD8F5F0);
  Color get theirBubble => dark ? ChatBrand.darkRaised : Colors.white;
  Color get ink => dark ? ChatBrand.darkText : ChatBrand.navy;
  Color get muted => dark ? ChatBrand.darkMuted : const Color(0xFF6B7684);
  Color get accent => dark ? const Color(0xFF64DBC9) : ChatBrand.tealInk;
  Color get readTick =>
      dark ? const Color(0xFF64DBC9) : const Color(0xFF00A891);
  Color get hairline => dark ? ChatBrand.darkBorder : const Color(0xFFE3E8E5);
}

/// The customer's initials on a soft brand tone.
class ChatAvatar extends StatelessWidget {
  const ChatAvatar({super.key, required this.name, this.size = 44});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .toList();
    final initials = parts.isEmpty
        ? '?'
        : (parts.first[0] + (parts.length > 1 ? parts.last[0] : ''))
              .toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: p.dark
              ? const [Color(0xFF1E3A47), Color(0xFF15555A)]
              : const [Color(0xFFE6F9F6), Color(0xFFC9EFE8)],
        ),
      ),
      child: Text(
        initials,
        style: TextStyle(
          color: p.accent,
          fontWeight: FontWeight.w700,
          fontSize: size * 0.36,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

/// Sent, delivered or read.
class TickIcon extends StatelessWidget {
  const TickIcon(this.tick, {super.key, this.size = 15});
  final Tick tick;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Icon(
      tick == Tick.sent ? Icons.done_rounded : Icons.done_all_rounded,
      size: size,
      color: tick == Tick.read ? p.readTick : p.muted,
      semanticLabel: switch (tick) {
        Tick.sent => 'Sent',
        Tick.delivered => 'Delivered',
        Tick.read => 'Read',
      },
    );
  }
}

String chatClock(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m ${t.hour < 12 ? 'am' : 'pm'}';
}

/// "9:41 am" today, "Yesterday", a weekday this week, otherwise a date.
String chatListTime(DateTime t) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return chatClock(t);
  if (diff == 1) return 'Yesterday';
  if (diff < 7) {
    return const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][t.weekday -
        1];
  }
  return '${t.day}/${t.month}/${t.year % 100}';
}

/// Day separator text inside a chat.
String chatDayLabel(DateTime t) {
  final now = DateTime.now();
  final diff = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${t.day} ${months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}';
}

String durationLabel(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// What a message looks like in the chat list.
String previewText(String text, String? kind) => switch (kind) {
  'IMAGE' => text == 'Photo' ? 'Photo' : 'Photo · $text',
  'VOICE_NOTE' => 'Voice message',
  _ => text,
};

/// Karryam's brand colours, shared by every app's chat.
abstract final class ChatBrand {
  static const navy = Color(0xFF0B1F44);
  static const teal = Color(0xFF00C2A8);
  static const tealInk = Color(0xFF007D6D);
  static const darkCanvas = Color(0xFF0E151C);
  static const darkRaised = Color(0xFF202D39);
  static const darkBorder = Color(0xFF344452);
  static const darkText = Color(0xFFE9F1F4);
  static const darkMuted = Color(0xFFB1C1CB);
}

/// The page transition chat screens use: a short fade and rise.
PageRoute<T> chatRoute<T>(Widget screen) => PageRouteBuilder<T>(
  pageBuilder: (context, animation, secondary) => screen,
  transitionDuration: const Duration(milliseconds: 300),
  reverseTransitionDuration: const Duration(milliseconds: 240),
  transitionsBuilder: (context, animation, secondary, child) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final eased = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: eased,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.03),
          end: Offset.zero,
        ).animate(eased),
        child: child,
      ),
    );
  },
);

/// Placeholder rows while the chat list loads.
class ChatListSkeleton extends StatefulWidget {
  const ChatListSkeleton({super.key, this.rows = 6});
  final int rows;
  @override
  State<ChatListSkeleton> createState() => _ChatListSkeletonState();
}

class _ChatListSkeletonState extends State<ChatListSkeleton>
    with SingleTickerProviderStateMixin {
  late final _a = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: p.ink.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(6),
      ),
    );
    return FadeTransition(
      opacity: Tween(begin: 0.55, end: 1.0).animate(_a),
      child: Column(
        children: [
          for (var i = 0; i < widget.rows; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: p.ink.withValues(alpha: 0.07),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        bar(140, 14),
                        const SizedBox(height: 8),
                        bar(double.infinity, 12),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
