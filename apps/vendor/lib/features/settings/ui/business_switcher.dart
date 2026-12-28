import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import 'settings_design.dart';

/// Lists this person's businesses and moves to the one they pick, without
/// signing out. The current one is ticked and can't be picked again.
Future<void> showBusinessSwitcher(
  BuildContext context,
  VendorRuntime runtime,
) async {
  final current = runtime.auth.session?.vendorId;
  final picked = await settingsSheet<String>(
    context,
    Builder(
      builder: (context) {
        final st = SettingsStyle(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Switch business', style: st.t(20, w: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'Open another business you work with.',
              style: st.t(14, c: st.muted),
            ),
            const SizedBox(height: 16),
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: st.box(),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  children: [
                    for (final (i, b) in runtime.businesses.indexed) ...[
                      if (i > 0) Divider(height: 1, indent: 72, color: st.line),
                      InkWell(
                        onTap: b['id'] == current
                            ? null
                            : () => Navigator.pop(context, '${b['id']}'),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                          child: Row(
                            children: [
                              _Initials('${b['name'] ?? ''}'),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(
                                  '${b['name'] ?? ''}'.trim().isEmpty
                                      ? 'Business'
                                      : '${b['name']}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: st.t(15, w: FontWeight.w600),
                                ),
                              ),
                              if (b['id'] == current)
                                Text('Open now', style: st.t(13, c: st.muted))
                              else
                                Icon(
                                  Icons.chevron_right_rounded,
                                  color: st.muted,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  if (picked == null || !context.mounted) return;
  await runtime.switchBusiness(picked);
  if (runtime.error != null && context.mounted) {
    await settingsFeedback(
      context,
      title: 'Couldn\u2019t switch',
      message: runtime.error!,
    );
  }
}

class _Initials extends StatelessWidget {
  const _Initials(this.name);
  final String name;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final initials = name
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: st.tint, shape: BoxShape.circle),
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: st.t(14, w: FontWeight.w700, c: st.teal),
      ),
    );
  }
}
