import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../../core/widgets/nigerian_phone_prefix.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';

Future<JsonObject?> productionForm(
  BuildContext context,
  String title,
  List<PurchaseField> fields, {
  String? Function(JsonObject)? validate,
  String? subtitle,
  String submitLabel = 'Save details',
}) => Navigator.push<JsonObject>(
  context,
  setupRoute<JsonObject>(
    ProductionFormScreen(
      title: title,
      fields: fields,
      validate: validate,
      subtitle: subtitle,
      submitLabel: submitLabel,
    ),
  ),
);

class ProductionFormScreen extends StatefulWidget {
  const ProductionFormScreen({
    super.key,
    required this.title,
    required this.fields,
    this.validate,
    this.subtitle,
    this.submitLabel = 'Save details',
  });
  final String title, submitLabel;
  final String? subtitle;
  final List<PurchaseField> fields;
  final String? Function(JsonObject)? validate;
  @override
  State<ProductionFormScreen> createState() => _ProductionFormScreenState();
}

class _ProductionFormScreenState extends State<ProductionFormScreen> {
  final form = GlobalKey<FormState>();
  late final text = {
    for (final f in widget.fields.where(
      (f) => !['select', 'bool', 'days', 'object'].contains(f.kind),
    ))
      f.key: TextEditingController(
        text: f.initial == null
            ? ''
            : ['money', 'percent'].contains(f.kind) && f.initial is num
            ? ((f.initial as num) / 100)
                  .toStringAsFixed(2)
                  .replaceFirst(RegExp(r'\.00$'), '')
            : isPhoneFieldKey(f.key)
            ? nigerianPhoneLocal('${f.initial}')
            : '${f.initial}',
      ),
  };
  late final values = <String, dynamic>{
    for (final f in widget.fields)
      f.key: f.kind == 'days'
          ? List<int>.from(f.initial as List? ?? [])
          : f.kind == 'bool'
          ? f.initial == true
          : f.initial,
  };
  String? error;
  final missing = <String>{};
  @override
  void dispose() {
    for (final c in text.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> pick(PurchaseField f) async {
    final initial = DateTime.tryParse(text[f.key]!.text) ?? DateTime.now();
    if (f.kind == 'clock') {
      final parts = text[f.key]!.text.split(':');
      final time = await showTimePicker(
        context: context,
        initialTime: parts.length >= 2
            ? TimeOfDay(
                hour: int.tryParse(parts[0]) ?? 9,
                minute: int.tryParse(parts[1]) ?? 0,
              )
            : const TimeOfDay(hour: 9, minute: 0),
      );
      if (time != null) {
        text[f.key]!.text =
            '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
      }
      return;
    }
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    if (f.kind == 'calendar') {
      text[f.key]!.text =
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      return;
    }
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time != null) {
      text[f.key]!.text = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ).toUtc().toIso8601String();
    }
  }

  Future<void> editObject(PurchaseField f) async {
    final result = await settingsSheet<JsonObject>(
      context,
      ProductionRecordEditor(
        title: f.label,
        initial: values[f.key] is Map ? jsonObject(values[f.key]) : {},
      ),
    );
    if (result != null && mounted) setState(() => values[f.key] = result);
  }

  void submit() {
    if (!form.currentState!.validate()) return;
    final body = <String, dynamic>{};
    for (final f in widget.fields) {
      if (['select', 'bool', 'days', 'object'].contains(f.kind)) {
        body[f.key] = values[f.key];
      } else {
        final value = text[f.key]!.text.trim();
        body[f.key] = value.isEmpty
            ? null
            : f.kind == 'number'
            ? int.parse(value)
            : ['money', 'percent'].contains(f.kind)
            ? purchaseDecimal(value)
            : f.kind == 'date'
            ? DateTime.parse(value).toUtc().toIso8601String()
            : isPhoneFieldKey(f.key)
            ? nigerianPhoneForSubmit(value)
            : value;
      }
      if (f.required &&
          (body[f.key] == null ||
              body[f.key] is List && (body[f.key] as List).isEmpty ||
              body[f.key] is Map && (body[f.key] as Map).isEmpty)) {
        setState(() {
          missing.add(f.key);
          error = null;
        });
        return;
      }
    }
    final invalid = widget.validate?.call(body);
    if (invalid != null) {
      setState(() => error = invalid);
      return;
    }
    Navigator.pop(context, body);
  }

  String _label(PurchaseField f) =>
      f.required || ['bool', 'days', 'object'].contains(f.kind)
      ? f.label
      : '${f.label} (optional)';

  String _shown(PurchaseField f) {
    final raw = text[f.key]?.text.trim() ?? '';
    if (raw.isEmpty) return '';
    if (f.kind == 'date') {
      final d = growTime(raw);
      return d == null ? raw : '${growDate(d)} · ${growClock(d)}';
    }
    if (f.kind == 'calendar') return growDate(raw);
    if (f.kind == 'clock') {
      final p = raw.split(':');
      final h = int.tryParse(p.first),
          m = int.tryParse(p.length > 1 ? p[1] : '');
      return h == null || m == null
          ? raw
          : growClock(DateTime(2000, 1, 1, h, m));
    }
    return raw;
  }

  Widget _field(PurchaseField f) {
    final st = SettingsStyle(context);
    if (f.kind == 'days') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10),
            child: Text(f.label, style: st.t(15, w: FontWeight.w600)),
          ),
          Row(
            children: [
              for (var day = 1; day <= 7; day++)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: day == 7 ? 0 : 6),
                    child: Builder(
                      builder: (context) {
                        final on = (values[f.key] as List).contains(day);
                        return Material(
                          color: on ? st.tint : st.card,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(
                              color: on
                                  ? st.teal.withValues(alpha: .4)
                                  : st.line,
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => setState(() {
                              final days = values[f.key] as List<int>;
                              on ? days.remove(day) : days.add(day);
                              days.sort();
                            }),
                            child: SizedBox(
                              height: 44,
                              child: Center(
                                child: Text(
                                  const [
                                    'Mon',
                                    'Tue',
                                    'Wed',
                                    'Thu',
                                    'Fri',
                                    'Sat',
                                    'Sun',
                                  ][day - 1].substring(0, 1),
                                  semanticsLabel: const [
                                    'Monday',
                                    'Tuesday',
                                    'Wednesday',
                                    'Thursday',
                                    'Friday',
                                    'Saturday',
                                    'Sunday',
                                  ][day - 1],
                                  style: st.t(
                                    14,
                                    w: FontWeight.w600,
                                    c: on ? st.teal : st.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    }
    if (f.kind == 'object') {
      final map = values[f.key] is Map ? values[f.key] as Map : const {};
      return SettingsGroup(
        title: f.label,
        children: [
          for (final e in map.entries)
            SettingsRow(dashboardLabel('${e.key}'), trailing: '${e.value}'),
          SettingsRow(
            map.isEmpty ? 'Add details' : 'Edit details',
            onTap: () => editObject(f),
          ),
        ],
      );
    }
    if (f.kind == 'bool') {
      return Container(
        decoration: st.box(),
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(f.label, style: st.t(15, w: FontWeight.w500)),
                  if (f.hint != null) ...[
                    const SizedBox(height: 2),
                    Text(f.hint!, style: st.t(13, c: st.muted)),
                  ],
                ],
              ),
            ),
            Switch.adaptive(
              value: values[f.key] == true,
              onChanged: (v) => setState(() => values[f.key] = v),
            ),
          ],
        ),
      );
    }
    if (f.kind == 'select') {
      final current = values[f.key];
      return GrowField(
        label: _label(f),
        helper: f.hint,
        value: f.options[current] ?? '',
        error: missing.contains(f.key)
            ? 'Choose ${f.label.toLowerCase()}.'
            : null,
        onTap: () async {
          final picked = await growPick(
            context,
            f.label,
            f.options,
            selected: current is String ? current : null,
            allowNone: !f.required,
          );
          if (picked == null || !mounted) return;
          setState(() {
            values[f.key] = picked.isEmpty ? null : picked;
            missing.remove(f.key);
          });
        },
      );
    }
    if (['clock', 'calendar', 'date'].contains(f.kind)) {
      return GrowField(
        label: _label(f),
        helper: f.hint,
        value: _shown(f),
        icon: f.kind == 'clock'
            ? Icons.schedule_rounded
            : Icons.calendar_today_outlined,
        error: missing.contains(f.key)
            ? 'Choose ${f.label.toLowerCase()}.'
            : null,
        onTap: () async {
          await pick(f);
          if (mounted) setState(() => missing.remove(f.key));
        },
      );
    }
    final phone = isPhoneFieldKey(f.key);
    final amount = ['money', 'percent'].contains(f.kind);
    return TextFormField(
      controller: text[f.key],
      keyboardType: f.kind == 'number'
          ? TextInputType.number
          : amount
          ? const TextInputType.numberWithOptions(decimal: true)
          : phone
          ? TextInputType.phone
          : f.kind == 'notes'
          ? TextInputType.multiline
          : TextInputType.text,
      textCapitalization: f.kind == 'number' || amount || phone
          ? TextCapitalization.none
          : TextCapitalization.sentences,
      minLines: f.kind == 'notes' ? 3 : 1,
      maxLines: f.kind == 'notes' ? 6 : 1,
      style: st.t(16),
      decoration: InputDecoration(
        labelText: _label(f),
        helperText: f.hint,
        helperMaxLines: 3,
        alignLabelWithHint: f.kind == 'notes',
        prefixIcon: phone ? nigerianPhonePrefix : null,
        hintText: phone ? nigerianPhoneHint : null,
        prefixText: f.kind == 'money' ? '₦ ' : null,
        suffixText: f.kind == 'percent' ? '%' : null,
      ),
      validator: (value) {
        if (phone) return validateNigerianPhone(value, required: f.required);
        final v = (value ?? '').trim();
        if (v.isEmpty) {
          return f.required ? 'Enter ${f.label.toLowerCase()}.' : null;
        }
        if (amount) {
          final n = purchaseDecimal(v);
          if (n == null) return 'Enter an amount, e.g. 1500 or 12.50.';
          if (n < f.min) return 'Enter a bigger amount.';
          if (f.max != null && n > f.max!) return 'That amount is too big.';
        }
        if (f.kind == 'number') {
          final n = int.tryParse(v);
          if (n == null) return 'Enter a whole number.';
          if (n < f.min) return 'Enter ${f.min} or more.';
          if (f.max != null && n > f.max!) return 'Enter ${f.max} or less.';
        }
        return null;
      },
    );
  }

  @override
  Widget build(BuildContext context) => GrowPage(
    bottom: SettingsAction(widget.submitLabel, onPressed: submit),
    children: [
      GrowTitle(widget.title, subtitle: widget.subtitle),
      if (error != null) GrowNotice(error!, tone: GrowTone.danger),
      Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final f in widget.fields)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: _field(f),
              ),
          ],
        ),
      ),
    ],
  );
}

class ProductionRecordEditor extends StatefulWidget {
  const ProductionRecordEditor({
    super.key,
    required this.title,
    required this.initial,
  });
  final String title;
  final JsonObject initial;
  @override
  State<ProductionRecordEditor> createState() => _ProductionRecordEditorState();
}

class _ProductionRecordEditorState extends State<ProductionRecordEditor> {
  late final entries = [
    for (final e in widget.initial.entries)
      (
        key: TextEditingController(text: e.key),
        value: TextEditingController(
          text: e.value is String ? e.value : jsonEncode(e.value),
        ),
      ),
  ];
  String? error;
  @override
  void initState() {
    super.initState();
    if (entries.isEmpty) add();
  }

  void add() {
    entries.add((key: TextEditingController(), value: TextEditingController()));
  }

  @override
  void dispose() {
    for (final e in entries) {
      e.key.dispose();
      e.value.dispose();
    }
    super.dispose();
  }

  void submit() {
    final body = <String, dynamic>{};
    for (final e in entries) {
      final key = e.key.text.trim(), value = e.value.text.trim();
      if (key.isEmpty || value.isEmpty || body.containsKey(key)) {
        setState(() => error = 'Each detail needs a unique label and a value.');
        return;
      }
      body[key] =
          widget.initial.containsKey(key) &&
              value ==
                  (widget.initial[key] is String
                      ? widget.initial[key]
                      : jsonEncode(widget.initial[key]))
          ? widget.initial[key]
          : value;
    }
    Navigator.pop(context, body);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SettingsHeading(widget.title),
      if (error != null) SettingsNote(error!, warning: true),
      for (final e in entries)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            children: [
              TextField(
                controller: e.key,
                decoration: const InputDecoration(labelText: 'Detail label'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: e.value,
                decoration: const InputDecoration(labelText: 'Recorded value'),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  tooltip: 'Remove detail',
                  onPressed: entries.length == 1
                      ? null
                      : () => setState(() {
                          entries.remove(e);
                          e.key.dispose();
                          e.value.dispose();
                        }),
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                ),
              ),
            ],
          ),
        ),
      TextButton.icon(
        onPressed: () => setState(add),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add another detail'),
      ),
      const SizedBox(height: 16),
      SettingsAction('Use these details', onPressed: submit),
    ],
  );
}
