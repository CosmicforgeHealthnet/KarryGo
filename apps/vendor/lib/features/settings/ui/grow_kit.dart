import 'package:flutter/material.dart';

import 'settings_design.dart';
import 'team_settings_screen.dart' show staffInitials;

/// Building blocks for the Grow screens (customers, offers, kitchen tools).
/// Same scale as Account: page title 28, section 17, rows 15/13, numbers 22.

/// A person's photo, or their initials on a soft tint when there is none.
class GrowAvatar extends StatelessWidget {
  const GrowAvatar(this.name, {super.key, this.photo, this.size = 40});
  final String name;
  final String? photo;
  final double size;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final initials = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: st.tint, shape: BoxShape.circle),
      child: Text(
        staffInitials(name),
        style: st.t(size * .36, w: FontWeight.w600, c: st.teal),
      ),
    );
    final url = photo?.trim() ?? '';
    if (!url.startsWith('https://')) return initials;
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * 3).round(),
        errorBuilder: (_, _, _) => initials,
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : initials,
      ),
    );
  }
}

/// The page title with one line about what the page is for.
class GrowTitle extends StatelessWidget {
  const GrowTitle(this.title, {super.key, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: st
                      .t(28, w: FontWeight.w700)
                      .copyWith(letterSpacing: -.5, height: 1.2),
                ),
                if (subtitle?.isNotEmpty == true) ...[
                  const SizedBox(height: 6),
                  Text(
                    subtitle!,
                    style: st.t(14, c: st.muted).copyWith(height: 1.45),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

/// A friendly empty state: soft icon, one line, one sentence, one action.
class GrowEmpty extends StatelessWidget {
  const GrowEmpty({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.onAction,
  });
  final IconData icon;
  final String title, message;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
      decoration: st.box(),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: st.tint, shape: BoxShape.circle),
            child: Icon(icon, size: 28, color: st.teal),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            textAlign: TextAlign.center,
            style: st.t(17, w: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: st.t(14, c: st.muted).copyWith(height: 1.45),
          ),
          if (action != null) ...[
            const SizedBox(height: 22),
            SettingsAction(action!, onPressed: onAction),
          ],
        ],
      ),
    );
  }
}

/// Two to four headline numbers side by side, each with a small label.
class GrowStats extends StatelessWidget {
  const GrowStats(this.items, {super.key, this.footer});
  final List<(String value, String label)> items;
  final String? footer;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 18),
      decoration: st.box(),
      child: Column(
        children: [
          IntrinsicHeight(
            child: Row(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) VerticalDivider(width: 1, color: st.line),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              items[i].$1,
                              maxLines: 1,
                              style: st
                                  .t(22, w: FontWeight.w700)
                                  .copyWith(letterSpacing: -.3),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            items[i].$2,
                            maxLines: 2,
                            style: st.t(13, c: st.muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (footer != null) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: st.line),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(footer!, style: st.t(13, c: st.muted)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Label and value rows in one card. Short values sit on the right; long
/// ones go under their label so nothing gets squeezed.
class GrowFacts extends StatelessWidget {
  const GrowFacts(this.rows, {super.key, this.title});
  final List<(String label, String value)> rows;
  final String? title;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final shown = rows.where((r) => r.$2.trim().isNotEmpty).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return SettingsGroup(
      title: title,
      children: [
        for (final r in shown)
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
              child: r.$2.length > 26 || r.$2.contains('\n')
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.$1, style: st.t(15)),
                        const SizedBox(height: 4),
                        Text(
                          r.$2,
                          style: st.t(14, c: st.muted).copyWith(height: 1.45),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: Text(r.$1, style: st.t(15))),
                        const SizedBox(width: 16),
                        Flexible(
                          child: Text(
                            r.$2,
                            textAlign: TextAlign.end,
                            style: st.t(15, c: st.muted),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
      ],
    );
  }
}

enum GrowTone { info, attention, danger }

/// A soft banner for something worth knowing on this page.
class GrowNotice extends StatelessWidget {
  const GrowNotice(
    this.message, {
    super.key,
    this.title,
    this.tone = GrowTone.info,
    this.action,
    this.onAction,
  });
  final String message;
  final String? title, action;
  final GrowTone tone;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final (bg, fg, icon) = switch (tone) {
      GrowTone.info => (st.tint, st.teal, Icons.info_outline_rounded),
      GrowTone.attention => (st.amberTint, st.amber, Icons.schedule_rounded),
      GrowTone.danger => (st.redTint, st.red, Icons.error_outline_rounded),
    };
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: fg),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Text(title!, style: st.t(15, w: FontWeight.w600)),
                  const SizedBox(height: 2),
                ],
                Text(message, style: st.t(14).copyWith(height: 1.4)),
                if (action != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: InkWell(
                      onTap: onAction,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          action!,
                          style: st.t(14, w: FontWeight.w600, c: fg),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of soft filter chips that scrolls sideways instead of wrapping.
class GrowFilters extends StatelessWidget {
  const GrowFilters(
    this.options, {
    super.key,
    required this.selected,
    required this.onSelect,
  });
  final Map<String, String> options;
  final String selected;
  final ValueChanged<String> onSelect;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (final e in options.entries)
            SettingsChip(
              e.value,
              selected: selected == e.key,
              onTap: () => onSelect(e.key),
            ),
        ],
      ),
    ),
  );
}

/// Soft label chips, e.g. a customer's labels.
class GrowTags extends StatelessWidget {
  const GrowTags(this.items, {super.key, this.tone});
  final List<String> items;
  final GrowTone? tone;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final (bg, fg) = switch (tone) {
      GrowTone.attention => (st.amberTint, st.amber),
      GrowTone.danger => (st.redTint, st.red),
      _ => (st.tint, st.teal),
    };
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final t in items)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              t,
              style: st.t(13, w: FontWeight.w500, c: fg),
            ),
          ),
      ],
    );
  }
}

/// A section title with an optional small action on the right.
class GrowSectionTitle extends StatelessWidget {
  const GrowSectionTitle(this.title, {super.key, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: st.t(17, w: FontWeight.w700)),
          ),
          if (action != null)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onAction,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  action!,
                  style: st.t(14, w: FontWeight.w600, c: st.teal),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A round shortcut with a label under it (Add note, Follow-up, Points).
class GrowShortcut extends StatelessWidget {
  const GrowShortcut(this.icon, this.label, {super.key, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: st.card,
                  shape: BoxShape.circle,
                  border: Border.all(color: st.line),
                ),
                child: Icon(
                  icon,
                  size: 22,
                  color: onTap == null ? st.muted : st.teal,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                style: st.t(13, w: FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The standard page body: back-only bar, centred column, pull to refresh.
class GrowPage extends StatelessWidget {
  const GrowPage({
    super.key,
    required this.children,
    this.onRefresh,
    this.bottom,
    this.bottomBar,
    this.actions,
  });
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final Widget? bottom;

  /// A full-width bar of its own (tabs), used as is instead of [bottom].
  final Widget? bottomBar;
  final List<Widget>? actions;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    // With a tab bar, the list scrolls under the frosted bar and keeps its
    // last row clear of it.
    final underBar = bottomBar != null;
    return Scaffold(
      backgroundColor: st.canvas,
      appBar: settingsBar(context, actions: actions),
      extendBody: underBar,
      body: Builder(
        builder: (context) {
          Widget list = ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              20,
              4,
              20,
              32 + (underBar ? MediaQuery.paddingOf(context).bottom : 0),
            ),
            children: children,
          );
          if (onRefresh != null) {
            list = RefreshIndicator(onRefresh: onRefresh!, child: list);
          }
          return SafeArea(
            bottom: !underBar,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: list,
              ),
            ),
          );
        },
      ),
      bottomNavigationBar:
          bottomBar ??
          (bottom == null
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: bottom,
                  ),
                )),
    );
  }
}

// ---------------------------------------------------------------------------
// Plain words for dates, money and counts.
// ---------------------------------------------------------------------------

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
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

DateTime? growTime(Object? value) => value is DateTime
    ? value.toLocal()
    : DateTime.tryParse('$value')?.toLocal();

String growClock(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'am' : 'pm'}';
}

int _dayGap(DateTime a, DateTime b) => DateTime(
  a.year,
  a.month,
  a.day,
).difference(DateTime(b.year, b.month, b.day)).inDays;

/// "12 Mar" or "12 Mar 2025" when it is not this year.
String growDate(Object? value, {DateTime? now}) {
  final d = growTime(value);
  if (d == null) return '';
  final n = now ?? DateTime.now();
  return '${d.day} ${_months[d.month - 1]}${d.year == n.year ? '' : ' ${d.year}'}';
}

/// "Today, 2:30 pm", "Yesterday", "Fri, 14 Mar", "12 Mar 2025".
String growWhen(Object? value, {DateTime? now}) {
  final d = growTime(value);
  if (d == null) return '';
  final n = now ?? DateTime.now();
  final gap = _dayGap(n, d);
  if (gap == 0) return 'Today, ${growClock(d)}';
  if (gap == 1) return 'Yesterday, ${growClock(d)}';
  if (gap > 1 && gap < 7) return '${_days[d.weekday - 1]}, ${growClock(d)}';
  return growDate(d, now: n);
}

/// "Just now", "5 min ago", "3 days ago", "2 months ago".
String growAgo(Object? value, {DateTime? now}) {
  final d = growTime(value);
  if (d == null) return '';
  final n = now ?? DateTime.now();
  final diff = n.difference(d);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24 && _dayGap(n, d) == 0) {
    return '${diff.inHours} ${diff.inHours == 1 ? 'hour' : 'hours'} ago';
  }
  final days = _dayGap(n, d);
  if (days == 1) return 'Yesterday';
  if (days < 30) return '$days days ago';
  if (days < 365) {
    final m = days ~/ 30;
    return '$m ${m == 1 ? 'month' : 'months'} ago';
  }
  final y = days ~/ 365;
  return '$y ${y == 1 ? 'year' : 'years'} ago';
}

/// "Due today", "Due tomorrow", "Overdue by 2 days", "Due Fri, 14 Mar".
(String, GrowTone?) growDue(Object? value, {DateTime? now, bool open = true}) {
  final d = growTime(value);
  if (d == null) return ('No due date', null);
  final n = now ?? DateTime.now();
  final gap = _dayGap(d, n);
  if (!open) return ('Was due ${growDate(d, now: n)}', null);
  if (d.isBefore(n) && gap < 0) {
    return (
      'Overdue by ${-gap} ${gap == -1 ? 'day' : 'days'}',
      GrowTone.danger,
    );
  }
  if (gap == 0) {
    return d.isBefore(n)
        ? ('Overdue since ${growClock(d)}', GrowTone.danger)
        : ('Due today, ${growClock(d)}', GrowTone.attention);
  }
  if (gap == 1) return ('Due tomorrow, ${growClock(d)}', null);
  if (gap < 7) return ('Due ${_days[d.weekday - 1]}, ${growClock(d)}', null);
  return ('Due ${growDate(d, now: n)}', null);
}

/// "₦45,000" — kobo dropped when it is zero.
String growMoney(Object? minor, Object? currency) {
  if (minor is! num) return '';
  final m = minor.round();
  final code = '${currency ?? 'NGN'}'.toUpperCase();
  final symbol = code == 'NGN' ? '₦' : '$code ';
  final whole = (m.abs() ~/ 100).toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (x) => '${x[1]},',
  );
  final kobo = m.abs() % 100;
  return '${m < 0 ? '−' : ''}$symbol$whole${kobo == 0 ? '' : '.${kobo.toString().padLeft(2, '0')}'}';
}

/// "1,250".
String growNumber(Object? n) => n is num
    ? n.round().toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
        (x) => '${x[1]},',
      )
    : '';

/// "1 customer", "12 customers".
String growCount(Object? n, String one, [String? many]) {
  final v = n is num ? n.round() : 0;
  return '${growNumber(v)} ${v == 1 ? one : many ?? '${one}s'}';
}

// ---------------------------------------------------------------------------
// Choosing from a list.
// ---------------------------------------------------------------------------

/// A sheet of choices with round ticks. Returns the chosen key, or `''`
/// for "None"; null when dismissed.
Future<String?> growPick(
  BuildContext context,
  String title,
  Map<String, String> options, {
  String? selected,
  bool allowNone = false,
  String noneLabel = 'None',
}) => settingsSheet<String>(
  context,
  Builder(
    builder: (context) {
      final st = SettingsStyle(context);
      Widget row(String key, String label) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.pop(context, key),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            children: [
              Expanded(child: Text(label, style: st.t(15))),
              const SizedBox(width: 12),
              SettingsTick((selected ?? '') == key),
            ],
          ),
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(title, style: st.t(20, w: FontWeight.w700)),
          ),
          if (options.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'Nothing to choose from yet.',
                style: st.t(14, c: st.muted),
              ),
            ),
          if (allowNone) row('', noneLabel),
          for (final e in options.entries) row(e.key, e.value),
        ],
      );
    },
  ),
);

/// A form field you tap to choose or pick a date; looks like a text field.
class GrowField extends StatelessWidget {
  const GrowField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.icon = Icons.expand_more_rounded,
    this.error,
    this.helper,
  });
  final String label;
  final String? value, error, helper;
  final VoidCallback onTap;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final empty = value == null || value!.isEmpty;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: InputDecorator(
        isEmpty: empty,
        decoration: InputDecoration(
          labelText: label,
          errorText: error,
          helperText: helper,
          helperMaxLines: 3,
          suffixIcon: Icon(icon, color: st.muted),
        ),
        child: Text(empty ? '' : value!, style: st.t(16)),
      ),
    );
  }
}

/// A small text tag: 0 calm teal, 1 amber, 2 red. Show it only when it
/// tells the user something.
class GrowTag extends StatelessWidget {
  const GrowTag(this.text, {super.key, this.level = 1});
  final String text;
  final int level;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final (fg, bg) = switch (level) {
      0 => (st.teal, st.tint),
      1 => (st.amber, st.amberTint),
      _ => (st.red, st.redTint),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: st.t(12, w: FontWeight.w600, c: fg),
      ),
    );
  }
}
