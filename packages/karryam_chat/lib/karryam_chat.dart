/// In-app chat and voice calls for every Karryam app, on CF Meet.
///
/// An app supplies a [ChatBackend] (its own Karryam service, which
/// authenticates the person) and a [ChatStorage], connects a [ChatHub] when
/// the person signs in, and places [ChatHeaderButton], [ChatRoomScreen] or
/// [CallScreen] where it needs them.
library;

export 'src/cfmeet/cfmeet_api.dart'
    show CfMeetException, ChatMessage, ChatAttachment, CallLogEntry;
export 'src/chat_backend.dart';
export 'src/state/call_controller.dart';
export 'src/state/chat_hub.dart';
export 'src/state/chat_inbox_controller.dart';
export 'src/state/chat_room_controller.dart' show Tick, OutgoingState;
export 'src/ui/call_screen.dart';
export 'src/ui/chat_contacts_card.dart';
export 'src/ui/chat_design.dart';
export 'src/ui/chat_header_button.dart';
export 'src/ui/chat_hub_scope.dart';
export 'src/ui/chat_list_screen.dart';
export 'src/ui/chat_room_screen.dart';
