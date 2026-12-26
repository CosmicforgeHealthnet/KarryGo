import '../../../core/ui/premium_loading.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/settings_controller.dart';
import 'settings_design.dart';
import 'settings_verification_screen.dart';

class RoleSettingsScreen extends StatefulWidget {
  const RoleSettingsScreen({
    super.key,
    required this.runtime,
    required this.record,
  });
  final VendorRuntime runtime;
  final JsonObject record;
  @override
  State<RoleSettingsScreen> createState() => _RoleSettingsScreenState();
}

class _RoleSettingsScreenState extends State<RoleSettingsScreen> {
  late final c = SettingsController(widget.runtime.backend, SettingsKind.roles);
  JsonObject? row;
  String? error;
  bool loading = false;

  /// What each permission means, by code.
  List<JsonObject> catalogue = [];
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
      final next = await c.readRecord(widget.record);
      List<JsonObject> meanings = [];
      try {
        meanings = SettingsController.objects(
          (await c.read('/api/v1/vendor/permissions')).data,
          'permissions',
        );
      } catch (_) {}
      if (mounted) {
        setState(() {
          row = next;
          catalogue = meanings;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = SettingsController.message(e);
          row = null;
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> edit() async {
    await Navigator.push(
      context,
      setupRoute<bool>(
        RolePermissionEditor(runtime: widget.runtime, record: row),
      ),
    );
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final codes = (row?['permission_codes'] as List? ?? []).cast<String>();
    final groups = permissionGroups(
      catalogue.where((p) => codes.contains(p['code'])).toList(),
    );
    final unknown = codes
        .where((code) => !catalogue.any((p) => p['code'] == code))
        .toList();
    final builtIn = row?['is_system'] == true;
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
              if (loading && row == null) const PremiumSkeleton(rows: 2),
              if (error != null) ...[
                SettingsNote(error!),
                SettingsAction('Try again', secondary: true, onPressed: load),
              ],
              if (row != null) ...[
                SettingsHeading(
                  row!['name'].toString(),
                  subtitle: [
                    builtIn ? 'Built-in role' : 'Custom role',
                    if (row!['description']?.toString().isNotEmpty == true)
                      row!['description'].toString(),
                  ].join(' · '),
                ),
                if (codes.isEmpty)
                  SettingsCard(
                    child: Text(
                      'This role can’t do anything yet.',
                      style: st.t(14, c: st.muted),
                    ),
                  ),
                for (final group in groups.entries)
                  SettingsGroup(
                    title: group.key,
                    children: [
                      for (final p in group.value)
                        SettingsRow(
                          permissionLabel(p),
                          trailingWidget: p['is_high_risk'] == true
                              ? const SensitiveTag()
                              : null,
                        ),
                    ],
                  ),
                if (unknown.isNotEmpty)
                  SettingsGroup(
                    title: 'Other',
                    children: [
                      for (final code in unknown)
                        SettingsRow(permissionLabel({'code': code})),
                    ],
                  ),
                if (builtIn)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      'Built-in roles can’t be changed. Create a custom role to choose exactly what someone can do.',
                      style: st.t(13, c: st.muted).copyWith(height: 1.45),
                    ),
                  )
                else
                  SettingsAction(
                    'Edit permissions',
                    onPressed:
                        !loading && c.allowed('PUT', '${c.detail}/permissions')
                        ? edit
                        : null,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Orders", "Menu & products": a permission area in plain words.
String permissionArea(Object? category) {
  final raw = '${category ?? ''}'
      .replaceAll('_', ' ')
      .replaceAll('.', ' ')
      .trim();
  if (raw.isEmpty) return 'Other';
  return raw[0].toUpperCase() + raw.substring(1).toLowerCase();
}

/// What a permission lets someone do, in words; the code only as a fallback.
String permissionLabel(JsonObject p) {
  final description = p['description']?.toString().trim() ?? '';
  if (description.isNotEmpty) return description;
  final parts = '${p['code'] ?? ''}'.split('.');
  final words = parts
      .skip(parts.length > 1 ? 1 : 0)
      .join(' ')
      .replaceAll('_', ' ');
  return words.isEmpty
      ? 'Permission'
      : words[0].toUpperCase() + words.substring(1);
}

/// Permissions grouped by area, areas in a stable order.
Map<String, List<JsonObject>> permissionGroups(List<JsonObject> rows) {
  final out = <String, List<JsonObject>>{};
  for (final p in rows) {
    out.putIfAbsent(permissionArea(p['category']), () => []).add(p);
  }
  return Map.fromEntries(
    out.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
}

/// A small word for permissions that need extra care.
class SensitiveTag extends StatelessWidget {
  const SensitiveTag({super.key});
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: st.amberTint,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        'Sensitive',
        style: st.t(11, w: FontWeight.w600, c: st.amber),
      ),
    );
  }
}

class RolePermissionEditor extends StatefulWidget {
  const RolePermissionEditor({super.key, required this.runtime, this.record});
  final VendorRuntime runtime;
  final JsonObject? record;
  @override
  State<RolePermissionEditor> createState() => _RolePermissionEditorState();
}

class _RolePermissionEditorState extends State<RolePermissionEditor> {
  late final c = SettingsController(widget.runtime.backend, SettingsKind.roles);
  final form = GlobalKey<FormState>();
  final code = TextEditingController(),
      name = TextEditingController(),
      description = TextEditingController();
  final selected = <String>{};
  List<JsonObject> permissions = [];
  JsonObject? record;
  String search = '', error = '';
  bool loading = false, saving = false, dirty = false, saved = false;
  bool get editing => widget.record != null;
  String get path => editing ? '${c.detail}/permissions' : c.collection;
  @override
  void initState() {
    super.initState();
    if (!editing && widget.runtime.mode == VendorDataMode.mock) {
      name.text = 'Branch support';
      description.text = 'Support branch operations.';
      selected.add('vendor.orders.read');
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(load());
    });
  }

  @override
  void dispose() {
    code.dispose();
    name.dispose();
    description.dispose();
    c.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (dirty &&
            !await confirmSettings(
              context,
              'Reload permissions',
              'This replaces unsaved changes.',
            ) ||
        !mounted) {
      return;
    }
    setState(() {
      loading = true;
      error = '';
    });
    await c.load();
    try {
      final catalogue = SettingsController.objects(
        (await c.read('/api/v1/vendor/permissions')).data,
        'permissions',
      );
      final next = editing ? await c.readRecord(widget.record!) : null;
      if (!mounted) return;
      setState(() {
        permissions = catalogue;
        record = next;
        if (next != null) {
          code.text = next['code'].toString();
          name.text = next['name'].toString();
          description.text = next['description']?.toString() ?? '';
          selected
            ..clear()
            ..addAll((next['permission_codes'] as List? ?? []).cast<String>());
        }
        dirty = false;
      });
    } catch (e) {
      if (mounted) setState(() => error = SettingsController.message(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> save() async {
    if (!(form.currentState?.validate() ?? false)) return;
    final risky = permissions.any(
      (p) => p['is_high_risk'] == true && selected.contains(p['code']),
    );
    String? grant;
    if (risky) {
      grant = await Navigator.push<String>(
        context,
        setupRoute<String>(SettingsVerificationScreen(runtime: widget.runtime)),
      );
      if (grant == null || !mounted) return;
    }
    setState(() {
      saving = true;
      error = '';
    });
    final body = <String, dynamic>{
      'permission_codes': selected.toList()..sort(),
      if (editing) 'expected_version': record!['version'],
      if (!editing) ...{
        'code': name.text
            .trim()
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
            .replaceAll(RegExp(r'^_+|_+$'), ''),
        'name': name.text.trim(),
        'description': description.text.trim(),
      },
      'step_up_grant_id': ?grant,
    };
    final ok = await c.mutate(
      editing ? 'PUT' : 'POST',
      path,
      body,
      parameters: editing ? c.params(record) : {},
    );
    if (!mounted) return;
    setState(() {
      saving = false;
      error = ok ? '' : c.feedback ?? c.error ?? 'Change not accepted.';
      saved = ok;
    });
    if (ok) {
      await settingsFeedback(
        context,
        title: editing ? 'Permissions saved' : 'Role created',
        message: '',
        success: true,
      );
      if (mounted) Navigator.pop(context, true);
    }
  }

  Widget field(
    TextEditingController controller,
    String label, {
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: TextFormField(
      controller: controller,
      enabled: !editing && !saving,
      maxLines: lines,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) => setState(() {
        dirty = true;
        if (!c.stale) {
          error = '';
        }
      }),
      validator: (v) => label != 'Description' && (v?.trim().isEmpty ?? true)
          ? 'Enter ${label.toLowerCase()}.'
          : null,
    ),
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: saved || !dirty && !saving,
    onPopInvokedWithResult: (didPop, result) async {
      if (!didPop &&
          !saving &&
          await confirmSettings(
            context,
            'Discard changes',
            'Your changes have not been saved.',
          ) &&
          context.mounted) {
        setState(() => dirty = false);
        Navigator.pop(context);
      }
    },
    child: Scaffold(
      backgroundColor: SettingsStyle(context).canvas,
      appBar: settingsBar(context),
      bottomNavigationBar: AnimatedBuilder(
        animation: c,
        builder: (context, _) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
            child: SettingsAction(
              editing
                  ? 'Save · ${selected.length} selected'
                  : 'Create role · ${selected.length} selected',
              busy: saving,
              onPressed:
                  !loading &&
                      error.isEmpty &&
                      (!editing || dirty) &&
                      record?['is_system'] != true &&
                      c.allowed(editing ? 'PUT' : 'POST', path)
                  ? save
                  : null,
            ),
          ),
        ),
      ),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            SettingsHeading(
              editing ? name.text : 'New role',
              subtitle: editing
                  ? 'Choose what this role can do.'
                  : 'Name it, then choose what it can do.',
            ),
            if (loading) const PremiumSkeleton(rows: 3),
            if (error.isNotEmpty) ...[
              SettingsNote(error, warning: c.stale),
              SettingsAction(
                'Try again',
                secondary: true,
                onPressed: loading || saving ? null : load,
              ),
              const SizedBox(height: 16),
            ],
            if (!editing) ...[
              field(name, 'Name'),
              field(description, 'What it’s for (optional)', lines: 2),
            ],
            TextField(
              decoration: const InputDecoration(
                hintText: 'Search permissions',
                prefixIcon: Icon(Icons.search_rounded),
              ),
              onChanged: (v) => setState(() => search = v.trim().toLowerCase()),
            ),
            const SizedBox(height: 20),
            for (final group in permissionGroups(
              permissions
                  .where(
                    (p) => '${permissionLabel(p)} ${p['code']}'
                        .toLowerCase()
                        .contains(search),
                  )
                  .toList(),
            ).entries)
              _PermissionGroup(
                title: group.key,
                rows: group.value,
                selected: selected,
                enabled: !loading && !saving && record?['is_system'] != true,
                onChanged: (codes, on) => setState(() {
                  dirty = true;
                  if (!c.stale) error = '';
                  on ? selected.addAll(codes) : selected.removeAll(codes);
                }),
              ),
          ],
        ),
      ),
    ),
  );
}

/// One area of permissions: a tick per permission and "Select all".
class _PermissionGroup extends StatelessWidget {
  const _PermissionGroup({
    required this.title,
    required this.rows,
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });
  final String title;
  final List<JsonObject> rows;
  final Set<String> selected;
  final bool enabled;
  final void Function(List<String> codes, bool on) onChanged;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final codes = [for (final p in rows) p['code'] as String];
    final all = codes.every(selected.contains);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(title, style: st.t(17, w: FontWeight.w700)),
                ),
                TextButton(
                  onPressed: enabled ? () => onChanged(codes, !all) : null,
                  style: TextButton.styleFrom(foregroundColor: st.teal),
                  child: Text(all ? 'Clear all' : 'Select all'),
                ),
              ],
            ),
          ),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: st.box(),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 16,
                        color: st.line.withValues(alpha: .7),
                      ),
                    SettingsRow(
                      permissionLabel(rows[i]),
                      trailingWidget: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (rows[i]['is_high_risk'] == true) ...[
                            const SensitiveTag(),
                            const SizedBox(width: 10),
                          ],
                          Checkbox(
                            value: selected.contains(rows[i]['code']),
                            activeColor: const Color(0xFF00A3A3),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                            onChanged: enabled
                                ? (v) => onChanged([codes[i]], v == true)
                                : null,
                          ),
                        ],
                      ),
                      onTap: enabled
                          ? () => onChanged([
                              codes[i],
                            ], !selected.contains(codes[i]))
                          : null,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
