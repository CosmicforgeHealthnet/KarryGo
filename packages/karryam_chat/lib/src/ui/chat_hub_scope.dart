import 'package:flutter/widgets.dart';

import '../state/chat_hub.dart';

/// Makes the app's [ChatHub] reachable from any screen below it, so order and
/// trip screens can offer chat without threading the hub through every
/// constructor.
class ChatHubScope extends InheritedWidget {
  const ChatHubScope({super.key, required this.hub, required super.child});

  final ChatHub hub;

  /// The nearest hub, or null when chat is not set up in this app.
  static ChatHub? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatHubScope>()?.hub;

  @override
  bool updateShouldNotify(ChatHubScope oldWidget) => hub != oldWidget.hub;
}
