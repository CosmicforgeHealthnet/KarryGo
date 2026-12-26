import '../../../core/ui/premium_loading.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/settings_controller.dart';
import 'settings_design.dart';
import 'settings_verification_screen.dart';

/// "AO" for Ada Obi; one letter for a single name.
String staffInitials(String name) {
  final words = name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return '?';
  return words.take(2).map((w) => w[0].toUpperCase()).join();
}

/// A round initials badge for a person.
class StaffAvatar extends StatelessWidget {
  const StaffAvatar(this.name, {super.key, this.size = 38});
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: st.tint, shape: BoxShape.circle),
      child: Text(
        staffInitials(name),
        style: st.t(size * .36, w: FontWeight.w700, c: st.teal),
      ),
    );
  }
}

class StaffSettingsScreen extends StatefulWidget {
  const StaffSettingsScreen({
    super.key,
    required this.runtime,
    required this.record,
  });
  final VendorRuntime runtime;
  final JsonObject record;
  @override
  State<StaffSettingsScreen> createState() => _StaffSettingsScreenState();
}

class _StaffSettingsScreenState extends State<StaffSettingsScreen> {
  late final c = SettingsController(widget.runtime.backend, SettingsKind.staff);
  JsonObject? record;
  List<JsonObject> assignments = [], roles = [], branches = [];
  String? error;
  bool loading = false;
  bool get own => widget.record['id'] == widget.runtime.auth.session?.staffId;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(load());
    });
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    await c.load();
    try {
      final row = await c.readRecord(widget.record);
      final links = SettingsController.objects(
        (await c.read('${c.detail}/roles', parameters: c.params(row))).data,
        'assignments',
      );
      List<JsonObject> roleRows = [], branchRows = [];
      try {
        roleRows = SettingsController.objects(
          (await c.read('/api/v1/vendor/roles')).data,
          'roles',
        );
      } catch (_) {}
      try {
        branchRows = await c.all(
          '${SettingsController.business}/branches',
          c.scope,
        );
      } catch (_) {}
      if (mounted) {
        setState(() {
          record = row;
          assignments = links;
          roles = roleRows;
          branches = branchRows;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = SettingsController.message(e);
          record = null;
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String _role(Object? id) =>
      roles.where((r) => r['id'] == id).firstOrNull?['name']?.toString() ??
      'Role';

  String _where(Object? branchId) => branchId == null
      ? 'All branches'
      : branches
                .where((b) => b['id'] == branchId)
                .firstOrNull?['display_name']
                ?.toString() ??
            'One branch';

  String get _name {
    final r = record ?? widget.record;
    return [r['display_name'], r['full_name'], r['name']]
        .map((v) => v?.toString() ?? '')
        .firstWhere((v) => v.isNotEmpty, orElse: () => '');
  }

  String get _contact {
    final phone = '${record?['phone'] ?? ''}';
    final email = '${record?['email'] ?? ''}';
    return [
      if (phone.isNotEmpty)
        phone.startsWith('+234') ? '0${phone.substring(4)}' : phone,
      if (email.isNotEmpty) email,
    ].join(' · ');
  }

  Future<void> _done(bool ok, String title) async {
    if (ok) await load();
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: ok ? title : 'Not changed',
      message: ok ? '' : c.feedback ?? c.error ?? 'Try again.',
      success: ok,
    );
  }

  Future<void> _roleActions(JsonObject row) async {
    final remove = await settingsSheet<bool>(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsHeading(
            _role(row['role_id']),
            subtitle: _where(row['branch_id']),
          ),
          SettingsGroup(
            children: [
              SettingsRow(
                'Remove this role',
                danger: true,
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ],
      ),
    );
    if (remove != true || !mounted) return;
    final ok = await c.mutate(
      'DELETE',
      '/api/v1/vendor/assignments/{id}',
      null,
      parameters: {'id': row['id'] as String},
    );
    await _done(ok, 'Role removed');
  }

  Future<void> _access() async {
    final pause = record!['status'] == 'active';
    String reason = '';
    if (pause) {
      final input = TextEditingController();
      final form = GlobalKey<FormState>();
      final result = await settingsSheet<String>(
        context,
        Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsHeading(
                own ? 'Pause your access?' : 'Pause their access?',
                subtitle: own
                    ? 'You will be signed out on every phone until someone restores it.'
                    : '${_name.isEmpty ? 'They' : _name} will be signed out and can’t sign in until you restore it.',
              ),
              TextFormField(
                controller: input,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Reason',
                  helperText: 'Only your team’s admins see this.',
                ),
                validator: (v) =>
                    (v?.trim().isEmpty ?? true) ? 'Add a short reason.' : null,
              ),
            ],
          ),
        ),
        footer: SettingsAction(
          'Pause access',
          danger: true,
          onPressed: () {
            if (form.currentState!.validate()) {
              Navigator.pop(context, input.text.trim());
            }
          },
        ),
      );
      input.dispose();
      if (result == null || !mounted) return;
      reason = result;
    }
    final ok = await c.mutate(
      'PUT',
      '${c.detail}/${pause ? 'suspend' : 'reactivate'}',
      {'expected_version': record!['version'], if (pause) 'reason': reason},
      parameters: c.params(record),
    );
    if (ok && pause && own) {
      await widget.runtime.signOut();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    await _done(ok, pause ? 'Access paused' : 'Access restored');
  }

  /// Pick a role, then where they use it: one sheet, then done.
  Future<void> _give() async {
    try {
      final catalogue = SettingsController.objects(
        (await c.read('/api/v1/vendor/permissions')).data,
        'permissions',
      );
      if (!mounted) return;
      String? role;
      String branch = '';
      final choice = await settingsSheet<JsonObject>(
        context,
        StatefulBuilder(
          builder: (context, setLocal) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SettingsHeading('Give a role'),
              SettingsGroup(
                title: 'Role',
                children: [
                  for (final r in roles)
                    SettingsRow(
                      r['name'].toString(),
                      subtitle: r['description']?.toString(),
                      oneLine: true,
                      trailingWidget: _Tick(role == r['id']),
                      onTap: () => setLocal(() => role = r['id'] as String),
                    ),
                ],
              ),
              SettingsGroup(
                title: 'Where',
                children: [
                  for (final (id, name) in [
                    ('', 'All branches'),
                    for (final b in branches)
                      (b['id'] as String, b['display_name'].toString()),
                  ])
                    SettingsRow(
                      name,
                      trailingWidget: _Tick(branch == id),
                      onTap: () => setLocal(() => branch = id),
                    ),
                ],
              ),
            ],
          ),
        ),
        footer: Builder(
          builder: (context) => SettingsAction(
            'Give role',
            onPressed: () {
              if (role == null) return;
              Navigator.pop(context, {
                'role_id': role,
                'branch_id': branch.isEmpty ? null : branch,
              });
            },
          ),
        ),
      );
      if (choice == null || !mounted) return;
      final selected = (await c.read(
        '/api/v1/vendor/roles/{id}',
        parameters: {'id': choice['role_id'] as String},
      )).object;
      final codes = (selected['permission_codes'] as List? ?? [])
          .cast<String>();
      final sensitive = catalogue.any(
        (p) => p['is_high_risk'] == true && codes.contains(p['code']),
      );
      String? grant;
      if (sensitive) {
        // Sensitive roles need the security code once.
        if (!mounted) return;
        grant = await Navigator.push<String>(
          context,
          setupRoute<String>(
            SettingsVerificationScreen(runtime: widget.runtime),
          ),
        );
        if (grant == null || !mounted) return;
      }
      final ok = await c.mutate(
        'POST',
        '/api/v1/vendor/roles/{id}/assign',
        {'staff_id': record!['id'], ...choice, 'step_up_grant_id': ?grant},
        parameters: {'id': choice['role_id'] as String},
      );
      await _done(ok, 'Role given');
    } catch (e) {
      if (mounted) {
        await settingsFeedback(
          context,
          title: 'Could not give this role',
          message: SettingsController.message(e),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final active = record?['status'] == 'active';
    final name = own ? 'You' : (_name.isEmpty ? 'Staff member' : _name);
    final canGive =
        !loading &&
        !c.busy &&
        c.allowed('POST', '/api/v1/vendor/roles/{id}/assign');
    return Scaffold(
      backgroundColor: st.canvas,
      appBar: settingsBar(context),
      body: AnimatedBuilder(
        animation: c,
        builder: (context, _) => RefreshIndicator(
          onRefresh: load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (loading && record == null) const PremiumSkeleton(rows: 2),
              if (error != null) SettingsNote(error!),
              if (error != null || c.stale)
                SettingsAction(
                  'Try again',
                  secondary: true,
                  onPressed: loading || c.busy ? null : load,
                ),
              if (record != null) ...[
                Row(
                  children: [
                    StaffAvatar(_name.isEmpty ? name : _name, size: 56),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: st.t(24, w: FontWeight.w700)),
                          if (_contact.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(_contact, style: st.t(14, c: st.muted)),
                          ],
                        ],
                      ),
                    ),
                    if (!active) SettingsStatus(record!['status']),
                  ],
                ),
                const SizedBox(height: 24),
                if (record!['suspended_reason']?.toString().isNotEmpty == true)
                  SettingsNote(
                    'Access paused: ${record!['suspended_reason']}',
                    warning: true,
                  ),
                SettingsGroup(
                  title: 'Roles',
                  children: [
                    for (final row in assignments)
                      SettingsRow(
                        _role(row['role_id']),
                        subtitle: _where(row['branch_id']),
                        onTap:
                            !loading &&
                                c.allowed(
                                  'DELETE',
                                  '/api/v1/vendor/assignments/{id}',
                                )
                            ? () => _roleActions(row)
                            : null,
                      ),
                    SettingsRow(
                      assignments.isEmpty ? 'Give a role' : 'Give another role',
                      icon: Icons.add_rounded,
                      subtitle: assignments.isEmpty
                          ? 'They can’t do anything until they have one'
                          : null,
                      onTap: canGive ? _give : null,
                    ),
                  ],
                ),
                if (!own)
                  SettingsGroup(
                    children: [
                      SettingsRow(
                        active ? 'Pause access' : 'Restore access',
                        subtitle: active
                            ? 'Signs them out until you restore it'
                            : 'Let them sign in again',
                        danger: active,
                        onTap:
                            !loading &&
                                c.allowed(
                                  'PUT',
                                  '${c.detail}/${active ? 'suspend' : 'reactivate'}',
                                )
                            ? _access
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

/// A selection tick for option rows.
class _Tick extends StatelessWidget {
  const _Tick(this.on);
  final bool on;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: on ? const Color(0xFF00A3A3) : Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(
          color: on ? const Color(0xFF00A3A3) : st.line,
          width: 2,
        ),
      ),
      child: on
          ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
          : null,
    );
  }
}
