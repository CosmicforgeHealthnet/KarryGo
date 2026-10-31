import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_service_photo.dart';
import '../../../../shared/design/customer_truck_glyph.dart';

import '../../../../shared/design/customer_journey.dart';
import '../../models/hauling_models.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingDetailsView extends StatefulWidget {
  const HaulingDetailsView({
    super.key,
    required this.controller,
    required this.state,
  });

  final HaulingBookingController controller;
  final HaulingBookingState state;

  @override
  State<HaulingDetailsView> createState() => _HaulingDetailsViewState();
}

class _HaulingDetailsViewState extends State<HaulingDetailsView> {
  final _descCtrl = TextEditingController();
  bool _wantsSchedule = false;
  String? _validation;

  HaulingBookingController get _ctrl => widget.controller;
  HaulingBookingState get _state => widget.state;

  @override
  void initState() {
    super.initState();
    _descCtrl.text = _state.cargoDescription;
    _wantsSchedule = _state.scheduledAt != null;
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => JourneyPage(
    title: 'Your load',
    subtitle: 'Choose the vehicle and help you need.',
    step: 2,
    steps: 4,
    onBack: _ctrl.backToLocationEntry,
    action: 'Continue',
    onAction: _continue,
    busy: _state.isLoading,
    footer: _validation == null
        ? null
        : JourneyNotice(_validation!, tone: JourneyTone.error),
    children: [
      const CustomerServicePhoto(truck: true, height: 160),
      const SizedBox(height: 24),
      JourneyField(
        label: 'What are you moving?',
        hint: 'Furniture, equipment or boxes',
        controller: _descCtrl,
        maxLines: 2,
        onChanged: _ctrl.setCargoDescription,
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const CustomerIcon(CustomerSymbol.truck, size: 28),
        title: const Text('Vehicle', style: TextStyle(fontSize: 13)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text(
            _state.truckTypeOption?.displayLabel ?? 'Choose a truck',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
        trailing: const CustomerIcon(CustomerSymbol.arrow, size: 18),
        onTap: _chooseTruck,
      ),
      const Divider(),
      const SizedBox(height: 18),
      const Text(
        'Estimated load weight',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 10,
        children: [
          for (final category in WeightCategory.values)
            ChoiceChip(
              label: Text(
                category.displayLabel,
                style: const TextStyle(fontSize: 13),
              ),
              selected: _state.weightCategory == category,
              onSelected: (_) => _ctrl.setWeightCategory(category),
              showCheckmark: false,
              selectedColor: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: .15),
              labelStyle: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
        ],
      ),
      const SizedBox(height: 16),
      const Divider(),
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: const Text(
          'Add loaders',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        subtitle: const Text(
          'Help with loading and unloading',
          style: TextStyle(fontSize: 13),
        ),
        value: _state.requiresHelpers,
        onChanged: _ctrl.setRequiresHelpers,
      ),
      if (_state.requiresHelpers)
        Row(
          children: [
            const Expanded(child: Text('Number of loaders')),
            IconButton(
              tooltip: 'Fewer loaders',
              onPressed: _state.helperCount > 1
                  ? () => _ctrl.setHelperCount(_state.helperCount - 1)
                  : null,
              icon: const Text('-', style: TextStyle(fontSize: 24)),
            ),
            Text(
              '${_state.helperCount}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            IconButton(
              tooltip: 'More loaders',
              onPressed: () => _ctrl.setHelperCount(_state.helperCount + 1),
              icon: const CustomerIcon(CustomerSymbol.plus, size: 20),
            ),
          ],
        ),
      const Divider(),
      const SizedBox(height: 18),
      const Text(
        'Pickup time',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          ChoiceChip(
            label: const Text('As soon as possible'),
            selected: !_wantsSchedule,
            onSelected: (_) {
              setState(() => _wantsSchedule = false);
              _ctrl.setScheduledAt(null);
            },
          ),
          ChoiceChip(
            label: const Text('Schedule'),
            selected: _wantsSchedule,
            onSelected: (_) {
              setState(() => _wantsSchedule = true);
              _pickDateTime(context);
            },
          ),
        ],
      ),
      if (_wantsSchedule)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const CustomerIcon(CustomerSymbol.clock, size: 22),
          title: Text(
            _state.scheduledAt == null
                ? 'Choose date and time'
                : _formatDateTime(_state.scheduledAt!),
          ),
          trailing: const CustomerIcon(CustomerSymbol.arrow, size: 16),
          onTap: () => _pickDateTime(context),
        ),
      if (_state.error != null)
        JourneyNotice(_state.error!, tone: JourneyTone.error),
    ],
  );
  void _continue() {
    final missing = <String>[
      if (_state.cargoDescription.trim().isEmpty) 'what you are moving',
      if (_state.weightCategory == null) 'a load weight',
      if (_state.truckTypeOption == null) 'a truck type',
      if (_wantsSchedule && _state.scheduledAt == null)
        'a pickup date and time',
    ];
    if (missing.isNotEmpty) {
      setState(
        () => _validation = 'Please choose ${missing.join(', ')} to continue.',
      );
      return;
    }
    setState(() => _validation = null);
    _ctrl.proceedFromDetailsToPackageInfo();
  }

  Future<void> _chooseTruck() async {
    final selected = await showModalBottomSheet<HaulingTruckTypeOption>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Choose a vehicle',
                style: customerTextStyle(context, journeyTitle),
              ),
              const SizedBox(height: 24),
              RadioGroup<HaulingTruckTypeOption>(
                groupValue: _state.truckTypeOption,
                onChanged: (type) {
                  if (type != null) Navigator.pop(context, type);
                },
                child: Column(
                  children: [
                    for (final type in HaulingTruckTypeOption.values) ...[
                      RadioListTile<HaulingTruckTypeOption>(
                        value: type,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.trailing,
                        secondary: CustomerTruckGlyph(type: type.apiValue),
                        title: Text(
                          type.displayLabel,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const Divider(height: 1),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) _ctrl.setTruckTypeOption(selected);
  }

  Future<void> _pickDateTime(BuildContext context) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(hours: 2)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 30)),
    );
    if (date == null || !mounted || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (time == null || !mounted || !context.mounted) return;
    if (!DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    ).isAfter(DateTime.now())) {
      showJourneyToast(context, 'Choose a time later than now.', error: true);
      return;
    }
    _ctrl.setScheduledAt(
      DateTime(date.year, date.month, date.day, time.hour, time.minute),
    );
  }

  String _formatDateTime(DateTime dt) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour < 12 ? 'AM' : 'PM';
    return '${dt.day} ${months[dt.month - 1]} ${dt.year} · $h:$m $ampm';
  }
}
