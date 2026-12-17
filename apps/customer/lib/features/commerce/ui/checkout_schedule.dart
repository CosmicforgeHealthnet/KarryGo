import 'package:flutter/material.dart';

/// "Today, 6:30 PM", "Tomorrow, 12:00 PM" or "Fri 14 Mar, 9:00 AM".
String scheduleLabel(DateTime at) {
  final local = at.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final diff = day.difference(today).inDays;
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final time =
      '$hour:${local.minute.toString().padLeft(2, '0')} ${local.hour < 12 ? 'AM' : 'PM'}';
  if (diff == 0) return 'Today, $time';
  if (diff == 1) return 'Tomorrow, $time';
  return '${_weekdays[local.weekday - 1]} ${local.day} ${_months[local.month - 1]}, $time';
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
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

/// Choose between delivery now and a later time slot.
class CheckoutWhenCard extends StatelessWidget {
  const CheckoutWhenCard({
    super.key,
    required this.scheduledFor,
    required this.nowMinutes,
    required this.onChanged,
  });

  final DateTime? scheduledFor;
  final int nowMinutes;
  final ValueChanged<DateTime?> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: _WhenTile(
          title: 'Now',
          detail: nowMinutes > 0
              ? 'About $nowMinutes min'
              : 'As soon as possible',
          icon: Icons.bolt_rounded,
          selected: scheduledFor == null,
          onTap: () => onChanged(null),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: _WhenTile(
          title: 'Schedule',
          detail: scheduledFor == null
              ? 'Pick a time'
              : scheduleLabel(scheduledFor!),
          icon: Icons.schedule_rounded,
          selected: scheduledFor != null,
          onTap: () async {
            final picked = await showScheduleSheet(
              context,
              initial: scheduledFor,
            );
            if (picked != null) onChanged(picked);
          },
        ),
      ),
    ],
  );
}

class _WhenTile extends StatelessWidget {
  const _WhenTile({
    required this.title,
    required this.detail,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title, detail;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: .12)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 1.6 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: selected ? scheme.primary : scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Half-hour slots from an hour from now, across the next seven days,
/// between 8 AM and 10 PM.
List<DateTime> scheduleSlotsFor(DateTime day, DateTime now) {
  final earliest = now.add(const Duration(minutes: 60));
  final slots = <DateTime>[];
  for (var minutes = 8 * 60; minutes <= 22 * 60; minutes += 30) {
    final slot = DateTime(
      day.year,
      day.month,
      day.day,
      minutes ~/ 60,
      minutes % 60,
    );
    if (!slot.isBefore(earliest)) slots.add(slot);
  }
  return slots;
}

Future<DateTime?> showScheduleSheet(
  BuildContext context, {
  DateTime? initial,
}) => showModalBottomSheet<DateTime>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _ScheduleSheet(initial: initial?.toLocal()),
);

class _ScheduleSheet extends StatefulWidget {
  const _ScheduleSheet({this.initial});
  final DateTime? initial;

  @override
  State<_ScheduleSheet> createState() => _ScheduleSheetState();
}

class _ScheduleSheetState extends State<_ScheduleSheet> {
  final now = DateTime.now();
  late final days = [
    for (var i = 0; i < 7; i++)
      DateTime(now.year, now.month, now.day).add(Duration(days: i)),
  ].where((d) => scheduleSlotsFor(d, now).isNotEmpty).toList();
  late DateTime day = widget.initial == null
      ? days.first
      : DateTime(
          widget.initial!.year,
          widget.initial!.month,
          widget.initial!.day,
        );
  late DateTime? slot = widget.initial;

  String _dayLabel(DateTime d) {
    final diff = d.difference(DateTime(now.year, now.month, now.day)).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    return '${_weekdays[d.weekday - 1]} ${d.day}';
  }

  String _time(DateTime t) {
    final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$hour:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final slots = scheduleSlotsFor(day, now);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Schedule delivery',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            'Pay now. We start preparing it in time for your slot.',
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: days.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => ChoiceChip(
                label: Text(_dayLabel(days[i])),
                selected: days[i] == day,
                showCheckmark: false,
                onSelected: (_) => setState(() => day = days[i]),
              ),
            ),
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .4,
            ),
            child: GridView.count(
              shrinkWrap: true,
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.4,
              children: [
                for (final t in slots)
                  _SlotTile(
                    label: _time(t),
                    selected: slot == t,
                    onTap: () => setState(() => slot = t),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: slot == null || !slots.contains(slot)
                  ? null
                  : () => Navigator.pop(context, slot),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: Text(
                slot == null || !slots.contains(slot)
                    ? 'Pick a time'
                    : 'Deliver ${scheduleLabel(slot!)}',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SlotTile extends StatelessWidget {
  const _SlotTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.primary : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: selected ? scheme.onPrimary : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
