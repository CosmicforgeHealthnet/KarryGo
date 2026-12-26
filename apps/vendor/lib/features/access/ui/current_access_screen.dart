import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/settings_design.dart';
import '../../settings/ui/role_settings_screen.dart';

class CurrentAccessScreen extends StatefulWidget {
  const CurrentAccessScreen({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  State<CurrentAccessScreen> createState() => _CurrentAccessScreenState();
}

class _CurrentAccessScreenState extends State<CurrentAccessScreen> {
  List<JsonObject> grants = [];
  bool loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
    _names();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
      grants = [];
    });
    try {
      final response = await widget.runtime.backend.accessApi.request(
        'GET',
        '/api/v1/vendor/staff/me/access',
      );
      final rows = SettingsController.objects(response.data, 'grants');
      rows.sort(
        (a, b) => '${a['permission_code']}:${a['branch_id']}'.compareTo(
          '${b['permission_code']}:${b['branch_id']}',
        ),
      );
      if (mounted) setState(() => grants = rows);
    } catch (e) {
      if (mounted) setState(() => error = SettingsController.message(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Permission meanings and branch names, read alongside the grants.
  List<JsonObject> _catalogue = [];
  Map<String, String> _branches = {};

  Future<void> _names() async {
    final c = SettingsController(widget.runtime.backend, SettingsKind.roles);
    try {
      final catalogue = SettingsController.objects(
        (await c.read('/api/v1/vendor/permissions')).data,
        'permissions',
      );
      Map<String, String> branches = {};
      try {
        final rows = await c.all(
          '${SettingsController.business}/branches',
          c.scope,
        );
        branches = {
          for (final b in rows) '${b['id']}': '${b['display_name'] ?? ''}',
        };
      } catch (_) {}
      if (mounted) {
        setState(() {
          _catalogue = catalogue;
          _branches = branches;
        });
      }
    } catch (_) {
      // Grants still show, using their own wording.
    } finally {
      c.dispose();
    }
  }

  JsonObject _meaning(JsonObject grant) =>
      _catalogue
          .where((p) => p['code'] == grant['permission_code'])
          .firstOrNull ??
      {'code': grant['permission_code'], 'description': grant['description']};

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    // Group by where it applies: all branches first, then each branch.
    final byPlace = <String, List<JsonObject>>{};
    for (final g in grants) {
      final place = g['branch_id'] == null
          ? 'All branches'
          : _branches['${g['branch_id']}'] ?? 'One branch';
      byPlace.putIfAbsent(place, () => []).add(g);
    }
    final places = byPlace.keys.toList()
      ..sort(
        (a, b) => a == 'All branches'
            ? -1
            : b == 'All branches'
            ? 1
            : a.compareTo(b),
      );
    return Scaffold(
      backgroundColor: st.canvas,
      appBar: settingsBar(context),
      body: RefreshIndicator(
        onRefresh: () async {
          await load();
          await _names();
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            const SettingsHeading(
              'My access',
              subtitle: 'What you can do in this business.',
            ),
            if (loading)
              const PremiumSkeleton(rows: 3)
            else if (error != null) ...[
              SettingsNote(error!),
              SettingsAction('Try again', secondary: true, onPressed: load),
            ] else if (grants.isEmpty)
              SettingsCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('No access yet', style: st.t(16, w: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(
                      'Ask the owner of this business to give you a role.',
                      style: st.t(14, c: st.muted),
                    ),
                  ],
                ),
              )
            else
              for (final place in places)
                SettingsGroup(
                  title: place,
                  children: [
                    for (final g in byPlace[place]!)
                      SettingsRow(
                        permissionLabel(_meaning(g)),
                        trailingWidget: g['is_high_risk'] == true
                            ? const SensitiveTag()
                            : null,
                      ),
                  ],
                ),
          ],
        ),
      ),
    );
  }
}
