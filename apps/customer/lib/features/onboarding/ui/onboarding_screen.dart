import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../auth/state/customer_auth_controller.dart';
import 'customer_permission_artwork.dart';

const _navy = Color(0xFF092339);
const _teal = Color(0xFF00BFAE);
const _paper = Color(0xFFF8FAF8);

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
      accent: 'Life,',
      title: ' with\nless effort.',
      description: 'More time for you.',
      image: 'ribbon-everyday.png',
    ),
    (
      accent: 'Need a ride?',
      title: '\nLet\'s go.',
      description: 'Book a ride when you\'re ready to head out.',
      image: 'ribbon-ride.png',
    ),
    (
      accent: 'Sending',
      title: '\nsomething?',
      description: 'Get your parcel on its way.',
      image: 'ribbon-send.png',
    ),
  ];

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
    value:
        (Theme.of(context).brightness == Brightness.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark)
            .copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: customerColor(context, _paper),
            ),
    child: Scaffold(
      backgroundColor: customerColor(
        context,
        _paper,
        role: CustomerColorRole.surface,
      ),
      body: AnimatedSwitcher(
        duration: Duration(
          milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 320,
        ),
        child: _permissions ? _permissionStage() : _introduction(),
      ),
    ),
  );

  Widget _introduction() => SafeArea(
    key: const ValueKey('introduction'),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                height: 52,
                child: Stack(
                  children: [
                    Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: List.generate(
                          3,
                          (i) => Semantics(
                            label: 'Introduction ${i + 1}',
                            selected: i == _index,
                            button: true,
                            child: InkResponse(
                              onTap: () => _pages.animateToPage(
                                i,
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 320),
                                curve: Curves.easeInOutCubic,
                              ),
                              radius: 22,
                              child: SizedBox(
                                width: 24,
                                height: 44,
                                child: Center(
                                  child: AnimatedContainer(
                                    duration: Duration(
                                      milliseconds:
                                          MediaQuery.disableAnimationsOf(
                                            context,
                                          )
                                          ? 0
                                          : 160,
                                    ),
                                    width: i == _index ? 8 : 6,
                                    height: i == _index ? 8 : 6,
                                    decoration: BoxDecoration(
                                      color: customerColor(
                                        context,
                                        i == _index
                                            ? _teal
                                            : const Color(0xFFD4DBD8),
                                        role: CustomerColorRole.surface,
                                      ),
                                      shape: BoxShape.circle,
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
                      child: TextButton(
                        onPressed: widget.controller.completeOnboarding,
                        child: Text(
                          'Skip',
                          style: TextStyle(
                            color: customerColor(
                              context,
                              _navy,
                              role: CustomerColorRole.foreground,
                            ),
                            fontFamily: 'Inter',
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ),
                    if (widget.onSourceChanged != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton(
                          tooltip: 'Data source',
                          onPressed: _source,
                          icon: Icon(
                            widget.controller.isMock
                                ? Icons.science_outlined
                                : Icons.cloud_outlined,
                            color: customerColor(
                              context,
                              _navy,
                              role: CustomerColorRole.foreground,
                            ),
                            size: 20,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: PageView.builder(
                key: const PageStorageKey('customer-introduction-pages'),
                controller: _pages,
                itemCount: _stories.length,
                onPageChanged: (index) => setState(() => _index = index),
                itemBuilder: (context, index) => _story(index),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: MediaQuery.textScalerOf(context).scale(16) > 23
                        ? 72
                        : 58,
                    child: FilledButton(
                      onPressed: () {
                        if (_index == _stories.length - 1) {
                          _startSetup();
                        } else {
                          _pages.nextPage(
                            duration: Duration(
                              milliseconds:
                                  MediaQuery.disableAnimationsOf(context)
                                  ? 0
                                  : 320,
                            ),
                            curve: Curves.easeInOutCubic,
                          );
                        }
                      },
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
                          borderRadius: BorderRadius.circular(29),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              switch (_index) {
                                0 => 'See what you can do',
                                1 => 'Explore more',
                                _ => 'Get started',
                              },
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          SizedBox(width: 16),
                          Icon(Icons.arrow_forward, size: 21),
                        ],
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

  Widget _story(int index) {
    final story = _stories[index];
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 520;
        final largeText = MediaQuery.textScalerOf(context).scale(16) > 23;
        final heading = Padding(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: story.accent,
                  style: TextStyle(
                    color: customerColor(
                      context,
                      _teal,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
                TextSpan(text: story.title),
              ],
            ),
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: compact ? 39 : 49,
              height: 1.04,
              letterSpacing: -1.8,
              fontWeight: FontWeight.w700,
              color: customerColor(
                context,
                _navy,
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
        );
        final art = AnimatedBuilder(
          animation: _pages,
          builder: (context, child) {
            final page =
                _pages.positions.length == 1 &&
                    _pages.position.hasContentDimensions
                ? _pages.page ?? _index.toDouble()
                : _index.toDouble();
            final shift = MediaQuery.disableAnimationsOf(context)
                ? 0.0
                : (index - page).clamp(-1.0, 1.0) * 14;
            return Transform.translate(offset: Offset(shift, 0), child: child);
          },
          child: Image.asset(
            'assets/onboarding/${story.image}',
            fit: BoxFit.contain,
            alignment: Alignment.center,
            excludeFromSemantics: true,
          ),
        );
        final copy = Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              story.description,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 15,
                height: 1.5,
                color: customerColor(
                  context,
                  _navy,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          ),
        );
        if (largeText) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading,
                SizedBox(height: compact ? 260 : 360, child: art),
                copy,
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            heading,
            Expanded(child: art),
            copy,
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
