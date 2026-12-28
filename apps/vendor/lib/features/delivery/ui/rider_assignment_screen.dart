import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/rider_assignment_controller.dart';

class RiderAssignmentScreen extends StatefulWidget {
  const RiderAssignmentScreen({
    super.key,
    required this.runtime,
    required this.mission,
  });
  final VendorRuntime runtime;
  final JsonObject mission;
  @override
  State<RiderAssignmentScreen> createState() => _RiderAssignmentScreenState();
}

class _RiderAssignmentScreenState extends State<RiderAssignmentScreen> {
  late final c = RiderAssignmentController(widget.runtime, widget.mission);
  String? selected;
  @override
  void initState() {
    super.initState();
    c.load();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (c.attempt.pending == null) {
      if (!mounted) return;
    }
    final ok = await c.assign(selected);
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: ok ? 'Rider chosen' : 'Couldn’t give it to that rider',
      message: ok ? '' : c.error ?? 'Please try again.',
      success: ok,
    );
    if (ok && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, _) => PopScope(
      canPop: !c.busy,
      child: GrowPage(
        bottom: c.riders.isEmpty && c.attempt.pending == null
            ? null
            : SettingsAction(
                c.attempt.pending == null
                    ? 'Give it to this rider'
                    : 'Try again',
                busy: c.busy,
                onPressed:
                    c.attempt.blocked ||
                        c.error != null && c.attempt.pending == null ||
                        selected == null && c.attempt.pending == null
                    ? null
                    : submit,
              ),
        children: [
          const GrowTitle(
            'Choose a rider',
            subtitle: 'Team members with the Rider role at this branch.',
          ),
          if (c.loading)
            const PremiumSkeleton(rows: 3)
          else ...[
            if (c.error != null)
              GrowNotice(
                c.error!,
                tone: GrowTone.danger,
                action: c.busy ? null : 'Try again',
                onAction: c.load,
              ),
            if (c.attempt.pending != null)
              const GrowNotice(
                'The last choice wasn’t confirmed. Tap Try again.',
                tone: GrowTone.attention,
              ),
            if (c.attempt.blocked)
              GrowNotice(
                c.attempt.error ?? 'Close this page and open it again.',
              ),
            if (c.riders.isEmpty && c.error == null)
              const GrowEmpty(
                icon: Icons.delivery_dining_outlined,
                title: 'No riders yet',
                message:
                    'Give a team member the Rider role at this branch in More › Team.',
              )
            else
              SettingsGroup(
                children: [
                  for (final rider in c.riders)
                    SettingsRow(
                      '${rider['display_name'] ?? rider['email'] ?? 'Team member'}',
                      leading: GrowAvatar(
                        '${rider['display_name'] ?? rider['email'] ?? 'Rider'}',
                      ),
                      subtitle: 'Rider',
                      trailingWidget: SettingsTick(selected == rider['id']),
                      onTap: c.busy || c.attempt.pending != null
                          ? null
                          : () => setState(
                              () => selected = rider['id'] as String,
                            ),
                    ),
                ],
              ),
          ],
        ],
      ),
    ),
  );
}
