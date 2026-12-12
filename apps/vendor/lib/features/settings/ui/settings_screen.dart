import '../../access/ui/current_access_screen.dart';
import '../../media/ui/vendor_media_screen.dart';
import '../../pastry/ui/pastry_workspace_screen.dart';
import '../../cloud_kitchen/ui/cloud_kitchen_workspace_screen.dart';
import '../../crm/ui/crm_workspace_screen.dart';
import '../../operational_cost/ui/cost_workspace_screen.dart';
import '../../production/ui/production_operations_screen.dart';
import '../../production_batches/ui/production_batches_workspace_screen.dart';
import '../../recipes/ui/recipes_workspace_screen.dart';
import '../../production_master/ui/production_materials_screen.dart';
import '../../purchasing/ui/purchasing_workspace_screen.dart';
import '../../delivery/ui/rider_workspace_screen.dart';
import '../../promotions/ui/promotions_workspace_screen.dart';
import '../../delivery/ui/vendor_missions_screen.dart';
import '../../../core/theme/vendor_appearance.dart';
import '../../../core/ui/premium_loading.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../dashboard/ui/dashboard_empty_state.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../orders/ui/order_feedback_dialog.dart';
import '../state/settings_controller.dart';
import 'settings_design.dart';
import 'settings_editor.dart';
import 'branch_settings_screen.dart';
import 'team_settings_screen.dart';
import 'role_settings_screen.dart';

class SettingsHub extends StatelessWidget {
  const SettingsHub({
    super.key,
    required this.runtime,
    required this.business,
    required this.onSetup,
    required this.onBranches,
    required this.onSettings,
    required this.onSignOut,
    required this.onChanged,
    this.branchName,
    this.food = false,
  });
  final VendorRuntime runtime;
  final JsonObject business;
  final VoidCallback onSetup, onBranches, onSettings, onSignOut;
  final Future<void> Function() onChanged;
  final String? branchName;

  /// Food businesses also get the kitchen tools.
  final bool food;
  Future<void> _open(BuildContext context, SettingsKind kind) async {
    await Navigator.push(
      context,
      setupRoute<void>(SettingsCollectionScreen(runtime: runtime, kind: kind)),
    );
    await onChanged();
  }

  void _push(BuildContext context, Widget screen) =>
      Navigator.push(context, setupRoute<void>(screen));

  /// Opens the store's main brand; a business without one starts by
  /// creating it.
  Future<void> _storeProfile(BuildContext context) async {
    final brands = SettingsController(runtime.backend, SettingsKind.brands);
    await brands.load();
    brands.dispose();
    if (!context.mounted) return;
    if (brands.rows.isEmpty) {
      await _open(context, SettingsKind.brands);
      return;
    }
    await Navigator.push(
      context,
      setupRoute<void>(
        SettingsRecordScreen(
          runtime: runtime,
          kind: SettingsKind.brands,
          record: brands.rows.first,
        ),
      ),
    );
    await onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final name = business['trading_name']?.toString().isNotEmpty == true
        ? business['trading_name'].toString()
        : business['legal_name']?.toString() ?? 'Your business';
    final appearance = AppearanceScope.maybeOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.5,
                      ),
                    ),
                    if (branchName != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        branchName!,
                        style: TextStyle(
                          fontSize: 14,
                          color: settingsMuted(context),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (business['status'] != null)
                SettingsStatus(business['status']),
            ],
          ),
        ),
        SettingsGroup(
          title: 'Your business',
          children: [
            SettingsRow(
              'Store profile',
              subtitle: 'Your name, logo and cover photo customers see',
              onTap: () => _storeProfile(context),
            ),
            SettingsRow(
              'Branches & opening hours',
              subtitle: 'Your addresses and when each one takes orders',
              onTap: () => _open(context, SettingsKind.branches),
            ),
            SettingsRow(
              'Switch branch',
              subtitle: 'See orders and stock for another branch',
              onTap: onBranches,
            ),
            SettingsRow(
              'Verification & payouts',
              subtitle: 'Documents and the bank account you get paid into',
              onTap: onSetup,
            ),
          ],
        ),
        SettingsGroup(
          title: 'People',
          children: [
            SettingsRow(
              'Staff',
              subtitle: 'Invite your team and choose what each person can do',
              onTap: () => _open(context, SettingsKind.staff),
            ),
            SettingsRow(
              'Customers',
              subtitle: 'People who have ordered from you',
              onTap: () => _push(context, CrmHub(runtime: runtime)),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Selling',
          children: [
            SettingsRow(
              'Discounts & offers',
              subtitle: 'Price cuts and promo codes customers use at checkout',
              onTap: () =>
                  _push(context, PromotionsWorkspaceScreen(runtime: runtime)),
            ),
            if (food)
              SettingsRow(
                'Kitchen tools',
                subtitle: 'Recipes, ingredients and preparation costs',
                onTap: () =>
                    _push(context, _KitchenToolsScreen(runtime: runtime)),
              ),
          ],
        ),
        SettingsGroup(
          title: 'Your own delivery',
          children: [
            SettingsRow(
              'Deliveries by your team',
              subtitle: 'Orders your own riders take to customers',
              onTap: () =>
                  _push(context, VendorMissionsScreen(runtime: runtime)),
            ),
            SettingsRow(
              'My delivery jobs',
              subtitle: 'Deliveries assigned to you as a rider',
              onTap: () =>
                  _push(context, RiderWorkspaceScreen(runtime: runtime)),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Account',
          children: [
            SettingsRow(
              'What you sell',
              subtitle: 'Food, groceries or both',
              onTap: () => _open(context, SettingsKind.capabilities),
            ),
            SettingsRow(
              'Business details',
              subtitle: 'Legal name, support contact and currency',
              onTap: () => _open(context, SettingsKind.profile),
            ),
            SettingsRow(
              'Other brand names',
              subtitle: 'Only if you sell under more than one name',
              onTap: () => _open(context, SettingsKind.brands),
            ),
            SettingsRow(
              'Staff roles',
              subtitle: 'Ready-made sets of permissions for your team',
              onTap: () => _open(context, SettingsKind.roles),
            ),
            SettingsRow(
              'My access',
              subtitle: 'What you are allowed to do in this business',
              onTap: () =>
                  _push(context, CurrentAccessScreen(runtime: runtime)),
            ),
            if (appearance != null)
              SettingsRow(
                'Appearance',
                trailing: switch (appearance.mode.name) {
                  'dark' => 'Dark',
                  'light' => 'Light',
                  _ => 'System',
                },
                onTap: () => showAppearance(context),
              ),
          ],
        ),
        SettingsGroup(
          children: [SettingsRow('Sign out', danger: true, onTap: onSignOut)],
        ),
      ],
    );
  }
}

/// The food-production tools, each with what it is for. Kept off the main
/// menu: most restaurants never need them.
class _KitchenToolsScreen extends StatelessWidget {
  const _KitchenToolsScreen({required this.runtime});
  final VendorRuntime runtime;

  @override
  Widget build(BuildContext context) {
    void push(Widget screen) =>
        Navigator.push(context, setupRoute<void>(screen));
    return Scaffold(
      backgroundColor: KarryamColors.canvas.forSurface(context),
      appBar: AppBar(title: const Text('Kitchen tools')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 20, left: 4),
            child: Text(
              'For kitchens that cook from recipes, buy their own supplies or '
              'prepare food in bulk. You can run a menu without any of these.',
              style: TextStyle(
                fontSize: 14,
                height: 1.4,
                color: settingsMuted(context),
              ),
            ),
          ),
          SettingsGroup(
            title: 'Recipes & ingredients',
            children: [
              SettingsRow(
                'Recipes',
                subtitle: 'What goes into each dish and how much',
                onTap: () => push(RecipesWorkspaceScreen(runtime: runtime)),
              ),
              SettingsRow(
                'Ingredients & supplies',
                subtitle: 'The raw items your recipes use',
                onTap: () => push(ProductionMaterialsHub(runtime: runtime)),
              ),
              SettingsRow(
                'Buy supplies',
                subtitle: 'Order ingredients from your suppliers',
                onTap: () => push(PurchasingHub(runtime: runtime)),
              ),
              SettingsRow(
                'Preparation costs',
                subtitle: 'What each dish costs you to make',
                onTap: () => push(CostWorkspaceScreen(runtime: runtime)),
              ),
            ],
          ),
          SettingsGroup(
            title: 'Preparation',
            children: [
              SettingsRow(
                'Kitchen preparation',
                subtitle: 'Plan and track what the kitchen is making',
                onTap: () => push(ProductionOperationsScreen(runtime: runtime)),
              ),
              SettingsRow(
                'Bulk food preparation',
                subtitle: 'Cook large batches ahead of orders',
                onTap: () => push(ProductionBatchesScreen(runtime: runtime)),
              ),
            ],
          ),
          SettingsGroup(
            title: 'Specialist kitchens',
            children: [
              SettingsRow(
                'Pastry & bakery',
                subtitle: 'Cakes and baked goods made to order',
                onTap: () => push(PastryHub(runtime: runtime)),
              ),
              SettingsRow(
                'Cloud kitchen',
                subtitle: 'Several delivery brands from one kitchen',
                onTap: () => push(CloudKitchenHub(runtime: runtime)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class SettingsCollectionScreen extends StatefulWidget {
  const SettingsCollectionScreen({
    super.key,
    required this.runtime,
    required this.kind,
  });
  final VendorRuntime runtime;
  final SettingsKind kind;
  @override
  State<SettingsCollectionScreen> createState() =>
      _SettingsCollectionScreenState();
}

class _SettingsCollectionScreenState extends State<SettingsCollectionScreen> {
  late final c = SettingsController(widget.runtime.backend, widget.kind);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(c.load());
    });
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> _open(JsonObject row) async {
    final screen = switch (widget.kind) {
      SettingsKind.branches => BranchSettingsScreen(
        runtime: widget.runtime,
        record: row,
      ),
      SettingsKind.staff => StaffSettingsScreen(
        runtime: widget.runtime,
        record: row,
      ),
      SettingsKind.roles => RoleSettingsScreen(
        runtime: widget.runtime,
        record: row,
      ),
      _ => SettingsRecordScreen(
        runtime: widget.runtime,
        kind: widget.kind,
        record: row,
      ),
    };
    await Navigator.push(context, setupRoute<void>(screen));
    await c.load();
  }

  Future<void> _create() async {
    if (widget.kind == SettingsKind.roles) {
      await Navigator.push(
        context,
        setupRoute<bool>(RolePermissionEditor(runtime: widget.runtime)),
      );
      await c.load();
      return;
    }
    if (widget.kind == SettingsKind.capabilities) {
      await _capability();
      return;
    }
    try {
      final brands = widget.kind == SettingsKind.branches
          ? await c.all('${SettingsController.business}/brands', c.scope)
          : <JsonObject>[];
      final branches = widget.kind == SettingsKind.staff
          ? await c.all('${SettingsController.business}/branches', c.scope)
          : <JsonObject>[];
      final roles = widget.kind == SettingsKind.staff
          ? SettingsController.objects(
              (await c.read('/api/v1/vendor/roles')).data,
              'roles',
            )
          : <JsonObject>[];
      if (!mounted) return;
      final saved = await Navigator.push<bool>(
        context,
        setupRoute<bool>(
          SettingsEditor(
            runtime: widget.runtime,
            kind: widget.kind,
            brands: brands,
            branches: branches,
            roles: roles,
            onSave: (body) =>
                c.mutate('POST', c.collection, body, parameters: c.params()),
            onReload: () async {
              await c.load();
              return null;
            },
            canSave: () => c.allowed('POST', c.collection),
            errorMessage: () => c.feedback ?? c.error,
          ),
        ),
      );
      if (saved == true && mounted) {
        await showOrderFeedback(
          context,
          title: widget.kind == SettingsKind.staff
              ? 'Staff member added'
              : '${widget.kind == SettingsKind.branches ? 'Branch' : 'Brand'} created',
          message:
              c.feedback ??
              (widget.kind == SettingsKind.staff
                  ? 'They can sign in with the contact you entered.'
                  : widget.kind == SettingsKind.branches
                  ? 'Your branch starts as Draft.'
                  : 'Your brand details are saved.'),
          success: true,
        );
      }
    } catch (e) {
      if (mounted) {
        await showOrderFeedback(
          context,
          title: 'Could not open this form',
          message: SettingsController.message(e),
        );
      }
    }
  }

  Future<void> _capability() async {
    try {
      final catalogue = SettingsController.objects(
        (await c.read('/api/v1/vendor/capability-types')).data,
      );
      final existing = await c.all(c.collection, c.params());
      final options = catalogue
          .where((t) => !existing.any((e) => e['capability_type'] == t['type']))
          .toList();
      if (!mounted) return;
      if (options.isEmpty) {
        await showOrderFeedback(
          context,
          title: 'All business types are added',
          message: 'No additional type is available.',
          warning: true,
        );
        return;
      }
      final type = await settingsSheet<String>(
        context,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SettingsHeading('Add business type'),
            for (final value in options)
              SettingsLink(
                dashboardLabel(value['type']),
                Icons.widgets_outlined,
                subtitle: dashboardLabel(value['family']),
                onTap: () => Navigator.pop(context, value['type']),
              ),
          ],
        ),
      );
      if (type == null || !mounted) return;
      final saved = await c.mutate('POST', c.collection, {
        'capability_type': type,
      }, parameters: c.params());
      if (mounted) {
        await showOrderFeedback(
          context,
          title: saved ? 'Business type added' : 'Could not add this type',
          message: saved
              ? 'The new type starts as Draft.'
              : c.feedback ?? c.error ?? 'Try again.',
          success: saved,
        );
      }
    } catch (e) {
      if (mounted) {
        await showOrderFeedback(
          context,
          title: 'Business types could not load',
          message: SettingsController.message(e),
        );
      }
    }
  }

  /// The phone or email a staff member signs in with; never their raw ID.
  String _staffContact(JsonObject row) {
    final phone = row['phone']?.toString() ?? '';
    final email = row['email']?.toString() ?? '';
    if (phone.isNotEmpty) {
      final local = phone.startsWith('+234') ? '0${phone.substring(4)}' : phone;
      return email.isNotEmpty ? '$local · $email' : local;
    }
    if (email.isNotEmpty) return email;
    final created = DateTime.tryParse(row['created_at']?.toString() ?? '');
    return created == null
        ? 'Team member'
        : 'Added ${created.toLocal().day}/${created.toLocal().month}/${created.toLocal().year}';
  }

  String _name(JsonObject row) => switch (widget.kind) {
    SettingsKind.profile =>
      row['trading_name']?.toString().isNotEmpty == true
          ? row['trading_name'].toString()
          : row['legal_name'].toString(),
    SettingsKind.capabilities => dashboardLabel(row['capability_type']),
    SettingsKind.roles => row['name'].toString(),
    SettingsKind.staff =>
      row['id'] == widget.runtime.auth.session?.staffId
          ? 'You'
          : [row['display_name'], row['full_name'], row['name']]
                .map((v) => v?.toString() ?? '')
                .firstWhere(
                  (v) => v.isNotEmpty,
                  orElse: () => _staffContact(row),
                ),
    _ => row['display_name'].toString(),
  };
  String? _detail(JsonObject row) => switch (widget.kind) {
    SettingsKind.staff => _staffContact(row),
    SettingsKind.branches => () {
      final a = jsonObject(row['address'] ?? {});
      return [
        a['line1'],
        a['city'],
      ].map((v) => v?.toString() ?? '').where((v) => v.isNotEmpty).join(', ');
    }(),
    SettingsKind.brands => row['description']?.toString(),
    _ => null,
  };
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(c.title),
      backgroundColor: KarryamColors.canvas.forSurface(context),
    ),
    bottomNavigationBar: widget.kind == SettingsKind.profile
        ? null
        : AnimatedBuilder(
            animation: c,
            builder: (context, _) => SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
                child: SettingsAction(
                  widget.kind == SettingsKind.staff
                      ? 'Add a staff member'
                      : widget.kind == SettingsKind.capabilities
                      ? 'Add business type'
                      : widget.kind == SettingsKind.roles
                      ? 'Create a role'
                      : widget.kind == SettingsKind.brands
                      ? 'Add a brand'
                      : 'Add a branch',
                  onPressed: c.allowed('POST', c.collection) ? _create : null,
                ),
              ),
            ),
          ),
    body: AnimatedBuilder(
      animation: c,
      builder: (context, _) => RefreshIndicator(
        onRefresh: c.load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          children: [
            SettingsHeading(
              c.title,
              subtitle: switch (widget.kind) {
                SettingsKind.branches =>
                  'Each address you sell from. Tap one to set its hours and delivery area.',
                SettingsKind.staff =>
                  'People who can use this app for your business, and what each can do.',
                SettingsKind.roles =>
                  'Ready-made permission sets. Give one to a staff member instead of picking permissions one by one.',
                SettingsKind.brands =>
                  'Other names you trade under, each with its own menu and look.',
                SettingsKind.capabilities =>
                  'What your business sells. Each type unlocks its own catalogue.',
                SettingsKind.profile => null,
              },
            ),
            if (c.loading)
              c.rows.isEmpty
                  ? const PremiumSkeleton(rows: 2)
                  : const ContentRefresh(),
            if (c.error != null) SettingsNote(c.error!, warning: c.restricted),
            if (c.stale && !c.loading)
              SettingsAction('Try again', secondary: true, onPressed: c.load),
            if (!c.loading && c.error == null && c.rows.isEmpty)
              DashboardEmptyState(
                story: EmptyStory.setup,
                title: switch (widget.kind) {
                  SettingsKind.staff => 'Just you so far',
                  SettingsKind.brands => 'No other brands',
                  SettingsKind.branches => 'No branches yet',
                  SettingsKind.roles => 'No roles yet',
                  _ => 'Nothing here yet',
                },
                message: switch (widget.kind) {
                  SettingsKind.staff =>
                    'Add staff so they can take orders and manage stock with their own login.',
                  SettingsKind.brands =>
                    'You only need a brand if you sell under more than one name.',
                  _ => 'Use the button below to add the first one.',
                },
              ),
            if (c.rows.isNotEmpty)
              SettingsGroup(
                children: [
                  for (final row in c.rows)
                    SettingsRow(
                      _name(row),
                      subtitle: _detail(row),
                      trailing: widget.kind == SettingsKind.roles
                          ? (row['is_system'] == true ? 'Built-in' : 'Custom')
                          : (row['status'] ?? row['verification_state']) == null
                          ? null
                          : dashboardLabel(
                              row['status'] ?? row['verification_state'],
                            ),
                      onTap: c.loading ? null : () => _open(row),
                    ),
                ],
              ),
            if (c.hasMore)
              SettingsAction(
                'Load more',
                secondary: true,
                busy: c.loading,
                onPressed: () => c.load(more: true),
              ),
          ],
        ),
      ),
    ),
  );
}

class SettingsRecordScreen extends StatefulWidget {
  const SettingsRecordScreen({
    super.key,
    required this.runtime,
    required this.kind,
    required this.record,
  });
  final VendorRuntime runtime;
  final SettingsKind kind;
  final JsonObject record;
  @override
  State<SettingsRecordScreen> createState() => _SettingsRecordScreenState();
}

class _SettingsRecordScreenState extends State<SettingsRecordScreen> {
  late final c = SettingsController(widget.runtime.backend, widget.kind);
  JsonObject? _record;
  String? _error;
  bool _loading = false;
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
      final record = await c.readRecord(widget.record);
      if (mounted) setState(() => _record = record);
    } catch (e) {
      if (mounted) setState(() => _error = SettingsController.message(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit() async {
    final row = _record!;
    final saved = await Navigator.push<bool>(
      context,
      setupRoute<bool>(
        SettingsEditor(
          runtime: widget.runtime,
          kind: widget.kind,
          record: row,
          onSave: (body) =>
              c.mutate('PATCH', c.detail, body, parameters: c.params(row)),
          onReload: () async {
            await c.load();
            return c.readRecord(row);
          },
          canSave: () => c.allowed('PATCH', c.detail),
          errorMessage: () => c.feedback ?? c.error,
        ),
      ),
    );
    if (saved == true) {
      await _load();
      if (mounted) {
        await showOrderFeedback(
          context,
          title: 'Details saved',
          message: widget.kind == SettingsKind.profile
              ? 'Review any updated verification requirements in Business setup.'
              : 'Your brand details are updated.',
          success: true,
        );
      }
    }
  }

  Future<void> _media() async {
    if (_loading || _record == null) return;
    try {
      final fresh = await c.readRecord(_record!);
      if (!mounted) return;
      final result = await vendorMedia(
        context,
        runtime: widget.runtime,
        targetType: 'BRAND',
        targetRef: fresh['id'].toString(),
        entries: (fresh['media_refs'] as List? ?? []).map(jsonObject).toList(),
        save: (media) async {
          final latest = await c.readRecord(fresh);
          if (latest['version'] != fresh['version']) {
            throw const VendorContractException(
              'This brand changed. Reopen images before saving.',
            );
          }
          return MediaSave(
            c.api(c.detail),
            'PATCH',
            c.detail,
            c.params(latest),
            {
              'display_name': latest['display_name'],
              'description': latest['description'] ?? '',
              'media_refs': media,
              'expected_version': latest['version'],
            },
          );
        },
      );
      if (result != null && mounted) await _load();
    } catch (e) {
      if (mounted) {
        await showOrderFeedback(
          context,
          title: 'Images unavailable',
          message: SettingsController.message(e),
        );
      }
    }
  }

  Future<void> _status() async {
    final row = _record!,
        pause = row['status'] == 'ACTIVE',
        action = pause ? 'pause' : 'resume',
        path = '${c.detail}/$action';
    if (!await confirmSettings(
          context,
          pause
              ? 'Pause ${widget.kind == SettingsKind.profile ? 'business' : 'business type'}'
              : 'Resume ${widget.kind == SettingsKind.profile ? 'business' : 'business type'}',
          pause
              ? 'This changes availability. Existing records remain available.'
              : 'Resume this paused record?',
          danger: pause,
        ) ||
        !mounted) {
      return;
    }
    final saved = await c.mutate('POST', path, {
      'expected_version': row['version'],
    }, parameters: c.params(row));
    if (saved) await _load();
    if (mounted) {
      await showOrderFeedback(
        context,
        title: saved
            ? '${pause ? 'Paused' : 'Resumed'} successfully'
            : 'Change not accepted',
        message: saved
            ? 'The status has been updated.'
            : c.feedback ?? c.error ?? 'Try again.',
        success: saved,
        warning: pause && saved,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = _record;
    final status = row?['status'];
    final store = widget.kind == SettingsKind.brands;
    return Scaffold(
      backgroundColor: store ? KarryamColors.canvas.forSurface(context) : null,
      appBar: AppBar(
        title: Text(store ? 'Store profile' : c.title),
        backgroundColor: KarryamColors.canvas.forSurface(context),
      ),
      body: AnimatedBuilder(
        animation: c,
        builder: (context, _) => RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(24),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (_loading) const PremiumSkeleton(rows: 2),
              if (_error != null) SettingsNote(_error!),
              if (row != null && store) ...[
                _StoreHeader(runtime: widget.runtime, row: row),
                const SizedBox(height: 18),
                Text(
                  row['display_name'].toString(),
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.5,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  row['description']?.toString().trim().isNotEmpty == true
                      ? row['description'].toString()
                      : 'Add a line about your food so customers know what to expect.',
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: settingsMuted(context),
                  ),
                ),
                if (row['verification_state'] == 'VERIFIED') ...[
                  const SizedBox(height: 10),
                  const SettingsStatus('VERIFIED'),
                ],
                const SizedBox(height: 22),
                SettingsAction(
                  'Change photos',
                  secondary: true,
                  onPressed:
                      !_loading &&
                          _error == null &&
                          c.allowed('PATCH', c.detail)
                      ? _media
                      : null,
                ),
                const SizedBox(height: 12),
                SettingsAction(
                  'Edit name & description',
                  onPressed:
                      !_loading &&
                          _error == null &&
                          c.allowed('PATCH', c.detail)
                      ? _edit
                      : null,
                ),
              ],
              if (row != null && !store) ...[
                SettingsCard(
                  color: (settingsAccent(
                    widget.kind,
                  ).withValues(alpha: .07)).forInk(context),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (widget.kind == SettingsKind.brands &&
                              (row['media_refs'] as List? ?? []).isNotEmpty)
                            SizedBox(
                              width: 76,
                              height: 76,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(22),
                                child: MediaPreview(
                                  runtime: widget.runtime,
                                  targetType: 'BRAND',
                                  targetRef: row['id'].toString(),
                                  ref:
                                      ((row['media_refs'] as List)
                                                  .map(jsonObject)
                                                  .where(
                                                    (e) => e['kind'] == 'LOGO',
                                                  )
                                                  .firstOrNull ??
                                              jsonObject(
                                                (row['media_refs'] as List)
                                                    .first,
                                              ))['media_ref']
                                          .toString(),
                                ),
                              ),
                            )
                          else
                            SettingsEmblem(widget.kind, size: 76),
                          const Spacer(),
                          if (status != null ||
                              row['verification_state'] != null)
                            Flexible(
                              child: SettingsStatus(
                                status ?? row['verification_state'],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 22),
                      Text(
                        widget.kind == SettingsKind.profile
                            ? row['legal_name'].toString()
                            : widget.kind == SettingsKind.brands
                            ? row['display_name'].toString()
                            : dashboardLabel(row['capability_type']),
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                SettingsCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: widget.kind == SettingsKind.profile
                        ? [
                            SettingsFact('Trading name', row['trading_name']),
                            SettingsFact('Support email', row['support_email']),
                            SettingsFact('Support phone', row['support_phone']),
                            SettingsFact(
                              'Currency',
                              row['currency'] == 'NGN'
                                  ? 'Nigerian Naira (₦)'
                                  : row['currency'],
                            ),
                            SettingsFact(
                              'Timezone',
                              row['timezone'] == 'Africa/Lagos'
                                  ? 'Lagos time (WAT)'
                                  : row['timezone'],
                            ),
                          ]
                        : widget.kind == SettingsKind.brands
                        ? [
                            SettingsFact('Description', row['description']),
                            for (final media
                                in (row['media_refs'] as List? ?? []).map(
                                  jsonObject,
                                ))
                              SettingsFact(
                                dashboardLabel(media['kind']),
                                media['media_ref'],
                              ),
                          ]
                        : [
                            SettingsFact('Status', dashboardLabel(status)),
                            if (row['status_reason']?.toString().isNotEmpty ==
                                true)
                              SettingsFact('Reason', row['status_reason']),
                          ],
                  ),
                ),
                const SizedBox(height: 24),
                if (widget.kind == SettingsKind.brands) ...[
                  SettingsAction(
                    'Manage brand images',
                    secondary: true,
                    onPressed:
                        !_loading &&
                            _error == null &&
                            c.allowed('PATCH', c.detail)
                        ? _media
                        : null,
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.kind != SettingsKind.capabilities)
                  SettingsAction(
                    'Edit details',
                    onPressed:
                        !_loading &&
                            _error == null &&
                            c.allowed('PATCH', c.detail)
                        ? _edit
                        : null,
                  ),
                const SizedBox(height: 12),
                if ({'ACTIVE', 'PAUSED'}.contains(status))
                  SettingsAction(
                    status == 'ACTIVE' ? 'Pause' : 'Resume',
                    secondary: status == 'PAUSED',
                    danger: status == 'ACTIVE',
                    icon: status == 'ACTIVE'
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    busy: c.busy,
                    onPressed:
                        !_loading &&
                            _error == null &&
                            c.allowed(
                              'POST',
                              '${c.detail}/${status == 'ACTIVE' ? 'pause' : 'resume'}',
                            )
                        ? _status
                        : null,
                  ),
                if (widget.kind == SettingsKind.capabilities &&
                    status == 'DRAFT')
                  const SettingsNote(
                    'This business type is Draft. Public settings cannot activate it.',
                    warning: true,
                  ),
              ],
              if (_error != null)
                SettingsAction('Refresh', secondary: true, onPressed: _load),
            ],
          ),
        ),
      ),
    );
  }
}

/// The store's cover photo with its logo over the corner, as customers see
/// it. Empty slots say what to add.
class _StoreHeader extends StatelessWidget {
  const _StoreHeader({required this.runtime, required this.row});
  final VendorRuntime runtime;
  final JsonObject row;

  String? _ref(String kind) =>
      (row['media_refs'] as List? ?? [])
              .map(jsonObject)
              .where((e) => e['kind'] == kind)
              .firstOrNull?['media_ref']
          as String?;

  Widget _empty(BuildContext context, String label) => Container(
    color: const Color(0xFFE9EFED).forSurface(context),
    alignment: Alignment.center,
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 13, color: settingsMuted(context)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final cover = _ref('COVER') ?? _ref('GALLERY');
    final logo = _ref('LOGO');
    final id = row['id'].toString();
    return SizedBox(
      height: 220,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            bottom: 36,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: cover == null
                  ? _empty(
                      context,
                      'No cover photo yet.\nIt is the picture customers see first.',
                    )
                  : MediaPreview(
                      runtime: runtime,
                      targetType: 'BRAND',
                      targetRef: id,
                      ref: cover,
                    ),
            ),
          ),
          Positioned(
            left: 16,
            bottom: 0,
            child: Container(
              width: 76,
              height: 76,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: Colors.white.forSurface(context),
                borderRadius: BorderRadius.circular(22),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(19),
                child: logo == null
                    ? _empty(context, 'Logo')
                    : MediaPreview(
                        runtime: runtime,
                        targetType: 'BRAND',
                        targetRef: id,
                        ref: logo,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
