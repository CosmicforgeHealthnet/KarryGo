import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app/customer_app.dart';
import 'core/config/customer_app_config.dart';

void main() {
  final problems = kReleaseMode
      ? CustomerAppConfig.fromEnvironment().releaseProblems()
      : const <String>[];
  runApp(
    problems.isEmpty
        ? const CustomerExperience()
        : _MisconfiguredBuild(problems),
  );
}

class CustomerExperience extends StatelessWidget {
  const CustomerExperience({super.key});
  @override
  Widget build(BuildContext context) => const CustomerApp();
}

/// A release build made without production settings cannot reach any server,
/// so it says exactly which build settings are missing instead of failing
/// every request.
class _MisconfiguredBuild extends StatelessWidget {
  const _MisconfiguredBuild(this.problems);

  final List<String> problems;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text(
              'This build is not configured',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            for (final problem in problems) Text('• $problem'),
          ],
        ),
      ),
    ),
  );
}
