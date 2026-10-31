import 'package:flutter/material.dart';
import '../../../journey/ui/journey_package_editor.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingPackageInfoView extends StatelessWidget {
  const HaulingPackageInfoView({
    super.key,
    required this.controller,
    required this.state,
  });
  final HaulingBookingController controller;
  final HaulingBookingState state;
  @override
  Widget build(BuildContext context) {
    final s = state;
    return JourneyPackageEditor(
      initial: PackageDraft(
        description: s.packageContent,
        size: s.packageSize,
        name: s.receiverName,
        phone: s.receiverPhone,
        fragile: s.isFragile,
      ),
      freeSize: true,
      descriptionRequired: false,
      onBack: controller.backToDetails,
      onContinue: controller.proceedFromPackageInfoToPayment,
      busy: s.isLoading,
      error: s.error,
      onChanged: (d) {
        if (d.description != s.packageContent) {
          controller.setPackageContent(d.description);
        }
        if (d.size != s.packageSize) controller.setPackageSize(d.size);
        if (d.name != s.receiverName) controller.setReceiverName(d.name);
        if (d.phone != s.receiverPhone) controller.setReceiverPhone(d.phone);
        if (d.fragile != s.isFragile) controller.setIsFragile(d.fragile);
      },
    );
  }
}
