import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../auth/state/customer_auth_controller.dart';
import 'customer_permission_artwork.dart';

const _navy = Color(0xFF092339);
const _teal = Color(0xFF00A3A3);
const _paper = Color(0xFFF8FAFA);

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.controller,
    this.onSourceChanged,
  });
  final CustomerAuthController controller;
  final ValueChanged<bool>? onSourceChanged;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pages = PageController();
  int _index = 0;
  bool _permissions = false;
  bool _notifications = false;
  bool _busy = false;
  String? _error;

  static const _stories = [
    (
      first: 'Life, with',
      second: 'less effort.',
      description: 'More time for you.',
      image: 'intro-everyday.jpg',
      action: 'See what you can do',
    ),
    (
      first: 'Need a ride?',
      second: 'Let\'s go.',
      description: 'Book a ride when you\'re ready to head out.',
      image: 'intro-ride.jpg',
      action: 'Explore more',
    ),
    (
      first: 'Sending',
      second: 'something?',
      description: 'Get your parcel on its way.',
      image: 'intro-send.jpg',
      action: 'Get started',
    ),
  ];

  /// The intro's own colours: the same in light and dark mode, like the
  /// photos they sit on.
  static const _panel = Color(0xFF13223F);
  static const _brightTeal = Color(0xFF00A3A3);

  Duration _motion(int ms) =>
      Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : ms);

  void _next() {
    if (_index == _stories.length - 1) {
      _startSetup();
    } else {
      _pages.nextPage(duration: _motion(320), curve: Curves.easeInOutCubic);
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _startSetup() => setState(() => _permissions = true);

  Future<void> _allow() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!widget.controller.isMock) {
        if (_notifications) {
          final status = await Permission.notification.status;
          if (status.isPermanentlyDenied) {
            await openAppSettings();
          } else {
            await Permission.notification.request();
          }
        } else {
          final status = await Permission.locationWhenInUse.status;
          if (status.isPermanentlyDenied) {
            await openAppSettings();
            return;
          }
          final result = await Permission.locationWhenInUse.request();
          if (!mounted) return;
          if (!result.isGranted && !result.isLimited) {
            setState(
              () => _error =
                  'Location is off. You can allow it in Settings or continue and choose your address later.',
            );
            return;
          }
          if (!await Geolocator.isLocationServiceEnabled()) {
            if (mounted) {
              setState(
                () => _error =
                    'Device location is off. Turn it on in Settings, or choose your address later.',
              );
            }
            return;
          }
        }
      }
      await _skipPermission();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'We could not open this permission. You can continue and set it up later.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _skipPermission() async {
    if (_notifications) {
      await widget.controller.completeOnboarding();
    } else if (mounted) {
      setState(() {
        _notifications = true;
        _error = null;
      });
    }
  }

  void _source() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: customerColor(
        context,
        _paper,
        role: CustomerColorRole.surface,
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Data source',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: customerColor(
                    context,
                    _navy,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Mock lets you try account setup without a server. Live uses your configured backend.',
                style: TextStyle(height: 1.5),
              ),
              const SizedBox(height: 16),
              for (final mock in [true, false])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    mock ? Icons.science_outlined : Icons.cloud_outlined,
                    color: customerColor(
                      context,
                      _navy,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                  title: Text(mock ? 'Mock' : 'Live'),
                  subtitle: Text(
                    mock
                        ? 'Offline onboarding preview'
                        : 'Connect to the server',
                  ),
                  trailing: widget.controller.isMock == mock
                      ? Icon(
                          Icons.check_circle,
                          color: customerColor(
                            context,
                            _teal,
                            role: CustomerColorRole.foreground,
                          ),
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(context);
                    if (mock != widget.controller.isMock) {
                      widget.onSourceChanged?.call(mock);
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: _permissions
        ? (Theme.of(context).brightness == Brightness.dark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: customerColor(context, _paper),
              )
        // The intro photos are bright teal: dark status icons on them, and
        // a navy navigation bar under the panel.
        : SystemUiOverlayStyle.dark.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: _panel,
            systemNavigationBarIconBrightness: Brightness.light,
          ),
    child: Scaffold(
      backgroundColor: _permissions
          ? customerColor(context, _paper, role: CustomerColorRole.surface)
          : _panel,
      body: AnimatedSwitcher(
        duration: _motion(320),
        child: _permissions ? _permissionStage() : _introduction(),
      ),
    ),
  );

  /// Photo on top, navy panel below, one button: the same on every slide.
  Widget _introduction() => Stack(
    key: const ValueKey('introduction'),
    children: [
      PageView.builder(
        key: const PageStorageKey('customer-introduction-pages'),
        controller: _pages,
        itemCount: _stories.length,
        onPageChanged: (index) => setState(() => _index = index),
        itemBuilder: (context, index) => _story(index),
      ),
      // Progress and Skip sit on the photo.
      SafeArea(
        bottom: false,
        child: SizedBox(
          height: 52,
          child: Stack(
            children: [
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(
                    _stories.length,
                    (i) => Semantics(
                      label: 'Introduction ${i + 1}',
                      selected: i == _index,
                      button: true,
                      child: InkResponse(
                        onTap: () => _pages.animateToPage(
                          i,
                          duration: _motion(320),
                          curve: Curves.easeInOutCubic,
                        ),
                        radius: 22,
                        child: SizedBox(
                          width: 34,
                          height: 44,
                          child: Center(
                            child: AnimatedContainer(
                              duration: _motion(200),
                              width: 26,
                              height: 6,
                              decoration: BoxDecoration(
                                color: i == _index
                                    ? _brightTeal
                                    : Colors.white.withValues(alpha: .85),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: TextButton(
                    onPressed: widget.controller.completeOnboarding,
                    style: TextButton.styleFrom(foregroundColor: _navy),
                    child: const Text(
                      'Skip',
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      // One button for every slide, pinned to the bottom of the panel.
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: SizedBox(
                  width: double.infinity,
                  height: MediaQuery.textScalerOf(context).scale(16) > 23
                      ? 72
                      : 58,
                  child: FilledButton(
                    onPressed: _next,
                    style: FilledButton.styleFrom(
                      backgroundColor: _brightTeal,
                      foregroundColor: _navy,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 30),
                          child: Text(
                            _stories[_index].action,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const Align(
                          alignment: Alignment.centerRight,
                          child: Icon(Icons.arrow_forward_rounded, size: 24),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _story(int index) {
    final story = _stories[index];
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 640;
        final photo = AnimatedBuilder(
          animation: _pages,
          builder: (context, child) {
            final page =
                _pages.positions.length == 1 &&
                    _pages.position.hasContentDimensions
                ? _pages.page ?? _index.toDouble()
                : _index.toDouble();
            // A gentle parallax: the photo moves a little slower than the page.
            final shift = MediaQuery.disableAnimationsOf(context)
                ? 0.0
                : (index - page).clamp(-1.0, 1.0) * -40;
            return Transform.translate(offset: Offset(shift, 0), child: child);
          },
          child: Image.asset(
            'assets/onboarding/${story.image}',
            fit: BoxFit.cover,
            alignment: Alignment.center,
            width: double.infinity,
            height: double.infinity,
            excludeFromSemantics: true,
          ),
        );
        final copy = Padding(
          padding: EdgeInsets.fromLTRB(28, compact ? 22 : 34, 28, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '${story.first}\n'),
                    TextSpan(
                      text: story.second,
                      style: const TextStyle(color: _brightTeal),
                    ),
                  ],
                ),
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: compact ? 32 : 38,
                  height: 1.12,
                  letterSpacing: -1,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                story.description,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 16,
                  height: 1.5,
                  color: Colors.white.withValues(alpha: .9),
                ),
              ),
            ],
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 63,
              child: ClipRRect(
                borderRadius: const BorderRadius.only(
                  bottomRight: Radius.circular(28),
                ),
                child: photo,
              ),
            ),
            Expanded(
              flex: 37,
              // Room at the bottom for the pinned button.
              child: SingleChildScrollView(
                padding: EdgeInsets.only(
                  bottom: 100 + MediaQuery.paddingOf(context).bottom,
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: SizedBox(width: double.infinity, child: copy),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _permissionStage() => SafeArea(
    key: const ValueKey('permissions'),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            if (_notifications) {
                              _notifications = false;
                            } else {
                              _permissions = false;
                            }
                            _error = null;
                          }),
                    icon: Icon(
                      Icons.arrow_back,
                      color: customerColor(
                        context,
                        _navy,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (widget.onSourceChanged != null)
                    IconButton(
                      tooltip: 'Data source',
                      onPressed: _busy ? null : _source,
                      icon: Icon(
                        Icons.tune,
                        color: customerColor(
                          context,
                          _navy,
                          role: CustomerColorRole.foreground,
                        ),
                        size: 21,
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: Duration(
                  milliseconds: MediaQuery.disableAnimationsOf(context)
                      ? 0
                      : 300,
                ),
                child: _permissionView(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: MediaQuery.textScalerOf(context).scale(16) > 23
                        ? 76
                        : 58,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: customerColor(
                          context,
                          _teal,
                          role: CustomerColorRole.surface,
                        ),
                        foregroundColor: customerColor(
                          context,
                          _navy,
                          role: CustomerColorRole.button,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      onPressed: _busy ? null : _allow,
                      child: _busy
                          ? SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: customerColor(
                                  context,
                                  _navy,
                                  role: CustomerColorRole.surface,
                                ),
                              ),
                            )
                          : Text(
                              _notifications
                                  ? 'Enable notifications'
                                  : 'Enable location',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _skipPermission,
                    child: Text(
                      'Not now',
                      style: TextStyle(
                        color: customerColor(
                          context,
                          _navy,
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _permissionView() => SingleChildScrollView(
    key: ValueKey(_notifications),
    padding: const EdgeInsets.fromLTRB(28, 20, 28, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 230,
          width: double.infinity,
          child: CustomerPermissionArtwork(notifications: _notifications),
        ),
        const SizedBox(height: 22),
        Text(
          _notifications ? 'Notifications' : 'Location access',
          style: TextStyle(
            fontSize: 35,
            height: 1.1,
            letterSpacing: -1.1,
            fontWeight: FontWeight.w700,
            color: customerColor(
              context,
              _navy,
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          _notifications
              ? 'Get updates about your rides, orders and deliveries. You choose what to allow.'
              : 'Use your location to make finding a pickup or delivery address easier. You can also choose an address yourself.',
          style: TextStyle(
            fontSize: 15,
            height: 1.65,
            color: customerColor(
              context,
              Color(0xFF586C74),
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
        if (widget.controller.isMock)
          Padding(
            padding: EdgeInsets.only(top: 18),
            child: Text(
              'Mock preview: device permissions will not be requested.',
              style: TextStyle(
                fontSize: 12,
                color: customerColor(
                  context,
                  Color(0xFF65777C),
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 18),
            child: Text(
              _error!,
              style: TextStyle(
                color: customerColor(
                  context,
                  Color(0xFFB54141),
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 13,
                height: 1.5,
              ),
            ),
          ),
      ],
    ),
  );
}
