// GENERATED from actual request schemas/Go JSON fields.
import '../../../core/contracts/vendor_contract.dart';

class PostChatCallsCallIdEndRequest extends VendorPayload {
  PostChatCallsCallIdEndRequest({String? branchId})
    : super({'branch_id': ?branchId});
  PostChatCallsCallIdEndRequest.fromJson(super.json);
  String? get branchId => value('branch_id') as String?;
}

class PostChatRiderCallsCallIdEndRequest extends VendorPayload {
  PostChatRiderCallsCallIdEndRequest() : super({});
  PostChatRiderCallsCallIdEndRequest.fromJson(super.json);
}

class PostChatRiderSessionRequest extends VendorPayload {
  PostChatRiderSessionRequest() : super({});
  PostChatRiderSessionRequest.fromJson(super.json);
}

class PostChatRiderThreadsThreadIdCallsRequest extends VendorPayload {
  PostChatRiderThreadsThreadIdCallsRequest({
    required String endpointId,
    required String requestKey,
  }) : super({'endpoint_id': endpointId, 'request_key': requestKey});
  PostChatRiderThreadsThreadIdCallsRequest.fromJson(super.json);
  String? get endpointId => value('endpoint_id') as String?;
  String? get requestKey => value('request_key') as String?;
}

class PostChatSessionRequest extends VendorPayload {
  PostChatSessionRequest({String? branchId}) : super({'branch_id': ?branchId});
  PostChatSessionRequest.fromJson(super.json);
  String? get branchId => value('branch_id') as String?;
}

class PostChatThreadsThreadIdCallsRequest extends VendorPayload {
  PostChatThreadsThreadIdCallsRequest({
    String? branchId,
    String? endpointId,
    String? requestKey,
  }) : super({
         'branch_id': ?branchId,
         'endpoint_id': ?endpointId,
         'request_key': ?requestKey,
       });
  PostChatThreadsThreadIdCallsRequest.fromJson(super.json);
  String? get branchId => value('branch_id') as String?;
  String? get endpointId => value('endpoint_id') as String?;
  String? get requestKey => value('request_key') as String?;
}
