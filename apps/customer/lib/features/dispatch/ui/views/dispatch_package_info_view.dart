import 'package:flutter/material.dart';
import '../../../journey/ui/journey_package_editor.dart';
import '../../state/dispatch_booking_controller.dart';
import '../../models/dispatch_models.dart';
import '../widgets/parcel_send_by_sheet.dart';

class DispatchPackageInfoView extends StatelessWidget {
  const DispatchPackageInfoView({
    super.key,
    required this.controller,
    required this.state,
    this.onSendByCar,
  });
  final DispatchBookingController controller;
  final DispatchBookingState state;
  final ValueSetter<ParcelOption>? onSendByCar;

  Future<void> _continue(BuildContext context) async {
    final byCar = onSendByCar;
    if (byCar == null) return controller.proceedFromPackageInfoToPayment();
    final choice = await showParcelSendBySheet(
      context,
      controller.loadParcelOptions,
    );
    if (choice == null) return;
    if (choice.isBike) {
      controller.proceedFromPackageInfoToPayment();
    } else {
      byCar(choice);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = state;
    return JourneyPackageEditor(
      initial: PackageDraft(
        description: s.packageDesc,
        type: s.packageType,
        size: s.packageSize?.wire ?? '',
        name: s.receiverName,
        phone: s.receiverPhone,
        fragile: s.isFragile,
        speed: s.serviceTier.name,
      ),
      speedEnabled: true,
      extraLarge: onSendByCar != null,
      onBack: controller.backToLocationEntry,
      onContinue: () => _continue(context),
      busy: s.isLoading,
      error: s.error,
      onChanged: (d) {
        if (d.description != s.packageDesc) {
          controller.setPackageDesc(d.description);
        }
        if (d.type != s.packageType) controller.setPackageType(d.type);
        final size = PackageSizeOption.fromWire(d.size);
        if (size != null && size != s.packageSize) {
          controller.setPackageSize(size);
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
