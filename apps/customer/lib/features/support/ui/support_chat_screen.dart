import '../../../shared/design/customer_colors.dart';
import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import '../../auth/models/customer_auth_models.dart';
import '../data/support_api.dart';
import '../models/support_models.dart';

class SupportChatScreen extends StatefulWidget {
  const SupportChatScreen({
    super.key,
    required this.session,
    required this.supportApi,
  });

  final CustomerSession session;
  final SupportApi supportApi;

  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  Complaint? _complaint;
  List<ChatMessage> _messages = [];
  bool _starting = false;
  bool _sending = false;
  ApiException? _error;

  final _inputCtrl = TextEditingController();
  Timer? _pollTimer;

  @override
  void dispose() {
    _pollTimer?.cancel();
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _startChat() async {
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final complaint = await widget.supportApi.startSupportChat(
        accessToken: widget.session.accessToken,
      );
      final messages = await widget.supportApi.listMessages(
        accessToken: widget.session.accessToken,
        complaintId: complaint.id,
      );
      if (!mounted) return;
      setState(() {
        _complaint = complaint;
        _messages = messages;
        _starting = false;
      });
      _startPolling();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _starting = false;
      });
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 6), (_) => _poll());
  }

  Future<void> _poll() async {
    final complaint = _complaint;
    if (complaint == null) return;
    try {
      final messages = await widget.supportApi.listMessages(
        accessToken: widget.session.accessToken,
        complaintId: complaint.id,
      );
      if (mounted && messages.length != _messages.length) {
        setState(() => _messages = messages);
      }
    } catch (_) {
      // silent — next poll will retry
    }
  }

  Future<void> _send() async {
    final content = _inputCtrl.text.trim();
    if (content.isEmpty || _complaint == null) return;

    _inputCtrl.clear();
    setState(() => _sending = true);

    try {
      final msg = await widget.supportApi.sendMessage(
        accessToken: widget.session.accessToken,
        complaintId: _complaint!.id,
        content: content,
      );
      setState(() {
        _messages = [..._messages, msg];
        _sending = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
      _inputCtrl.text = content;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_complaint == null) {
      return _EmptyState(
        starting: _starting,
        error: _error,
        onStart: _startChat,
      );
    }

    return Scaffold(
      backgroundColor: customerColor(
        context,
        CustomerFigmaColors.surface,
        role: CustomerColorRole.surface,
      ),
      appBar: AppBar(
        backgroundColor: customerColor(
          context,
          Colors.white,
          role: CustomerColorRole.surface,
        ),
        elevation: 0,
        leading: IconButton(
          icon: const CustomerIcon(CustomerSymbol.back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Support',
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.text,
              role: CustomerColorRole.foreground,
            ),
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty
                ? Center(
                    child: Text(
                      'No messages yet.\nSay hello to get started.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: customerColor(
                          context,
                          CustomerFigmaColors.muted,
                          role: CustomerColorRole.foreground,
                        ),
                        fontSize: 14,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    itemCount: _messages.length,
                    itemBuilder: (_, index) {
                      final msg = _messages[index];
                      final showDate =
                          index == 0 ||
                          !_sameDay(
                            _messages[index - 1].createdAt,
                            msg.createdAt,
                          );
                      return Column(
                        children: [
                          if (showDate) _DateDivider(date: msg.createdAt),
                          _MessageBubble(
                            message: msg,
                            customerId: widget.session.customer.id,
                          ),
                        ],
                      );
                    },
                  ),
          ),
          _InputBar(controller: _inputCtrl, sending: _sending, onSend: _send),
        ],
      ),
    );
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

// ─── Empty state ──────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.starting,
    required this.error,
    required this.onStart,
  });

  final bool starting;
  final ApiException? error;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: customerColor(
        context,
        CustomerFigmaColors.surface,
        role: CustomerColorRole.surface,
      ),
      appBar: AppBar(
        backgroundColor: customerColor(
          context,
          CustomerFigmaColors.surface,
          role: CustomerColorRole.surface,
        ),
        elevation: 0,
        leading: IconButton(
          icon: const CustomerIcon(CustomerSymbol.back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Support',
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.text,
              role: CustomerColorRole.foreground,
            ),
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 36, 24, 28),
          children: [
            Center(
              child: Container(
                padding: const EdgeInsets.all(26),
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    const Color(0xFFEAF3ED),
                    role: CustomerColorRole.surface,
                  ),
                  borderRadius: BorderRadius.circular(32),
                ),
                child: const CustomerIcon(CustomerSymbol.shield, size: 58),
              ),
            ),
            const SizedBox(height: 32),
            Text(
              'How can we help?',
              textAlign: TextAlign.center,
              style: customerTextStyle(context, journeyTitle),
            ),
            const SizedBox(height: 14),
            Text(
              'Talk to Support about a trip, payment or your account.',
              textAlign: TextAlign.center,
              style: customerTextStyle(context, journeyBody),
            ),
            const SizedBox(height: 28),
            JourneyCard(
              child: Text(
                'Include a trip or payment reference when you have one. Never share your verification code or PIN.',
                style: customerTextStyle(context, journeyBody),
              ),
            ),
            const SizedBox(height: 28),
            if (error != null)
              JourneyNotice(
                error!.message,
                title: 'Chat could not be started',
                tone: JourneyTone.error,
              ),
            JourneyButton(
              label: 'Start a conversation',
              busy: starting,
              onPressed: starting ? null : onStart,
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Message bubble ───────────────────────────────────────────────────────────

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.customerId});

  final ChatMessage message;
  final String customerId;

  @override
  Widget build(BuildContext context) {
    final isOwn = !message.isAdmin;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: isOwn
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isOwn) ...[_AgentAvatar(), const SizedBox(width: 8)],
          Column(
            crossAxisAlignment: isOwn
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              if (!isOwn)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4, left: 4),
                  child: Text(
                    'Support Agent',
                    style: TextStyle(
                      color: customerColor(
                        context,
                        CustomerFigmaColors.muted,
                        role: CustomerColorRole.foreground,
                      ),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Container(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.68,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    isOwn ? const Color(0xFFE5F2EB) : Colors.white,
                    role: CustomerColorRole.surface,
                  ),
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(16),
                    topRight: const Radius.circular(16),
                    bottomLeft: Radius.circular(isOwn ? 16 : 4),
                    bottomRight: Radius.circular(isOwn ? 4 : 16),
                  ),
                ),
                child: Text(
                  message.content,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    color: customerColor(
                      context,
                      CustomerFigmaColors.text,
                      role: CustomerColorRole.foreground,
                    ),
                    fontSize: 16,
                    height: 1.4,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
                child: Text(
                  _formatTime(message.createdAt),
                  style: TextStyle(
                    color: customerColor(
                      context,
                      CustomerFigmaColors.muted,
                      role: CustomerColorRole.foreground,
                    ),
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour < 12 ? 'AM' : 'PM';
    return '$h:$m $period';
  }
}

class _AgentAvatar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: customerColor(
          context,
          Color(0xFFE7EFE9),
          role: CustomerColorRole.surface,
        ),
        shape: BoxShape.circle,
      ),
      child: Center(
        child: Text(
          'K',
          style: TextStyle(
            color: customerColor(
              context,
              journeyInk,
              role: CustomerColorRole.foreground,
            ),
            fontFamily: 'Inter',
            fontWeight: FontWeight.w700,
            fontSize: 16,
          ),
        ),
      ),
    );
  }
}

// ─── Date divider ─────────────────────────────────────────────────────────────

class _DateDivider extends StatelessWidget {
  const _DateDivider({required this.date});
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Divider(
              color: customerColor(
                context,
                CustomerFigmaColors.border,
                role: CustomerColorRole.border,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              _label(date),
              style: TextStyle(
                color: customerColor(
                  context,
                  CustomerFigmaColors.muted,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Divider(
              color: customerColor(
                context,
                CustomerFigmaColors.border,
                role: CustomerColorRole.border,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _label(DateTime d) {
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return 'Today';
    }
    const days = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    return '${days[d.weekday % 7]} at ${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }
}

// ─── Input bar ────────────────────────────────────────────────────────────────

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.sending,
    required this.onSend,
  });
  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: customerColor(
          context,
          Colors.white,
          role: CustomerColorRole.surface,
        ),
        border: Border(
          top: BorderSide(
            color: customerColor(
              context,
              Color(0xFFE4EAE6),
              role: CustomerColorRole.border,
            ),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              maxLines: 5,
              minLines: 1,
              readOnly: sending,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 16,
                height: 1.45,
                color: customerColor(
                  context,
                  journeyInk,
                  role: CustomerColorRole.foreground,
                ),
              ),
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: 'Write a message',
                hintStyle: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 16,
                  color: customerColor(
                    context,
                    journeyMuted,
                    role: CustomerColorRole.foreground,
                  ),
                ),
                filled: true,
                fillColor: customerColor(
                  context,
                  const Color(0xFFF3F6F3),
                  role: CustomerColorRole.surface,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (_, value, _) => IconButton.filled(
              tooltip: 'Send message',
              onPressed: sending || value.text.trim().isEmpty ? null : onSend,
              style: IconButton.styleFrom(
                backgroundColor: customerColor(
                  context,
                  journeyInk,
                  role: CustomerColorRole.surface,
                ),
                foregroundColor: customerColor(
                  context,
                  Colors.white,
                  role: CustomerColorRole.foreground,
                ),
                disabledBackgroundColor: customerColor(
                  context,
                  const Color(0xFFE6ECE7),
                  role: CustomerColorRole.surface,
                ),
                minimumSize: const Size(50, 50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(17),
                ),
              ),
              icon: sending
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: customerColor(
                          context,
                          Colors.white,
                          role: CustomerColorRole.surface,
                        ),
                      ),
                    )
                  : CustomerIcon(
                      CustomerSymbol.send,
                      size: 23,
                      color: customerColor(
                        context,
                        value.text.trim().isEmpty ? journeyMuted : Colors.white,
                        role: CustomerColorRole.foreground,
                      ),
                      accent: customerColor(
                        context,
                        value.text.trim().isEmpty ? journeyMuted : Colors.white,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
            ),
          ),
        ],
      ),
    ),
  );
}
