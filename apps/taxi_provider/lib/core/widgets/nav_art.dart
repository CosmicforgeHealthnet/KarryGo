import 'karryam_icons.dart';

/// The navigation glyphs, drawn from the V7 board icon set.
enum KarryamNavArt {
  home(KarryamIcons.home),
  taxi(KarryamIcons.car),
  wallet(KarryamIcons.wallet),
  driver(KarryamIcons.user);

  const KarryamNavArt(this.icon);
  final KarryamIconData icon;
}
