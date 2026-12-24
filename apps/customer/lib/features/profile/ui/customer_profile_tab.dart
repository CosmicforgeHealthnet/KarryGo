import 'package:karryam_chat/karryam_chat.dart';
import '../../../shared/design/customer_colors.dart';
import 'customer_appearance_screen.dart';
import 'profile_design.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';

import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import '../../auth/data/customer_auth_api.dart';
import '../../auth/models/customer_auth_models.dart';
import '../../auth/state/customer_auth_controller.dart';
import '../../hauling/data/places_api.dart';
import '../../media/data/media_upload_service.dart';
import '../../support/data/support_api.dart';
import '../../support/ui/support_chat_screen.dart';
import 'customer_profile_edit_screen.dart';
import 'emergency_contact_screen.dart';
import '../../referrals/ui/invite_friends_screen.dart';
import 'saved_locations/saved_locations_screen.dart';

class CustomerProfileTab extends StatelessWidget {
  const CustomerProfileTab({
    super.key,
    required this.profile,
    required this.session,
    required this.api,
    required this.supportApi,
    required this.controller,
    required this.mediaUploadService,
    required this.placesApi,
    required this.onProfileUpdated,
    this.onReplayTour,
  });

  final CustomerProfile profile;
  final CustomerSession session;
  final CustomerAuthApi api;
  final SupportApi supportApi;
  final CustomerAuthController controller;
  final MediaUploadService mediaUploadService;
  final PlacesApi placesApi;
  final ValueChanged<CustomerProfile> onProfileUpdated;

  /// Replays the first-login guided tour on the home tab. Hidden when null.
  final VoidCallback? onReplayTour;

  void _support(BuildContext context) => Navigator.of(context).push(
    ProfileRoute<void>(
      builder: (_) =>
          SupportChatScreen(session: session, supportApi: supportApi),
    ),
  );

  @override
  Widget build(BuildContext context) => ProfileReveal(
    child: ListView(
      padding: EdgeInsets.fromLTRB(
        22,
        22,
        22,
        MediaQuery.paddingOf(context).bottom + 32,
      ),
      children: [
        JourneyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CustomerProfileAvatar(photoUrl: profile.photoUrl),
              const SizedBox(height: 20),
              Text(
                profile.displayName,
                style: customerTextStyle(
                  context,
                  journeyTitle,
                ).copyWith(fontSize: 26),
              ),
              if (profile.email.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  profile.email,
                  style: customerTextStyle(context, journeyBody),
                ),
              ],
              if (profile.phone.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(
                  profile.phone,
                  style: customerTextStyle(context, journeyBody),
                ),
              ],
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  ProfileRoute<void>(
                    builder: (_) => CustomerProfileEditScreen(
                      profile: profile,
                      session: session,
                      api: api,
                      mediaUploadService: mediaUploadService,
                      onSaved: onProfileUpdated,
                    ),
                  ),
                ),
                icon: const CustomerIcon(CustomerSymbol.edit, size: 20),
                label: const Text('Edit personal details'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                  minimumSize: const Size(double.infinity, 52),
                  side: BorderSide(
                    color: customerColor(
                      context,
                      Color(0xFFD6E2E2),
                      role: CustomerColorRole.border,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        Text(
          'Your everyday essentials',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: customerColor(
              context,
              journeyInk,
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
        const SizedBox(height: 14),
        CustomerProfileMenuItem(
          icon: CustomerSymbol.pin,
          label: 'Saved places',
          description: 'Home, work and your usual stops',
          onTap: () => Navigator.of(context).push(
            ProfileRoute<void>(
              builder: (_) => SavedLocationsScreen(
                session: session,
                api: api,
                placesApi: placesApi,
              ),
            ),
          ),
        ),
        CustomerProfileMenuItem(
          icon: CustomerSymbol.shield,
          label: 'Emergency contacts',
          description: 'People you trust, close at hand',
          onTap: () => Navigator.of(context).push(
            ProfileRoute<void>(
              builder: (_) =>
                  EmergencyContactScreen(session: session, api: api),
            ),
          ),
        ),
        CustomerProfileMenuItem(
          icon: CustomerSymbol.star,
          label: 'Invite friends',
          description: 'Share your code and earn rewards',
          onTap: () => Navigator.of(context).push(
            ProfileRoute<void>(
              builder: (_) => InviteFriendsScreen(session: session),
            ),
          ),
        ),
        CustomerProfileMenuItem(
          icon: CustomerSymbol.appearance,
          label: 'Appearance',
          description: 'Light, dark or your device setting',
          onTap: () => Navigator.of(context).push(
            ProfileRoute<void>(
              builder: (_) => const CustomerAppearanceScreen(),
            ),
          ),
        ),
        CustomerProfileMenuItem(
          icon: CustomerSymbol.chat,
          label: 'Help and support',
          description: 'Get help with your account or a trip',
          onTap: () => _support(context),
        ),
        if (onReplayTour != null)
          CustomerProfileMenuItem(
            icon: CustomerSymbol.info,
            label: 'Take the app tour',
            description: 'Replay the quick guide to getting around',
            onTap: onReplayTour!,
          ),
        const SizedBox(height: 24),
        OutlinedButton.icon(
          onPressed: () async {
            final chat = ChatHubScope.maybeOf(context);
            final confirmed = await showJourneyConfirm(
              context,
              title: 'Sign out?',
              message: 'You can sign in again with your phone number or email.',
              action: 'Sign out',
              destructive: true,
            );
            if (confirmed != true) return;
            await chat?.hangUpCalls();
            controller.logout();
          },
          icon: CustomerIcon(
            CustomerSymbol.signOut,
            color: customerColor(
              context,
              const Color(0xFFA34B51),
              role: CustomerColorRole.foreground,
            ),
            accent: customerColor(
              context,
              const Color(0xFFA34B51),
              role: CustomerColorRole.foreground,
            ),
            size: 20,
          ),
          label: const Text('Sign out'),
          style: OutlinedButton.styleFrom(
            foregroundColor: customerColor(
              context,
              const Color(0xFFA34B51),
              role: CustomerColorRole.foreground,
            ),
            minimumSize: const Size(double.infinity, 52),
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
            side: BorderSide(
              color: customerColor(
                context,
                const Color(0xFFA34B51),
                role: CustomerColorRole.foreground,
              ).withValues(alpha: .35),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        const SizedBox(height: 12),
        // Same shape as Sign out, filled with a soft red: clearly a
        // destructive action without shouting.
        FilledButton.icon(
          onPressed: () async {
            final confirmed = await showJourneyConfirm(
              context,
              title: 'Delete your account?',
              message:
                  'Your profile, saved places and contacts will be removed and you will be signed out. Past trips are kept for our records. This cannot be undone.',
              action: 'Delete account',
              destructive: true,
            );
            if (confirmed != true || !context.mounted) return;
            await ChatHubScope.maybeOf(context)?.hangUpCalls();
            try {
              await api.deleteAccount(accessToken: session.accessToken);
              controller.logout();
            } catch (_) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'We could not delete your account. Please try again.',
                  ),
                ),
              );
            }
          },
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
          label: const Text('Delete account'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF3A2122)
                : const Color(0xFFFCECEC),
            foregroundColor: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFFFF8A80)
                : const Color(0xFFC62828),
            minimumSize: const Size(double.infinity, 52),
            elevation: 0,
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        // Test builds only: start again from the introduction. Never in a
        // store build.
        if (!kReleaseMode) ...[
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () async {
              final confirmed = await showJourneyConfirm(
                context,
                title: 'Reset the app?',
                message:
                    'You will be signed out and the app will start again from the introduction, like a new install. Your account is not changed.',
                action: 'Reset app',
              );
              if (confirmed != true || !context.mounted) return;
              await ChatHubScope.maybeOf(context)?.hangUpCalls();
              await controller.resetApp();
            },
            icon: const Icon(Icons.restart_alt_rounded, size: 20),
            label: const Text('Reset app (test builds only)'),
            style: TextButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
          ),
        ],
        const SizedBox(height: 8),
      ],
    ),
  );
}

class CustomerProfileAvatar extends StatelessWidget {
  const CustomerProfileAvatar({
    super.key,
    this.photoUrl,
    this.size = 116,
    this.borderRadius = 28,
  });
  final String? photoUrl;
  final double size, borderRadius;
  @override
  Widget build(BuildContext context) {
    final fallback = Center(
      child: CustomerIcon(CustomerSymbol.person, size: size * 48 / 116),
    );
    final url = photoUrl ?? '';
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: customerColor(
          context,
          const Color(0xFFEAF3F3),
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: url.isEmpty
            ? fallback
            : url.startsWith('mock://')
            ? Image.asset(
                'assets/home/mock-customer-chidex.png',
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              )
            : url.startsWith('assets/')
            ? Image.asset(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              )
            : Image.network(
                url,
                fit: BoxFit.cover,
                loadingBuilder: (_, child, progress) =>
                    progress == null ? child : fallback,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

class CustomerProfileMenuItem extends StatelessWidget {
  const CustomerProfileMenuItem({
    super.key,
    required this.icon,
    required this.label,
    required this.description,
    required this.onTap,
  });
  final CustomerSymbol icon;
  final String label, description;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: customerColor(context, switch (icon) {
                    CustomerSymbol.pin => const Color(0xFFEDF3F8),
                    CustomerSymbol.shield => const Color(0xFFF5F0E7),
                    _ => const Color(0xFFEDF5F5),
                  }, role: CustomerColorRole.surface),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: CustomerIcon(icon, size: 25),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: customerColor(
                          context,
                          journeyInk,
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: customerColor(
                          context,
                          journeyMuted,
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CustomerIcon(
                CustomerSymbol.arrow,
                size: 19,
                color: customerColor(
                  context,
                  journeyMuted,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
