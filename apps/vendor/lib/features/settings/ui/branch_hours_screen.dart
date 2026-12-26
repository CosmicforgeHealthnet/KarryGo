import '../../../core/ui/premium_loading.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../state/settings_controller.dart';
import 'settings_design.dart';
import 'branch_settings_screen.dart';

class BranchHoursScreen extends StatefulWidget {
  const BranchHoursScreen({
    super.key,
    required this.runtime,
    required this.branch,
  });
  final VendorRuntime runtime;
  final JsonObject branch;
  @override
  State<BranchHoursScreen> createState() => _BranchHoursScreenState();
}

class _BranchHoursScreenState extends State<BranchHoursScreen> {
  late final c = SettingsController(
    widget.runtime.backend,
    SettingsKind.branches,
  );
  final List<JsonObject> _windows = [];
  int? _version;
  bool _loading = false, _dirty = false, _saved = false, _ready = false;
  String? _error;
  static const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  Map<String, String> get params => c.params(widget.branch);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_dirty &&
        !await confirmSettings(
          context,
          'Reload hours',
          'Replace unsaved hours with the latest server settings?',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _ready = false;
      _error = null;
    });
    await c.load();
    try {
      final response = await Future.wait([
        c.read(branchSettingsBase, parameters: params),
        c.read('$branchSettingsBase/hours', parameters: params),
      ]);
      final windows = SettingsController.objects(response[1].data);
      if (mounted) {
        setState(() {
          _version = response[0].object['version'] as int;
          _ready = true;
          _windows.clear();
          _windows.addAll(windows);
          _dirty = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = SettingsController.message(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _clock(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  TimeOfDay _time(Object? value, TimeOfDay fallback) {
    final parts = value?.toString().split(':');
    return parts == null || parts.length != 2
        ? fallback
        : TimeOfDay(
            hour: int.parse(parts.first),
            minute: int.parse(parts.last),
          );
  }

  Future<void> _window(int day, {JsonObject? record}) async {
    var closed = record?['is_closed'] == true;
    var opens = _time(record?['opens_at'], const TimeOfDay(hour: 9, minute: 0)),
        closes = _time(
          record?['closes_at'],
          const TimeOfDay(hour: 18, minute: 0),
        );
    var allDay =
        record?['opens_at'] == '00:00' && record?['closes_at'] == '23:59';
    String? error;
    final result = await settingsSheet<JsonObject>(
      context,
      StatefulBuilder(
        builder: (context, setSheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsHeading(day == 0 ? 'Every day' : days[day - 1]),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Closed all day'),
              value: closed,
              activeTrackColor: KarryamColors.teal.forInk(context),
              onChanged: (v) => setSheet(() => closed = v),
            ),
            if (!closed)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Open 24 hours'),
                value: allDay,
                activeTrackColor: const Color(0xFF00A3A3),
                onChanged: (v) => setSheet(() {
                  allDay = v;
                  if (v) {
                    opens = const TimeOfDay(hour: 0, minute: 0);
                    closes = const TimeOfDay(hour: 23, minute: 59);
                  } else {
                    opens = const TimeOfDay(hour: 9, minute: 0);
                    closes = const TimeOfDay(hour: 18, minute: 0);
                  }
                }),
              ),
            if (!closed && !allDay) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final opening in [true, false]) ...[
                    if (!opening) const SizedBox(width: 12),
                    Expanded(
                      child: _TimeTile(
                        label: opening ? 'Opens' : 'Closes',
                        value: _pretty(_clock(opening ? opens : closes)),
                        onTap: () async {
                          final time = await showTimePicker(
                            context: context,
                            initialTime: opening ? opens : closes,
                          );
                          if (time == null) return;
                          setSheet(() {
                            if (opening) {
                              opens = time;
                            } else {
                              closes = time;
                            }
                          });
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ],
            if (error != null) SettingsNote(error!),
            const SizedBox(height: 18),
            SettingsAction(
              'Save',
              onPressed: () {
                final o = _clock(opens), e = _clock(closes);
                if (!closed && o.compareTo(e) >= 0) {
                  setSheet(
                    () => error =
                        'Closing time must be after opening time, within the same day.',
                  );
                  return;
                }
                if (!closed &&
                    day != 0 &&
                    _windows.any(
                      (w) =>
                          !identical(w, record) &&
                          w['weekday'] == day &&
                          w['is_closed'] != true &&
                          o.compareTo(w['closes_at'] as String) < 0 &&
                          e.compareTo(w['opens_at'] as String) > 0,
                    )) {
                  setSheet(
                    () => error =
                        'These times overlap other opening times on this day.',
                  );
                  return;
                }
                Navigator.pop(context, {
                  'weekday': day,
                  'is_closed': closed,
                  if (!closed) 'opens_at': o,
                  if (!closed) 'closes_at': e,
                });
              },
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted && day == 0) {
      setState(() {
        _windows
          ..clear()
          ..addAll([
            for (var d = 1; d <= 7; d++) {...result, 'weekday': d},
          ]);
        _dirty = true;
      });
      return;
    }
    if (result != null && mounted) {
      setState(() {
        if (result['is_closed'] == true) {
          _windows.removeWhere((w) => w['weekday'] == day);
        } else {
          _windows.removeWhere(
            (w) => w['weekday'] == day && w['is_closed'] == true,
          );
        }
        if (record != null) _windows.remove(record);
        _windows.add(result);
        _windows.sort((a, b) {
          final d = (a['weekday'] as int).compareTo(b['weekday'] as int);
          return d != 0
              ? d
              : (a['opens_at']?.toString() ?? '').compareTo(
                  b['opens_at']?.toString() ?? '',
                );
        });
        _dirty = true;
      });
    }
  }

  Future<void> _save() async {
    if (_version == null ||
        !_ready ||
        !c.allowed('PUT', '$branchSettingsBase/hours')) {
      return;
    }
    final body = {
      'expected_version': _version,
      'hours': [
        for (final w in _windows)
          {
            'weekday': w['weekday'],
            'is_closed': w['is_closed'],
            if (w['is_closed'] != true) 'opens_at': w['opens_at'],
            if (w['is_closed'] != true) 'closes_at': w['closes_at'],
          },
      ],
    };
    final saved = await c.mutate(
      'PUT',
      '$branchSettingsBase/hours',
      body,
      parameters: params,
    );
    if (!mounted) return;
    setState(() {
      _saved = saved;
      _error = saved ? null : c.feedback ?? c.error;
    });
    await settingsFeedback(
      context,
      title: saved ? 'Opening hours saved' : 'Hours not saved',
      message: saved
          ? 'Your branch hours are updated.'
          : _error ?? 'Try again.',
      success: saved,
    );
    if (saved && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) => PopScope(
      canPop: !c.busy && (!_dirty || _saved),
      onPopInvokedWithResult: (didPop, result) async {
        if (!didPop &&
            !c.busy &&
            await confirmSettings(
              context,
              'Discard changes',
              'Your unsaved opening hours will be lost.',
            ) &&
            context.mounted) {
          setState(() => _dirty = false);
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: settingsBar(context),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
            child: SettingsAction(
              'Save hours',
              busy: c.busy,
              onPressed:
                  _dirty &&
                      !_loading &&
                      _version != null &&
                      _ready &&
                      c.allowed('PUT', '$branchSettingsBase/hours')
                  ? _save
                  : null,
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            SettingsHeading(
              'Opening hours',
              subtitle:
                  '${widget.branch['display_name']} takes orders during these times.',
            ),
            if (_loading) const PremiumSkeleton(rows: 2),
            if (_error != null) ...[
              SettingsNote(_error!),
              SettingsAction('Try again', secondary: true, onPressed: _load),
              const SizedBox(height: 18),
            ],
            if (!_loading) ...[
              SettingsGroup(
                children: [
                  SettingsRow(
                    'Same hours every day',
                    icon: Icons.event_repeat_rounded,
                    subtitle: 'Set once for all seven days',
                    onTap: !_ready || c.busy || c.stale
                        ? null
                        : () => _window(0),
                  ),
                ],
              ),
              SettingsGroup(
                children: [
                  for (var day = 1; day <= 7; day++)
                    SettingsRow(
                      days[day - 1],
                      trailingWidget: _DaySummary(_summary(day)),
                      onTap: !_ready || c.busy || c.stale
                          ? null
                          : () => _day(day),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
  );

  /// "9:00 AM – 9:00 PM", "Closed" or "Not set" for one day.
  String _summary(int day) {
    final windows = _windows.where((w) => w['weekday'] == day).toList();
    if (windows.isEmpty) return 'Not set';
    if (windows.any((w) => w['is_closed'] == true)) return 'Closed';
    if (windows.any(
      (w) => w['opens_at'] == '00:00' && w['closes_at'] == '23:59',
    )) {
      return 'Open 24 hours';
    }
    return windows
        .map((w) => '${_pretty(w['opens_at'])} – ${_pretty(w['closes_at'])}')
        .join(', ');
  }

  static String _pretty(Object? clock) {
    final parts = clock?.toString().split(':') ?? const [];
    final h = int.tryParse(parts.isNotEmpty ? parts[0] : '');
    final m = parts.length > 1 ? parts[1] : '00';
    if (h == null) return clock?.toString() ?? '';
    final hour = h % 12 == 0 ? 12 : h % 12;
    return '$hour:$m ${h < 12 ? 'AM' : 'PM'}';
  }

  /// One day's times: change or remove each, or add another.
  Future<void> _day(int day) async {
    if (!_windows.any((w) => w['weekday'] == day)) {
      await _window(day);
      return;
    }
    final action = await settingsSheet<(String, JsonObject?)>(
      context,
      StatefulBuilder(
        builder: (context, _) {
          final windows = _windows.where((w) => w['weekday'] == day).toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsHeading(days[day - 1]),
              if (windows.isNotEmpty)
                SettingsGroup(
                  children: [
                    for (final w in windows)
                      SettingsRow(
                        w['is_closed'] == true
                            ? 'Closed all day'
                            : '${_pretty(w['opens_at'])} – ${_pretty(w['closes_at'])}',
                        subtitle: 'Tap to change',
                        onTap: () => Navigator.pop(context, ('edit', w)),
                      ),
                  ],
                ),
              SettingsAction(
                windows.isEmpty ? 'Set opening times' : 'Add another time',
                onPressed: () => Navigator.pop(context, ('add', null)),
              ),
              if (windows.isNotEmpty) ...[
                const SizedBox(height: 10),
                SettingsAction(
                  'Copy to other days',
                  secondary: true,
                  onPressed: () => Navigator.pop(context, ('copy', null)),
                ),
                const SizedBox(height: 10),
                SettingsAction(
                  'Clear this day',
                  danger: true,
                  onPressed: () => Navigator.pop(context, ('clear', null)),
                ),
              ],
            ],
          );
        },
      ),
    );
    if (action == null || !mounted) return;
    switch (action.$1) {
      case 'edit':
        await _window(day, record: action.$2);
      case 'add':
        await _window(day);
      case 'clear':
        setState(() {
          _windows.removeWhere((w) => w['weekday'] == day);
          _dirty = true;
        });
      case 'copy':
        await _copy(day);
    }
  }

  /// Copies one day's times to the days chosen.
  Future<void> _copy(int from) async {
    final chosen = <int>{};
    final targets = await settingsSheet<Set<int>>(
      context,
      StatefulBuilder(
        builder: (context, setSheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsHeading('Copy ${days[from - 1]} to'),
            SettingsGroup(
              children: [
                for (var d = 1; d <= 7; d++)
                  if (d != from)
                    SettingsRow(
                      days[d - 1],
                      trailingWidget: Checkbox(
                        value: chosen.contains(d),
                        activeColor: const Color(0xFF00A3A3),
                        onChanged: (v) => setSheet(
                          () => v == true ? chosen.add(d) : chosen.remove(d),
                        ),
                      ),
                      onTap: () => setSheet(
                        () => chosen.contains(d)
                            ? chosen.remove(d)
                            : chosen.add(d),
                      ),
                    ),
              ],
            ),
          ],
        ),
      ),
      footer: Builder(
        builder: (context) => SettingsAction(
          'Copy',
          onPressed: () => Navigator.pop(context, chosen),
        ),
      ),
    );
    if (targets == null || targets.isEmpty || !mounted) return;
    final source = _windows.where((w) => w['weekday'] == from).toList();
    setState(() {
      _windows.removeWhere((w) => targets.contains(w['weekday']));
      for (final d in targets) {
        for (final w in source) {
          _windows.add({...w, 'weekday': d});
        }
      }
      _windows.sort(
        (a, b) => (a['weekday'] as int).compareTo(b['weekday'] as int),
      );
      _dirty = true;
    });
  }
}

/// A day's hours: times in bold, "Closed" quiet, "Not set" in amber.
class _DaySummary extends StatelessWidget {
  const _DaySummary(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final (color, weight) = switch (text) {
      'Closed' => (st.muted, FontWeight.w400),
      'Not set' => (st.amber, FontWeight.w600),
      _ => (st.ink, FontWeight.w600),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * .5,
          ),
          child: Text(
            text,
            textAlign: TextAlign.end,
            style: st.t(14, w: weight, c: color),
          ),
        ),
        const SizedBox(width: 2),
        Icon(Icons.chevron_right_rounded, color: st.muted, size: 22),
      ],
    );
  }
}

/// One time to pick: "Opens 9:00 AM".
class _TimeTile extends StatelessWidget {
  const _TimeTile({
    required this.label,
    required this.value,
    required this.onTap,
  });
  final String label, value;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Material(
      color: st.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: st.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: st.t(13, c: st.muted)),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value, style: st.t(20, w: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
