import 'package:dispatch_provider/app/dispatch_provider_app.dart';
import 'package:dispatch_provider/core/theme/theme_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:karryam_driver_host/karryam_driver_host.dart';
import 'package:taxi_provider/app/taxi_provider_app.dart';
import 'package:truck_provider/app/truck_provider_app.dart';

import '../account/models/driver_models.dart';
import '../account/state/driver_account_controller.dart';
import 'mode_asset_bundle.dart';

/// The Dart package each mode's app lives in.
String modePackage(DriverLine line) => switch (line) {
  DriverLine.taxi => 'taxi_provider',
  DriverLine.dispatch => 'dispatch_provider',
  DriverLine.hauling => 'truck_provider',
};

/// Runs one mode's app, signed in through the driver account. The mode keeps
/// its own look, screens and controllers; it reaches the host through
/// [DriverModeHostScope] and finds its images through [ModeAssetBundle].
class ModeHostView extends StatefulWidget {
  const ModeHostView({
    super.key,
    required this.line,
    required this.account,
    required this.dispatchTheme,
  });

  final DriverLine line;
  final DriverAccountController account;

  /// The bike delivery mode's light/dark choice, loaded before the first
  /// frame so it opens without a flash.
  final ThemeController dispatchTheme;

  @override
  State<ModeHostView> createState() => _ModeHostViewState();
}

class _ModeHostViewState extends State<ModeHostView> {
  late final DriverModeHost _host = AccountModeHost(widget.account, widget.line);
  late final ModeAssetBundle _bundle = ModeAssetBundle(modePackage(widget.line));

  @override
  Widget build(BuildContext context) {
    final app = switch (widget.line) {
      DriverLine.taxi => TaxiProviderApp(host: _host),
      DriverLine.dispatch => DispatchProviderApp(
        themeController: widget.dispatchTheme,
        host: _host,
      ),
      DriverLine.hauling => TruckProviderApp(host: _host),
    };
    return DriverModeHostScope(
      host: _host,
      child: DefaultAssetBundle(bundle: _bundle, child: app),
    );
  }
}

/// A mode's view of the driver account.
class AccountModeHost implements DriverModeHost {
  AccountModeHost(this._account, this._line);

  final DriverAccountController _account;
  final DriverLine _line;

  @override
  String get serviceLine => _line.wire;

  @override
  Future<ModeGrant> grant({bool renew = false}) =>
      _account.grant(_line, renew: renew);

  @override
  void leave({String? message}) => _account.leaveMode(message: message);

  @override
  Future<void> signOut() => _account.signOut();
}
