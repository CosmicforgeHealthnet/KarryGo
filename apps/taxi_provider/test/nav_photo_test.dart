import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taxi_provider/core/theme/karryam_theme.dart';
import 'package:taxi_provider/core/widgets/karryam_icons.dart';
import 'package:taxi_provider/core/widgets/karryam_ui.dart';
import 'package:taxi_provider/core/widgets/nav_art.dart';

Widget _bar(String? photo) => MaterialApp(
  theme: karryamTheme(Brightness.dark),
  home: Scaffold(
    bottomNavigationBar: KarryamNavBar(
      selectedIndex: 0,
      onSelected: (_) {},
      items: [
        const KarryamNavItem(art: KarryamNavArt.home, label: 'Home'),
        KarryamNavItem(
          art: KarryamNavArt.driver,
          label: 'Profile',
          photoUrl: photo,
        ),
      ],
    ),
  ),
);

void main() {
  testWidgets('profile tab shows the driver photo when there is one', (
    t,
  ) async {
    await t.pumpWidget(_bar('https://example.com/me.jpg'));
    await t.pump(const Duration(seconds: 1));
    final profile = find.bySemanticsLabel('Profile');
    expect(
      find.descendant(
        of: find.byTooltip('Profile'),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
    expect(profile, findsOneWidget);
  });

  testWidgets('profile tab keeps the icon without a photo', (t) async {
    await t.pumpWidget(_bar(null));
    await t.pump(const Duration(seconds: 1));
    expect(
      find.descendant(
        of: find.byTooltip('Profile'),
        matching: find.byType(Image),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byTooltip('Profile'),
        matching: find.byWidgetPredicate(
          (w) => w is KarryamIcon && w.icon == KarryamIcons.user,
        ),
      ),
      findsOneWidget,
    );
  });
}
