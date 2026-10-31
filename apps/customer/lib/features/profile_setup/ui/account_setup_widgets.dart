import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/services.dart';

const setupInk = Color(0xFF092339);
const setupTeal = Color(0xFF00BFAE);
const setupPaper = Color(0xFFF8FAF8);

class AccountSetupScaffold extends StatelessWidget {
  const AccountSetupScaffold({
    super.key,
    required this.stage,
    required this.title,
    required this.description,
    required this.child,
    required this.action,
    this.onBack,
    this.secondary,
    this.busy = false,
    this.centerContent = false,
    this.illustration,
  });
  final int stage;
  final String title, description;
  final Widget child, action;
  final Widget? secondary;
  final VoidCallback? onBack;
  final bool busy;
  final bool centerContent;
  final Widget? illustration;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value:
        (Theme.of(context).brightness == Brightness.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark)
            .copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: customerColor(context, setupPaper),
            ),
    child: PopScope(
      canPop: onBack == null && !busy,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !busy) onBack?.call();
      },
      child: Scaffold(
        backgroundColor: customerColor(
          context,
          setupPaper,
          role: CustomerColorRole.surface,
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 24, 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 48,
                          height: 48,
                          child: onBack == null
                              ? null
                              : IconButton(
                                  tooltip: 'Back',
                                  onPressed: busy ? null : onBack,
                                  icon: Icon(
                                    Icons.arrow_back,
                                    color: customerColor(
                                      context,
                                      setupInk,
                                      role: CustomerColorRole.foreground,
                                    ),
                                  ),
                                ),
                        ),
                        const Spacer(),
                        for (var i = 0; i < 3; i++)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Container(
                              width: i == stage ? 30 : 12,
                              height: 4,
                              decoration: BoxDecoration(
                                color: customerColor(
                                  context,
                                  i <= stage
                                      ? setupTeal
                                      : const Color(0xFFDBE4E0),
                                  role: CustomerColorRole.surface,
                                ),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, viewport) => SingleChildScrollView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(26, 12, 26, 24),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: centerContent
                                ? (viewport.maxHeight - 36).clamp(
                                    0,
                                    double.infinity,
                                  )
                                : 0,
                          ),
                          child: Column(
                            mainAxisAlignment: centerContent
                                ? MainAxisAlignment.center
                                : MainAxisAlignment.start,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (illustration != null) ...[
                                Center(child: illustration!),
                                const SizedBox(height: 24),
                              ],
                              Text(
                                title,
                                textAlign: centerContent
                                    ? TextAlign.center
                                    : TextAlign.start,
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  color: customerColor(
                                    context,
                                    setupInk,
                                    role: CustomerColorRole.foreground,
                                  ),
                                  fontSize: 32,
                                  height: 1.12,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -1,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                description,
                                textAlign: centerContent
                                    ? TextAlign.center
                                    : TextAlign.start,
                                style: TextStyle(
                                  color: customerColor(
                                    context,
                                    const Color(0xFF5C707A),
                                    role: CustomerColorRole.foreground,
                                  ),
                                  fontSize: 14,
                                  height: 1.65,
                                ),
                              ),
                              if (!centerContent) const SizedBox(height: 28),
                              child,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        action,
                        if (secondary != null) ...[
                          const SizedBox(height: 8),
                          secondary!,
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class SetupAction extends StatelessWidget {
  const SetupAction({
    super.key,
    required this.label,
    this.onPressed,
    this.busy = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.textScalerOf(context).scale(16) > 23 ? 72 : 58,
    child: FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: customerColor(
          context,
          setupTeal,
          role: CustomerColorRole.surface,
        ),
        foregroundColor: customerColor(
          context,
          setupInk,
          role: CustomerColorRole.button,
        ),
        disabledBackgroundColor: customerColor(
          context,
          const Color(0xFFE0E7E3),
          role: CustomerColorRole.surface,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      child: busy
          ? SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: customerColor(
                  context,
                  setupInk,
                  role: CustomerColorRole.surface,
                ),
              ),
            )
          : Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
    ),
  );
}

class SetupError extends StatelessWidget {
  const SetupError(this.message, {super.key});
  final String? message;
  @override
  Widget build(BuildContext context) => message == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: customerColor(
                  context,
                  const Color(0xFFFFEEE8),
                  role: CustomerColorRole.surface,
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                message!,
                style: TextStyle(
                  color: customerColor(
                    context,
                    Color(0xFFA43E30),
                    role: CustomerColorRole.foreground,
                  ),
                  height: 1.5,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        );
}

InputDecoration setupField(BuildContext context, String label, {String? hint}) {
  final scheme = Theme.of(context).colorScheme;
  return InputDecoration(
    labelText: label,
    hintText: hint,
    floatingLabelBehavior: FloatingLabelBehavior.always,
    labelStyle: TextStyle(
      fontFamily: 'Inter',
      color: scheme.onSurface,
      fontSize: 14,
      fontWeight: FontWeight.w500,
    ),
    hintStyle: TextStyle(fontFamily: 'Inter', color: scheme.onSurfaceVariant),
    filled: true,
    fillColor: scheme.surface,
    contentPadding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(17),
      borderSide: BorderSide(color: scheme.outlineVariant),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(17),
      borderSide: BorderSide(color: scheme.outlineVariant),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(17),
      borderSide: BorderSide(color: scheme.primary, width: 1.5),
    ),
  );
}

class SetupSummary extends StatelessWidget {
  const SetupSummary({
    super.key,
    required this.label,
    required this.value,
    this.onEdit,
  });
  final String label, value;
  final VoidCallback? onEdit;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: customerColor(
                    context,
                    Color(0xFF73858D),
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                value,
                style: TextStyle(
                  fontSize: 15,
                  color: customerColor(
                    context,
                    setupInk,
                    role: CustomerColorRole.foreground,
                  ),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        if (onEdit != null)
          TextButton(
            onPressed: onEdit,
            child: Text(
              'Edit',
              style: TextStyle(
                color: customerColor(
                  context,
                  setupInk,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

String? setupErrorMessage(ApiException? error) {
  if (error == null) return null;
  if (error.fields.isNotEmpty) {
    return error.fields.map((field) => field.message).toSet().join('\n');
  }
  return error.message;
}
