import 'package:karryam_chat/karryam_chat.dart';
import 'package:flutter/material.dart';
import '../../../../core/theme/theme_extensions.dart';
import '../../../../shared/widgets/dispatch_icon.dart';

class HomeHeaderBar extends StatelessWidget {
  const HomeHeaderBar({
    super.key,
    this.avatarImageProvider,
    this.riderName,
    this.onOpenNotifications,
    this.onOpenDelivery,
    this.onOpenAccount,
  });
  final ImageProvider? avatarImageProvider;
  final String? riderName;
  final VoidCallback? onOpenNotifications;
  final VoidCallback? onOpenDelivery;
  final VoidCallback? onOpenAccount;
  @override
  Widget build(BuildContext context) {
    final c = context.palette;
    return Row(
      children: [
        IconButton(
          tooltip: 'Your account',
          onPressed: onOpenAccount,
          icon: CircleAvatar(
            radius: 19,
            backgroundColor: c.surfaceElevated,
            backgroundImage: avatarImageProvider,
            child: avatarImageProvider == null
                ? DispatchIcon(DispatchSymbol.account, size: 22, color: c.text)
                : null,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            riderName?.trim().isNotEmpty == true
                ? 'Hi, ${riderName!.trim().split(RegExp(r"\s+")).first}'
                : 'Hi there',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        // Header actions sit in soft round backgrounds, like the customer app.
        IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(
              backgroundColor: c.brandTeal500.withValues(alpha: .10),
              fixedSize: const Size(42, 42),
              padding: EdgeInsets.zero,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onOpenDelivery != null)
                IconButton(
                  tooltip: 'Current delivery',
                  onPressed: onOpenDelivery,
                  icon: const DispatchIcon(DispatchSymbol.parcel),
                ),
              // Messages, only while chat is connected.
              if (ChatHubScope.maybeOf(context) case final chat?)
                ListenableBuilder(
                  listenable: chat,
                  builder: (_, _) => chat.inbox == null
                      ? const SizedBox.shrink()
                      : ChatHeaderButton(hub: chat),
                ),
              IconButton(
                tooltip: 'Notifications',
                onPressed: onOpenNotifications,
                icon: const DispatchIcon(DispatchSymbol.bell),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
