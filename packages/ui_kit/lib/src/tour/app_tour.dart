import 'package:flutter/material.dart';
import 'package:showcaseview/showcaseview.dart';

/// Colours used to theme the first-login coach-mark tooltips.
///
/// Supplied per app so the spotlight tour matches each app's brand palette.
/// Only [tooltipBackground] and [tooltipText] are required; the action colours
/// fall back to sensible defaults derived from those two.
class TourTheme {
  const TourTheme({
    required this.tooltipBackground,
    required this.tooltipText,
    this.actionColor,
    this.skipTextColor,
    this.overlayColor = const Color(0xFF05124D),
    this.overlayOpacity = 0.78,
  });

  /// Background of the tooltip bubble (also the text colour of the Next pill).
  final Color tooltipBackground;

  /// Title/description text colour inside the tooltip.
  final Color tooltipText;

  /// Fill of the "Next" pill. Defaults to [tooltipText].
  final Color? actionColor;

  /// "Skip" label colour. Defaults to [tooltipText].
  final Color? skipTextColor;

  /// Colour the rest of the screen is dimmed with while a step is shown.
  final Color overlayColor;

  /// Opacity of the dimming overlay (0..1).
  final double overlayOpacity;
}

/// Persistence for "has this tour already been shown".
///
/// Implemented per app against that app's existing local-storage backend
/// (secure storage or shared preferences) so the first-login tour runs once.
abstract interface class TourStore {
  Future<bool> hasSeen(String tourId);
  Future<void> markSeen(String tourId);
  Future<void> reset(String tourId);
}

/// In-memory [TourStore] for tests and as a safe default that disables the
/// auto-start (pass a set already containing the tour id to mark it "seen").
class MemoryTourStore implements TourStore {
  MemoryTourStore({Set<String>? seen}) : _seen = seen ?? <String>{};

  final Set<String> _seen;

  @override
  Future<bool> hasSeen(String tourId) async => _seen.contains(tourId);

  @override
  Future<void> markSeen(String tourId) async {
    _seen.add(tourId);
  }

  @override
  Future<void> reset(String tourId) async {
    _seen.remove(tourId);
  }
}

/// Wraps a real on-screen widget so it can be spotlighted as a tour step.
///
/// [tourKey] must be the same [GlobalKey] that is passed, in order, to
/// [AppTourController.start] / [AppTourController.autoStartIfFirstTime].
class TourTarget extends StatelessWidget {
  const TourTarget({
    super.key,
    required this.tourKey,
    required this.title,
    required this.description,
    required this.theme,
    required this.child,
    this.scope,
    this.targetBorderRadius,
    this.targetPadding = const EdgeInsets.all(6),
    this.disableTargetTap = true,
  });

  final GlobalKey tourKey;
  final String title;
  final String description;
  final TourTheme theme;
  final Widget child;

  /// The `showcaseview` scope this target belongs to — pass
  /// [AppTourController.scope] so the target binds to the right tour even if
  /// another scope is momentarily the active one.
  final String? scope;
  final BorderRadius? targetBorderRadius;
  final EdgeInsets targetPadding;

  /// When true (default) tapping the highlighted widget does not fire its own
  /// gesture — it just advances. Keeps the tour from, e.g., opening a sheet.
  final bool disableTargetTap;

  @override
  Widget build(BuildContext context) {
    return Showcase(
      key: tourKey,
      scope: scope,
      title: title,
      description: description,
      tooltipBackgroundColor: theme.tooltipBackground,
      textColor: theme.tooltipText,
      titleTextStyle: TextStyle(
        color: theme.tooltipText,
        fontSize: 16,
        fontWeight: FontWeight.w800,
      ),
      descTextStyle: TextStyle(
        color: theme.tooltipText.withValues(alpha: 0.72),
        fontSize: 14,
        height: 1.4,
      ),
      tooltipPadding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      tooltipBorderRadius: BorderRadius.circular(18),
      targetBorderRadius: targetBorderRadius,
      targetPadding: targetPadding,
      disableDefaultTargetGestures: disableTargetTap,
      child: child,
    );
  }
}

/// Coordinates the first-login spotlight tour and later replays for one screen.
///
/// Owns a `showcaseview` scope. The host screen (the tabbed home shell) calls
/// [register] in `initState`, [disposeScope] in `dispose`, and
/// [autoStartIfFirstTime] once after the first frame. A separate screen (e.g.
/// Profile) that wants to replay calls [requestReplay]; the host listens via
/// [ChangeNotifier], reads [takeReplayRequest], switches to the right tab and
/// calls [start].
class AppTourController extends ChangeNotifier {
  AppTourController({
    required this.store,
    required this.tourId,
    String? scope,
  }) : scope = scope ?? tourId;

  final TourStore store;

  /// Identity persisted in [store]. Bump the suffix (e.g. `.v2`) to re-show the
  /// tour to everyone after a meaningful home-screen redesign.
  final String tourId;

  /// `showcaseview` registration scope — unique per host screen.
  final String scope;

  ShowcaseView? _view;
  bool _replayRequested = false;

  /// Registers the branded tour scope. Safe to call once per screen lifetime.
  void register(TourTheme theme, {VoidCallback? onFinish}) {
    _view ??= ShowcaseView.register(
      scope: scope,
      overlayColor: theme.overlayColor,
      overlayOpacity: theme.overlayOpacity,
      blurValue: 0,
      disableBarrierInteraction: true,
      enableAutoScroll: true,
      skipIfTargetNotPresent: true,
      onFinish: onFinish,
      globalTooltipActionConfig: const TooltipActionConfig(
        position: TooltipActionPosition.inside,
        alignment: MainAxisAlignment.spaceBetween,
        actionGap: 12,
        gapBetweenContentAndAction: 14,
      ),
      globalTooltipActions: [
        TooltipActionButton(
          type: TooltipDefaultActionType.skip,
          name: 'Skip',
          backgroundColor: Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          textStyle: TextStyle(
            color: theme.skipTextColor ?? theme.tooltipText,
            fontWeight: FontWeight.w600,
          ),
        ),
        TooltipActionButton(
          type: TooltipDefaultActionType.next,
          name: 'Next',
          backgroundColor: theme.actionColor ?? theme.tooltipText,
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          textStyle: TextStyle(
            color: theme.tooltipBackground,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  /// Re-registers with a new look (e.g. the app switched to dark mode).
  void updateTheme(TourTheme theme, {VoidCallback? onFinish}) {
    disposeScope();
    register(theme, onFinish: onFinish);
  }

  /// Tears the scope down. Call from the host screen's `dispose`.
  void disposeScope() {
    _view?.unregister();
    _view = null;
  }

  /// Runs the tour the first time only, then records that it has been seen.
  Future<void> autoStartIfFirstTime(List<GlobalKey> keys) async {
    if (keys.isEmpty || _view == null) return;
    if (await store.hasSeen(tourId)) return;
    await store.markSeen(tourId);
    start(keys);
  }

  /// Starts (or replays) the tour across [keys] in order.
  void start(List<GlobalKey> keys) {
    if (keys.isEmpty) return;
    _view?.startShowCase(keys);
  }

  /// Asked by another screen (Profile) to replay the tour on the host screen.
  void requestReplay() {
    _replayRequested = true;
    notifyListeners();
  }

  /// Consumes a pending replay request. Returns true at most once per request.
  bool takeReplayRequest() {
    final requested = _replayRequested;
    _replayRequested = false;
    return requested;
  }

  /// Clears the "seen" flag (used by tests / a manual reset).
  Future<void> resetSeen() => store.reset(tourId);
}
