import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/karryam_ui.dart'
    show KarryamPlaceholder, showApiError;
import '../../notifications/ui/notifications_screen.dart' show dayLabel;
import '../../trips/ui/trips_screen.dart' show tripClock;
import '../data/support_api.dart';

/// Conversation with support about one case. Polls while open.
class CaseChatScreen extends StatefulWidget {
  const CaseChatScreen({
    super.key,
    required this.api,
    required this.supportCase,
    required this.title,
  });
  final SupportApi api;
  final SupportCase supportCase;
  final String title;

  @override
  State<CaseChatScreen> createState() => _CaseChatScreenState();
}

class _CaseChatScreenState extends State<CaseChatScreen> {
  final _input = TextEditingController();
  List<SupportMessage>? _messages;
  String? _error;
  bool _sending = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
    _load();
    _poll = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _load(quiet: true),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();
    _input.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    try {
      final messages = await widget.api.messages(widget.supportCase.id);
      if (!mounted) return;
      setState(() {
        _messages = messages;
        _error = null;
      });
      unawaited(widget.api.markRead(widget.supportCase.id).catchError((_) {}));
    } on ApiException catch (e) {
      if (mounted && !quiet) setState(() => _error = e.message);
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      await widget.api.send(widget.supportCase.id, text);
      _input.clear();
      await _load();
    } on ApiException catch (e) {
      if (mounted) showApiError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// The timeline oldest first: the report itself, then the replies, with
  /// a day line wherever the day changes.
  List<Widget> _timeline(List<SupportMessage> messages) {
    final c = widget.supportCase;
    final all = [
      if (c.description.isNotEmpty && c.subject != 'Support Chat')
        SupportMessage(
          content: c.description,
          fromMe: true,
          createdAt: c.createdAt,
        ),
      ...messages,
    ];
    final out = <Widget>[];
    String? lastDay;
    for (final m in all) {
      final day = dayLabel(m.createdAt);
      if (day != lastDay) {
        out.add(_DayLine(label: day));
        lastDay = day;
      }
      out.add(_Bubble(message: m));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final messages = _messages;
    final c = widget.supportCase;
    Widget body;
    if (_error != null && messages == null) {
      body = KarryamPlaceholder.error(message: _error!, onRetry: _load);
    } else if (messages == null) {
      body = const KarryamPlaceholder.loading();
    } else {
      final items = _timeline(messages);
      body = items.isEmpty
          ? Center(
              child: Padding(
                padding: EdgeInsets.all(32.kp),
                child: Text(
                  'Send a message and a support agent will reply here.',
                  textAlign: TextAlign.center,
                  style: KarryamType.size(17, color: tokens.textSecondary),
                ),
              ),
            )
          // Short conversations start under the header; long ones keep the
          // newest message in view.
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: ListView(
                    reverse: true,
                    shrinkWrap: true,
                    padding: EdgeInsets.fromLTRB(28.kp, 0, 28.kp, 16.kp),
                    children: items.reversed.toList(),
                  ),
                ),
              ],
            );
    }
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(28.kp, safe.top + 20.kp, 28.kp, 26.kp),
            child: _ChatHeader(title: widget.title, open: c.isOpen),
          ),
          Expanded(child: body),
          Padding(
            padding: EdgeInsets.fromLTRB(
              28.kp,
              8.kp,
              28.kp,
              (MediaQuery.viewInsetsOf(context).bottom > 0
                  ? 12.kp
                  : safe.bottom + 40.kp),
            ),
            child: c.isOpen
                ? _Composer(
                    controller: _input,
                    sending: _sending,
                    onSend: _send,
                  )
                : Text(
                    'This report is resolved. Report a new problem if you '
                    'still need help.',
                    textAlign: TextAlign.center,
                    style: KarryamType.size(16, color: tokens.textSecondary),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ChatHeader extends StatelessWidget {
  const _ChatHeader({required this.title, required this.open});

  final String title;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Row(
      children: [
        KarryamIconTile(
          size: 52,
          circle: true,
          tooltip: 'Back',
          onTap: () => Navigator.of(context).maybePop(),
          child: KarryamIcon(
            KarryamIcons.chevl,
            size: 24.kp,
            color: tokens.textPrimary,
            strokeWidth: 2.2,
          ),
        ),
        SizedBox(width: 14.kp),
        Container(
          width: 52.kp,
          height: 52.kp,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: tokens.accent.withValues(alpha: .14),
          ),
          child: KarryamIcon(
            KarryamIcons.headset,
            size: 26.kp,
            color: tokens.accent,
          ),
        ),
        SizedBox(width: 14.kp),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KarryamType.size(
                  22,
                  weight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              SizedBox(height: 2.kp),
              Row(
                children: [
                  if (open) ...[
                    KarryamDot(tokens.accent),
                    SizedBox(width: 6.kp),
                  ],
                  Flexible(
                    child: Text(
                      open ? 'Usually replies in minutes' : 'Resolved',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KarryamType.size(
                        15,
                        color: open ? tokens.accentText : tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DayLine extends StatelessWidget {
  const _DayLine({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    Widget line() =>
        Expanded(child: Container(height: 1, color: tokens.border));
    return Padding(
      padding: EdgeInsets.only(top: 18.kp),
      child: Row(
        children: [
          line(),
          SizedBox(width: 14.kp),
          Text(label, style: KarryamType.size(15, color: tokens.textSecondary)),
          SizedBox(width: 14.kp),
          line(),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});

  final SupportMessage message;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final mine = message.fromMe;
    final r = Radius.circular(20.kp);
    final tight = Radius.circular(6.kp);
    final time = message.createdAt == null ? '' : tripClock(message.createdAt!);
    final small = KarryamType.size(14, color: tokens.textSecondary);
    return Padding(
      padding: EdgeInsets.only(top: 18.kp),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (!mine) ...[Text('Support', style: small), SizedBox(height: 6.kp)],
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (MediaQuery.sizeOf(context).width - 56.kp) * .82,
            ),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 18.kp, vertical: 14.kp),
              decoration: BoxDecoration(
                color: mine ? tokens.accent : tokens.surfaceRaised,
                border: mine ? null : Border.all(color: tokens.border),
                borderRadius: BorderRadius.only(
                  topLeft: r,
                  topRight: r,
                  bottomLeft: mine ? r : tight,
                  bottomRight: mine ? tight : r,
                ),
              ),
              child: Text(
                message.content,
                style: KarryamType.size(
                  19,
                  height: 1.4,
                  weight: mine ? FontWeight.w500 : FontWeight.w400,
                  color: mine ? tokens.onAccent : tokens.textPrimary,
                ),
              ),
            ),
          ),
          if (time.isNotEmpty) ...[
            SizedBox(height: 6.kp),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(time, style: small),
                if (mine) ...[
                  SizedBox(width: 6.kp),
                  KarryamIcon(
                    KarryamIcons.check,
                    size: 16.kp,
                    color: tokens.accent,
                    strokeWidth: 2.4,
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.sending,
    required this.onSend,
  });

  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final canSend = !sending && controller.text.trim().isNotEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Container(
            constraints: BoxConstraints(minHeight: 58.kp),
            alignment: Alignment.centerLeft,
            padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 8.kp),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(29.kp),
              border: Border.all(color: tokens.border),
            ),
            child: TextField(
              controller: controller,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              cursorColor: tokens.accent,
              style: KarryamType.size(18, color: tokens.textPrimary),
              decoration: InputDecoration(
                isCollapsed: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'Type a message',
                hintStyle: KarryamType.size(18, color: tokens.textSecondary),
              ),
            ),
          ),
        ),
        SizedBox(width: 10.kp),
        Semantics(
          button: true,
          label: 'Send',
          child: GestureDetector(
            onTap: canSend ? onSend : null,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 160),
              opacity: canSend || controller.text.isEmpty ? 1 : .5,
              child: Container(
                width: 58.kp,
                height: 58.kp,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: tokens.accent,
                ),
                child: sending
                    ? SizedBox(
                        width: 22.kp,
                        height: 22.kp,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: tokens.onAccent,
                        ),
                      )
                    : KarryamIcon(
                        KarryamIcons.send,
                        size: 26.kp,
                        color: tokens.onAccent,
                        strokeWidth: 2.2,
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
