import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/delivery_policy_rules.dart';

class DeliveryPolicyAdvancedScreen extends StatefulWidget {
  const DeliveryPolicyAdvancedScreen({
    super.key,
    required this.values,
    required this.currency,
    required this.hybrid,
    this.mock = false,
    this.readOnly = false,
  });
  final JsonObject values;
  final String currency;
  final bool hybrid, mock, readOnly;
  @override
  State<DeliveryPolicyAdvancedScreen> createState() =>
      _DeliveryPolicyAdvancedScreenState();
}

class _DeliveryPolicyAdvancedScreenState
    extends State<DeliveryPolicyAdvancedScreen> {
  late final values = jsonObject(jsonDecode(jsonEncode(widget.values)));
  late final timezone = TextEditingController(
    text: values['operating_timezone']?.toString() ?? 'UTC',
  );
  List<JsonObject> rows(String key) =>
      (values[key] as List? ?? []).map(jsonObject).toList();
  List<String> choices(String key) =>
      (values[key] as List? ?? []).cast<String>();
  @override
  void dispose() {
    timezone.dispose();
    super.dispose();
  }

  void toggle(String key, String choice, bool selected) => setState(() {
    final list = [...choices(key)]..remove(choice);
    if (selected) list.add(choice);
    values[key] = list;
  });
  Future<void> rule(String key, [int? index]) async {
    final current = rows(key);
    final result = await showModalBottomSheet<JsonObject>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PolicyRuleSheet(
        kind: key,
        currency: widget.currency,
        mock: widget.mock,
        record: index == null ? null : current[index],
        nextMinimum: current.isEmpty
            ? 0
            : current.last['max_distance_meters'] as int? ?? 0,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (index == null) {
        current.add(result);
      } else {
        current[index] = result;
      }
      if (key == 'distance_tiers') {
        current.sort(
          (a, b) => (a['min_distance_meters'] as int).compareTo(
            b['min_distance_meters'] as int,
          ),
        );
      }
      values[key] = current;
    });
  }

  Future<void> remove(String key, int index) async {
    final confirm = await confirmSettings(
      context,
      'Remove this?',
      'It’s removed once you save your delivery settings.',
    );
    if (confirm && mounted) {
      setState(() {
        values[key] = rows(key)..removeAt(index);
      });
    }
  }

  static const triggers = {
    'OWN_RIDER_FIRST': 'Always try my riders first',
    'DISTANCE_OVERFLOW': 'Too far for my riders',
    'TIME_OVERFLOW': 'Outside my delivery hours',
    'CAPACITY_OVERFLOW': 'Order too big for my riders',
    'VEHICLE_OVERFLOW': 'Needs a bigger vehicle',
    'SLA_OVERFLOW': 'My rider would be too late',
  };

  String vehicle(String v) => switch (v) {
    'MOTORCYCLE' => 'Motorbike',
    'VAN' => 'Van',
    'TRUCK' => 'Truck',
    _ => dashboardLabel(v),
  };

  Widget collection(String key, String title, String hint, String add) {
    final st = SettingsStyle(context);
    final list = rows(key);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SettingsGroup(
        title: title,
        children: [
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Text(hint, style: st.t(14, c: st.muted)),
            ),
          for (var i = 0; i < list.length; i++)
            SettingsRow(
              key == 'service_zones'
                  ? '${list[i]['name']?.toString().isNotEmpty == true ? list[i]['name'] : list[i]['id']}'
                  : key == 'distance_tiers'
                  ? list[i]['max_distance_meters'] == 0
                        ? 'From ${list[i]['min_distance_meters']} m'
                        : '${list[i]['min_distance_meters']} – ${list[i]['max_distance_meters']} m'
                  : deliveryWeekdays[(list[i]['weekday'] as int) - 1],
              subtitle: key == 'operating_periods'
                  ? '${policyClock(list[i]['start_minute'])} – ${policyClock(list[i]['end_minute'])}${list[i]['end_minute'] <= list[i]['start_minute'] ? ' (next day)' : ''}'
                  : [
                      growMoney(list[i]['fee_minor'], widget.currency),
                      if (key == 'service_zones' && list[i]['enabled'] != true)
                        'Off',
                    ].join(' · '),
              trailingWidget: widget.readOnly
                  ? null
                  : IconButton(
                      tooltip: 'Remove',
                      icon: Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: st.muted,
                      ),
                      onPressed: () => remove(key, i),
                    ),
              onTap: widget.readOnly ? null : () => rule(key, i),
            ),
          if (!widget.readOnly)
            SettingsRow(
              add,
              trailingWidget: Icon(Icons.add_rounded, color: st.teal),
              onTap: () => rule(key),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return GrowPage(
      bottom: widget.readOnly
          ? null
          : SettingsAction(
              'Done',
              onPressed: () async {
                final body = {
                  ...values,
                  'operating_timezone': timezone.text.trim().isEmpty
                      ? 'UTC'
                      : timezone.text.trim(),
                };
                final error = validateAdvancedPolicy(body);
                if (error != null) {
                  await settingsFeedback(
                    context,
                    title: 'Check your settings',
                    message: error,
                    warning: true,
                  );
                  return;
                }
                if (context.mounted) Navigator.pop(context, body);
              },
            ),
      children: [
        const GrowTitle(
          'More settings',
          subtitle: 'These are saved with your delivery settings.',
        ),
        collection(
          'service_zones',
          'Delivery areas',
          'No areas yet. Add one to charge by area.',
          'Add an area',
        ),
        collection(
          'distance_tiers',
          'Fees by distance',
          'None yet, so your delivery fee and extra per km are used.',
          'Add a distance fee',
        ),
        collection(
          'operating_periods',
          'Delivery hours',
          'None yet, so you deliver any time.',
          'Add delivery hours',
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 28),
          child: TextField(
            controller: timezone,
            readOnly: widget.readOnly,
            decoration: const InputDecoration(
              labelText: 'Time zone',
              hintText: 'Africa/Lagos',
            ),
          ),
        ),
        const GrowSectionTitle('Vehicles your riders use'),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final value in deliveryVehicleClasses)
                SettingsChip(
                  vehicle(value),
                  selected: choices(
                    'supported_vehicle_classes',
                  ).contains(value),
                  onTap: widget.readOnly
                      ? () {}
                      : () => toggle(
                          'supported_vehicle_classes',
                          value,
                          !choices('supported_vehicle_classes').contains(value),
                        ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 28),
          child: Text(
            'Leave all off if any vehicle is fine.',
            style: st.t(13, c: st.muted),
          ),
        ),
        GrowField(
          label: 'Are your riders available?',
          value: switch ('${values['rider_availability'] ?? 'UNKNOWN'}') {
            'AVAILABLE' => 'Yes',
            'UNAVAILABLE' => 'No',
            _ => 'Not sure',
          },
          onTap: widget.readOnly
              ? () {}
              : () async {
                  final pick = await growPick(
                    context,
                    'Are your riders available?',
                    const {
                      'AVAILABLE': 'Yes',
                      'UNAVAILABLE': 'No',
                      'UNKNOWN': 'Not sure',
                    },
                    selected: '${values['rider_availability'] ?? 'UNKNOWN'}',
                  );
                  if (pick != null && pick.isNotEmpty) {
                    setState(() => values['rider_availability'] = pick);
                  }
                },
        ),
        const SizedBox(height: 28),
        SettingsGroup(
          title: 'When to use a Karryam rider',
          children: [
            for (final entry in deliveryFallbackTriggers.keys)
              SettingsRow(
                triggers[entry] ?? deliveryFallbackTriggers[entry]!,
                trailingWidget: SettingsTick(
                  choices('fallback_triggers').contains(entry),
                ),
                onTap: widget.readOnly
                    ? null
                    : () => toggle(
                        'fallback_triggers',
                        entry,
                        !choices('fallback_triggers').contains(entry),
                      ),
              ),
          ],
        ),
        Text(
          widget.hybrid
              ? 'Leave all unticked to use a Karryam rider in any of these cases.'
              : 'Only used when “My riders, Karryam as backup” is chosen.',
          style: st.t(13, c: st.muted),
        ),
      ],
    );
  }
}

class _PolicyRuleSheet extends StatefulWidget {
  const _PolicyRuleSheet({
    required this.kind,
    required this.currency,
    required this.mock,
    this.record,
    this.nextMinimum = 0,
  });
  final String kind, currency;
  final bool mock;
  final JsonObject? record;
  final int nextMinimum;
  @override
  State<_PolicyRuleSheet> createState() => _PolicyRuleSheetState();
}

class _PolicyRuleSheetState extends State<_PolicyRuleSheet> {
  final form = GlobalKey<FormState>();
  final fields = <String, TextEditingController>{};
  late bool enabled = widget.record?['enabled'] ?? true;
  late int weekday = widget.record?['weekday'] ?? 1;
  late int start = widget.record?['start_minute'] ?? 540,
      end = widget.record?['end_minute'] ?? 1080;
  bool get zone => widget.kind == 'service_zones';
  bool get period => widget.kind == 'operating_periods';
  @override
  void initState() {
    super.initState();
    for (final key in [
      'id',
      'name',
      'min_distance_meters',
      'max_distance_meters',
      'fee_minor',
      'priority',
    ]) {
      final raw = widget.record?[key];
      final value = raw != null
          ? key == 'fee_minor'
                ? ((raw as int) / 100).toStringAsFixed(2)
                : '$raw'
          : switch (key) {
              'id' =>
                widget.mock
                    ? 'mock-zone-${DateTime.now().microsecondsSinceEpoch}'
                    : '',
              'name' => widget.mock ? 'Central delivery zone' : '',
              'min_distance_meters' => '${widget.nextMinimum}',
              'max_distance_meters' => '0',
              'fee_minor' => widget.mock ? '500.00' : '',
              'priority' => '100',
              _ => '',
            };
      fields[key] = TextEditingController(text: value);
    }
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Widget field(String key, String label, {bool text = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: fields[key],
      keyboardType: text
          ? TextInputType.text
          : TextInputType.numberWithOptions(decimal: key == 'fee_minor'),
      decoration: InputDecoration(labelText: label),
      validator: (value) {
        if (text) {
          return key == 'id' && (value?.trim().isEmpty ?? true)
              ? 'Enter the area code'
              : null;
        }
        return (key == 'fee_minor'
                    ? policyMoney(value ?? '')
                    : int.tryParse(value ?? '')) ==
                null
            ? 'Enter a number'
            : null;
      },
    ),
  );
  Future<void> time(bool first) async {
    final minute = first ? start : end;
    final result = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    if (result != null && mounted) {
      setState(() {
        if (first) {
          start = result.hour * 60 + result.minute;
        } else {
          end = result.hour * 60 + result.minute;
        }
      });
    }
  }

  Future<void> submit() async {
    if (!form.currentState!.validate()) return;
    final value = period
        ? <String, dynamic>{
            'weekday': weekday,
            'start_minute': start,
            'end_minute': end,
          }
        : <String, dynamic>{
            if (zone) ...{
              'id': fields['id']!.text.trim(),
              'name': fields['name']!.text.trim(),
              'enabled': enabled,
              'priority': int.parse(fields['priority']!.text),
            },
            'min_distance_meters': int.parse(
              fields['min_distance_meters']!.text,
            ),
            'max_distance_meters': int.parse(
              fields['max_distance_meters']!.text,
            ),
            'fee_minor': policyMoney(fields['fee_minor']!.text),
          };
    final error = validateAdvancedPolicy({
      widget.kind: [value],
    });
    if (error != null) {
      await settingsFeedback(
        context,
        title: 'Check this',
        message: error,
        warning: true,
      );
      return;
    }
    if (mounted) Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      20,
      0,
      20,
      MediaQuery.viewInsetsOf(context).bottom + 24,
    ),
    child: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            period
                ? 'Delivery hours'
                : zone
                ? 'Delivery area'
                : 'Fee by distance',
            style: SettingsStyle(context).t(20, w: FontWeight.w700),
          ),
          const SizedBox(height: 20),
          if (period) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var day = 1; day <= 7; day++)
                  SettingsChip(
                    deliveryWeekdays[day - 1].substring(0, 3),
                    selected: weekday == day,
                    onTap: () => setState(() => weekday = day),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: GrowField(
                    label: 'From',
                    value: policyClock(start),
                    icon: Icons.schedule_rounded,
                    onTap: () => time(true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GrowField(
                    label: 'To',
                    value: policyClock(end),
                    icon: Icons.schedule_rounded,
                    onTap: () => time(false),
                  ),
                ),
              ],
            ),
            if (end <= start) ...[
              const SizedBox(height: 10),
              Text(
                'Ends the next day.',
                style: SettingsStyle(
                  context,
                ).t(13, c: SettingsStyle(context).muted),
              ),
            ],
          ] else ...[
            if (zone) ...[
              field('name', 'Area name', text: true),
              field('id', 'Area code', text: true),
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                decoration: SettingsStyle(context).box(),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Deliver to this area',
                        style: SettingsStyle(context).t(15),
                      ),
                    ),
                    Switch.adaptive(
                      value: enabled,
                      onChanged: (value) => setState(() => enabled = value),
                    ),
                  ],
                ),
              ),
            ],
            field('min_distance_meters', 'From (metres)'),
            field('max_distance_meters', 'Up to (metres, 0 for no limit)'),
            field('fee_minor', 'Delivery fee (₦)'),
            if (zone) field('priority', 'Order to check it in (1 first)'),
          ],
          const SizedBox(height: 20),
          SettingsAction('Save', onPressed: submit),
        ],
      ),
    ),
  );
}
