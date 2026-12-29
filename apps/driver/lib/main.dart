import 'package:dispatch_provider/core/theme/theme_controller.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app/driver_app.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _startFirebase();
  // The bike delivery mode's light/dark choice, read before the first frame
  // so that mode opens without a flash.
  final dispatchTheme = ThemeController();
  await dispatchTheme.load();
  runApp(DriverApp(dispatchTheme: dispatchTheme));
}

/// Starts Firebase with Karryam Driver's own app keys before any mode runs.
/// The modes find it already started and use it as it is. Release builds
/// report crashes to Crashlytics. A platform without Firebase config starts
/// without it: push falls back to each mode's polling.
Future<void> _startFirebase() async {
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  } catch (error) {
    if (kDebugMode) debugPrint('firebase init skipped: $error');
    return;
  }
  try {
    final crashlytics = FirebaseCrashlytics.instance;
    await crashlytics.setCrashlyticsCollectionEnabled(!kDebugMode);
    FlutterError.onError = crashlytics.recordFlutterFatalError;
    PlatformDispatcher.instance.onError = (error, stack) {
      crashlytics.recordError(error, stack, fatal: true);
      return true;
    };
  } catch (error) {
    if (kDebugMode) debugPrint('crash reporting unavailable: $error');
  }
}
