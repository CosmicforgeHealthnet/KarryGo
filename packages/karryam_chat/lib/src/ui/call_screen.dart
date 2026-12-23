import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/call_controller.dart';
import '../chat_backend.dart';
import '../state/chat_hub.dart';
import '../state/chat_inbox_controller.dart';
import 'chat_design.dart';
import 'message_banner.dart';

/// Full-screen voice call: ringing, connecting, live and ended.
class CallScreen extends StatefulWidget {
  const CallScreen.outgoing({
    super.key,
    required this.calls,
    required ChatThread this.thread,
  });
  const CallScreen.incoming({super.key, required this.calls}) : thread = null;

  final CallController calls;
  final ChatThread? thread;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  Timer? _clock;
  bool _popped = false;

  CallController get c => widget.calls;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    if (widget.thread != null) unawaited(c.call(widget.thread!));
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (c.phase == CallPhase.connected) setState(() {});
    });
  }

  void _changed() {
    if (!mounted) return;
    if (c.phase == CallPhase.idle && !_popped) {
      _popped = true;
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    _clock?.cancel();
    super.dispose();
  }

  String get _status {
    switch (c.phase) {
      case CallPhase.outgoing:
        return c.remoteRinging ? 'Ringing…' : 'Calling…';
      case CallPhase.incoming:
        return 'Incoming voice call';
      case CallPhase.connecting:
        return 'Connecting…';
      case CallPhase.connected:
        final since = c.connectedAt ?? DateTime.now();
        return durationLabel(DateTime.now().difference(since).inMilliseconds);
      case CallPhase.ended:
        return c.endedReason ?? 'Call ended';
      case CallPhase.idle:
        return '';
    }
  }

  /// The call in the app's [ChatSkin]: the photo in two rings, name and
  /// status, and three round buttons near the bottom.
  Widget _skinned(ChatSkin s) {
    final safe = MediaQuery.paddingOf(context);
    final name = c.peerName.isEmpty ? 'Karryam call' : c.peerName;
    final role = s.callRole;
    // The design shows a running call as a two-digit clock (00:34).
    var clock = _status;
    if (c.phase == CallPhase.connected) {
      final secs = DateTime.now()
          .difference(c.connectedAt ?? DateTime.now())
          .inSeconds;
      String two(int n) => n.toString().padLeft(2, '0');
      clock = secs >= 3600
          ? '${secs ~/ 3600}:${two(secs % 3600 ~/ 60)}:${two(secs % 60)}'
          : '${two(secs ~/ 60)}:${two(secs % 60)}';
    }
    final status = role == null || c.phase == CallPhase.ended
        ? clock
        : '$role · $clock';
    final live = c.phase != CallPhase.ended;
    Widget ring(double size, double width, double alpha, Widget child) =>
        Container(
          width: s.px(size),
          height: s.px(size),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: s.accent.withValues(alpha: alpha),
              width: s.px(width),
            ),
          ),
          child: child,
        );
    final actions = c.phase == CallPhase.incoming
        ? [
            _SkinButton(
              skin: s,
              glyph: ChatGlyph.hangUp,
              label: 'Decline',
              background: s.danger,
              foreground: Colors.white,
              onTap: c.decline,
            ),
            _SkinButton(
              skin: s,
              glyph: ChatGlyph.call,
              label: 'Answer',
              background: s.accent,
              foreground: s.onAccent,
              onTap: c.accept,
            ),
          ]
        : [
            _SkinButton(
              skin: s,
              glyph: c.muted ? ChatGlyph.micOff : ChatGlyph.mic,
              label: c.muted ? 'Unmute' : 'Mute',
              background: c.muted ? s.ink : s.raised,
              foreground: c.muted ? s.canvas : s.ink,
              bordered: !c.muted,
              onTap: live ? c.toggleMute : null,
            ),
            _SkinButton(
              skin: s,
              glyph: ChatGlyph.hangUp,
              label: 'End',
              background: s.danger,
              foreground: Colors.white,
              glyphSize: 34,
              onTap: live
                  ? () {
                      HapticFeedback.mediumImpact();
                      c.hangUp();
                    }
                  : null,
            ),
            _SkinButton(
              skin: s,
              glyph: ChatGlyph.speaker,
              label: 'Speaker',
              background: c.speaker ? s.ink : s.raised,
              foreground: c.speaker ? s.canvas : s.ink,
              bordered: !c.speaker,
              onTap: live ? c.toggleSpeaker : null,
            ),
          ];
    return Scaffold(
      backgroundColor: s.canvas,
      body: Column(
        children: [
          // The board places the rings 250 design pixels down, status bar
          // (64) included.
          SizedBox(height: safe.top + s.px(186)),
          ring(
            300,
            1.5,
            .18,
            ring(240, 2, .4, s.avatar(context, name, s.px(180), true)),
          ),
          SizedBox(height: s.px(28)),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: s.px(28)),
            child: Text(
              name,
              textAlign: TextAlign.center,
              style: s.text(
                34,
                weight: FontWeight.w700,
                height: 1.15,
                letterSpacing: -.4,
              ),
            ),
          ),
          SizedBox(height: s.px(8)),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: Text(
              status,
              key: ValueKey(status.isEmpty ? c.phase : c.phase.index),
              style: s
                  .text(20, color: s.muted)
                  .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) SizedBox(width: s.px(40)),
                actions[i],
              ],
            ],
          ),
          SizedBox(height: safe.bottom + s.px(150)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ringing =
        c.phase == CallPhase.outgoing || c.phase == CallPhase.incoming;
    final skin = ChatSkinScope.maybeOf(context);
    if (skin != null) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: PopScope(canPop: !c.busy, child: _skinned(skin)),
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: PopScope(
        // Leaving the screen must not leave a call running unseen.
        canPop: !c.busy,
        child: Scaffold(
          body: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFF0B1F44),
                  Color(0xFF0A2C3A),
                  Color(0xFF07403C),
                ],
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.lock_outline_rounded,
                        size: 14,
                        color: Colors.white54,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Karryam voice call',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(flex: 2),
                  _PulseAvatar(name: c.peerName, pulsing: ringing),
                  const SizedBox(height: 28),
                  Text(
                    c.peerName.isEmpty ? 'Karryam call' : c.peerName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 10),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Text(
                      _status,
                      key: ValueKey(c.phase),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.75),
                        fontSize: 16,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const Spacer(flex: 3),
                  if (c.phase == CallPhase.incoming)
                    _IncomingActions(onAccept: c.accept, onDecline: c.decline)
                  else
                    _LiveActions(controller: c),
                  const SizedBox(height: 48),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PulseAvatar extends StatefulWidget {
  const _PulseAvatar({required this.name, required this.pulsing});
  final String name;
  final bool pulsing;
  @override
  State<_PulseAvatar> createState() => _PulseAvatarState();
}

class _PulseAvatarState extends State<_PulseAvatar>
    with SingleTickerProviderStateMixin {
  late final _a = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 200,
    height: 200,
    child: AnimatedBuilder(
      animation: _a,
      builder: (context, child) => Stack(
        alignment: Alignment.center,
        children: [
          if (widget.pulsing && !MediaQuery.disableAnimationsOf(context))
            for (final offset in const [0.0, 0.5])
              Builder(
                builder: (context) {
                  final t = (_a.value + offset) % 1;
                  return Container(
                    width: 120 + 80 * t,
                    height: 120 + 80 * t,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: ChatBrand.teal.withValues(alpha: 0.18 * (1 - t)),
                    ),
                  );
                },
              ),
          child!,
        ],
      ),
      child: Container(
        width: 120,
        height: 120,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.18),
            width: 2,
          ),
        ),
        child: ChatAvatar(
          name: widget.name.isEmpty ? '?' : widget.name,
          size: 116,
        ),
      ),
    ),
  );
}

class _LiveActions extends StatelessWidget {
  const _LiveActions({required this.controller});
  final CallController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final live = c.phase != CallPhase.ended;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RoundButton(
          icon: c.muted ? Icons.mic_off_rounded : Icons.mic_none_rounded,
          label: c.muted ? 'Unmute' : 'Mute',
          selected: c.muted,
          onTap: live ? c.toggleMute : null,
        ),
        _RoundButton(
          icon: Icons.call_end_rounded,
          label: 'End',
          danger: true,
          size: 76,
          onTap: live
              ? () {
                  HapticFeedback.mediumImpact();
                  c.hangUp();
                }
              : null,
        ),
        _RoundButton(
          icon: c.speaker ? Icons.volume_up_rounded : Icons.volume_down_rounded,
          label: 'Speaker',
          selected: c.speaker,
          onTap: live ? c.toggleSpeaker : null,
        ),
      ],
    );
  }
}

class _IncomingActions extends StatelessWidget {
  const _IncomingActions({required this.onAccept, required this.onDecline});
  final VoidCallback onAccept, onDecline;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
    children: [
      _RoundButton(
        icon: Icons.call_end_rounded,
        label: 'Decline',
        danger: true,
        size: 76,
        onTap: onDecline,
      ),
      _RoundButton(
        icon: Icons.call_rounded,
        label: 'Answer',
        accept: true,
        size: 76,
        onTap: onAccept,
      ),
    ],
  );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
    this.accept = false,
    this.selected = false,
    this.size = 64,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool danger, accept, selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Color bg = danger
        ? const Color(0xFFE5484D)
        : accept
        ? const Color(0xFF1FB57A)
        : selected
        ? Colors.white
        : Colors.white.withValues(alpha: 0.14);
    final Color fg = selected && !danger && !accept
        ? ChatBrand.navy
        : Colors.white;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: onTap == null ? 0.4 : 1,
          child: Material(
            color: bg,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(
                  icon,
                  color: fg,
                  size: size * 0.42,
                  semanticLabel: label,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 13,
          ),
        ),
      ],
    );
  }
}

/// Wraps the signed-in app and brings up the call screen when a customer
/// calls, wherever the vendor is.
class IncomingCallListener extends StatefulWidget {
  const IncomingCallListener({
    super.key,
    required this.hub,
    required this.child,
  });
  final ChatHub hub;
  final Widget child;
  @override
  State<IncomingCallListener> createState() => _IncomingCallListenerState();
}

class _IncomingCallListenerState extends State<IncomingCallListener> {
  String? _shownFor;
  ChatInboxController? _inbox;
  StreamSubscription<ChatAlert>? _alerts;
  final _banner = MessageBanner();

  @override
  void initState() {
    super.initState();
    widget.hub.addListener(_check);
    _check();
  }

  @override
  void dispose() {
    widget.hub.removeListener(_check);
    _alerts?.cancel();
    _banner.hide();
    super.dispose();
  }

  /// New messages while the person is elsewhere show as a banner; the
  /// account (and so the inbox) can change while the app runs.
  void _watchInbox() {
    final inbox = widget.hub.inbox;
    if (identical(inbox, _inbox)) return;
    _inbox = inbox;
    _alerts?.cancel();
    _banner.hide();
    _alerts = inbox?.alerts.listen((alert) {
      if (!mounted || widget.hub.calls?.busy == true) return;
      _banner.show(
        Navigator.of(context, rootNavigator: true),
        alert,
        widget.hub,
      );
    });
  }

  void _check() {
    _watchInbox();
    final calls = widget.hub.calls;
    if (calls == null ||
        calls.phase != CallPhase.incoming ||
        calls.callId == _shownFor) {
      return;
    }
    _shownFor = calls.callId;
    HapticFeedback.heavyImpact();
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => CallScreen.incoming(calls: calls),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A round call button with its label, in the app's [ChatSkin].
class _SkinButton extends StatelessWidget {
  const _SkinButton({
    required this.skin,
    required this.glyph,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
    this.bordered = false,
    this.glyphSize = 32,
  });

  final ChatSkin skin;
  final ChatGlyph glyph;
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback? onTap;
  final bool bordered;
  final double glyphSize;

  @override
  Widget build(BuildContext context) {
    final s = skin;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: onTap == null ? 0.4 : 1,
          child: Semantics(
            button: true,
            label: label,
            child: Material(
              color: background,
              shape: CircleBorder(
                side: bordered ? BorderSide(color: s.border) : BorderSide.none,
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: SizedBox.square(
                  dimension: s.px(84),
                  child: Center(
                    child: s.icon(glyph, s.px(glyphSize), foreground),
                  ),
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: s.px(12)),
        ExcludeSemantics(
          child: Text(
            label,
            style: s.text(18, weight: FontWeight.w400, color: s.muted),
          ),
        ),
      ],
    );
  }
}
