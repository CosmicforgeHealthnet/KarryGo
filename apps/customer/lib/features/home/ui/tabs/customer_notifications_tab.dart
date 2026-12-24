import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_tab_header.dart';
import 'package:flutter/material.dart';

import '../../../../shared/design/customer_icons.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../notifications/models/app_notification.dart';
import '../../../notifications/state/notification_controller.dart';

class CustomerNotificationsTab extends StatefulWidget {
  const CustomerNotificationsTab({super.key, required this.controller});
  final NotificationController controller;

  @override
  State<CustomerNotificationsTab> createState() =>
      _CustomerNotificationsTabState();
}

class _CustomerNotificationsTabState extends State<CustomerNotificationsTab> {
  String _filter = 'All';
  static const _filters = [
    'All',
    'Trips',
    'Orders',
    'Payments',
    'Account',
    'Updates',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.controller.openFeed();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: customerColor(
      context,
      journeyPaper,
      role: CustomerColorRole.surface,
    ),
    body: SafeArea(
      bottom: false,
      child: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          final controller = widget.controller;
          final all = [...controller.notifications]
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          final items = all
              .where((item) => _filter == 'All' || _category(item) == _filter)
              .toList();
          final groups = <String, List<AppNotification>>{};
          for (final item in items) {
            groups
                .putIfAbsent(_dayLabel(item.createdAt.toLocal()), () => [])
                .add(item);
          }
          return Column(
            children: [
              CustomerTabHeader(
                title: 'Alerts',
                subtitle: 'The latest, all in one place.',
                action: TextButton(
                  onPressed: controller.isLoading ? null : controller.loadFeed,
                  child: const Text('Refresh'),
                ),
              ),
              SizedBox(
                height: 48,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  scrollDirection: Axis.horizontal,
                  itemCount: _filters.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final label = _filters[index];
                    return ChoiceChip(
                      label: Text(label),
                      selected: _filter == label,
                      onSelected: (_) => setState(() => _filter = label),
                      showCheckmark: false,
                      selectedColor: customerColor(
                        context,
                        const Color(0xFFE4F3F3),
                        role: CustomerColorRole.surface,
                      ),
                      backgroundColor: customerColor(
                        context,
                        Colors.white,
                        role: CustomerColorRole.surface,
                      ),
                      side: BorderSide(
                        color: customerColor(
                          context,
                          _filter == label
                              ? const Color(0xFFB8DCDC)
                              : const Color(0xFFE1E8E4),
                          role: CustomerColorRole.border,
                        ),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      labelStyle: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 14,
                        color: customerColor(
                          context,
                          journeyInk,
                          role: CustomerColorRole.foreground,
                        ),
                        fontWeight: _filter == label
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              if (controller.isLoading && all.isNotEmpty)
                LinearProgressIndicator(
                  minHeight: 2,
                  color: customerColor(
                    context,
                    journeyTeal,
                    role: CustomerColorRole.surface,
                  ),
                  backgroundColor: customerColor(
                    context,
                    Color(0xFFE4F3F3),
                    role: CustomerColorRole.surface,
                  ),
                ),
              Expanded(
                child: RefreshIndicator(
                  color: customerColor(
                    context,
                    journeyTeal,
                    role: CustomerColorRole.surface,
                  ),
                  onRefresh: controller.loadFeed,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      22,
                      8,
                      22,
                      MediaQuery.paddingOf(context).bottom + 28,
                    ),
                    children: [
                      if (controller.error != null && all.isNotEmpty)
                        JourneyNotice(
                          'Your saved alerts are shown below. Pull down to try again.',
                          title: 'Could not refresh alerts',
                          tone: JourneyTone.error,
                        ),
                      if (items.isEmpty)
                        _FeedState(
                          loading: controller.isLoading && all.isEmpty,
                          failed: controller.error != null && all.isEmpty,
                          filtered: all.isNotEmpty,
                          onRetry: controller.loadFeed,
                          onShowAll: () => setState(() => _filter = 'All'),
                        ),
                      for (final group in groups.entries) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 14, bottom: 12),
                          child: Text(
                            group.key,
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: customerColor(
                                context,
                                journeyMuted,
                                role: CustomerColorRole.foreground,
                              ),
                            ),
                          ),
                        ),
                        for (final item in group.value)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _AlertCard(
                              item: item,
                              unread: controller.isUnread(item),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

String _category(AppNotification item) {
  final event = item.eventType.toLowerCase();
  if (RegExp(r'payment|wallet|refund|payout').hasMatch(event)) {
    return 'Payments';
  }
  if (RegExp(r'order|commerce|food|shop').hasMatch(event)) return 'Orders';
  if (RegExp(r'trip|ride|dispatch|delivery|hauling|booking').hasMatch(event)) {
    return 'Trips';
  }
  if (RegExp(r'account|auth|security|verification|profile').hasMatch(event)) {
    return 'Account';
  }
  return 'Updates';
}

String _dayLabel(DateTime time) {
  final now = DateTime.now();
  final today = DateTime.utc(now.year, now.month, now.day);
  final day = DateTime.utc(time.year, time.month, time.day);
  final difference = today.difference(day).inDays;
  if (difference == 0) return 'Today';
  if (difference == 1) return 'Yesterday';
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
  return '${time.day} ${months[time.month - 1]}${time.year == now.year ? '' : ' ${time.year}'}';
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.item, required this.unread});
  final AppNotification item;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final category = _category(item);
    final event = item.eventType.toLowerCase();
    final problem = RegExp(r'cancel|fail|declin|reject').hasMatch(event);
    final complete =
        !problem &&
        RegExp(r'delivered|completed|verified|successful').hasMatch(event);
    final color = problem
        ? const Color(0xFFA34B51)
        : complete
        ? const Color(0xFF397676)
        : const Color(0xFF4D6B80);
    final tint = problem
        ? const Color(0xFFFBEEEF)
        : complete
        ? const Color(0xFFEDF5F5)
        : const Color(0xFFEEF3F7);
    final symbol = problem
        ? CustomerSymbol.alert
        : complete
        ? CustomerSymbol.check
        : switch (category) {
            'Payments' => CustomerSymbol.wallet,
            'Orders' => CustomerSymbol.food,
            'Trips' => CustomerSymbol.trips,
            'Account' => CustomerSymbol.shield,
            _ => CustomerSymbol.bell,
          };
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(item.createdAt.toLocal()),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: customerColor(
          context,
          Colors.white,
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: customerColor(
            context,
            unread ? const Color(0xFFC1DEDE) : const Color(0xFFE4EAE6),
            role: CustomerColorRole.border,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    tint,
                    role: CustomerColorRole.surface,
                  ),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: CustomerIcon(
                  symbol,
                  size: 23,
                  color: customerColor(
                    context,
                    color,
                    role: CustomerColorRole.foreground,
                  ),
                  accent: customerColor(
                    context,
                    color,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  category,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: customerColor(
                      context,
                      journeyMuted,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              ),
              if (unread)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: customerColor(
                      context,
                      const Color(0xFFEDF5F5),
                      role: CustomerColorRole.surface,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'New',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: customerColor(
                        context,
                        Color(0xFF397676),
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            item.title.trim().isEmpty ? 'An update for you' : item.title,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 17,
              height: 1.35,
              fontWeight: FontWeight.w700,
              color: customerColor(
                context,
                journeyInk,
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
          if (item.body.trim().isNotEmpty) ...[
            const SizedBox(height: 7),
            Text(
              item.body,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 15,
                height: 1.5,
                color: customerColor(
                  context,
                  journeyMuted,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Text(
            time,
            style: TextStyle(
              fontSize: 12,
              color: customerColor(
                context,
                journeyMuted,
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FeedState extends StatelessWidget {
  const _FeedState({
    required this.loading,
    required this.failed,
    required this.filtered,
    required this.onRetry,
    required this.onShowAll,
  });
  final bool loading, failed, filtered;
  final VoidCallback onRetry, onShowAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 54, horizontal: 12),
    child: Column(
      children: [
        Container(
          width: 92,
          height: 92,
          decoration: BoxDecoration(
            color: customerColor(
              context,
              failed ? const Color(0xFFFBEEEF) : const Color(0xFFE7F2F2),
              role: CustomerColorRole.surface,
            ),
            borderRadius: BorderRadius.circular(30),
          ),
          child: Center(
            child: loading
                ? SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: customerColor(
                        context,
                        journeyTeal,
                        role: CustomerColorRole.surface,
                      ),
                    ),
                  )
                : CustomerIcon(
                    failed ? CustomerSymbol.alert : CustomerSymbol.bell,
                    size: 38,
                    color: customerColor(
                      context,
                      failed ? const Color(0xFFA34B51) : journeyInk,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 24),
        Text(
          loading
              ? 'Getting your alerts'
              : failed
              ? 'Could not load alerts'
              : filtered
              ? 'Nothing here yet'
              : 'You are all caught up',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: customerColor(
              context,
              journeyInk,
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          loading
              ? 'Just a moment.'
              : failed
              ? 'Check your connection and try again.'
              : filtered
              ? 'Updates in this category will appear here.'
              : 'Updates on your trips, orders and account will appear here.',
          textAlign: TextAlign.center,
          style: customerTextStyle(context, journeyBody),
        ),
        if (!loading && (failed || filtered)) ...[
          const SizedBox(height: 18),
          OutlinedButton(
            onPressed: failed ? onRetry : onShowAll,
            child: Text(failed ? 'Try again' : 'Show all alerts'),
          ),
        ],
      ],
    ),
  );
}
