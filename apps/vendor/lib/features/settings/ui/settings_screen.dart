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
import 'dart:typed_data';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../dashboard/ui/dashboard_empty_state.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/settings_controller.dart';
import 'business_switcher.dart';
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
    this.logo,
    this.brandId,
    this.onReviews,
  });
  final VendorRuntime runtime;

  /// Opens the branch's reviews; null before a branch is chosen.
  final VoidCallback? onReviews;
  final JsonObject business;
  final VoidCallback onSetup, onBranches, onSettings, onSignOut;
  final Future<void> Function() onChanged;
  final String? branchName;

  /// The store's logo, already on the phone.
  final Uint8List? logo;

  /// The brand of the branch being worked in.
  final String? brandId;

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
  /// creating it, and one with several sees them all.
  Future<void> _storeProfile(BuildContext context) async {
    final brands = SettingsController(runtime.backend, SettingsKind.brands);
    await brands.load();
    brands.dispose();
    if (!context.mounted) return;
    final current =
        brands.rows.where((b) => b['id'] == brandId).firstOrNull ??
        (brands.rows.length == 1 ? brands.rows.first : null);
    if (current == null) {
      await _open(context, SettingsKind.brands);
      return;
    }
    await Navigator.push(
      context,
      setupRoute<void>(
        SettingsRecordScreen(
          runtime: runtime,
          kind: SettingsKind.brands,
          record: current,
        ),
      ),
    );
    await onChanged();
  }

  Future<void> _leave(BuildContext context) => leaveBusiness(context, runtime);

  Future<void> _deleteAccount(BuildContext context) =>
      requestAccountDeletion(context, runtime);

  @override
  Widget build(BuildContext context) {
    final name = business['trading_name']?.toString().isNotEmpty == true
        ? business['trading_name'].toString()
        : business['legal_name']?.toString() ?? 'Your business';
    final appearance = AppearanceScope.maybeOf(context);
    final a = _A(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('More', style: a.t(28, w: FontWeight.w700)),
        const SizedBox(height: 20),
        _header(context, a, name),
        if (runtime.businesses.length > 1)
          _AccountGroup(
            rows: [
              _AccountRow(
                Icons.swap_horiz_rounded,
                'Switch business',
                subtitle:
                    'You work with ${runtime.businesses.length} businesses',
                onTap: () => showBusinessSwitcher(context, runtime),
              ),
            ],
          ),
        _AccountGroup(
          title: 'Business',
          rows: [
            if (runtime.can('vendor.brands.read'))
              _AccountRow(
                Icons.storefront_outlined,
                'Store profile',
                onTap: () => _storeProfile(context),
              ),
            if (runtime.can('vendor.branches.read'))
              _AccountRow(
                Icons.schedule_rounded,
                'Branches & opening hours',
                onTap: () => _open(context, SettingsKind.branches),
              ),
            if (runtime.can('vendor.business.read'))
              _AccountRow(
                Icons.badge_outlined,
                'Business details',
                onTap: () => _open(context, SettingsKind.profile),
              ),
            if (runtime.can('vendor.capabilities.read'))
              _AccountRow(
                Icons.category_outlined,
                'What you sell',
                trailing: food ? 'Food' : 'Shop',
                onTap: () => _open(context, SettingsKind.capabilities),
              ),
            if (runtime.can('vendor.onboarding.read'))
              _AccountRow(
                Icons.verified_outlined,
                'Verification',
                onTap: onSetup,
              ),
          ],
        ),
        _AccountGroup(
          title: 'Team',
          rows: [
            if (runtime.can('vendor.staff.read'))
              _AccountRow(
                Icons.group_outlined,
                'Staff',
                onTap: () => _open(context, SettingsKind.staff),
              ),
            if (runtime.can('vendor.roles.read'))
              _AccountRow(
                Icons.admin_panel_settings_outlined,
                'Roles & permissions',
                onTap: () => _open(context, SettingsKind.roles),
              ),
            _AccountRow(
              Icons.key_outlined,
              'My access',
              onTap: () =>
                  _push(context, CurrentAccessScreen(runtime: runtime)),
            ),
          ],
        ),
        _AccountGroup(
          title: 'Grow',
          rows: [
            if (runtime.can('vendor.crm.read'))
              _AccountRow(
                Icons.people_alt_outlined,
                'Customers',
                onTap: () => _push(context, CrmHub(runtime: runtime)),
              ),
            if (onReviews != null && runtime.can('vendor.orders.read'))
              _AccountRow(
                Icons.star_outline_rounded,
                'Reviews',
                subtitle: 'What customers say about you',
                onTap: onReviews!,
              ),
            if (runtime.can('vendor.promotions.read'))
              _AccountRow(
                Icons.local_offer_outlined,
                'Discounts & offers',
                onTap: () =>
                    _push(context, PromotionsWorkspaceScreen(runtime: runtime)),
              ),
            if (food &&
                runtime.canAny(const [
                  'vendor.recipes.read',
                  'vendor.ingredients.read',
                  'vendor.production.read',
                  'vendor.pastry.read',
                ]))
              _AccountRow(
                Icons.soup_kitchen_outlined,
                'Kitchen tools',
                subtitle: 'Recipes, ingredients and costs',
                onTap: () =>
                    _push(context, KitchenToolsScreen(runtime: runtime)),
              ),
          ],
        ),
        _AccountGroup(
          title: 'Supplies',
          rows: [
            if (runtime.can('vendor.purchasing.read'))
              _AccountRow(
                Icons.shopping_cart_outlined,
                'Buy supplies',
                subtitle: 'Orders to your suppliers and deliveries in',
                onTap: () => _push(context, PurchasingHub(runtime: runtime)),
              ),
          ],
        ),
        _AccountGroup(
          title: 'Own delivery',
          rows: [
            if (runtime.can('vendor.fulfilment.mission.manage'))
              _AccountRow(
                Icons.delivery_dining_outlined,
                'Your riders’ deliveries',
                subtitle: 'Only if your own team delivers',
                onTap: () =>
                    _push(context, VendorMissionsScreen(runtime: runtime)),
              ),
            if (runtime.can('vendor.delivery.execute_assigned'))
              _AccountRow(
                Icons.route_outlined,
                'My delivery jobs',
                subtitle: 'When you deliver orders yourself',
                onTap: () =>
                    _push(context, RiderWorkspaceScreen(runtime: runtime)),
              ),
          ],
        ),
        _AccountGroup(
          title: 'App',
          rows: [
            _AccountRow(
              Icons.badge_outlined,
              'Your name',
              trailing: runtime.myName ?? 'Add',
              onTap: () async {
                if (await editMyName(context, runtime)) await onChanged();
              },
            ),
            if (appearance != null)
              _AccountRow(
                Icons.contrast_rounded,
                'Appearance',
                trailing: switch (appearance.mode.name) {
                  'dark' => 'Dark',
                  'light' => 'Light',
                  _ => 'System',
                },
                onTap: () => showAppearance(context),
              ),
            if (VendorLinks.support.isNotEmpty)
              _AccountRow(
                Icons.support_agent_rounded,
                'Help & support',
                onTap: () => VendorLinks.open(VendorLinks.support),
              ),
            if (VendorLinks.terms.isNotEmpty)
              _AccountRow(
                Icons.description_outlined,
                'Terms of service',
                onTap: () => VendorLinks.open(VendorLinks.terms),
              ),
            if (VendorLinks.privacy.isNotEmpty)
              _AccountRow(
                Icons.privacy_tip_outlined,
                'Privacy policy',
                onTap: () => VendorLinks.open(VendorLinks.privacy),
              ),
          ],
        ),
        if (runtime.permissions != null &&
            !runtime.can('vendor.owner.transfer'))
          _AccountGroup(
            rows: [
              _AccountRow(
                Icons.exit_to_app_rounded,
                'Leave this business',
                subtitle: 'Stop working at $name',
                onTap: () => _leave(context),
              ),
            ],
          ),
        _AccountGroup(
          rows: [
            _AccountRow(
              Icons.logout_rounded,
              'Sign out',
              danger: true,
              chevron: false,
              onTap: onSignOut,
            ),
          ],
        ),
        SettingsAction(
          'Delete account',
          danger: true,
          onPressed: () => _deleteAccount(context),
        ),
        const SizedBox(height: 20),
        const _Version(),
      ],
    );
  }

  Widget _header(BuildContext context, _A a, String name) {
    final initials = name
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();
    final status = business['status']?.toString();
    final active = status == null || status.toUpperCase() == 'ACTIVE';
    return Container(
      margin: const EdgeInsets.only(bottom: 26),
      clipBehavior: Clip.antiAlias,
      decoration: a.box(),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: a.tint,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  alignment: Alignment.center,
                  child: logo != null
                      ? Image.memory(
                          logo!,
                          fit: BoxFit.cover,
                          width: 52,
                          height: 52,
                        )
                      : Text(
                          initials.isEmpty ? 'K' : initials,
                          style: a.t(18, w: FontWeight.w700, c: a.teal),
                        ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: a.t(17, w: FontWeight.w700),
                            ),
                          ),
                          if (active) ...[
                            const SizedBox(width: 6),
                            Tooltip(
                              message: 'Verified by Karryam',
                              child: Icon(
                                Icons.verified_rounded,
                                size: 19,
                                color: a.teal,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (active)
                        Text(
                          food ? 'Restaurant' : 'Shop',
                          style: a.t(13, c: a.muted),
                        )
                      else
                        // Only a state that needs action gets a label.
                        GestureDetector(
                          onTap: onSetup,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFFB7791F,
                              ).withValues(alpha: .12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              switch (status.toUpperCase()) {
                                'SUSPENDED' => 'Suspended · Get help ›',
                                'PAUSED' => 'Paused ›',
                                _ => 'Verification pending ›',
                              },
                              style: a.t(
                                12,
                                w: FontWeight.w600,
                                c: const Color(0xFF9A6312),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (branchName != null) ...[
            Divider(height: 1, color: a.line),
            InkWell(
              onTap: onBranches,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
                child: Row(
                  children: [
                    Text('Branch', style: a.t(14, c: a.muted)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        branchName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: a.t(14, w: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.unfold_more_rounded, size: 20, color: a.muted),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Account styles: the Home and Earnings scale.
/// Leaves this business (staff only, never the owner), then signs out.
/// Lets the signed-in person set or correct their own name. True when saved.
Future<bool> editMyName(BuildContext context, VendorRuntime runtime) async {
  final typed = await settingsSheet<String>(
    context,
    _NameSheet(initial: runtime.myName ?? ''),
  );
  final text = (typed ?? '').trim();
  if (text.isEmpty || !context.mounted) return false;
  try {
    final r = await runtime.backend.accessApi.request(
      'PUT',
      '/api/v1/vendor/staff/me/profile',
      body: VendorPayload({'display_name': text}),
    );
    final saved = '${jsonObject(r.data)['display_name'] ?? text}';
    runtime.myName = saved;
    return true;
  } catch (e) {
    if (context.mounted) {
      await settingsFeedback(
        context,
        title: 'Couldn’t save your name',
        message: SettingsController.message(e),
      );
    }
    return false;
  }
}

/// The name field owns its text box, so the box lives until the sheet has
/// finished closing.
class _NameSheet extends StatefulWidget {
  const _NameSheet({required this.initial});
  final String initial;
  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SettingsHeading(
        'Your name',
        subtitle:
            'Your team sees this name, and customers see your first name when you deliver.',
      ),
      TextField(
        controller: _name,
        autofocus: true,
        maxLength: 80,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Full name'),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 16),
      SettingsAction(
        'Save',
        onPressed: _name.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _name.text.trim()),
      ),
    ],
  );
}

Future<void> leaveBusiness(BuildContext context, VendorRuntime runtime) async {
  final sure = await confirmSettings(
    context,
    'Leave this business?',
    'You’ll lose access to it straight away. They can invite you again later.',
    danger: true,
  );
  if (!sure || !context.mounted) return;
  try {
    await runtime.backend.accessApi.request(
      'POST',
      '/api/v1/vendor/staff/me/leave',
    );
    await runtime.signOut();
  } catch (e) {
    if (context.mounted) {
      await settingsFeedback(
        context,
        title: 'Couldn’t leave',
        message: SettingsController.message(e),
      );
    }
  }
}

/// Asks Karryam to delete this person's account, then signs them out.
/// Owns its text box, so it lives until the sheet has finished closing.
class _DeletionSheet extends StatefulWidget {
  const _DeletionSheet();
  @override
  State<_DeletionSheet> createState() => _DeletionSheetState();
}

class _DeletionSheetState extends State<_DeletionSheet> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SettingsHeading(
        'Delete your account?',
        subtitle:
            'Your login and access to this business will be removed. Karryam’s team completes the deletion. Orders and payments stay in the business’s records, as the law requires.',
      ),
      TextField(
        controller: _reason,
        maxLength: 500,
        maxLines: 2,
        decoration: const InputDecoration(
          labelText: 'Why are you leaving? (optional)',
        ),
      ),
      const SizedBox(height: 16),
      SettingsAction(
        'Delete account',
        danger: true,
        onPressed: () => Navigator.pop(context, _reason.text),
      ),
    ],
  );
}

Future<void> requestAccountDeletion(
  BuildContext context,
  VendorRuntime runtime,
) async {
  // Null when closed; the (possibly empty) reason when confirmed.
  final text = (await settingsSheet<String>(
    context,
    const _DeletionSheet(),
  ))?.trim();
  if (text == null || !context.mounted) return;
  try {
    await runtime.backend.accessApi.request(
      'POST',
      '/api/v1/vendor/staff/me/deletion-request',
      body: VendorPayload({if (text.isNotEmpty) 'reason': text}),
    );
  } catch (e) {
    if (context.mounted) {
      await settingsFeedback(
        context,
        title: 'Couldn’t send your request',
        message: 'Check your connection and try again.',
      );
    }
    return;
  }
  if (!context.mounted) return;
  await settingsFeedback(
    context,
    title: 'Request received',
    message:
        'You’ve been signed out. Karryam’s team will complete the deletion.',
    success: true,
  );
  await runtime.signOut();
}

/// The More screen's account rows and version line, shared with the rider
/// app's Account tab so both look the same.
typedef AccountGroup = _AccountGroup;
typedef AccountRow = _AccountRow;
typedef AppVersionLine = _Version;

class _A {
  _A(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark;
  final bool dark;
  Color get ink => dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
  Color get muted => dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
  Color get line => dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
  Color get card => dark ? const Color(0xFF202124) : Colors.white;
  Color get teal => dark ? const Color(0xFF00A3A3) : const Color(0xFF009595);
  Color get tint => dark ? const Color(0xFF103A3A) : const Color(0xFFDDF5F5);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
  Color get redTint => dark ? const Color(0xFF3A1D1D) : const Color(0xFFFDECEC);
  TextStyle t(double size, {FontWeight w = FontWeight.w400, Color? c}) =>
      TextStyle(fontSize: size, fontWeight: w, color: c ?? ink, height: 1.3);
  BoxDecoration box() => BoxDecoration(
    color: card,
    borderRadius: BorderRadius.circular(22),
    border: dark ? Border.all(color: line) : null,
    boxShadow: dark
        ? null
        : const [
            BoxShadow(
              color: Color(0x0A000000),
              blurRadius: 12,
              offset: Offset(0, 2),
            ),
          ],
  );
}

class _AccountGroup extends StatelessWidget {
  const _AccountGroup({this.title, required this.rows});
  final String? title;
  final List<_AccountRow> rows;
  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final a = _A(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 10),
              child: Text(title!, style: a.t(17, w: FontWeight.w700)),
            ),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: a.box(),
            child: Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) Divider(height: 1, indent: 66, color: a.line),
                  rows[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow(
    this.icon,
    this.title, {
    this.subtitle,
    this.trailing,
    this.danger = false,
    this.chevron = true,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String? subtitle, trailing;
  final bool danger, chevron;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final a = _A(context);
    final color = danger ? a.red : a.teal;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: danger ? a.redTint : a.tint,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 19, color: color),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: a.t(
                        15,
                        w: FontWeight.w500,
                        c: danger ? a.red : a.ink,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!, style: a.t(13, c: a.muted)),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                Text(trailing!, style: a.t(14, c: a.muted)),
              ],
              if (chevron) ...[
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 22, color: a.muted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Karryam for business · version 1.0.0 (12)", for support.
class _Version extends StatefulWidget {
  const _Version();
  @override
  State<_Version> createState() => _VersionState();
}

class _VersionState extends State<_Version> {
  String? _text;
  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform()
        .then((info) {
          if (mounted) {
            setState(
              () => _text = 'Version ${info.version} (${info.buildNumber})',
            );
          }
        })
        .catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final a = _A(context);
    return Center(
      child: Text(
        _text == null
            ? 'Karryam for business'
            : 'Karryam for business · $_text',
        style: a.t(12, c: a.muted),
      ),
    );
  }
}

/// Karryam's own help and legal links, set when the app is built
/// (--dart-define=VENDOR_SUPPORT_URL=… and so on). A link that is not set
/// keeps its row hidden rather than pointing somewhere wrong.
class VendorLinks {
  static const support = String.fromEnvironment('VENDOR_SUPPORT_URL');
  static const terms = String.fromEnvironment('VENDOR_TERMS_URL');
  static const privacy = String.fromEnvironment('VENDOR_PRIVACY_URL');
  static Future<void> open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// The food-production tools, each with what it is for. Kept off the main
/// menu: most restaurants never need them.
class KitchenToolsScreen extends StatelessWidget {
  const KitchenToolsScreen({super.key, required this.runtime});
  final VendorRuntime runtime;

  @override
  Widget build(BuildContext context) {
    void push(Widget screen) =>
        Navigator.push(context, setupRoute<void>(screen));
    return Scaffold(
      backgroundColor: KarryamColors.canvas.forSurface(context),
      appBar: settingsBar(context),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
        children: [
          const SettingsHeading(
            'Kitchen tools',
            subtitle:
                'For kitchens that cook from recipes or prepare in bulk. A menu works without them.',
          ),
          SettingsGroup(
            title: 'Recipes & ingredients',
            children: [
              if (runtime.can('vendor.recipes.read'))
                SettingsRow(
                  'Recipes',
                  icon: Icons.menu_book_outlined,
                  subtitle: 'What goes into each dish',
                  onTap: () => push(RecipesWorkspaceScreen(runtime: runtime)),
                ),
              if (runtime.can('vendor.ingredients.read'))
                SettingsRow(
                  'Ingredients & supplies',
                  icon: Icons.inventory_2_outlined,
                  subtitle: 'What your recipes use',
                  onTap: () => push(ProductionMaterialsHub(runtime: runtime)),
                ),
              if (runtime.can('vendor.cost.read'))
                SettingsRow(
                  'Preparation costs',
                  icon: Icons.calculate_outlined,
                  subtitle: 'What each dish costs to make',
                  onTap: () => push(CostWorkspaceScreen(runtime: runtime)),
                ),
            ],
          ),
          SettingsGroup(
            title: 'Preparation',
            children: [
              if (runtime.can('vendor.production.read'))
                SettingsRow(
                  'Kitchen preparation',
                  icon: Icons.soup_kitchen_outlined,
                  subtitle: 'What the kitchen is making',
                  onTap: () =>
                      push(ProductionOperationsScreen(runtime: runtime)),
                ),
              if (runtime.can('vendor.production.read'))
                SettingsRow(
                  'Bulk food preparation',
                  icon: Icons.layers_outlined,
                  subtitle: 'Big batches ahead of orders',
                  onTap: () => push(ProductionBatchesScreen(runtime: runtime)),
                ),
            ],
          ),
          SettingsGroup(
            title: 'Specialist kitchens',
            children: [
              if (runtime.can('vendor.pastry.read'))
                SettingsRow(
                  'Pastry & bakery',
                  icon: Icons.cake_outlined,
                  subtitle: 'Cakes and baked goods to order',
                  onTap: () => push(PastryHub(runtime: runtime)),
                ),
              if (runtime.can('vendor.cloud_kitchen.manage'))
                SettingsRow(
                  'Cloud kitchen',
                  icon: Icons.storefront_outlined,
                  subtitle: 'Several delivery brands, one kitchen',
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

  /// Brand names by id, for branch rows when there are several brands.
  Map<String, String> _brands = const {};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(c.load());
      if (mounted && widget.kind == SettingsKind.branches)
        unawaited(_loadBrands());
      if (mounted && widget.kind == SettingsKind.staff) {
        unawaited(_loadBranches());
      }
    });
  }

  /// Branch names by id, for "Manager · Lekki branch" on staff rows.
  Map<String, String> _branchNames = const {};

  Future<void> _loadBranches() async {
    try {
      final rows = await c.all(
        '${SettingsController.business}/branches',
        c.scope,
      );
      if (!mounted) return;
      setState(
        () => _branchNames = {
          for (final b in rows) '${b['id']}': '${b['display_name'] ?? ''}',
        },
      );
    } catch (_) {
      // Rows say "One branch" instead of its name.
    }
  }

  /// "Manager · Lekki branch", "Cashier · All branches", or null if none.
  String? _staffRoles(JsonObject row) {
    final held = (row['roles'] as List? ?? const []).map(jsonObject).toList();
    if (held.isEmpty) return null;
    String where(Object? id) =>
        id == null ? 'All branches' : _branchNames['$id'] ?? 'One branch';
    final first = held.first;
    final line = '${first['role_name']} · ${where(first['branch_id'])}';
    return held.length == 1 ? line : '$line +${held.length - 1}';
  }

  Future<void> _loadBrands() async {
    try {
      final rows = await c.all(
        '${SettingsController.business}/brands',
        c.scope,
      );
      if (!mounted || rows.length < 2) return;
      setState(
        () => _brands = {
          for (final b in rows) '${b['id']}': '${b['display_name'] ?? ''}',
        },
      );
    } catch (_) {
      // Branch rows simply show their address.
    }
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
        await settingsFeedback(
          context,
          title: widget.kind == SettingsKind.staff
              ? 'Staff member added'
              : '${widget.kind == SettingsKind.branches ? 'Branch' : 'Brand'} created',
          message:
              c.feedback ??
              (widget.kind == SettingsKind.staff
                  ? 'They sign in to the Karryam vendor app with the phone or email you added.'
                  : widget.kind == SettingsKind.branches
                  ? 'Finish its setup to start taking orders.'
                  : 'Your brand details are saved.'),
          success: true,
        );
      }
    } catch (e) {
      if (mounted) {
        await settingsFeedback(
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
        await settingsFeedback(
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
              SettingsGroup(
                children: [
                  SettingsRow(
                    businessTypeName(value['type']),
                    icon: businessTypeIcon(value['type']),
                    onTap: () => Navigator.pop(context, value['type']),
                  ),
                ],
              ),
          ],
        ),
      );
      if (type == null || !mounted) return;
      final saved = await c.mutate('POST', c.collection, {
        'capability_type': type,
      }, parameters: c.params());
      if (mounted) {
        await settingsFeedback(
          context,
          title: saved ? 'Business type added' : 'Could not add this type',
          message: saved
              ? 'Karryam reviews it before it goes live.'
              : c.feedback ?? c.error ?? 'Try again.',
          success: saved,
        );
      }
    } catch (e) {
      if (mounted) {
        await settingsFeedback(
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
    SettingsKind.capabilities => businessTypeName(row['capability_type']),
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
  IconData? _icon(JsonObject row) => switch (widget.kind) {
    SettingsKind.branches => null,
    SettingsKind.brands => null,
    SettingsKind.capabilities => businessTypeIcon(row['capability_type']),
    SettingsKind.staff => null,
    SettingsKind.roles => null,
    SettingsKind.profile => null,
  };

  bool _needsLabel(JsonObject row) {
    if (widget.kind == SettingsKind.roles ||
        widget.kind == SettingsKind.brands) {
      return false;
    }
    final value = row['status'] ?? row['verification_state'];
    return value != null && settingsState(value).$2 > 0;
  }

  String? _detail(JsonObject row) => switch (widget.kind) {
    SettingsKind.staff =>
      _staffRoles(row) ??
          (row['id'] == widget.runtime.auth.session?.staffId
              ? _staffContact(row)
              : 'No role yet'),
    SettingsKind.roles => switch (row['member_count']) {
      final int n =>
        n == 0
            ? 'No one yet'
            : n == 1
            ? '1 person'
            : '$n people',
      _ => row['description']?.toString(),
    },
    SettingsKind.branches => () {
      final a = jsonObject(row['address'] ?? {});
      final seen = <String>{};
      return [_brands[row['brand_id']], a['line1'], a['city']]
          .map((v) => v?.toString().trim() ?? '')
          .where((v) => v.isNotEmpty && seen.add(v.toLowerCase()))
          .join(', ');
    }(),
    SettingsKind.brands => row['description']?.toString(),
    _ => null,
  };
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: settingsBar(context),
    body: AnimatedBuilder(
      animation: c,
      builder: (context, _) => RefreshIndicator(
        onRefresh: c.load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            SettingsHeading(
              c.title,
              subtitle: switch (widget.kind) {
                SettingsKind.branches => 'Where you sell from.',
                SettingsKind.staff => 'Who can use this app for your business.',
                SettingsKind.roles => 'What each kind of staff member can do.',
                SettingsKind.brands => 'The names you trade under.',
                SettingsKind.capabilities => 'What your business sells.',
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
                      icon: _icon(row),
                      leading: widget.kind == SettingsKind.staff
                          ? StaffAvatar(
                              _name(row) == 'You' ? 'You' : _name(row),
                            )
                          : null,
                      subtitle: _detail(row),
                      oneLine: true,
                      trailing: widget.kind == SettingsKind.roles
                          ? (row['is_system'] == true ? 'Built-in' : 'Custom')
                          : null,
                      // Only a state that needs attention gets a label.
                      trailingWidget: _needsLabel(row)
                          ? SettingsStatus(
                              row['status'] ?? row['verification_state'],
                            )
                          : null,
                      onTap: c.loading ? null : () => _open(row),
                    ),
                ],
              ),
            if (widget.kind != SettingsKind.profile &&
                c.allowed('POST', c.collection))
              SettingsGroup(
                children: [
                  SettingsRow(
                    switch (widget.kind) {
                      SettingsKind.branches => 'Add a branch',
                      SettingsKind.brands => 'Add a brand',
                      SettingsKind.capabilities => 'Add a business type',
                      SettingsKind.staff => 'Add a staff member',
                      _ => 'Create a role',
                    },
                    icon: Icons.add_rounded,
                    onTap: c.loading ? null : _create,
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
        await settingsFeedback(
          context,
          title: 'Details saved',
          message: '',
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
        await settingsFeedback(
          context,
          title: 'Images unavailable',
          message: SettingsController.message(e),
        );
      }
    }
  }

  Future<void> _status() async {
    await _flip(_record!['status'] == 'ACTIVE');
  }

  /// Pauses or resumes at once; Undo reverses it. Pausing the whole
  /// business still asks first: it hides every branch.
  Future<void> _flip(bool pause, {bool undoable = true}) async {
    final row = _record!, path = '${c.detail}/${pause ? 'pause' : 'resume'}';
    final business = widget.kind == SettingsKind.profile;
    if (undoable &&
        pause &&
        business &&
        !await confirmSettings(
          context,
          pause
              ? 'Pause ${widget.kind == SettingsKind.profile ? 'your business' : 'this type'}?'
              : 'Resume ${widget.kind == SettingsKind.profile ? 'your business' : 'this type'}?',
          pause
              ? (widget.kind == SettingsKind.profile
                    ? 'Customers will not see any of your branches until you resume. Orders in progress carry on.'
                    : 'Customers will not see this part of your catalogue until you resume.')
              : 'Customers will see it again straight away.',
          danger: pause,
        )) {
      return;
    }
    if (!mounted) return;
    final saved = await c.mutate('POST', path, {
      'expected_version': row['version'],
    }, parameters: c.params(row));
    if (saved) await _load();
    if (!mounted) return;
    if (!saved) {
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
        pause
            ? (business ? 'Business paused' : 'Type paused')
            : (business ? 'Business is live again' : 'Type is live again'),
        () => _flip(!pause, undoable: false),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final row = _record;
    final status = row?['status'];
    final store = widget.kind == SettingsKind.brands;
    final canEdit = !_loading && _error == null && c.allowed('PATCH', c.detail);
    final title = switch (widget.kind) {
      SettingsKind.brands => 'Store profile',
      SettingsKind.profile => 'Business details',
      _ =>
        row == null
            ? 'Business type'
            : businessTypeName(row['capability_type']),
    };
    final verified = row?['verification_state'] == 'VERIFIED';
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
              SettingsHeading(title),
              if (_loading && row == null) const PremiumSkeleton(rows: 3),
              if (_error != null) ...[
                SettingsNote(_error!),
                SettingsAction('Try again', secondary: true, onPressed: _load),
              ],
              if (row != null && store) ...[
                _StoreHeader(
                  runtime: widget.runtime,
                  row: row,
                  onPhotos: canEdit ? _media : null,
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        row['display_name'].toString(),
                        style: st.t(22, w: FontWeight.w700),
                      ),
                    ),
                    if (verified) ...[
                      const SizedBox(width: 6),
                      Icon(Icons.verified_rounded, size: 20, color: st.teal),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  row['description']?.toString().trim().isNotEmpty == true
                      ? row['description'].toString()
                      : 'Add a short line so customers know what you offer.',
                  style: st.t(14, c: st.muted).copyWith(height: 1.45),
                ),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 10),
                  child: Text(
                    'How customers see you',
                    style: st.t(17, w: FontWeight.w700),
                  ),
                ),
                _StorePreview(
                  runtime: widget.runtime,
                  row: row,
                  verified: verified,
                ),
                const SizedBox(height: 24),
                SettingsGroup(
                  children: [
                    SettingsRow(
                      'Name & description',
                      icon: Icons.edit_outlined,
                      onTap: canEdit ? _edit : null,
                    ),
                    SettingsRow(
                      'Logo & cover photo',
                      icon: Icons.photo_library_outlined,
                      onTap: canEdit ? _media : null,
                    ),
                    if (c.rows.length > 1)
                      SettingsRow(
                        'Your other brands',
                        icon: Icons.sell_outlined,
                        trailing: '${c.rows.length - 1}',
                        onTap: () => Navigator.push(
                          context,
                          setupRoute<void>(
                            SettingsCollectionScreen(
                              runtime: widget.runtime,
                              kind: SettingsKind.brands,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (row != null && widget.kind == SettingsKind.profile) ...[
                if (status != null && settingsState(status).$2 > 0) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SettingsStatus(status),
                  ),
                  const SizedBox(height: 16),
                ],
                SettingsCard(
                  child: Column(
                    children: [
                      SettingsFact(
                        'Trading name',
                        row['trading_name']?.toString().isNotEmpty == true
                            ? row['trading_name']
                            : row['legal_name'],
                      ),
                      Divider(height: 1, color: st.line),
                      SettingsFact('Legal name', row['legal_name']),
                      Divider(height: 1, color: st.line),
                      SettingsFact('Support email', row['support_email']),
                      Divider(height: 1, color: st.line),
                      SettingsFact('Support phone', row['support_phone']),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                SettingsAction(
                  'Edit details',
                  onPressed: canEdit ? _edit : null,
                ),
                if ({'ACTIVE', 'PAUSED'}.contains(status)) ...[
                  const SizedBox(height: 28),
                  SettingsGroup(
                    children: [
                      SettingsRow(
                        status == 'ACTIVE'
                            ? 'Pause business'
                            : 'Resume business',
                        subtitle: status == 'ACTIVE'
                            ? 'Hides every branch from customers until you resume.'
                            : 'Show your branches to customers again.',
                        danger: status == 'ACTIVE',
                        onTap:
                            !_loading &&
                                _error == null &&
                                !c.busy &&
                                c.allowed(
                                  'POST',
                                  '${c.detail}/${status == 'ACTIVE' ? 'pause' : 'resume'}',
                                )
                            ? _status
                            : null,
                      ),
                    ],
                  ),
                ],
              ],
              if (row != null && widget.kind == SettingsKind.capabilities) ...[
                if (status != null && settingsState(status).$2 > 0) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SettingsStatus(status),
                  ),
                  const SizedBox(height: 18),
                ],
                if (status == 'DRAFT')
                  const SettingsNote(
                    'Not live yet. Karryam turns this on after reviewing your business.',
                    warning: true,
                  ),
                if (row['status_reason']?.toString().isNotEmpty == true)
                  SettingsNote(row['status_reason'].toString(), warning: true),
                if ({'ACTIVE', 'PAUSED'}.contains(status))
                  SettingsGroup(
                    children: [
                      SettingsRow(
                        status == 'ACTIVE'
                            ? 'Pause this type'
                            : 'Resume this type',
                        danger: status == 'ACTIVE',
                        onTap:
                            !_loading &&
                                _error == null &&
                                !c.busy &&
                                c.allowed(
                                  'POST',
                                  '${c.detail}/${status == 'ACTIVE' ? 'pause' : 'resume'}',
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

/// The store's cover photo with its logo over the corner, as customers see
/// it. Empty slots say what to add.
class _StoreHeader extends StatelessWidget {
  const _StoreHeader({required this.runtime, required this.row, this.onPhotos});
  final VendorRuntime runtime;
  final JsonObject row;
  final VoidCallback? onPhotos;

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
                      'Add a cover photo\nIt is the first thing customers see',
                    )
                  : MediaPreview(
                      runtime: runtime,
                      targetType: 'BRAND',
                      targetRef: id,
                      ref: cover,
                    ),
            ),
          ),
          if (onPhotos != null)
            Positioned.fill(
              bottom: 36,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: onPhotos,
                ),
              ),
            ),
          if (onPhotos != null)
            Positioned(
              right: 12,
              bottom: 48,
              child: Material(
                color: Colors.black.withValues(alpha: .55),
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: onPhotos,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.photo_camera_outlined,
                          size: 16,
                          color: Colors.white,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Edit photos',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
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

/// The store as it appears in the customer app's list: cover, logo, name
/// and one line about it.
class _StorePreview extends StatelessWidget {
  const _StorePreview({
    required this.runtime,
    required this.row,
    required this.verified,
  });
  final VendorRuntime runtime;
  final JsonObject row;
  final bool verified;

  String? _ref(String kind) =>
      (row['media_refs'] as List? ?? [])
              .map(jsonObject)
              .where((e) => e['kind'] == kind)
              .firstOrNull?['media_ref']
          as String?;

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final cover = _ref('COVER') ?? _ref('GALLERY');
    final logo = _ref('LOGO');
    final id = row['id'].toString();
    final about = row['description']?.toString().trim() ?? '';
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: st.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 130,
            width: double.infinity,
            child: cover == null
                ? ColoredBox(
                    color: st.tint,
                    child: Center(
                      child: Icon(
                        Icons.image_outlined,
                        color: st.teal,
                        size: 30,
                      ),
                    ),
                  )
                : MediaPreview(
                    runtime: runtime,
                    targetType: 'BRAND',
                    targetRef: id,
                    ref: cover,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: st.tint,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: logo == null
                      ? Icon(Icons.storefront_outlined, color: st.teal)
                      : MediaPreview(
                          runtime: runtime,
                          targetType: 'BRAND',
                          targetRef: id,
                          ref: logo,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              row['display_name'].toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: st.t(16, w: FontWeight.w700),
                            ),
                          ),
                          if (verified) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.verified_rounded,
                              size: 16,
                              color: st.teal,
                            ),
                          ],
                        ],
                      ),
                      if (about.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          about,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: st.t(13, c: st.muted),
                        ),
                      ],
                    ],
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
