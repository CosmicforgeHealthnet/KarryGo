import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../auth/state/customer_auth_controller.dart';
import 'account_setup_widgets.dart';

class AllSetScreen extends StatelessWidget {
  const AllSetScreen({
    super.key,
    required this.controller,
    required this.state,
    this.onReplay,
    this.onGoLive,
  });
  final CustomerAuthController controller;
  final CustomerAuthState state;
  final VoidCallback? onReplay, onGoLive;

  @override
  Widget build(BuildContext context) {
    final saved = state.status == CustomerAuthStatus.setupComplete;
    if (saved) {
      return AccountSetupScaffold(
        stage: 2,
        title: 'You\'re all set.',
        description: controller.isMock
            ? 'Your details are saved for this Mock session.'
            : 'Your details are saved. Welcome to Karryam.',
        action: SetupAction(
          label: 'Go to home',
          onPressed: controller.completeSetup,
        ),
        secondary: controller.isMock
            ? TextButton(
                onPressed: onGoLive,
                child: Text(
                  'Switch to Live',
                  style: TextStyle(
                    color: customerColor(
                      context,
                      setupInk,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              )
            : null,
        centerContent: true,
        illustration: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: Duration(
            milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 650,
          ),
          curve: Curves.easeOutCubic,
          builder: (context, value, child) => SizedBox(
            height: 190,
            width: 220,
            child: CustomPaint(painter: _SavedArtwork(progress: value)),
          ),
        ),
        child: const SizedBox.shrink(),
      );
    }
    return AccountSetupScaffold(
      stage: 2,
      title: 'Looking good.',
      description: 'Check your details before you finish.',
      busy: state.isLoading,
      onBack: controller.goToPhotoUpload,
      action: SetupAction(
        label: 'Finish setup',
        busy: state.isLoading,
        onPressed: controller.finishProfileSetup,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            decoration: BoxDecoration(
              color: customerColor(
                context,
                Colors.white,
                role: CustomerColorRole.surface,
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: customerColor(
                  context,
                  const Color(0xFFE0E7E3),
                  role: CustomerColorRole.border,
                ),
              ),
            ),
            child: Column(
              children: [
                SetupSummary(
                  label: 'Name',
                  value: state.profileName,
                  onEdit: state.isLoading
                      ? null
                      : controller.goToProfileDetails,
                ),
                Divider(
                  height: 1,
                  color: customerColor(
                    context,
                    Color(0xFFE5EBE7),
                    role: CustomerColorRole.border,
                  ),
                ),
                SetupSummary(
                  label: state.email.isNotEmpty
                      ? 'Email address'
                      : 'Phone number',
                  value: state.email.isNotEmpty ? state.email : state.phone,
                ),
                Divider(
                  height: 1,
                  color: customerColor(
                    context,
                    Color(0xFFE5EBE7),
                    role: CustomerColorRole.border,
                  ),
                ),
                SetupSummary(
                  label: 'Profile photo',
                  value: state.hasProfilePhoto ? 'Photo added' : 'Not added',
                  onEdit: state.isLoading ? null : controller.goToPhotoUpload,
                ),
              ],
            ),
          ),
          SetupError(setupErrorMessage(state.error)),
        ],
      ),
    );
  }
}

class _SavedArtwork extends CustomPainter {
  const _SavedArtwork({required this.progress});
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-.09 * progress);
    final ticket = Path()
      ..moveTo(-70, -65)
      ..lineTo(51, -65)
      ..lineTo(73, -43)
      ..lineTo(73, 61)
      ..quadraticBezierTo(73, 75, 58, 75)
      ..lineTo(-58, 75)
      ..quadraticBezierTo(-73, 75, -73, 60)
      ..lineTo(-73, -49)
      ..quadraticBezierTo(-73, -65, -70, -65)
      ..close();
    canvas.drawShadow(ticket, setupInk.withValues(alpha: .12), 12, true);
    canvas.drawPath(ticket, Paint()..color = const Color(0xFFE0EEE5));
    canvas.drawPath(
      Path()
        ..moveTo(51, -65)
        ..lineTo(51, -44)
        ..lineTo(73, -43)
        ..close(),
      Paint()..color = const Color(0xFFA6D8C7),
    );
    final check = Path()
      ..moveTo(-29, 1)
      ..lineTo(-7, 23)
      ..lineTo(33, -22);
    for (final metric in check.computeMetrics()) {
      canvas.drawPath(
        metric.extractPath(0, metric.length * progress),
        Paint()
          ..color = setupTeal
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    canvas.restore();
    for (final point in [
      Offset(22, 45),
      Offset(size.width - 23, 53),
      Offset(size.width - 30, 155),
    ]) {
      canvas.drawRect(
        Rect.fromCenter(center: point, width: 6, height: 6),
        Paint()..color = const Color(0xFFA99BE8).withValues(alpha: progress),
      );
    }
  }

  @override
  bool shouldRepaint(_SavedArtwork oldDelegate) =>
      oldDelegate.progress != progress;
}
