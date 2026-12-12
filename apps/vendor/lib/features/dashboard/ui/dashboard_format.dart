String dashboardLabel(Object? value) => value == 'SENT_TO_VENDOR'
    ? 'Awaiting acceptance'
    : (value?.toString() ?? '')
          .toLowerCase()
          .split('_')
          .map(
            (word) => word.isEmpty
                ? word
                : '${word[0].toUpperCase()}${word.substring(1)}',
          )
          .join(' ');
String dashboardMoney(Object? minor, Object? currency) {
  if (minor is! int || currency is! String) return 'Unavailable';
  final absolute = minor.abs();
  final whole = (absolute ~/ 100).toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (match) => '${match[1]},',
  );
  return '${minor < 0 ? '-' : ''}$currency $whole.${(absolute % 100).toString().padLeft(2, '0')}';
}

/// When the customer asked for delivery; null means as soon as possible.
DateTime? orderScheduledFor(Map<String, dynamic>? order) =>
    DateTime.tryParse(order?['scheduled_for']?.toString() ?? '')?.toLocal();

/// A scheduled order can be accepted from an hour before its delivery time.
DateTime? orderAcceptFrom(Map<String, dynamic>? order) =>
    orderScheduledFor(order)?.subtract(const Duration(hours: 1));

/// Scheduled, not accepted yet, and too early to start.
bool orderWaitingForSlot(Map<String, dynamic>? order) {
  final from = orderAcceptFrom(order);
  return from != null &&
      const {'CREATED', 'PAID', 'SENT_TO_VENDOR'}.contains(order?['status']) &&
      DateTime.now().isBefore(from);
}

/// "Today, 6:30 PM", "Tomorrow, 12:00 PM" or "Fri 14 Mar, 9:00 AM".
String scheduleTimeLabel(DateTime at) {
  final now = DateTime.now();
  final days = DateTime(
    at.year,
    at.month,
    at.day,
  ).difference(DateTime(now.year, now.month, now.day)).inDays;
  final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final time =
      '$hour:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
  if (days == 0) return 'Today, $time';
  if (days == 1) return 'Tomorrow, $time';
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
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
  return '${weekdays[at.weekday - 1]} ${at.day} ${months[at.month - 1]}, $time';
}
