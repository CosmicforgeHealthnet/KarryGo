import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../shared/design/customer_service_photo.dart';
import 'package:flutter/services.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';

class PackageDraft {
  const PackageDraft({
    this.description = '',
    this.type = '',
    this.size = '',
    this.name = '',
    this.phone = '',
    this.fragile = false,
    this.speed = 'standard',
  });
  final String description, type, size, name, phone, speed;
  final bool fragile;
}

class JourneyPackageEditor extends StatefulWidget {
  const JourneyPackageEditor({
    super.key,
    required this.initial,
    required this.onChanged,
    required this.onBack,
    required this.onContinue,
    this.speedEnabled = false,
    this.freeSize = false,
    this.busy = false,
    this.error,
    this.descriptionRequired = true,
    this.extraLarge = false,
  });
  final PackageDraft initial;
  final ValueChanged<PackageDraft> onChanged;
  final VoidCallback onBack, onContinue;
  final bool speedEnabled, freeSize, busy, descriptionRequired;

  /// Adds an Extra large size (too big for a bike) as a fourth choice.
  final bool extraLarge;
  final String? error;
  @override
  State<JourneyPackageEditor> createState() => _JourneyPackageEditorState();
}

class _JourneyPackageEditorState extends State<JourneyPackageEditor> {
  late final _description = TextEditingController(
        text: widget.initial.description,
      ),
      _type = TextEditingController(text: widget.initial.type),
      _name = TextEditingController(text: widget.initial.name),
      _phone = TextEditingController(text: _national(widget.initial.phone)),
      _dimensions = TextEditingController(text: widget.initial.size);
  late String _size = widget.initial.size, _speed = widget.initial.speed;
  late bool _fragile = widget.initial.fragile;
  static const _types = [
    'Documents',
    'Clothing',
    'Electronics',
    'Food',
    'Other',
  ];
  late bool _otherType =
      widget.initial.type.isNotEmpty && !_types.contains(widget.initial.type);
  String _national(String v) {
    var s = v.replaceAll(RegExp(r'\D'), '');
    if (s.startsWith('234')) s = s.substring(3);
    if (s.startsWith('0')) s = s.substring(1);
    return s;
  }

  void _emit() {
    setState(() {});
    widget.onChanged(
      PackageDraft(
        description: _description.text,
        type: _type.text,
        size: widget.freeSize ? _dimensions.text : _size,
        name: _name.text,
        phone: _phone.text.isEmpty ? '' : '+234${_national(_phone.text)}',
        fragile: _fragile,
        speed: _speed,
      ),
    );
  }

  @override
  void dispose() {
    for (final c in [_description, _type, _name, _phone, _dimensions]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final missing = [
      if (widget.descriptionRequired && _description.text.trim().isEmpty)
        'describe the package',
      if (!widget.freeSize && _size.isEmpty) 'choose a package size',
      if (_name.text.trim().isEmpty) "add the receiver's name",
      if (_national(_phone.text).length != 10)
        "add the receiver's phone number",
    ];
    final ready = missing.isEmpty;
    return JourneyPage(
      title: widget.freeSize ? 'Receiver details' : 'Parcel details',
      subtitle: 'Package information and a contact for delivery.',
      step: widget.freeSize ? 3 : 2,
      steps: widget.freeSize ? 4 : 3,
      onBack: widget.onBack,
      action: 'Review delivery',
      onAction: ready ? widget.onContinue : null,
      // Say what is still needed instead of leaving a silent grey button.
      footer: ready
          ? null
          : Text(
              'To continue, ${missing.join(', ')}.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: customerColor(
                  context,
                  journeyMuted,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
      busy: widget.busy,
      children: [
        if (!widget.freeSize) ...[
          const CustomerServicePhoto(height: 145),
          const SizedBox(height: 24),
        ],
        JourneyField(
          label: widget.descriptionRequired
              ? 'What are you sending?'
              : 'Package contents (optional)',
          controller: _description,
          hint: 'For example, two books in a sealed box',
          maxLines: 3,
          onChanged: (_) => _emit(),
        ),
        if (!widget.freeSize) ...[
          const JourneyHeading('Package type'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final type in _types)
                ChoiceChip(
                  label: Text(type),
                  selected: type == 'Other'
                      ? _otherType
                      : _type.text == type && !_otherType,
                  showCheckmark: false,
                  onSelected: (_) {
                    setState(() => _otherType = type == 'Other');
                    _type.text = type == 'Other' ? '' : type;
                    _emit();
                  },
                ),
            ],
          ),
          if (_otherType) ...[
            const SizedBox(height: 12),
            JourneyField(
              label: 'What kind of item?',
              controller: _type,
              hint: 'For example, a phone charger',
              onChanged: (_) => _emit(),
            ),
          ] else
            const SizedBox(height: 20),
        ],
        if (widget.freeSize)
          JourneyField(
            label: 'Size or dimensions (optional)',
            controller: _dimensions,
            hint: 'For example, two medium moving boxes',
            onChanged: (_) => _emit(),
          )
        else ...[
          const JourneyHeading('Parcel size'),
          LayoutBuilder(
            builder: (context, c) {
              final large = MediaQuery.textScalerOf(context).scale(14) > 20;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final entry in [
                    ('small', 'Small', 25.0, 'Fits in a bag'),
                    ('medium', 'Medium', 33.0, 'Shoebox size'),
                    ('large', 'Large', 41.0, 'Box or carton'),
                    if (widget.extraLarge)
                      (
                        'extra_large',
                        'Extra large',
                        45.0,
                        'Suitcase or bigger',
                      ),
                  ])
                    SizedBox(
                      width: large
                          ? c.maxWidth
                          : widget.extraLarge
                          ? (c.maxWidth - 10) / 2
                          : (c.maxWidth - 20) / 3,
                      child: Material(
                        color: _size == entry.$1
                            ? Theme.of(
                                context,
                              ).colorScheme.primary.withValues(alpha: .10)
                            : Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(19),
                        child: InkWell(
                          onTap: () {
                            _size = entry.$1;
                            _emit();
                          },
                          borderRadius: BorderRadius.circular(19),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              vertical: 20,
                              horizontal: 8,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(19),
                              border: Border.all(
                                color: _size == entry.$1
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(
                                        context,
                                      ).colorScheme.outlineVariant,
                                width: _size == entry.$1 ? 1.8 : 1,
                              ),
                            ),
                            child: Column(
                              children: [
                                SizedBox(
                                  height: 43,
                                  child: Center(
                                    child: CustomerIcon(
                                      CustomerSymbol.parcel,
                                      size: entry.$3,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  entry.$2,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: customerColor(
                                      context,
                                      journeyInk,
                                      role: CustomerColorRole.foreground,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  entry.$4,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
        ],
        JourneyCard(
          child: SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _fragile,
            onChanged: (v) {
              _fragile = v;
              _emit();
            },
            title: Text(
              'Fragile parcel',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: customerColor(
                  context,
                  journeyInk,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
            subtitle: Padding(
              padding: EdgeInsets.only(top: 7),
              child: Text(
                'Needs careful handling.',
                style: TextStyle(
                  fontSize: 15,
                  color: customerColor(
                    context,
                    journeyMuted,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
            ),
            activeTrackColor: journeyTeal,
          ),
        ),
        if (widget.speedEnabled) ...[
          const SizedBox(height: 24),
          const JourneyHeading('Delivery speed'),
          Row(
            children: [
              Expanded(
                child: _speedTile(
                  context,
                  'standard',
                  'Standard',
                  'Regular pickup',
                  Icons.schedule_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _speedTile(
                  context,
                  'express',
                  'Express',
                  'Picked up first',
                  Icons.bolt_rounded,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 27),
        const JourneyHeading('Receiver'),
        JourneyField(
          label: 'Receiver name',
          controller: _name,
          hint: 'Full name',
          onChanged: (_) => _emit(),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Phone number',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 9),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  // 0801 234 5678 or 801 234 5678: both are the same number.
                  LengthLimitingTextInputFormatter(11),
                ],
                onChanged: (_) => _emit(),
                style: TextStyle(
                  fontSize: 17,
                  color: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                ),
                decoration: InputDecoration(
                  prefixIcon: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                    child: Text(
                      '🇳🇬  +234',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: customerColor(
                          context,
                          journeyInk,
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                    ),
                  ),
                  hintText: '801 234 5678',
                  filled: true,
                  fillColor: customerColor(
                    context,
                    Colors.white,
                    role: CustomerColorRole.surface,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(17),
                    borderSide: BorderSide(
                      color: customerColor(
                        context,
                        Color(0xFFDBE5DE),
                        role: CustomerColorRole.border,
                      ),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(17),
                    borderSide: BorderSide(
                      color: customerColor(
                        context,
                        Color(0xFFDBE5DE),
                        role: CustomerColorRole.border,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const JourneyNotice(
          'The receiver may need a handover code. We will show the next steps during the delivery.',
        ),
        if (widget.error != null)
          JourneyNotice(widget.error!, tone: JourneyTone.error),
      ],
    );
  }

  Widget _speedTile(
    BuildContext context,
    String value,
    String title,
    String detail,
    IconData icon,
  ) {
    final colors = Theme.of(context).colorScheme;
    final selected = _speed == value;
    return Material(
      color: selected ? colors.primary.withValues(alpha: .10) : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected ? colors.primary : colors.outlineVariant,
          width: selected ? 1.8 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          _speed = value;
          _emit();
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                icon,
                color: selected ? colors.primary : colors.onSurfaceVariant,
              ),
              const SizedBox(height: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                detail,
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
