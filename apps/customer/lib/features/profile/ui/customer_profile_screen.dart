import '../../../shared/design/customer_colors.dart';
import '../../../shared/design/customer_tab_header.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../../shared/design/customer_icons.dart';
import '../../auth/data/customer_auth_api.dart';
import '../../auth/models/customer_auth_models.dart';
import '../../auth/state/customer_auth_controller.dart';
import '../../hauling/data/places_api.dart';
import '../../media/data/media_upload_service.dart';
import '../../support/data/support_api.dart';
import '../../wallet/data/wallet_api.dart';
import '../../../shared/design/customer_journey.dart';
import 'customer_profile_tab.dart';

class CustomerProfileScreen extends StatefulWidget {
  const CustomerProfileScreen({
    super.key,
    required this.session,
    required this.api,
    required this.supportApi,
    required this.walletApi,
    required this.controller,
    required this.mediaUploadService,
    required this.placesApi,
    this.onProfileUpdated,
    this.isTabView = false,
    this.onReplayTour,
  });

  final CustomerSession session;
  final CustomerAuthApi api;
  final SupportApi supportApi;
  final WalletApi walletApi;
  final CustomerAuthController controller;
  final MediaUploadService mediaUploadService;
  final PlacesApi placesApi;
  final ValueChanged<CustomerProfile>? onProfileUpdated;
  final bool isTabView;

  /// Replays the first-login guided tour on the home tab. Hidden when null.
  final VoidCallback? onReplayTour;

  @override
  State<CustomerProfileScreen> createState() => _CustomerProfileScreenState();
}

class _CustomerProfileScreenState extends State<CustomerProfileScreen> {
  CustomerProfile? _profile;
  bool _loading = true;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final profile = await widget.api.getProfile(
        accessToken: widget.session.accessToken,
      );
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: customerColor(
      context,
      journeyPaper,
      role: CustomerColorRole.surface,
    ),
    body: SafeArea(
      bottom: false,
      child: Column(
        children: [
          CustomerTabHeader(
            key: const ValueKey('profile-fixed-header'),
            title: 'Profile',
            subtitle: 'Your account, your way.',
            leading: widget.isTabView
                ? null
                : CustomerBackButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
          ),
          Expanded(
            child: _loading
                ? Center(
                    child: CircularProgressIndicator(
                      color: customerColor(context, journeyTeal, role: CustomerColorRole.surface),
                    ),
                  )
                : _error != null
                ? _ErrorView(error: _error!, onRetry: _loadProfile)
                : CustomerProfileTab(
                    profile: _profile ?? widget.session.customer,
                    session: widget.session,
                    api: widget.api,
                    supportApi: widget.supportApi,
                    controller: widget.controller,
                    mediaUploadService: widget.mediaUploadService,
                    placesApi: widget.placesApi,
                    onReplayTour: widget.onReplayTour,
                    onProfileUpdated: (profile) {
                      setState(() => _profile = profile);
                      // Keep the live session in step (e.g. a newly
                      // verified email is needed by wallet card top-ups).
                      widget.controller.applyCustomerUpdate(profile);
                      widget.onProfileUpdated?.call(profile);
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.error, required this.onRetry});

  final ApiException error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CustomerOutcomeArt(error: true),
            const SizedBox(height: 16),
            Text(
              error.message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: customerColor(
                  context,
                  CustomerFigmaColors.text,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 20),
            FigmaPrimaryButton(label: 'Try again', onPressed: onRetry),
          ],
        ),
      ),
    );
  }
}
