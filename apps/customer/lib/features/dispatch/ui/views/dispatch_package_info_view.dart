import 'package:flutter/material.dart';
import '../../../journey/ui/journey_package_editor.dart';
import '../../state/dispatch_booking_controller.dart';
import '../../models/dispatch_models.dart';

class DispatchPackageInfoView extends StatelessWidget {
  const DispatchPackageInfoView({
    super.key,
    required this.controller,
    required this.state,
  });
  final DispatchBookingController controller;
  final DispatchBookingState state;
  @override
  Widget build(BuildContext context) {
    final s = state;
    return JourneyPackageEditor(
      initial: PackageDraft(
        description: s.packageDesc,
        type: s.packageType,
        size: s.packageSize?.name ?? '',
        name: s.receiverName,
        phone: s.receiverPhone,
        fragile: s.isFragile,
        speed: s.serviceTier.name,
      ),
      speedEnabled: true,
      onBack: controller.backToLocationEntry,
      onContinue: controller.proceedFromPackageInfoToPayment,
      busy: s.isLoading,
      error: s.error,
      onChanged: (d) {
        if (d.description != s.packageDesc) {
          controller.setPackageDesc(d.description);
        }
        if (d.type != s.packageType) controller.setPackageType(d.type);
        if (d.size != s.packageSize?.name && d.size.isNotEmpty) {
          controller.setPackageSize(PackageSizeOption.values.byName(d.size));
        }
        if (d.name != s.receiverName) controller.setReceiverName(d.name);
        if (d.phone != s.receiverPhone) controller.setReceiverPhone(d.phone);
        if (d.fragile != s.isFragile) controller.setIsFragile(d.fragile);
        if (d.speed != s.serviceTier.name) {
          controller.setServiceTier(ServiceTierOption.values.byName(d.speed));
        }
      },
    );
  }
}
