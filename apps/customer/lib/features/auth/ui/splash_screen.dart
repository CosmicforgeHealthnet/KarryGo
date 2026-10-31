import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});
  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light,
    child: Scaffold(
      backgroundColor: customerColor(
        context,
        Color(0xFF092339),
        role: CustomerColorRole.surface,
      ),
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: Image(
            image: AssetImage('assets/branding/karryam-logo.png'),
            width: 220,
            semanticLabel: 'Karryam',
          ),
        ),
      ),
    ),
  );
}
