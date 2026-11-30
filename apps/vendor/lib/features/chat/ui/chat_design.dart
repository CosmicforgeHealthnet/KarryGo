import 'package:flutter/material.dart';

import '../../../core/theme/vendor_theme.dart';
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

  Color get canvas => dark ? KarryamColors.darkCanvas : const Color(0xFFF3F6F4);
  Color get mineBubble =>
      dark ? const Color(0xFF0F4A44) : const Color(0xFFD8F5F0);
  Color get theirBubble => dark ? KarryamColors.darkRaised : Colors.white;
  Color get ink => dark ? KarryamColors.darkText : KarryamColors.navy;
  Color get muted => dark ? KarryamColors.darkMuted : const Color(0xFF6B7684);
  Color get accent => dark ? const Color(0xFF64DBC9) : KarryamColors.tealInk;
  Color get readTick =>
      dark ? const Color(0xFF64DBC9) : const Color(0xFF00A891);
  Color get hairline =>
      dark ? KarryamColors.darkBorder : const Color(0xFFE3E8E5);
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
