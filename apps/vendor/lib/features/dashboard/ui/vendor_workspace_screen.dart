import 'dart:async';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../../core/widgets/vendor_widgets.dart';
import '../../onboarding/ui/business_onboarding_screen.dart';
import '../../delivery/ui/rider_workspace_screen.dart';
import 'vendor_dashboard_screen.dart';
import '../../settings/ui/business_switcher.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';

class VendorWorkspaceScreen extends StatefulWidget {
  const VendorWorkspaceScreen({
    super.key,
    required this.runtime,
    required this.onSettings,
  });
  final VendorRuntime runtime;
  final VoidCallback onSettings;
  @override
  State<VendorWorkspaceScreen> createState() => _VendorWorkspaceScreenState();
}

class _VendorWorkspaceScreenState extends State<VendorWorkspaceScreen> {
  bool _limited = false;
  bool? _active;
  bool _loading = true;
  String? _error;
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final app = widget.runtime.backend;
      // Read what this person may do first: a rider, or anyone without
      // access to the business itself, must not land on the owner's screens
      // (the server refuses them, which left riders stuck on an error).
      try {
        final access = await app.accessApi.request(
          'GET',
          '/api/v1/vendor/staff/me/access',
        );
        final data = access.data;
        final rows = data is Map
            ? data['grants'] as List? ?? const []
            : const [];
        widget.runtime.permissions = {
          for (final g in rows)
            if (g is Map && '${g['permission_code'] ?? ''}'.isNotEmpty)
              '${g['permission_code']}',
        };
        final name = data is Map ? '${data['display_name'] ?? ''}'.trim() : '';
        widget.runtime.myName = name.isEmpty ? null : name;
        widget.runtime.accessRead();
      } catch (_) {
        widget.runtime.permissions = null;
      }
      unawaited(widget.runtime.loadBusinesses());
      final rt = widget.runtime;
      // Anything that is work at the shop itself. A person with none of it
      // but who delivers is a rider; with none of it at all, they have no
      // role that opens anything yet.
      final shopWork =
          rt.permissions != null &&
          rt.canAny(const [
            'vendor.orders.read',
            'vendor.orders.prepare',
            'vendor.food.catalogue.read',
            'vendor.shop.read',
            'vendor.finance.read',
            'vendor.crm.read',
            'vendor.inventory.read',
            'vendor.production.read',
            'vendor.purchasing.read',
            'vendor.marketing.read',
            'vendor.promotions.read',
            'vendor.onboarding.read',
          ]);
      if (rt.permissions != null && !shopWork) {
        if (mounted) setState(() => _limited = true);
        return;
      }
      if (mounted && _limited) setState(() => _limited = false);
      // Setup is the owner's job: staff who can't see it go straight in.
      if (!rt.can('vendor.onboarding.read')) {
        if (mounted) setState(() => _active = true);
        return;
      }
      final business = await app.businessApi.getBusinessesBusinessId(
        businessId: app.scope.vendorId!,
      );
      final overview = await app.onboardingApi.getOnboarding();
      final results = [business, overview];
      if (mounted) {
        setState(
          () => _active =
              ({'ACTIVE', 'PAUSED'}.contains(results[0].object['status']) &&
                  results[1].object['status'] == 'ACTIVATED') ||
              ({
                    'PENDING_VERIFICATION',
                    'PENDING_REVIEW',
                    'ACTION_REQUIRED',
                    'IN_REVIEW',
                  }.contains(results[1].object['status']) &&
                  !{
                    'SUSPENDED',
                    'CLOSED',
                  }.contains(results[0].object['status'])),
        );
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          if (e.statusCode == 404) {
            _active = false;
          } else {
            _error = e.message;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Your business could not be loaded. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _error != null) {
      return VendorScreenFrame(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: _loading
                ? CircularProgressIndicator(
                    color: KarryamColors.tealInk.forInk(context),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InlineNotice(message: _error!, error: true),
                      const SizedBox(height: 20),
                      PrimaryAction(label: 'Try again', onPressed: _load),
                    ],
                  ),
          ),
        ),
      );
    }
    if (_limited) {
      return widget.runtime.can('vendor.delivery.execute_assigned')
          ? RiderWorkspaceScreen(
              runtime: widget.runtime,
              onSignOut: widget.runtime.signOut,
            )
          : _NoAccessScreen(runtime: widget.runtime, onRetry: _load);
    }
    if (_active == true) {
      return VendorDashboardScreen(
        runtime: widget.runtime,
        onSettings: widget.onSettings,
      );
    }
    return BusinessOnboardingScreen(
      runtime: widget.runtime,
      onSettings: widget.onSettings,
      onActivated: () => setState(() => _active = true),
      onSubmitted: () => setState(() => _active = true),
    );
  }
}

/// Signed in, but no role that opens anything in the app yet: which
/// business it is, what to do, and a way to check again or leave.
class _NoAccessScreen extends StatefulWidget {
  const _NoAccessScreen({required this.runtime, required this.onRetry});
  final VendorRuntime runtime;
  final Future<void> Function() onRetry;
  @override
  State<_NoAccessScreen> createState() => _NoAccessScreenState();
}

class _NoAccessScreenState extends State<_NoAccessScreen> {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    if (!widget.runtime.businessesLoaded) {
      widget.runtime.loadBusinesses().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    try {
      await widget.onRetry();
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final rt = widget.runtime;
    final shop =
        '${rt.businesses.where((b) => b['id'] == rt.auth.session?.vendorId).firstOrNull?['name'] ?? ''}'
            .trim();
    return Scaffold(
      backgroundColor: st.canvas,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
              child: Column(
                children: [
                  const Spacer(),
                  Container(
                    width: 120,
                    height: 120,
                    decoration: BoxDecoration(
                      color: st.tint,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.lock_person_outlined,
                      size: 58,
                      color: st.teal,
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    'You don’t have a role yet',
                    textAlign: TextAlign.center,
                    style: st.t(28, w: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Ask the owner to give you a role. Your screens appear as soon as they do.',
                    textAlign: TextAlign.center,
                    style: st.t(15, c: st.muted).copyWith(height: 1.45),
                  ),
                  if (shop.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: st.box(),
                      child: Row(
                        children: [
                          GrowAvatar(shop, size: 44),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  shop,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: st.t(15, w: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'You’re a team member here',
                                  style: st.t(13, c: st.muted),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const Spacer(),
                  SettingsAction(
                    'Check again',
                    busy: _checking,
                    onPressed: _checking ? null : _check,
                  ),
                  if (rt.businesses.length > 1) ...[
                    const SizedBox(height: 10),
                    SettingsAction(
                      'Switch business',
                      secondary: true,
                      onPressed: () => showBusinessSwitcher(context, rt),
                    ),
                  ],
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: rt.signOut,
                    style: TextButton.styleFrom(foregroundColor: st.red),
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
