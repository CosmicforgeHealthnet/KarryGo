import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/data/driver_client.dart';
import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/karryam_ui.dart' show KarryamPlaceholder;
import '../../trips/ui/trips_screen.dart' show tripClock;

/// One past alert (taxi `GET /provider/notifications`).
class DriverNotification {
  const DriverNotification({
    required this.title,
    required this.body,
    this.eventType = '',
    this.createdAt,
  });
  final String title;
  final String body;

  /// The pipeline event, e.g. `taxi.booking.offered`; may be empty.
  final String eventType;
  final DateTime? createdAt;

  /// notification-service sends Go field names (Title, Body, CreatedAt);
  /// snake_case is accepted too, as in the truck and customer apps.
  factory DriverNotification.fromJson(Map<String, dynamic> j) {
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = j[k];
        if (v is String && v.isNotEmpty) return v;
      }
      return '';
    }

    return DriverNotification(
      title: pick(['Title', 'title']),
      body: pick(['Body', 'body']),
      eventType: pick(['EventType', 'event_type']),
      createdAt: DateTime.tryParse(
        pick(['CreatedAt', 'created_at']),
      )?.toLocal(),
    );
  }

  /// The board's icon for this kind of alert, read from the event and words.
  KarryamIconData get icon {
    final text = '$eventType $title'.toLowerCase();
    bool has(List<String> words) => words.any(text.contains);
    if (has(['payout', 'withdraw', 'wallet', 'paid', 'settle'])) {
      return KarryamIcons.wallet;
    }
    if (has(['approv', 'verif', 'document', 'vehicle'])) {
      return KarryamIcons.shieldcheck;
    }
    if (has(['parcel', 'delivery', 'package'])) return KarryamIcons.box;
    if (has(['request', 'offer'])) return KarryamIcons.bell;
    if (has(['trip', 'ride', 'booking'])) return KarryamIcons.car;
    if (has(['referr'])) return KarryamIcons.gift;
    return KarryamIcons.bell;
  }
}

/// The driver's notification history: ride offers, payouts and the rest.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.taxi});
  final DriverClient taxi;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  static const _seenKey = 'notifications_last_seen';

  List<DriverNotification>? _items;
  String? _error;

  /// When the driver last opened this screen; anything newer is unread for
  /// the whole of this visit.
  DateTime? _seenBefore;

  @override
  void initState() {
    super.initState();
    _markSeen();
    _load();
  }

  Future<void> _markSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final previous = prefs.getString(_seenKey);
      await prefs.setString(_seenKey, DateTime.now().toIso8601String());
      if (!mounted) return;
      // First visit: nothing is called unread, rather than everything.
      setState(
        () => _seenBefore = previous == null
            ? DateTime.now()
            : DateTime.tryParse(previous),
      );
    } catch (_) {
      // A broken store only loses the unread styling.
    }
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final data = await widget.taxi.get(
        '/provider/notifications',
        query: {'limit': '50'},
      );
      final items =
          asList(data)
              .map(DriverNotification.fromJson)
              .where((n) => n.title.isNotEmpty || n.body.isNotEmpty)
              .toList()
            ..sort((a, b) {
              final x = a.createdAt, y = b.createdAt;
              if (x == null || y == null) return 0;
              return y.compareTo(x);
            });
      if (mounted) setState(() => _items = items);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  bool _unread(DriverNotification n) {
    final seen = _seenBefore, at = n.createdAt;
    return seen != null && at != null && at.isAfter(seen);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final items = _items;
    final Widget body;
    if (_error != null && items == null) {
      body = KarryamPlaceholder.error(message: _error!, onRetry: _load);
    } else if (items == null) {
      body = const KarryamPlaceholder.loading();
    } else {
      final groups = <String, List<DriverNotification>>{};
      for (final n in items) {
        groups.putIfAbsent(dayLabel(n.createdAt), () => []).add(n);
      }
      body = RefreshIndicator(
        color: tokens.accent,
        onRefresh: _load,
        child: items.isEmpty
            ? ListView(
                children: [
                  SizedBox(height: 120.kp),
                  Center(
                    child: KarryamHalo(
                      size: 140,
                      child: KarryamIcon(
                        KarryamIcons.bell,
                        size: 50.kp,
                        color: tokens.accent,
                        strokeWidth: 1.8,
                      ),
                    ),
                  ),
                  SizedBox(height: 22.kp),
                  Text(
                    'No notifications yet.',
                    textAlign: TextAlign.center,
                    style: KarryamType.size(18, color: tokens.textSecondary),
                  ),
                ],
              )
            : ListView(
                padding: EdgeInsets.only(bottom: safe.bottom + 24.kp),
                children: [
                  for (final entry in groups.entries) ...[
                    Padding(
                      padding: EdgeInsets.only(top: 26.kp, bottom: 12.kp),
                      child: Text(
                        entry.key,
                        style: KarryamType.h3(
                          tokens.textPrimary,
                        ).copyWith(fontSize: 21.kp),
                      ),
                    ),
                    for (var i = 0; i < entry.value.length; i++)
                      Padding(
                        padding: EdgeInsets.only(top: i == 0 ? 0 : 10.kp),
                        child: KarryamReveal(
                          index: i,
                          child: _NotificationCard(
                            item: entry.value[i],
                            unread: _unread(entry.value[i]),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
      );
    }
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Padding(
        padding: EdgeInsets.fromLTRB(28.kp, safe.top + 20.kp, 28.kp, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const KarryamHeader('Notifications'),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// "Today", "Yesterday" or "12 Dec".
String dayLabel(DateTime? time, {DateTime? now}) {
  if (time == null) return 'Earlier';
  final today = now ?? DateTime.now();
  final diff = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(time.year, time.month, time.day)).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${time.day} ${months[time.month - 1]}';
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({required this.item, required this.unread});

  final DriverNotification item;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final at = item.createdAt;
    final title = item.title.isNotEmpty ? item.title : item.body;
    final body = item.title.isNotEmpty ? item.body : '';
    return KarryamCard(
      borderColor: unread ? tokens.accent.withValues(alpha: .35) : null,
      padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 18.kp),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KarryamIconTile(
            size: 50,
            radius: 16,
            child: KarryamIcon(item.icon, size: 26.kp, color: tokens.accent),
          ),
          SizedBox(width: 16.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: KarryamType.size(
                          19,
                          weight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    if (at != null) ...[
                      SizedBox(width: 10.kp),
                      Text(
                        tripClock(at),
                        style: KarryamType.size(
                          15,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
                if (body.isNotEmpty) ...[
                  SizedBox(height: 4.kp),
                  Text(
                    body,
                    style: KarryamType.size(16, color: tokens.textSecondary),
                  ),
                ],
              ],
            ),
          ),
          if (unread) ...[SizedBox(width: 16.kp), KarryamDot(tokens.accent)],
        ],
      ),
    );
  }
}
