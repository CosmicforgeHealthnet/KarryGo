import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/karryam_theme.dart';
import 'karryam_icons.dart';
import 'karryam_kit.dart';

/// Scans, or takes by hand, the six-digit hand-over code on the customer's
/// screen. Pops with the digits.
///
/// Opens on the camera: the customer's app shows the code as a QR exactly so
/// nobody has to read digits aloud at the kerb. Typing it on the number pad
/// is the fallback.
class DriverCodeSheet extends StatefulWidget {
  const DriverCodeSheet({
    super.key,
    required this.title,
    required this.subtitle,
  });
  final String title, subtitle;
  @override
  State<DriverCodeSheet> createState() => _DriverCodeSheetState();
}

class _DriverCodeSheetState extends State<DriverCodeSheet> {
  static const _length = 6;
  final _scanner = MobileScannerController(autoStart: false);
  bool _manual = false;
  bool _submitted = false;
  String _digits = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _startCamera();
  }

  Future<void> _startCamera() async {
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _manual) return;
      await _scanner.start();
    } catch (_) {
      if (mounted && !_manual) {
        setState(() => _error = 'Camera unavailable. Enter the code instead.');
      }
    }
  }

  void _submit(String raw) {
    if (_submitted) return;
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length != _length) {
      setState(() => _error = 'Enter a six-digit code.');
      return;
    }
    _submitted = true;
    Navigator.pop(context, digits);
  }

  Future<void> _mode(bool manual) async {
    setState(() {
      _manual = manual;
      _error = null;
    });
    if (!manual) return _startCamera();
    try {
      await _scanner.stop();
    } catch (_) {}
  }

  void _type(String d) {
    if (_digits.length >= _length) return;
    setState(() {
      _digits += d;
      _error = null;
    });
  }

  void _delete() {
    if (_digits.isEmpty) return;
    setState(() => _digits = _digits.substring(0, _digits.length - 1));
  }

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    // A fixed top keeps the sheet from jumping between the two modes, and
    // leaves the map and its pickup callout visible above it.
    final top = math.min(330.kp, size.height * .28);
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        height: size.height - top - 12.kp - safe.bottom * .5,
        margin: EdgeInsets.fromLTRB(12.kp, 0, 12.kp, 12.kp + safe.bottom * .5),
        child: KarryamFloatingSheet(
          padding: EdgeInsets.fromLTRB(24.kp, 16.kp, 24.kp, 28.kp),
          child: Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: 8.kp),
                  Text(widget.title, style: KarryamType.h2(tokens.textPrimary)),
                  SizedBox(height: 6.kp),
                  Text(
                    widget.subtitle,
                    style: KarryamType.size(
                      18,
                      height: 1.45,
                      color: tokens.textSecondary,
                    ),
                  ),
                  SizedBox(height: 18.kp),
                  KarryamSegments<bool>(
                    options: const {false: 'Scan QR', true: 'Enter code'},
                    icons: const {false: KarryamIcons.scan},
                    selected: _manual,
                    onChanged: _mode,
                  ),
                  if (!_manual) ...[
                    SizedBox(height: 16.kp),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(24.kp),
                      child: SizedBox(
                        height: 420.kp,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            const ColoredBox(color: Colors.black),
                            MobileScanner(
                              controller: _scanner,
                              errorBuilder: (context, error, child) => Center(
                                child: Padding(
                                  padding: EdgeInsets.all(24.kp),
                                  child: Text(
                                    'Camera unavailable. Use Enter code.',
                                    textAlign: TextAlign.center,
                                    style: KarryamType.size(
                                      17,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                              onDetect: (capture) {
                                for (final barcode in capture.barcodes) {
                                  if (barcode.rawValue != null) {
                                    _submit(barcode.rawValue!);
                                    break;
                                  }
                                }
                              },
                            ),
                            IgnorePointer(
                              child: CustomPaint(
                                painter: _ScanFramePainter(tokens.accent),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: 14.kp),
                    Text(
                      'Hold steady. It scans on its own.',
                      textAlign: TextAlign.center,
                      style: KarryamType.size(16, color: tokens.textSecondary),
                    ),
                  ] else ...[
                    SizedBox(height: 18.kp),
                    Text(
                      'Six-digit code',
                      style: KarryamType.size(16, color: tokens.textSecondary),
                    ),
                    SizedBox(height: 10.kp),
                    Semantics(
                      label: 'Code, ${_digits.length} of $_length digits',
                      excludeSemantics: true,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: KarryamCodeBoxes(
                          length: _length,
                          digits: _digits,
                          gap: 10,
                          error: _error != null,
                        ),
                      ),
                    ),
                    SizedBox(height: 16.kp),
                    KarryamAction(
                      'Verify code',
                      height: 64,
                      onPressed: () => _submit(_digits),
                    ),
                    SizedBox(height: 14.kp),
                    KarryamKeypad(
                      keyHeight: 58,
                      onDigit: _type,
                      onBackspace: _delete,
                    ),
                  ],
                  if (_error != null)
                    Padding(
                      padding: EdgeInsets.only(top: 14.kp),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: KarryamType.size(16, color: tokens.danger),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Teal corner brackets around the target square and a scan line across it.
class _ScanFramePainter extends CustomPainter {
  const _ScanFramePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height) * .74;
    final r = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side,
      height: side,
    );
    final arm = side * .16;
    final radius = side * .05;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = side * .022
      ..strokeCap = StrokeCap.round;
    for (final (corner, dx, dy) in [
      (r.topLeft, 1.0, 1.0),
      (r.topRight, -1.0, 1.0),
      (r.bottomLeft, 1.0, -1.0),
      (r.bottomRight, -1.0, -1.0),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(corner.dx, corner.dy + dy * arm)
          ..lineTo(corner.dx, corner.dy + dy * radius)
          ..quadraticBezierTo(
            corner.dx,
            corner.dy,
            corner.dx + dx * radius,
            corner.dy,
          )
          ..lineTo(corner.dx + dx * arm, corner.dy),
        paint,
      );
    }
    final y = r.center.dy;
    final line = Rect.fromLTRB(
      r.left - side * .04,
      y - 1.5,
      r.right + side * .04,
      y + 1.5,
    );
    canvas.drawRect(
      line.inflate(6),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0),
            color.withValues(alpha: .35),
            color.withValues(alpha: 0),
          ],
        ).createShader(line.inflate(6)),
    );
    canvas.drawRect(
      line,
      Paint()
        ..shader = LinearGradient(
          colors: [
            color.withValues(alpha: 0),
            color,
            color.withValues(alpha: 0),
          ],
        ).createShader(line),
    );
  }

  @override
  bool shouldRepaint(_ScanFramePainter old) => old.color != color;
}
