import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart'
    show FuelPriceEntry, FuelType;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/motion/karryam_motion.dart';
import '../../core/theme/karryam_theme.dart';
import '../../core/widgets/karryam_icons.dart';
import '../../core/widgets/karryam_kit.dart';

/// Asks for the day's fuel price at most once a day: the first time the driver
/// goes online. Dismissing it counts, so "Not today" means not until tomorrow.
class FuelPromptSchedule {
  static const _key = 'fuel_prompt_day';

  static String _today(DateTime now) =>
      '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

  /// Whether today's prompt is still due; marks it shown when it is. Storage
  /// failures never prompt, so a broken store cannot nag.
  static Future<bool> claimToday({DateTime? now}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final today = _today(now ?? DateTime.now());
      if (prefs.getString(_key) == today) return false;
      await prefs.setString(_key, today);
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Opens the fuel price sheet. [report] sends the entry and returns an error
/// message or null.
Future<void> showFuelPriceSheet(
  BuildContext context, {
  required Future<String?> Function(FuelPriceEntry) report,
  bool prompted = false,
}) async {
  final sent = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    showDragHandle: false,
    barrierColor: const Color(0x59000000),
    sheetAnimationStyle: KarryamMotion.reduced(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (_) => KarryamFuelSheet(onSubmit: report, prompted: prompted),
  );
  if (sent == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Thanks! Your fuel price was sent.')),
    );
  }
}

/// What did the driver pay for fuel today? Pops `true` once sent and null
/// when dismissed.
class KarryamFuelSheet extends StatefulWidget {
  const KarryamFuelSheet({
    super.key,
    required this.onSubmit,
    this.prompted = false,
  });

  final Future<String?> Function(FuelPriceEntry entry) onSubmit;

  /// Shown unasked when the driver went online, rather than opened by them.
  final bool prompted;

  @override
  State<KarryamFuelSheet> createState() => _KarryamFuelSheetState();
}

class _KarryamFuelSheetState extends State<KarryamFuelSheet> {
  FuelType _fuel = FuelType.petrol;
  final _price = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  int? get _priceKobo {
    final naira = int.tryParse(_price.text.replaceAll(',', '').trim());
    return naira == null ? null : naira * 100;
  }

  bool get _valid {
    final kobo = _priceKobo;
    return kobo != null && kobo >= 10000 && kobo <= 1000000;
  }

  Future<void> _submit() async {
    final kobo = _priceKobo;
    if (!_valid || kobo == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onSubmit(
      FuelPriceEntry(fuelType: _fuel, pricePerLitreKobo: kobo),
    );
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final problem = _price.text.isNotEmpty && !_valid
        ? 'Enter between ₦100 and ₦10,000.'
        : _error;
    final priceStyle = KarryamType.size(
      26,
      weight: FontWeight.w700,
      color: tokens.textPrimary,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        12.kp,
        0,
        12.kp,
        12.kp + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: KarryamFloatingSheet(
        padding: EdgeInsets.fromLTRB(24.kp, 16.kp, 24.kp, 24.kp),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: KarryamHalo(
                size: 96,
                child: KarryamIcon(
                  KarryamIcons.fuel,
                  size: 38.kp,
                  color: tokens.accent,
                  strokeWidth: 2,
                ),
              ),
            ),
            SizedBox(height: 14.kp),
            Text(
              'What did you pay for fuel today?',
              textAlign: TextAlign.center,
              style: KarryamType.h2(tokens.textPrimary),
            ),
            SizedBox(height: 8.kp),
            Text(
              'Your price helps keep fares fair in your area.',
              textAlign: TextAlign.center,
              style: KarryamType.size(17, color: tokens.textSecondary),
            ),
            SizedBox(height: 20.kp),
            KarryamSegments<FuelType>(
              options: {for (final f in FuelType.values) f: f.label},
              selected: _fuel,
              onChanged: (f) {
                if (!_busy) setState(() => _fuel = f);
              },
            ),
            Padding(
              padding: EdgeInsets.only(top: 18.kp, bottom: 10.kp),
              child: Text(
                'Price per litre',
                style: KarryamType.size(16, color: tokens.textSecondary),
              ),
            ),
            Container(
              constraints: BoxConstraints(minHeight: 70.kp),
              padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 14.kp),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(18.kp),
                border: Border.all(
                  color: problem != null ? tokens.danger : tokens.accent,
                  width: 1.5,
                ),
              ),
              child: Row(
                children: [
                  Text('₦', style: priceStyle),
                  Expanded(
                    child: TextField(
                      controller: _price,
                      enabled: !_busy,
                      autofocus: !widget.prompted,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(5),
                        const _ThousandsFormatter(),
                      ],
                      onChanged: (_) => setState(() => _error = null),
                      onSubmitted: (_) => _submit(),
                      cursorColor: tokens.accent,
                      style: priceStyle,
                      decoration: InputDecoration(
                        isDense: true,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        hintText: '0',
                        hintStyle: priceStyle.copyWith(
                          color: tokens.textSecondary.withValues(alpha: .6),
                        ),
                      ),
                    ),
                  ),
                  Container(
                    padding: EdgeInsets.only(left: 16.kp),
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: tokens.border)),
                    ),
                    child: Text(
                      '/ litre',
                      style: KarryamType.size(18, color: tokens.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
            if (problem != null) ...[
              SizedBox(height: 10.kp),
              Text(problem, style: KarryamType.size(16, color: tokens.danger)),
            ],
            SizedBox(height: 18.kp),
            KarryamAction(
              'Send price',
              busy: _busy,
              onPressed: _valid && !_busy ? _submit : null,
            ),
            SizedBox(height: 6.kp),
            KarryamAction(
              widget.prompted ? 'Not today' : 'Cancel',
              kind: KarryamButtonKind.text,
              foregroundColor: tokens.textPrimary,
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows "1050" as "1,050" while it is typed.
class _ThousandsFormatter extends TextInputFormatter {
  const _ThousandsFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(',', '');
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    final text = out.toString();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
