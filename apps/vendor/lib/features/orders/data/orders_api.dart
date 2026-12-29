// GENERATED. Methods correspond to exact public Vendor contracts.
import '../../../core/network/vendor_api_client.dart';
import '../../../core/network/vendor_command.dart';
import '../../../core/network/vendor_feature_api.dart';
import '../../../core/network/vendor_response.dart';
import '../models/orders_models.dart';
import 'orders_routes.dart';

class VendorOrdersApi extends VendorFeatureApi {
  VendorOrdersApi(VendorApiClient client) : super(client, ordersOperations);

  /// Source: section17e-parent-vendor-orders.openapi.json
  Future<VendorResponse> getCommerceOrders({
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/commerce/orders',
    pathParameters: {},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: section17e-parent-vendor-orders.openapi.json
  Future<VendorResponse> getCommerceOrdersVendorOrderId({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdAccept({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdAcceptRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/accept',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdCancel({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdCancelRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/cancel',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdComplete({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdCompleteRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/complete',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdDeliver({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdDeliverRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/deliver',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdDelivered({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdDeliveredRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/delivered',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdDelivering({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdDeliveringRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/delivering',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdHandover({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdHandoverRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/handover',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/shop_picking_http.go#recordActualQuantity
  Future<VendorResponse>
  postCommerceOrdersVendorOrderIdLinesLineIdActualQuantity({
    required String vendorOrderId,
    required String lineId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdLinesLineIdActualQuantityRequest
    body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/lines/{lineId}/actual-quantity',
    pathParameters: {'vendorOrderId': vendorOrderId, 'lineId': lineId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#reportAvailability
  Future<VendorResponse>
  postCommerceOrdersVendorOrderIdLinesLineIdAvailability({
    required String vendorOrderId,
    required String lineId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdLinesLineIdAvailabilityRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/lines/{lineId}/availability',
    pathParameters: {'vendorOrderId': vendorOrderId, 'lineId': lineId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/shop_picking_http.go#recordQualityResult
  Future<VendorResponse> postCommerceOrdersVendorOrderIdLinesLineIdQuality({
    required String vendorOrderId,
    required String lineId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdLinesLineIdQualityRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/lines/{lineId}/quality',
    pathParameters: {'vendorOrderId': vendorOrderId, 'lineId': lineId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#proposeSubstitution
  Future<VendorResponse>
  postCommerceOrdersVendorOrderIdLinesLineIdSubstitutions({
    required String vendorOrderId,
    required String lineId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdLinesLineIdSubstitutionsRequest
    body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/lines/{lineId}/substitutions',
    pathParameters: {'vendorOrderId': vendorOrderId, 'lineId': lineId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdPack({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdPackRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/pack',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: section18-vendor-order-lifecycle.openapi.json
  Future<VendorResponse> getCommerceOrdersVendorOrderIdPicking({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/picking',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdPicking({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdPickingRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/picking',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: section18-vendor-order-lifecycle.openapi.json
  Future<VendorResponse> getCommerceOrdersVendorOrderIdPickingQueue({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
  }) => request(
    'GET',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/picking-queue',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdPickup({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdPickupRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/pickup',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdPreparing({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdPreparingRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/preparing',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdReady({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdReadyRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/ready',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdReadyForPickup({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdReadyForPickupRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/ready-for-pickup',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse>
  postCommerceOrdersVendorOrderIdReadyForPickupVariant94fe09({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdReadyForPickupVariant94fe09Request
    body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/ready_for_pickup',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdReject({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdRejectRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/reject',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdStartPicking({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdStartPickingRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/start_picking',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );

  /// Source: services/vendor-service/internal/features/orders/http.go#advance
  Future<VendorResponse> postCommerceOrdersVendorOrderIdStartPreparing({
    required String vendorOrderId,
    Map<String, String> query = const {},
    VendorCommand? command,
    Map<String, String> contractHeaders = const {},
    required PostCommerceOrdersVendorOrderIdStartPreparingRequest body,
  }) => request(
    'POST',
    '/api/v1/vendor/commerce/orders/{vendorOrderId}/start_preparing',
    pathParameters: {'vendorOrderId': vendorOrderId},
    query: query,
    command: command,
    contractHeaders: contractHeaders,
    body: body,
  );
}
