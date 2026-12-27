// GENERATED. Methods correspond to exact public Vendor contracts.
import '../../../core/network/vendor_api_client.dart';
import '../../../core/network/vendor_command.dart';
import '../../../core/network/vendor_feature_api.dart';
import '../../../core/network/vendor_response.dart';
import '../models/cloud_kitchen_models.dart';
import 'cloud_kitchen_routes.dart';

class VendorCloudKitchenApi extends VendorFeatureApi {
  VendorCloudKitchenApi(VendorApiClient client)
    : super(client, cloudKitchenOperations);

  /// Source: sections10-11-production.openapi.json
  Future<VendorResponse> getCloudKitchenBulkPackages({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/bulk-packages',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#createPackage
  Future<VendorResponse> postCloudKitchenBulkPackages({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenBulkPackagesRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/bulk-packages',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: sections10-11-production.openapi.json
  Future<VendorResponse> getCloudKitchenBulkPackagesPackageId({
    required String packageId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}',
    pathParameters: {'packageId': packageId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#updatePackage
  Future<VendorResponse> patchCloudKitchenBulkPackagesPackageId({
    required String packageId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PatchCloudKitchenBulkPackagesPackageIdRequest body,
  }) => request(
    'PATCH',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}',
    pathParameters: {'packageId': packageId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#archivePackage
  Future<VendorResponse> postCloudKitchenBulkPackagesPackageIdArchive({
    required String packageId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenBulkPackagesPackageIdArchiveRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}/archive',
    pathParameters: {'packageId': packageId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: sections10-11-production.openapi.json
  Future<VendorResponse> getCloudKitchenBulkPackagesPackageIdBands({
    required String packageId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}/bands',
    pathParameters: {'packageId': packageId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#addBand
  Future<VendorResponse> postCloudKitchenBulkPackagesPackageIdBands({
    required String packageId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenBulkPackagesPackageIdBandsRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}/bands',
    pathParameters: {'packageId': packageId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#updateBand
  Future<VendorResponse> patchCloudKitchenBulkPackagesPackageIdBandsBandId({
    required String packageId,
    required String bandId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PatchCloudKitchenBulkPackagesPackageIdBandsBandIdRequest body,
  }) => request(
    'PATCH',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}/bands/{bandId}',
    pathParameters: {'packageId': packageId, 'bandId': bandId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#archiveBand
  Future<VendorResponse>
  postCloudKitchenBulkPackagesPackageIdBandsBandIdArchive({
    required String packageId,
    required String bandId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenBulkPackagesPackageIdBandsBandIdArchiveRequest
    body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}/bands/{bandId}/archive',
    pathParameters: {'packageId': packageId, 'bandId': bandId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: sections10-11-production.openapi.json
  Future<VendorResponse> getCloudKitchenBulkPackagesPackageIdCapacityPreview({
    required String packageId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}/capacity-preview',
    pathParameters: {'packageId': packageId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: sections10-11-production.openapi.json
  Future<VendorResponse> getCloudKitchenBulkPackagesPackageIdComponents({
    required String packageId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}/components',
    pathParameters: {'packageId': packageId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#addComponent
  Future<VendorResponse> postCloudKitchenBulkPackagesPackageIdComponents({
    required String packageId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenBulkPackagesPackageIdComponentsRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}/components',
    pathParameters: {'packageId': packageId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#removeComponent
  Future<VendorResponse>
  deleteCloudKitchenBulkPackagesPackageIdComponentsComponentId({
    required String packageId,
    required String componentId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required DeleteCloudKitchenBulkPackagesPackageIdComponentsComponentIdRequest
    body,
  }) => request(
    'DELETE',
    '/api/v1/vendor/cloud-kitchen/bulk-packages/{packageId}/components/{componentId}',
    pathParameters: {'packageId': packageId, 'componentId': componentId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: vendor-cloud-kitchen-context.openapi.json
  Future<VendorResponse> getCloudKitchenContextBranchId({
    required String branchId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/context/{branchId}',
    pathParameters: {'branchId': branchId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: sections10-11-production.openapi.json
  Future<VendorResponse> getCloudKitchenCorporatePlans({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/corporate-plans',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#createPlan
  Future<VendorResponse> postCloudKitchenCorporatePlans({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: sections10-11-production.openapi.json
  Future<VendorResponse> getCloudKitchenCorporatePlansPlanId({
    required String planId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}',
    pathParameters: {'planId': planId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#updatePlan
  Future<VendorResponse> patchCloudKitchenCorporatePlansPlanId({
    required String planId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PatchCloudKitchenCorporatePlansPlanIdRequest body,
  }) => request(
    'PATCH',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}',
    pathParameters: {'planId': planId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#activatePlan
  Future<VendorResponse> postCloudKitchenCorporatePlansPlanIdActivate({
    required String planId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdActivateRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/activate',
    pathParameters: {'planId': planId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#archivePlan
  Future<VendorResponse> postCloudKitchenCorporatePlansPlanIdArchive({
    required String planId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdArchiveRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/archive',
    pathParameters: {'planId': planId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#exception
  Future<VendorResponse> postCloudKitchenCorporatePlansPlanIdExceptions({
    required String planId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdExceptionsRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/exceptions',
    pathParameters: {'planId': planId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: sections10-11-production.openapi.json
  Future<VendorResponse> getCloudKitchenCorporatePlansPlanIdOccurrences({
    required String planId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/occurrences',
    pathParameters: {'planId': planId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#cancelOccurrence
  Future<VendorResponse>
  postCloudKitchenCorporatePlansPlanIdOccurrencesOccurrenceIdCancel({
    required String planId,
    required String occurrenceId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdOccurrencesOccurrenceIdCancelRequest
    body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/occurrences/{occurrenceId}/cancel',
    pathParameters: {'planId': planId, 'occurrenceId': occurrenceId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#replayOccurrence
  Future<VendorResponse>
  postCloudKitchenCorporatePlansPlanIdOccurrencesOccurrenceIdReplay({
    required String planId,
    required String occurrenceId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdOccurrencesOccurrenceIdReplayRequest
    body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/occurrences/{occurrenceId}/replay',
    pathParameters: {'planId': planId, 'occurrenceId': occurrenceId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#rescheduleOccurrence
  Future<VendorResponse>
  postCloudKitchenCorporatePlansPlanIdOccurrencesOccurrenceIdReschedule({
    required String planId,
    required String occurrenceId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdOccurrencesOccurrenceIdRescheduleRequest
    body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/occurrences/{occurrenceId}/reschedule',
    pathParameters: {'planId': planId, 'occurrenceId': occurrenceId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#retryOccurrence
  Future<VendorResponse>
  postCloudKitchenCorporatePlansPlanIdOccurrencesOccurrenceIdRetry({
    required String planId,
    required String occurrenceId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdOccurrencesOccurrenceIdRetryRequest
    body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/occurrences/{occurrenceId}/retry',
    pathParameters: {'planId': planId, 'occurrenceId': occurrenceId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#resumePlan
  Future<VendorResponse> postCloudKitchenCorporatePlansPlanIdResume({
    required String planId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdResumeRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/resume',
    pathParameters: {'planId': planId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#suspendPlan
  Future<VendorResponse> postCloudKitchenCorporatePlansPlanIdSuspend({
    required String planId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdSuspendRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/suspend',
    pathParameters: {'planId': planId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#status
  Future<VendorResponse> postCloudKitchenCorporatePlansPlanIdStatus({
    required String planId,
    required String status,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCloudKitchenCorporatePlansPlanIdStatusRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/cloud-kitchen/corporate-plans/{planId}/{status}',
    pathParameters: {'planId': planId, 'status': status},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: vendor-cloud-kitchen-context.openapi.json
  Future<VendorResponse> getCloudKitchenCorporateReferences({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/corporate-references',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: sections10-11-production.openapi.json
  Future<VendorResponse> getCloudKitchenSettingsBranchId({
    required String branchId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/cloud-kitchen/settings/{branchId}',
    pathParameters: {'branchId': branchId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/cloud_kitchen/http.go#putSettings
  Future<VendorResponse> putCloudKitchenSettingsBranchId({
    required String branchId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PutCloudKitchenSettingsBranchIdRequest body,
  }) => request(
    'PUT',
    '/api/v1/vendor/cloud-kitchen/settings/{branchId}',
    pathParameters: {'branchId': branchId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );
}
