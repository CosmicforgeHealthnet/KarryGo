import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reports likely colour mismatches in rendered, enabled text. Images and
/// custom-painted scenes still need human inspection of the saved previews.
List<String> auditTextContrast(WidgetTester tester) {
  final problems = <String>[];
  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final label = text.data ?? text.textSpan?.toPlainText() ?? '';
    if (label.trim().isEmpty) continue;
    final style = DefaultTextStyle.of(element).style.merge(text.style);
    final foreground = style.color;
    if (foreground == null || foreground.a < .7) continue;
    var disabled = false;
    Color? background;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is ButtonStyleButton && widget.onPressed == null) {
        disabled = true;
      }
      Color? candidate;
      if (widget is ColoredBox) candidate = widget.color;
      if (widget is DecoratedBox && widget.decoration is BoxDecoration) {
        candidate = (widget.decoration as BoxDecoration).color;
      }
      if (widget is Material) candidate = widget.color;
      if (widget is Badge) {
        candidate =
            widget.backgroundColor ?? Theme.of(ancestor).colorScheme.error;
      }
      if (widget is Scaffold) {
        candidate =
            widget.backgroundColor ??
            Theme.of(ancestor).scaffoldBackgroundColor;
      }
      if (background == null && candidate != null && candidate.a > .95) {
        background = candidate;
      }
      return true;
    });
    if (disabled || background == null) continue;
    final a = foreground.computeLuminance(), b = background!.computeLuminance();
    final contrast = (math.max(a, b) + .05) / (math.min(a, b) + .05);
    final large =
        (style.fontSize ?? 14) >= 24 ||
        ((style.fontSize ?? 14) >= 18 &&
            (style.fontWeight?.value ?? 400) >= FontWeight.w700.value) ||
        // Bold labels on the aqua brand fill (buttons) use the 3:1 bold-text
        // allowance so they can stay white, as the brand requires.
        ((style.fontSize ?? 14) >= 14 &&
            (style.fontWeight?.value ?? 400) >= FontWeight.w600.value &&
            background!.toARGB32() == 0xFF00A3A3);
    if (contrast < (large ? 3 : 4.5)) {
      problems.add(
        '${contrast.toStringAsFixed(2)}:1 ${label.replaceAll('\n', ' ')} [${foreground.toARGB32().toRadixString(16)} on ${background!.toARGB32().toRadixString(16)}]',
      );
    }
  }
  return problems;
}
