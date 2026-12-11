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
  });
  final PackageDraft initial;
  final ValueChanged<PackageDraft> onChanged;
  final VoidCallback onBack, onContinue;
  final bool speedEnabled, freeSize, busy, descriptionRequired;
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
        if (!widget.freeSize)
          JourneyField(
            label: 'Package type (optional)',
            controller: _type,
            hint: 'Documents, clothing, electronics...',
            onChanged: (_) => _emit(),
          ),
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
                  for (final entry in const [
                    ('small', 'Small', 25.0),
                    ('medium', 'Medium', 33.0),
                    ('large', 'Large', 41.0),
                  ])
                    SizedBox(
                      width: large ? c.maxWidth : (c.maxWidth - 20) / 3,
                      child: Material(
                        color: customerColor(
                          context,
                          _size == entry.$1
                              ? const Color(0xFFE0F1E7)
                              : Colors.white,
                          role: CustomerColorRole.surface,
                        ),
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
                                color: customerColor(
                                  context,
                                  _size == entry.$1
                                      ? const Color(0xFF4EAA8E)
                                      : const Color(0xFFD7E3DA),
                                  role: CustomerColorRole.border,
                                ),
                                width: _size == entry.$1 ? 1.7 : 1,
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
          for (final e in const [
            ('standard', 'Standard', 'Regular pickup and delivery'),
            ('express', 'Express', 'Priority pickup and delivery'),
          ])
            JourneyChoice(
              title: e.$2,
              subtitle: e.$3,
              selected: _speed == e.$1,
              symbol: CustomerSymbol.clock,
              onTap: () {
                _speed = e.$1;
                _emit();
              },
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
}
