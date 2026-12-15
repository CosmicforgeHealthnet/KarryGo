import 'package:flutter/material.dart';
import '../../../journey/ui/journey_package_editor.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiParcelDetailsView extends StatelessWidget {
  const TaxiParcelDetailsView({
    super.key,
    required this.controller,
    required this.state,
  });
  final TaxiBookingController controller;
  final TaxiBookingState state;
  @override
  Widget build(BuildContext context) {
    final s = state;
    return JourneyPackageEditor(
      initial: PackageDraft(
        description: s.packageDesc,
        type: s.packageType,
        size: s.packageSize,
        name: s.receiverName,
        phone: s.receiverPhone,
        fragile: s.isFragile,
      ),
      extraLarge: true,
      onBack: controller.backToFareSelection,
      onContinue: controller.proceedFromParcelDetails,
      busy: s.isLoading,
      error: s.error,
      onChanged: (d) {
        if (d.description != s.packageDesc) {
          controller.setPackageDesc(d.description);
        }
        if (d.type != s.packageType) controller.setPackageType(d.type);
        if (d.size != s.packageSize) controller.setPackageSize(d.size);
        if (d.name != s.receiverName) controller.setReceiverName(d.name);
        if (d.phone != s.receiverPhone) controller.setReceiverPhone(d.phone);
        if (d.fragile != s.isFragile) controller.setIsFragile(d.fragile);
      },
    );
  }
}
