import '../../onboarding/ui/business_onboarding_screen.dart';
import '../../delivery/ui/delivery_policy_screen.dart';
import '../../../core/ui/premium_loading.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/settings_controller.dart';
import 'settings_design.dart';
import 'settings_editor.dart';
import '../../onboarding/ui/location_pick_field.dart';
import 'branch_hours_screen.dart';
import 'dart:math' as math;
import 'package:google_maps_flutter/google_maps_flutter.dart' as gm;

const branchSettingsBase = '${SettingsController.business}/branches/{branchId}';

class BranchSettingsScreen extends StatefulWidget {
  const BranchSettingsScreen({
    super.key,
    required this.runtime,
    required this.record,
  });
  final VendorRuntime runtime;
  final JsonObject record;
  @override
  State<BranchSettingsScreen> createState() => _BranchSettingsScreenState();
}

class _BranchSettingsScreenState extends State<BranchSettingsScreen> {
  late final c = SettingsController(
    widget.runtime.backend,
    SettingsKind.branches,
  );
  JsonObject? _row;
  String? _error;
  bool _loading = false;

  /// Order settings, delivery area and opening hours, shown on the rows.
  JsonObject? _ops, _area;
  List<JsonObject> _windows = [];
  bool _toggling = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  Future<JsonObject?> _optional(String path, JsonObject row) async {
    try {
      final response = await c.read(path, parameters: c.params(row));
      return response.data == null ? {} : response.object;
    } on ApiException catch (e) {
      if (e.statusCode == 404) return {};
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _details(JsonObject row) async {
    final results = await Future.wait([
      _optional('$branchSettingsBase/operations-settings', row),
      _optional('$branchSettingsBase/service-area', row),
      () async {
        try {
          return (await c.read(
            '$branchSettingsBase/hours',
            parameters: c.params(row),
          )).data;
        } catch (_) {
          return null;
        }
      }(),
    ]);
    if (!mounted) return;
    setState(() {
      _ops = results[0] as JsonObject?;
      _area = results[1] as JsonObject?;
      final hours = results[2];
      if (hours != null) _windows = SettingsController.objects(hours);
    });
  }

  /// Turns new orders or pickup on and off at once; undone if refused.
  Future<void> _toggle(String key, bool value) async {
    final row = _row, ops = _ops;
    if (row == null || ops == null || _toggling) return;
    final before = Map<String, dynamic>.from(ops);
    setState(() {
      _toggling = true;
      _ops = {...ops, key: value};
    });
    final saved = await c
        .mutate('PUT', '$branchSettingsBase/operations-settings', {
          'schema_version': 1,
          'accepting_new_orders': key == 'accepting_new_orders'
              ? value
              : ops['accepting_new_orders'] == true,
          'pickup_enabled': key == 'pickup_enabled'
              ? value
              : ops['pickup_enabled'] == true,
          'expected_version': ops['version'] ?? 0,
        }, parameters: c.params(row));
    if (!mounted) return;
    setState(() => _toggling = false);
    if (!saved) {
      setState(() => _ops = before);
      await settingsFeedback(
        context,
        title: 'Not changed',
        message: c.feedback ?? c.error ?? 'Try again.',
      );
      return;
    }
    await _details(row);
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: key == 'accepting_new_orders'
          ? (value ? 'Taking orders again' : 'New orders are off')
          : (value ? 'Pickup is on' : 'Pickup is off'),
      message: '',
      success: true,
    );
  }

  static const _dayNames = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static String _clock(Object? value) {
    final parts = value?.toString().split(':') ?? const [];
    final h = int.tryParse(parts.isNotEmpty ? parts[0] : '');
    if (h == null) return value?.toString() ?? '';
    final m = parts.length > 1 ? parts[1] : '00';
    final hour = h % 12 == 0 ? 12 : h % 12;
    return '$hour${m == '00' ? '' : ':$m'} ${h < 12 ? 'AM' : 'PM'}';
  }

  static int _minutes(Object? value) {
    final parts = value?.toString().split(':') ?? const [];
    return (int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 0) * 60 +
        (int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0);
  }

  List<JsonObject> _on(int weekday) =>
      _windows.where((w) => w['weekday'] == weekday).toList();

  /// "9 AM – 9 PM", "Closed" or "Not set" for today.
  String get _today {
    final day = _on(DateTime.now().weekday);
    if (day.isEmpty) return 'Not set';
    if (day.any((w) => w['is_closed'] == true)) return 'Closed today';
    return day
        .map((w) => '${_clock(w['opens_at'])} – ${_clock(w['closes_at'])}')
        .join(', ');
  }

  /// "Open now · until 9 PM" or "Closed · opens 9 AM tomorrow".
  (String, bool)? get _openNow {
    if (_windows.isEmpty) return null;
    final now = DateTime.now();
    final minute = now.hour * 60 + now.minute;
    for (final w in _on(now.weekday)) {
      if (w['is_closed'] == true) continue;
      final open = _minutes(w['opens_at']), close = _minutes(w['closes_at']);
      if (minute >= open && minute < close) {
        return ('Open now · until ${_clock(w['closes_at'])}', true);
      }
    }
    for (var ahead = 0; ahead < 7; ahead++) {
      final day = (now.weekday - 1 + ahead) % 7 + 1;
      final next =
          _on(day)
              .where((w) => w['is_closed'] != true)
              .where((w) => ahead > 0 || _minutes(w['opens_at']) > minute)
              .toList()
            ..sort(
              (a, b) =>
                  _minutes(a['opens_at']).compareTo(_minutes(b['opens_at'])),
            );
      if (next.isNotEmpty) {
        final when = ahead == 0
            ? ''
            : ahead == 1
            ? ' tomorrow'
            : ' ${_dayNames[day - 1]}';
        return ('Closed · opens ${_clock(next.first['opens_at'])}$when', false);
      }
    }
    return ('Closed', false);
  }

  String? get _radius {
    final metres = (_area?['radius_meters'] as num?)?.toDouble();
    if (metres == null) return null;
    final km = metres / 1000;
    return '${km == km.roundToDouble() ? km.toStringAsFixed(0) : km.toStringAsFixed(1)} km';
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    await c.load();
    try {
      final row = await c.readRecord(widget.record);
      if (mounted) setState(() => _row = row);
      unawaited(_details(row));
    } catch (e) {
      if (mounted) setState(() => _error = SettingsController.message(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit() async {
    try {
      final brands = await c.all(
        '${SettingsController.business}/brands',
        c.scope,
      );
      if (!mounted) return;
      final result = await Navigator.push<bool>(
        context,
        setupRoute<bool>(
          SettingsEditor(
            runtime: widget.runtime,
            kind: SettingsKind.branches,
            record: _row!,
            brands: brands,
            onSave: (body) =>
                c.mutate('PATCH', c.detail, body, parameters: c.params(_row)),
            onReload: () async {
              await c.load();
              return c.readRecord(_row!);
            },
            canSave: () => c.allowed('PATCH', c.detail),
            errorMessage: () => c.feedback ?? c.error,
          ),
        ),
      );
      if (result == true) {
        await _load();
        if (mounted) {
          await settingsFeedback(
            context,
            title: 'Branch updated',
            message: 'Your branch details are saved.',
            success: true,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Could not open branch details',
          message: SettingsController.message(e),
        );
      }
    }
  }

  Future<void> _activation() async {
    if (_loading || c.busy) return;
    setState(() => _loading = true);
    try {
      final readiness = (await c.app.onboardingApi.request(
        'GET',
        '/api/v1/vendor/onboarding/activation-readiness',
      )).object;
      if (!mounted) return;
      final ready = readiness['ready'] == true;
      final choice = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (context) => SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SettingsHeading(
                  'Activation review',
                  subtitle: 'Business setup and verification',
                ),
                const SizedBox(height: 16),
                SettingsNote(
                  ready
                      ? 'Your business meets the activation requirements. The server will activate eligible draft branches and business types.'
                      : 'Complete the requirements below before requesting activation.',
                  warning: !ready,
                ),
                for (final raw in readiness['blockers'] as List? ?? [])
                  SettingsCard(
                    child: SettingsLink(
                      dashboardLabel((raw as Map)['code']),
                      Icons.pending_actions_rounded,
                      onTap: null,
                      color: const Color(0xFF986013).forInk(context),
                      subtitle: dashboardLabel(raw['blocker'] ?? raw['status']),
                    ),
                  ),
                const SizedBox(height: 16),
                SettingsAction(
                  'Request activation',
                  onPressed: ready
                      ? () => Navigator.pop(context, 'activate')
                      : null,
                ),
                if (!ready) ...[
                  const SizedBox(height: 12),
                  SettingsAction(
                    'Open business setup',
                    secondary: true,
                    onPressed: () => Navigator.pop(context, 'setup'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
      if (!mounted) return;
      if (choice == 'setup') {
        await Navigator.push(
          context,
          setupRoute<void>(
            BusinessOnboardingScreen(
              runtime: widget.runtime,
              onSettings: () => Navigator.pop(context),
              onActivated: () => Navigator.pop(context),
            ),
          ),
        );
        if (mounted) await _load();
        return;
      }
      if (choice != 'activate') return;
      final accepted = await c.mutate(
        'POST',
        '/api/v1/vendor/onboarding/request-activation',
        null,
      );
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      final activated = accepted && _row?['status'] == 'ACTIVE';
      await settingsFeedback(
        context,
        title: activated ? 'Branch activated' : 'Activation pending',
        message: activated
            ? 'Your branch is active.'
            : c.error ??
                  'Refresh to check the current activation requirements.',
        success: activated,
        warning: !activated,
      );
    } catch (e) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Could not check activation',
          message: SettingsController.message(e),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _status() async {
    await _flip(_row!['status'] == 'ACTIVE');
  }

  /// Pauses or resumes at once; Undo reverses it.
  Future<void> _flip(bool pause, {bool undoable = true}) async {
    final row = _row;
    if (row == null) return;
    final result = await c.mutate(
      'POST',
      '$branchSettingsBase/${pause ? 'pause' : 'resume'}',
      {'expected_version': row['version']},
      parameters: c.params(row),
    );
    if (result) await _load();
    if (!mounted) return;
    if (!result) {
      await settingsFeedback(
        context,
        title: 'Not changed',
        message: c.feedback ?? c.error ?? 'Try again.',
      );
      return;
    }
    if (undoable) {
      settingsUndo(
        context,
        pause ? 'Branch paused' : 'Branch is live again',
        () => _flip(!pause, undoable: false),
      );
    }
  }

  Future<void> _hours() async {
    final saved = await Navigator.push<bool>(
      context,
      setupRoute<bool>(
        BranchHoursScreen(runtime: widget.runtime, branch: _row!),
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _configuration(String suffix) async {
    final saved = await settingsSheet<bool>(
      context,
      BranchConfigSheet(runtime: widget.runtime, branch: _row!, suffix: suffix),
    );
    if (saved == true) {
      await _load();
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Settings saved',
          message: suffix == 'service-area'
              ? 'The branch delivery radius is updated.'
              : 'Order preferences are updated.',
          success: true,
        );
      }
    }
  }

  Future<void> _types() async {
    await Navigator.push(
      context,
      setupRoute<void>(
        BranchTypesScreen(runtime: widget.runtime, branch: _row!),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final row = _row;
    final ready = !_loading && _error == null;
    final address = row == null
        ? ''
        : [
            for (final k in ['line1', 'city'])
              if (jsonObject(row['address'] ?? {})[k]?.toString().isNotEmpty ==
                  true)
                jsonObject(row['address'] ?? {})[k].toString(),
          ].join(', ');
    final status = row?['status']?.toString();
    final live = status == 'ACTIVE';
    final accepting = _ops?['accepting_new_orders'] == true;
    final open = _openNow;
    return Scaffold(
      backgroundColor: st.canvas,
      appBar: settingsBar(context),
      body: AnimatedBuilder(
        animation: c,
        builder: (context, _) => RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (_loading && row == null) const PremiumSkeleton(rows: 3),
              if (_error != null) ...[
                SettingsNote(_error!),
                SettingsAction('Try again', secondary: true, onPressed: _load),
              ],
              if (row != null) ...[
                Text(
                  row['display_name'].toString(),
                  style: st
                      .t(28, w: FontWeight.w700)
                      .copyWith(letterSpacing: -.5),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!live && status != null) SettingsStatus(status),
                    if (live && open != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: open.$2 && accepting ? st.teal : st.muted,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            open.$2 && !accepting
                                ? 'Open · not taking orders'
                                : open.$1,
                            style: st.t(
                              14,
                              w: FontWeight.w500,
                              c: open.$2 && accepting ? st.teal : st.muted,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                if (address.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(address, style: st.t(14, c: st.muted)),
                ],
                const SizedBox(height: 22),
                if (status == 'DRAFT') ...[
                  const SettingsNote(
                    'This branch is not live yet. Finish setting it up to start taking orders.',
                    warning: true,
                  ),
                  SettingsAction(
                    'See what is left to do',
                    onPressed:
                        ready &&
                            c.allowed(
                              'POST',
                              '/api/v1/vendor/onboarding/request-activation',
                            )
                        ? _activation
                        : null,
                  ),
                  const SizedBox(height: 24),
                ],
                if (live && _ops != null) ...[
                  Container(
                    padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
                    decoration: st.box().copyWith(
                      color: accepting ? st.tint : st.card,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Taking orders',
                                style: st.t(16, w: FontWeight.w700),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                accepting
                                    ? 'Customers can order from this branch'
                                    : 'New orders are off. Turn on when ready.',
                                style: st.t(13, c: st.muted),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: accepting,
                          activeThumbColor: Colors.white,
                          activeTrackColor: const Color(0xFF00A3A3),
                          onChanged:
                              _toggling ||
                                  !c.allowed(
                                    'PUT',
                                    '$branchSettingsBase/operations-settings',
                                  )
                              ? null
                              : (v) => _toggle('accepting_new_orders', v),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
                SettingsGroup(
                  title: 'Orders',
                  children: [
                    SettingsRow(
                      'Opening hours',
                      icon: Icons.schedule_rounded,
                      trailing: _windows.isEmpty && _ops == null
                          ? null
                          : _today,
                      onTap: ready ? _hours : null,
                    ),
                    if (_ops != null)
                      SettingsRow(
                        'Pickup',
                        icon: Icons.shopping_bag_outlined,
                        subtitle: 'Customers collect orders themselves',
                        trailingWidget: Switch(
                          value: _ops?['pickup_enabled'] == true,
                          activeThumbColor: Colors.white,
                          activeTrackColor: const Color(0xFF00A3A3),
                          onChanged:
                              _toggling ||
                                  !c.allowed(
                                    'PUT',
                                    '$branchSettingsBase/operations-settings',
                                  )
                              ? null
                              : (v) => _toggle('pickup_enabled', v),
                        ),
                      )
                    else
                      SettingsRow(
                        'Order settings',
                        icon: Icons.tune_rounded,
                        onTap: ready
                            ? () => _configuration('operations-settings')
                            : null,
                      ),
                  ],
                ),
                SettingsGroup(
                  title: 'Delivery',
                  children: [
                    SettingsRow(
                      'Delivery area',
                      icon: Icons.radar_rounded,
                      trailing: _radius == null ? 'Not set' : 'Within $_radius',
                      onTap: ready
                          ? () => _configuration('service-area')
                          : null,
                    ),
                    SettingsRow(
                      'Who delivers',
                      icon: Icons.delivery_dining_outlined,
                      onTap: ready
                          ? () => Navigator.push(
                              context,
                              setupRoute<void>(
                                DeliveryPolicyScreen(
                                  runtime: widget.runtime,
                                  branch: row,
                                ),
                              ),
                            )
                          : null,
                    ),
                  ],
                ),
                SettingsGroup(
                  title: 'Branch',
                  children: [
                    SettingsRow(
                      'Name & address',
                      icon: Icons.place_outlined,
                      onTap: ready && c.allowed('PATCH', c.detail)
                          ? _edit
                          : null,
                    ),
                    SettingsRow(
                      'What this branch sells',
                      icon: Icons.category_outlined,
                      onTap: ready ? _types : null,
                    ),
                  ],
                ),
                if ({'ACTIVE', 'PAUSED'}.contains(status))
                  SettingsGroup(
                    children: [
                      SettingsRow(
                        live ? 'Pause this branch' : 'Resume this branch',
                        icon: live
                            ? Icons.pause_circle_outline_rounded
                            : Icons.play_circle_outline_rounded,
                        subtitle: live
                            ? 'Hides it from customers until you resume. For a short break, turn off Taking orders.'
                            : 'Show this branch to customers again',
                        danger: live,
                        onTap:
                            ready &&
                                !c.busy &&
                                c.allowed(
                                  'POST',
                                  '$branchSettingsBase/${live ? 'pause' : 'resume'}',
                                )
                            ? _status
                            : null,
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class BranchConfigSheet extends StatefulWidget {
  const BranchConfigSheet({
    super.key,
    required this.runtime,
    required this.branch,
    required this.suffix,
  });
  final VendorRuntime runtime;
  final JsonObject branch;
  final String suffix;
  @override
  State<BranchConfigSheet> createState() => _BranchConfigSheetState();
}

class _BranchConfigSheetState extends State<BranchConfigSheet> {
  late final c = SettingsController(
    widget.runtime.backend,
    SettingsKind.branches,
  );
  final _form = GlobalKey<FormState>();
  final _lat = TextEditingController(),
      _lng = TextEditingController(),
      _radius = TextEditingController();
  JsonObject _record = {};
  bool _loading = true,
      _saving = false,
      _accepting = false,
      _pickup = false,
      _loaded = false;
  String? _error;
  bool get area => widget.suffix == 'service-area';
  String get path => '$branchSettingsBase/${widget.suffix}';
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
    _lat.dispose();
    _lng.dispose();
    _radius.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loaded = false;
      _error = null;
    });
    await c.load();
    try {
      JsonObject record = {};
      try {
        final response = await c.read(path, parameters: params);
        record = response.data == null ? {} : response.object;
      } on ApiException catch (e) {
        if (e.statusCode != 404) rethrow;
      }
      if (!mounted) return;
      setState(() {
        _record = record;
        _loaded = true;
        _accepting = record['accepting_new_orders'] == true;
        _pickup = record['pickup_enabled'] == true;
        _lat.text =
            (record['center_latitude'] ?? widget.branch['latitude'])
                ?.toString() ??
            '';
        _lng.text =
            (record['center_longitude'] ?? widget.branch['longitude'])
                ?.toString() ??
            '';
        _radius.text =
            record['radius_meters']?.toString() ??
            (widget.runtime.mode == VendorDataMode.mock ? '5000' : '');
      });
    } catch (e) {
      if (mounted) setState(() => _error = SettingsController.message(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (_saving ||
        !_loaded ||
        !c.allowed('PUT', path) ||
        !_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final body = area
        ? {
            'mode': 'RADIUS',
            'center_latitude': double.parse(_lat.text),
            'center_longitude': double.parse(_lng.text),
            'radius_meters': int.parse(_radius.text),
            'expected_version': _record['version'] ?? 0,
          }
        : {
            'schema_version': 1,
            'accepting_new_orders': _accepting,
            'pickup_enabled': _pickup,
            'expected_version': _record['version'] ?? 0,
          };
    final result = await c.mutate('PUT', path, body, parameters: params);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = result ? null : c.feedback ?? c.error;
    });
    if (result) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsHeading(
            area ? 'Delivery area' : 'Order settings',
            subtitle: widget.branch['display_name'].toString(),
          ),
          if (_loading) const PremiumSkeleton(rows: 2),
          if (_error != null) SettingsNote(_error!),
          if (_loaded) ...[
            if (area) ...[
              LocationPickField(
                latitude: _lat,
                longitude: _lng,
                label: 'Delivery area centre',
                enabled: !_saving,
              ),
              _AreaPreview(
                lat: _lat.text,
                lng: _lng.text,
                radius: _radius.text,
              ),
              _RadiusSlider(
                controller: _radius,
                enabled: !_saving,
                onChanged: () => setState(() {}),
              ),
            ] else ...[
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Take new orders'),
                subtitle: const Text('Turn off to stop new orders for a while'),
                value: _accepting,
                activeTrackColor: KarryamColors.teal.forInk(context),
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _accepting = v),
              ),
              Divider(color: Color(0xFFE1E9E4).forOutline(context)),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow pickup'),
                subtitle: const Text('Customers can collect orders themselves'),
                value: _pickup,
                activeTrackColor: KarryamColors.teal.forInk(context),
                onChanged: _saving ? null : (v) => setState(() => _pickup = v),
              ),
              const SizedBox(height: 24),
            ],
            SettingsAction(
              'Save settings',
              busy: _saving,
              onPressed: !_loading && _loaded && c.allowed('PUT', path)
                  ? _save
                  : null,
            ),
          ],
          if (_error != null && !_saving)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SettingsAction(
                'Reload settings',
                secondary: true,
                onPressed: _load,
              ),
            ),
        ],
      ),
    ),
  );
}

class BranchTypesScreen extends StatefulWidget {
  const BranchTypesScreen({
    super.key,
    required this.runtime,
    required this.branch,
  });
  final VendorRuntime runtime;
  final JsonObject branch;
  @override
  State<BranchTypesScreen> createState() => _BranchTypesScreenState();
}

class _BranchTypesScreenState extends State<BranchTypesScreen> {
  late final c = SettingsController(
    widget.runtime.backend,
    SettingsKind.branches,
  );
  List<JsonObject> _rows = [], _available = [];
  String? _error;
  bool _loading = false;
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
    setState(() {
      _loading = true;
      _error = null;
    });
    await c.load();
    try {
      final rows = SettingsController.objects(
            (await c.read(
              '$branchSettingsBase/capabilities',
              parameters: params,
            )).data,
          ),
          available = await c.all(
            '${SettingsController.business}/capabilities',
            c.scope,
          );
      if (mounted) {
        setState(() {
          _rows = rows;
          _available = available;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = SettingsController.message(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _link() async {
    final options = _available
        .where((a) => !_rows.any((r) => r['vendor_capability_id'] == a['id']))
        .toList();
    final selected = await settingsSheet<JsonObject>(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SettingsHeading('Add a business type'),
          for (final option in options)
            SettingsLink(
              dashboardLabel(option['capability_type']),
              Icons.widgets_outlined,
              subtitle: dashboardLabel(option['status']),
              onTap: () => Navigator.pop(context, option),
            ),
          if (options.isEmpty)
            const Text('All available business types are already linked.'),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    final saved = await c.mutate(
      'PUT',
      '$branchSettingsBase/capabilities/{capabilityId}',
      {'expected_version': 0},
      parameters: {...params, 'capabilityId': selected['id'] as String},
    );
    if (saved) await _load();
    if (mounted) {
      await settingsFeedback(
        context,
        title: saved ? 'Business type linked' : 'Type not linked',
        message: saved
            ? 'The branch link starts as Draft.'
            : c.feedback ?? c.error ?? 'Try again.',
        success: saved,
      );
    }
  }

  Future<void> _status(JsonObject row) async {
    final pause = row['status'] == 'ACTIVE',
        path =
            '$branchSettingsBase/capabilities/{capabilityId}/${pause ? 'pause' : 'resume'}';
    if (!await confirmSettings(
          context,
          pause ? 'Pause branch type' : 'Resume branch type',
          dashboardLabel(row['capability_type']),
          danger: pause,
        ) ||
        !mounted) {
      return;
    }
    final saved = await c.mutate(
      'POST',
      path,
      {'expected_version': row['version']},
      parameters: {
        ...params,
        'capabilityId': row['vendor_capability_id'] as String,
      },
    );
    if (saved) await _load();
    if (mounted) {
      await settingsFeedback(
        context,
        title: saved ? 'Branch type updated' : 'Change not accepted',
        message: saved
            ? 'The status is updated.'
            : c.feedback ?? c.error ?? 'Try again.',
        success: saved && !pause,
        warning: saved && pause,
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: settingsBar(context),
    bottomNavigationBar: AnimatedBuilder(
      animation: c,
      builder: (context, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          child: SettingsAction(
            'Add a business type',
            onPressed:
                !_loading &&
                    _error == null &&
                    c.allowed(
                      'PUT',
                      '$branchSettingsBase/capabilities/{capabilityId}',
                    )
                ? _link
                : null,
          ),
        ),
      ),
    ),
    body: AnimatedBuilder(
      animation: c,
      builder: (context, _) => RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(24),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SettingsHeading(widget.branch['display_name'].toString()),
            if (_loading) const PremiumSkeleton(rows: 2),
            if (_error != null) SettingsNote(_error!),
            for (final row in _rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: SettingsCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              dashboardLabel(row['capability_type']),
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          SettingsStatus(row['status']),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        row['effective'] == true
                            ? 'Effective'
                            : 'Not effective',
                        style: TextStyle(
                          color:
                              (row['effective'] == true
                                      ? KarryamColors.tealInk
                                      : const Color(0xFF986013))
                                  .forInk(context),
                        ),
                      ),
                      if (row['effective'] != true &&
                          row['effective_reason'] != null)
                        Text(dashboardLabel(row['effective_reason'])),
                      if ({'ACTIVE', 'PAUSED'}.contains(row['status'])) ...[
                        const SizedBox(height: 18),
                        SettingsAction(
                          row['status'] == 'ACTIVE' ? 'Pause' : 'Resume',
                          danger: row['status'] == 'ACTIVE',
                          secondary: row['status'] == 'PAUSED',
                          onPressed:
                              _error == null &&
                                  !_loading &&
                                  c.allowed(
                                    'POST',
                                    '$branchSettingsBase/capabilities/{capabilityId}/${row['status'] == 'ACTIVE' ? 'pause' : 'resume'}',
                                  )
                              ? () => _status(row)
                              : null,
                        ),
                      ],
                      if (row['status'] == 'DRAFT')
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Text(
                            'Activation is not available through public settings.',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (!_loading && _rows.isEmpty && _error == null)
              const Text('No business types are linked to this branch.'),
            if (_error != null)
              SettingsAction('Refresh', secondary: true, onPressed: _load),
          ],
        ),
      ),
    ),
  );
}

/// How far a branch delivers, in kilometres, on a slider. The value is kept
/// in metres for the server.
class _RadiusSlider extends StatelessWidget {
  const _RadiusSlider({
    required this.controller,
    required this.enabled,
    required this.onChanged,
  });
  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final metres = (int.tryParse(controller.text) ?? 5000).clamp(500, 50000);
    final km = metres / 1000;
    final label = km == km.roundToDouble()
        ? '${km.toStringAsFixed(0)} km'
        : '${km.toStringAsFixed(1)} km';
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'How far you deliver',
                  style: st.t(15, w: FontWeight.w500),
                ),
              ),
              Text(
                label,
                style: st.t(17, w: FontWeight.w700, c: st.teal),
              ),
            ],
          ),
          Slider(
            value: metres.toDouble(),
            min: 500,
            max: 50000,
            divisions: 99,
            activeColor: const Color(0xFF00A3A3),
            onChanged: enabled
                ? (v) {
                    controller.text = ((v / 500).round() * 500).toString();
                    onChanged();
                  }
                : null,
          ),
          Row(
            children: [
              Text('0.5 km', style: st.t(12, c: st.muted)),
              const Spacer(),
              Text('50 km', style: st.t(12, c: st.muted)),
            ],
          ),
        ],
      ),
    );
  }
}

/// The delivery area on a small map: the branch pin and a circle that
/// grows with the slider. The map zooms so the whole circle fits.
class _AreaPreview extends StatelessWidget {
  const _AreaPreview({
    required this.lat,
    required this.lng,
    required this.radius,
  });
  final String lat, lng, radius;
  @override
  Widget build(BuildContext context) {
    final la = double.tryParse(lat), lo = double.tryParse(lng);
    if (la == null || lo == null) return const SizedBox.shrink();
    final metres = (int.tryParse(radius) ?? 5000).clamp(500, 50000).toDouble();
    final centre = gm.LatLng(la, lo);
    // Fit the circle's width (with a margin) into about 340 points.
    final zoom =
        (math.log(
                  156543.03 *
                      math.cos(la * math.pi / 180) *
                      340 /
                      (metres * 2 * 1.35),
                ) /
                math.ln2)
            .clamp(3.0, 17.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          height: 190,
          child: gm.GoogleMap(
            key: ValueKey('$la,$lo,$metres'),
            initialCameraPosition: gm.CameraPosition(
              target: centre,
              zoom: zoom,
            ),
            liteModeEnabled: true,
            zoomControlsEnabled: false,
            myLocationButtonEnabled: false,
            mapToolbarEnabled: false,
            markers: {
              gm.Marker(
                markerId: const gm.MarkerId('branch'),
                position: centre,
              ),
            },
            circles: {
              gm.Circle(
                circleId: const gm.CircleId('area'),
                center: centre,
                radius: metres,
                strokeWidth: 2,
                strokeColor: const Color(0xFF00A3A3),
                fillColor: const Color(0x3300A3A3),
              ),
            },
          ),
        ),
      ),
    );
  }
}
