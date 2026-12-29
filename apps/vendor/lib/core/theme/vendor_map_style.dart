import 'package:flutter/material.dart';

/// The same dark map look as the customer app, so maps follow dark mode.
const vendorDarkMapStyle =
    '[{"elementType":"geometry","stylers":[{"color":"#1c1e22"}]},{"elementType":"labels.text.fill","stylers":[{"color":"#b7bbc3"}]},{"elementType":"labels.text.stroke","stylers":[{"color":"#1c1e22"}]},{"featureType":"road","elementType":"geometry","stylers":[{"color":"#3b3f46"}]},{"featureType":"water","elementType":"geometry","stylers":[{"color":"#10232d"}]},{"featureType":"poi","elementType":"labels","stylers":[{"visibility":"off"}]}]';

/// The map style for the current theme: dark in dark mode, Google's default
/// otherwise.
String? vendorMapStyle(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? vendorDarkMapStyle : null;
