import 'package:flutter/material.dart';

import 'settings_design.dart';

/// Verification for a business that is already live: a calm summary, with
/// the full checklist one tap away.
class BusinessVerifiedScreen extends StatelessWidget {
  const BusinessVerifiedScreen({
    super.key,
    required this.businessName,
    required this.onDetails,
  });
  final String businessName;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    Widget check(String label) =>
        SettingsRow(label, icon: Icons.check_rounded, trailing: 'Approved');
    return Scaffold(
      backgroundColor: st.canvas,
      appBar: settingsBar(context),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          const SettingsHeading('Verification'),
          Container(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
            decoration: st.box(),
            child: Column(
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: st.tint,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.verified_rounded, size: 38, color: st.teal),
                ),
                const SizedBox(height: 16),
                Text(
                  'Your business is verified',
                  textAlign: TextAlign.center,
                  style: st.t(19, w: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Customers see the verified badge on $businessName.',
                  textAlign: TextAlign.center,
                  style: st.t(14, c: st.muted).copyWith(height: 1.45),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          SettingsGroup(
            title: 'What Karryam checked',
            children: [
              check('Business details'),
              check('Representative'),
              check('Documents'),
            ],
          ),
          SettingsGroup(
            children: [
              SettingsRow(
                'View documents & checks',
                icon: Icons.folder_open_outlined,
                onTap: onDetails,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'If your legal details change, we may ask you to verify again.',
              style: st.t(13, c: st.muted),
            ),
          ),
        ],
      ),
    );
  }
}
