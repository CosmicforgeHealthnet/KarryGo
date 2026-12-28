import 'package:flutter/material.dart';

import '../chat_backend.dart';
import '../state/chat_room_controller.dart';

/// Chat's visual language, derived from the Karryam theme so light and dark
/// modes both work: the branch's own bubbles in brand teal, the customer's on
/// the raised surface.
///
/// An app that places a [ChatSkinScope] gets its skin's colours instead.
class ChatPalette {
  ChatPalette.of(BuildContext context)
    : scheme = Theme.of(context).colorScheme,
      dark = Theme.of(context).brightness == Brightness.dark,
      skin = ChatSkinScope.maybeOf(context);

  final ColorScheme scheme;
  final bool dark;

  /// The app's own look, when it supplied one.
  final ChatSkin? skin;

  /// A quiet, warm canvas: the bubbles carry the colour.
  Color get canvas =>
      skin?.canvas ??
      (dark ? const Color(0xFF111315) : const Color(0xFFF4F5F3));
  Color get bar =>
      skin?.surface ?? (dark ? const Color(0xFF1A1C1F) : Colors.white);

  /// Your messages: solid brand colour with white text.
  Color get mineBubble =>
      skin?.accent ??
      (dark ? const Color(0xFF0E6B5F) : const Color(0xFF0A7D70));
  Color get mineInk => skin?.onAccent ?? Colors.white;
  Color get mineMuted =>
      (skin?.onAccent ?? Colors.white).withValues(alpha: .72);
  Color get theirBubble =>
      skin?.raised ?? (dark ? const Color(0xFF24272B) : Colors.white);
  Color get ink =>
      skin?.ink ?? (dark ? const Color(0xFFF2F2F3) : const Color(0xFF111418));
  Color get muted =>
      skin?.muted ?? (dark ? const Color(0xFFA9ADB4) : const Color(0xFF6B7470));
  Color get accent =>
      skin?.accent ??
      (dark ? const Color(0xFF45D7C4) : const Color(0xFF0A7D70));
  Color get tint =>
      skin?.accent.withValues(alpha: .14) ??
      (dark ? const Color(0xFF173430) : const Color(0xFFE4F3EF));

  /// Drawn on your own bubble, so with a skin it uses the skin's on-accent.
  Color get readTick =>
      skin?.onAccent ??
      (dark ? const Color(0xFF9FF0E3) : const Color(0xFFB8FFF2));
  Color get hairline =>
      skin?.border ??
      (dark ? const Color(0xFF2E3136) : const Color(0xFFE6E9E7));

  /// Comfortable reading width on phones; never a wall of text on tablets.
  double bubbleWidth(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    return (w * .78).clamp(0, 520).toDouble();
  }
}

/// The glyphs a [ChatSkin] draws in its own icon set.
enum ChatGlyph {
  back,
  chevronBack,
  call,
  hangUp,
  plus,
  camera,
  send,
  mic,
  micOff,
  speaker,
  check,
}

/// An app's own look for chat and calls: its colours, type, icons and
/// avatars, with the screens laid out to its design.
///
/// Optional: apps that place no [ChatSkinScope] keep the standard chat look,
/// unchanged. Sizes given to the skin are design pixels; [unit] turns them
/// into logical pixels.
@immutable
class ChatSkin {
  const ChatSkin({
    required this.canvas,
    required this.surface,
    required this.raised,
    required this.border,
    required this.ink,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.danger,
    required this.icon,
    required this.avatar,
    this.unit = 1,
    this.fontFamily,
    this.callRole,
  });

  /// The page behind everything.
  final Color canvas;

  /// Cards and the message field.
  final Color surface;

  /// The other person's bubbles and round buttons.
  final Color raised;
  final Color border;
  final Color ink;
  final Color muted;

  /// Your own bubbles, the send button and highlights.
  final Color accent;
  final Color onAccent;

  /// Ending a call.
  final Color danger;

  /// Draws [glyph] at [size] logical pixels.
  final Widget Function(ChatGlyph glyph, double size, Color color) icon;

  /// A person's picture or initials, [size] logical pixels across, with the
  /// accent [ring] the call screen uses.
  final Widget Function(
    BuildContext context,
    String name,
    double size,
    bool ring,
  )
  avatar;

  /// Logical pixels per design pixel.
  final double unit;
  final String? fontFamily;

  /// Who the call is with, e.g. "Passenger", shown before the call status.
  final String? callRole;

  double px(double designPixels) => designPixels * unit;

  TextStyle text(
    double designSize, {
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? height,
    double? letterSpacing,
  }) => TextStyle(
    fontFamily: fontFamily,
    fontSize: px(designSize),
    fontWeight: weight,
    color: color ?? ink,
    height: height,
    letterSpacing: letterSpacing == null ? null : px(letterSpacing),
  );

  /// A round button on the raised surface, as in the chat header.
  Widget circle({
    required ChatGlyph glyph,
    required double size,
    required VoidCallback? onTap,
    String? tooltip,
    double glyphSize = 24,
  }) {
    Widget button = Material(
      color: raised,
      shape: CircleBorder(side: BorderSide(color: border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox.square(
          dimension: px(size),
          child: Center(child: icon(glyph, px(glyphSize), ink)),
        ),
      ),
    );
    if (tooltip != null) button = Tooltip(message: tooltip, child: button);
    return button;
  }
}

/// Gives every chat screen below it the app's [ChatSkin]. Place it above
/// the navigator (e.g. in `MaterialApp.builder`).
class ChatSkinScope extends InheritedWidget {
  const ChatSkinScope({super.key, required this.skin, required super.child});

  final ChatSkin skin;

  static ChatSkin? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatSkinScope>()?.skin;

  @override
  bool updateShouldNotify(ChatSkinScope old) => old.skin != skin;
}

/// Where chat photos given as gateway paths ("/api/v1/...") load from: the
/// app's own server. Each app's chat backend sets it when it connects.
String? chatMediaOrigin;

/// A chat photo as a loadable address: https stays as it is, a gateway path
/// gets the app's server in front, anything else is no photo.
String? resolveChatPhoto(String? raw) {
  final u = raw?.trim() ?? '';
  if (u.startsWith('https://')) return u;
  final origin = chatMediaOrigin;
  if (u.startsWith('/api/v1/') && origin != null && origin.isNotEmpty) {
    return origin.replaceAll(RegExp(r'/+$'), '') + u;
  }
  return null;
}

/// The other side's photo or logo; their initials on a soft brand tone when
/// there is none or it does not load.
class ChatAvatar extends StatelessWidget {
  const ChatAvatar({
    super.key,
    required this.name,
    this.size = 44,
    this.photoUrl,
  });
  final String name;
  final double size;
  final String? photoUrl;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final skin = p.skin;
    if (skin != null && resolveChatPhoto(photoUrl) == null) {
      return skin.avatar(context, name, size, false);
    }
    final parts = chatDisplayName(name).name
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty && RegExp(r'[A-Za-z0-9]').hasMatch(s[0]))
        .toList();
    final initials = parts.isEmpty
        ? '?'
        : (parts.first[0] + (parts.length > 1 ? parts[1][0] : ''))
              .toUpperCase();
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: p.tint),
      child: Text(
        initials,
        style: TextStyle(
          color: p.accent,
          fontWeight: FontWeight.w700,
          fontSize: size * 0.36,
          letterSpacing: 0.2,
        ),
      ),
    );
    final url = resolveChatPhoto(photoUrl);
    if (url == null) return fallback;
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
        frameBuilder: (_, child, frame, sync) =>
            frame == null && !sync ? fallback : child,
      ),
    );
  }
}

/// Sent, delivered or read.
class TickIcon extends StatelessWidget {
  const TickIcon(this.tick, {super.key, this.size = 15, this.onBrand = false});
  final Tick tick;
  final double size;

  /// Drawn on your own (brand-coloured) bubble.
  final bool onBrand;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    return Icon(
      tick == Tick.sent ? Icons.done_rounded : Icons.done_all_rounded,
      size: size,
      color: tick == Tick.read
          ? (onBrand ? p.readTick : p.accent)
          : (onBrand ? p.mineMuted : p.muted),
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
