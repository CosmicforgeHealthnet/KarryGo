import 'package:flutter/material.dart';
import 'package:karryam_chat/karryam_chat.dart';

import 'order_chat_actions.dart';

/// How a customer reaches the driver or rider of a booking: in-app Message
/// and Call once the booking's chat exists (no numbers on either side), and
/// [fallback] (the phone call) only until chat is switched on, so the
/// customer is never left without a way to reach them.
class DriverContact extends StatelessWidget {
  const DriverContact({
    super.key,
    required this.reference,
    required this.fallback,
    this.label = 'Message driver',
  });

  /// The chat reference: `<booking id>:<driver id>`, or null before a driver
  /// is attached.
  final String? reference;
  final Widget fallback;

  /// The full-width button label; null shows compact chat and call icons.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final hub = ChatHubScope.maybeOf(context);
    final ref = reference;
    if (hub == null || ref == null) return fallback;
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) =>
          hub.inbox?.byReference(ref, kind: 'CUSTOMER_DRIVER') == null
          ? fallback
          : OrderChatActions(
              reference: ref,
              kind: 'CUSTOMER_DRIVER',
              label: label,
            ),
    );
  }
}
