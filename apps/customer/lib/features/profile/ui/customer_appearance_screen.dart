import 'package:flutter/material.dart';
import '../../../core/customer_appearance.dart';
import '../../../shared/design/customer_journey.dart';

class CustomerAppearanceScreen extends StatelessWidget {
  const CustomerAppearanceScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final appearance = CustomerAppearance.maybeOf(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Appearance')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(22),
          children: [
            Text(
              'Make it comfortable',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Choose a look for Karryam, or follow your device setting.',
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 28),
            RadioGroup<ThemeMode>(
              groupValue: appearance?.mode ?? ThemeMode.system,
              onChanged: (value) async {
                if (appearance == null || value == null) return;
                final saved = await appearance.setMode(value);
                if (!saved && context.mounted) {
                  showJourneyToast(
                    context,
                    'Appearance changed for now, but could not be saved on this device.',
                    error: true,
                  );
                }
              },
              child: Column(
                children: [
                  for (final mode in ThemeMode.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Material(
                        color: theme.colorScheme.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                          side: BorderSide(
                            color: appearance?.mode == mode
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outlineVariant,
                          ),
                        ),
                        child: RadioListTile<ThemeMode>(
                          value: mode,
                          title: Text(
                            switch (mode) {
                              ThemeMode.system => 'Use device setting',
                              ThemeMode.light => 'Light',
                              ThemeMode.dark => 'Dark',
                            },
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(switch (mode) {
                            ThemeMode.system =>
                              'Changes automatically with your device',
                            ThemeMode.light => 'Light surfaces and dark text',
                            ThemeMode.dark =>
                              'Dark surfaces and softer contrast',
                          }),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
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
    );
  }
}
