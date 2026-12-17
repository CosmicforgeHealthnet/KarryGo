import '../../../core/state/vendor_feature_controller.dart';
import '../data/chat_api.dart';

class VendorChatFeatureController extends VendorFeatureController {
  VendorChatFeatureController(super.scope, this.api);
  final VendorChatApi api;
}
