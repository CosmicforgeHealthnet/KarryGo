/// The link between the Karryam Driver app and the modes it hosts.
///
/// Each mode (taxi, bike delivery, haulage) is a complete app of its own. Run
/// on its own it signs the driver in itself. Run inside Karryam Driver it is
/// given a [DriverModeHost] instead: the driver has already signed in once,
/// and the host hands the mode an access token of the mode's own kind
/// ([ModeGrant]) whenever it needs one. Signing out and going back to the
/// sign-in screen are the host's to do.
library;

export 'src/driver_mode_host.dart';
