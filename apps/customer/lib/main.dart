import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app/customer_app.dart';
import 'core/config/customer_app_config.dart';

void main() {
  final problems = kReleaseMode
      ? CustomerAppConfig.fromEnvironment().releaseProblems()
      : const <String>[];
  runApp(problems.isEmpty ? const CustomerExperience() : _MisconfiguredBuild(problems));
}

class CustomerExperience extends StatefulWidget {
  const CustomerExperience({super.key});
  @override
  State<CustomerExperience> createState() => _CustomerExperienceState();
}

class _CustomerExperienceState extends State<CustomerExperience> {
  bool _mock = !kReleaseMode && const bool.fromEnvironment('CUSTOMER_MOCK');
  int _revision = 0;
  @override
  Widget build(BuildContext context) => CustomerApp(
    key: ValueKey('$_mock:$_revision'),
    mock: _mock,
    onSourceChanged: (mock) => setState(() {
      _mock = mock;
      _revision++;
    }),
    onReplay: () => setState(() => _revision++),
  );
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
            const Text('This build is not configured',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            for (final problem in problems) Text('• $problem'),
          ],
        ),
      ),
    ),
  );
}
