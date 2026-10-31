import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app/customer_app.dart';

void main() => runApp(const CustomerExperience());

class CustomerExperience extends StatefulWidget {
  const CustomerExperience({super.key});
  @override
  State<CustomerExperience> createState() => _CustomerExperienceState();
}

class _CustomerExperienceState extends State<CustomerExperience> {
  bool _mock =
      !kReleaseMode &&
      const bool.fromEnvironment('CUSTOMER_MOCK', defaultValue: true);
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
