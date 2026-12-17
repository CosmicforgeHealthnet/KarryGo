// GENERATED. Methods correspond to exact public Vendor contracts.
import '../../../core/network/vendor_api_client.dart';
import '../../../core/network/vendor_command.dart';
import '../../../core/network/vendor_feature_api.dart';
import '../../../core/network/vendor_response.dart';
import '../models/chat_models.dart';
import 'chat_routes.dart';

class VendorChatApi extends VendorFeatureApi {
  VendorChatApi(VendorApiClient client) : super(client, chatOperations);

  /// Source: services/vendor-service/internal/features/orders/chat.go#chatEndCall
  Future<VendorResponse> postChatCallsCallIdEnd({
    required String callId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostChatCallsCallIdEndRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/chat/calls/{callId}/end',
    pathParameters: {'callId': callId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: vendor-chat.openapi.json
  Future<VendorResponse> postChatRiderCallsCallIdEnd({
    required String callId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostChatRiderCallsCallIdEndRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/chat/rider/calls/{callId}/end',
    pathParameters: {'callId': callId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: vendor-chat.openapi.json
  Future<VendorResponse> postChatRiderSession({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostChatRiderSessionRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/chat/rider/session',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: vendor-chat.openapi.json
  Future<VendorResponse> getChatRiderThreads({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/chat/rider/threads',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: vendor-chat.openapi.json
  Future<VendorResponse> postChatRiderThreadsThreadIdCalls({
    required String threadId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostChatRiderThreadsThreadIdCallsRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/chat/rider/threads/{threadId}/calls',
    pathParameters: {'threadId': threadId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/chat.go#chatSession
  Future<VendorResponse> postChatSession({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostChatSessionRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/chat/session',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: vendor-chat.openapi.json
  Future<VendorResponse> getChatThreads({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/chat/threads',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/orders/chat.go#chatCall
  Future<VendorResponse> postChatThreadsThreadIdCalls({
    required String threadId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostChatThreadsThreadIdCallsRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/chat/threads/{threadId}/calls',
    pathParameters: {'threadId': threadId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );
}
