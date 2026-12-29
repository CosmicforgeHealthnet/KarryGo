import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:dispatch_provider/core/theme/theme_controller.dart';
import 'package:flutter/material.dart';

import '../core/driver_config.dart';
import '../features/account/data/driver_api.dart';
import '../features/account/data/driver_session_store.dart';
import '../features/account/state/driver_account_controller.dart';
import '../features/account/ui/code_screen.dart';
import '../features/account/ui/home_screen.dart';
import '../features/account/ui/shell_theme.dart';
import '../features/account/ui/sign_in_screen.dart';
import '../features/account/ui/splash_screen.dart';
import '../features/modes/mode_host_view.dart';

/// Karryam Driver: one sign-in, then the mode picker, then the chosen mode's
/// own app. While a mode is open it is the whole screen; leaving it brings
/// the picker back.
class DriverApp extends StatefulWidget {
  const DriverApp({super.key, required this.dispatchTheme, this.account});

  final ThemeController dispatchTheme;

  /// Injected by tests; production builds construct their own.
  final DriverAccountController? account;

  @override
  State<DriverApp> createState() => _DriverAppState();
}

class _DriverAppState extends State<DriverApp> {
  late final DriverApi? _api;
  late final DriverAccountController _account;

  @override
  void initState() {
    super.initState();
    if (widget.account != null) {
      _api = null;
      _account = widget.account!;
      return;
    }
    final config = DriverConfig.fromEnvironment();
    _api = DriverApi(
      config: ApiCoreConfig(baseUrl: config.driverApiBaseUrl),
      walletConfig: ApiCoreConfig(baseUrl: config.walletApiBaseUrl),
    );
    _account = DriverAccountController(api: _api!, store: SecureDriverSessionStore());
    _account.initialize();
  }

  @override
  void dispose() {
    if (widget.account == null) _account.dispose();
    _api?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _account,
      builder: (context, _) {
        final mode = _account.openMode;
        if (mode != null) {
          return ModeHostView(
            key: ValueKey('${mode.wire}#${_account.modeGeneration}'),
            line: mode,
            account: _account,
            dispatchTheme: widget.dispatchTheme,
          );
        }
        return MaterialApp(
          title: 'Karryam Driver',
          debugShowCheckedModeBanner: false,
          theme: shellTheme(),
          home: switch (_account.status) {
            DriverAuthStatus.checking => const DriverSplashScreen(),
            DriverAuthStatus.signedOut => DriverSignInScreen(account: _account),
            DriverAuthStatus.codeSent => DriverCodeScreen(account: _account),
            DriverAuthStatus.signedIn => DriverHomeScreen(account: _account),
          },
        );
      },
    );
  }
}
