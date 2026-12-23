part of 'menu_v2.dart';

// Selling options: the expert catalogue settings, in plain words.
//
// Shop: ways to buy (sell units), fresh choices, packs, barcodes, price
// breaks and measures, on one page; each record opens in a sheet.
// Food: prep time and delivery handling as sheets from the dish page, and
// opening hours as a week.

String _errorText(Object e, String fallback) {
  final text = AdvancedController.message(e).trim();
  return text.isEmpty ? fallback : text;
}

const _freshClasses = {
  'FRESH_PRODUCE',
  'MEAT',
  'FISH',
  'FROZEN',
  'CHILLED',
  'DRY_BULK',
  'LOCAL_FOODSTUFF',
};

String _words(Object? code) {
  final t = '${code ?? ''}'.replaceAll('_', ' ').toLowerCase().trim();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

/// A quiet tag on a row: only for the exceptions (paused, wholesale only).
Widget _tag(_M m, String text, {Color? color}) {
  final c = color ?? m.amber;
  return Container(
    margin: const EdgeInsets.only(left: 8),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: c.withValues(alpha: m.dark ? .2 : .1),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      text,
      style: m.t(11.5, w: FontWeight.w700, c: c),
    ),
  );
}

/// A record row: a title, an optional line under it and a value.
Widget _recordRow(
  _M m, {
  required String title,
  String? note,
  String? value,
  Widget? tag,
  VoidCallback? onTap,
}) => InkWell(
  onTap: onTap,
  child: Padding(
    padding: const EdgeInsets.symmetric(vertical: 13),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: m.t(_Type.value, w: FontWeight.w600),
                    ),
                  ),
                  ?tag,
                ],
              ),
              if (note != null && note.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  note,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: m.t(_Type.note, c: m.muted),
                ),
              ],
            ],
          ),
        ),
        if (value != null) ...[
          const SizedBox(width: 10),
          Text(value, style: m.t(_Type.value, w: FontWeight.w600)),
        ],
        const SizedBox(width: 4),
        Icon(Icons.chevron_right_rounded, size: 20, color: m.muted),
      ],
    ),
  ),
);

/// The empty line inside a section card: what it is for, with an example.
Widget _emptyLine(_M m, String text) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 16),
  child: Text(text, style: m.t(_Type.label, c: m.muted).copyWith(height: 1.4)),
);

Widget _choiceChips(
  _M m,
  List<(String, String)> options,
  String? selected,
  ValueChanged<String> onSelected,
) => Wrap(
  spacing: 8,
  runSpacing: 8,
  children: [
    for (final (code, label) in options)
      ChoiceChip(
        label: Text(label),
        selected: selected == code,
        showCheckmark: false,
        selectedColor: m.teal,
        backgroundColor: m.card,
        side: BorderSide(color: selected == code ? m.teal : m.line),
        labelStyle: m.t(
          14,
          w: FontWeight.w600,
          c: selected == code ? m.onTeal : m.ink,
        ),
        onSelected: (_) => onSelected(code),
      ),
  ],
);

/// The title block of a sheet: a tinted icon, a title and one line.
Widget _sheetTitle(_M m, IconData icon, String title, [String? note]) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
      child: Icon(icon, color: m.teal, size: 24),
    ),
    const SizedBox(height: 12),
    Text(title, style: m.t(22, w: FontWeight.w700)),
    if (note != null) ...[
      const SizedBox(height: 4),
      Text(note, style: m.t(14, c: m.muted).copyWith(height: 1.4)),
    ],
  ],
);

Widget _removeButton(_M m, String label, VoidCallback? onPressed) => Padding(
  padding: const EdgeInsets.only(top: 6),
  child: TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: m.red,
      minimumSize: const Size.fromHeight(48),
    ),
    child: Text(label),
  ),
);

String _minorText(int? minor) =>
    minor == null ? '' : (minor / 100).toStringAsFixed(0);

// ===================== Shop: selling options =====================

/// How a product is sold, on one page: the ways customers can buy it, the
/// choices they make, packs, barcodes and price breaks at this branch.
class SellingOptionsScreen extends StatefulWidget {
  const SellingOptionsScreen({
    super.key,
    required this.runtime,
    required this.product,
    required this.branchId,
    required this.sizes,
    this.sample = false,
  });
  final VendorRuntime runtime;
  final JsonObject product;
  final String branchId;
  final List<ShopSize> sizes;
  final bool sample;
  @override
  State<SellingOptionsScreen> createState() => _SellingOptionsScreenState();
}

class _SellingOptionsScreenState extends State<SellingOptionsScreen> {
  late final shop = ShopKit(widget.runtime, widget.branchId);
  String get _id => '${widget.product['id']}';
  bool _loading = true;
  String? _error;
  List<JsonObject> _variants = [], _units = [], _fresh = [], _packs = [];
  List<JsonObject> _measures = [];
  final Map<String, List<JsonObject>> _codes = {}, _breaks = {};

  bool get _freshProduct =>
      _freshClasses.contains(widget.product['product_class']) ||
      _fresh.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.sample) {
      _sampleData();
    } else {
      unawaited(_load());
    }
  }

  void _sampleData() {
    _variants = [
      for (var i = 0; i < widget.sizes.length; i++)
        {'id': 'v$i', 'name': widget.sizes[i].name, 'status': 'ACTIVE'},
    ];
    if (_variants.isEmpty) {
      _variants = [
        {'id': 'v0', 'name': 'Regular', 'status': 'ACTIVE'},
      ];
    }
    _units = [
      {
        'id': 'u0',
        'variant_ref': 'v0',
        'display_name': '1 piece',
        'price_minor': 40000,
        'status': 'ACTIVE',
      },
      {
        'id': 'u1',
        'variant_ref': 'v0',
        'display_name': 'Pack of 6',
        'price_minor': 228000,
        'status': 'ACTIVE',
      },
    ];
    _packs = [];
    _codes['v0'] = [
      {
        'id': 'i0',
        'identifier_type': 'BARCODE',
        'identifier_value': '5449000000996',
        'status': 'ACTIVE',
      },
    ];
    _breaks['sample'] = [
      {
        'id': 'b0',
        'min_quantity': 12,
        'unit_price_minor': 35000,
        'wholesale_only': false,
        'status': 'ACTIVE',
      },
    ];
    _loading = false;
  }

  void _sampleNote() =>
      showVendorToast(context, 'Sample product. Nothing was saved.');

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        shop._rows(
          '/api/v1/vendor/shop/products/{productId}/variants',
          params: {'productId': _id},
        ),
        shop._rows(
          '/api/v1/vendor/shop/products/{productId}/sell-units',
          params: {'productId': _id},
        ),
        shop
            ._rows(
              '/api/v1/vendor/shop/products/{productId}/fresh-attributes',
              params: {'productId': _id},
            )
            .catchError((_) => <JsonObject>[]),
        shop
            ._rows(
              '/api/v1/vendor/shop/products/{productId}/packaging',
              params: {'productId': _id},
            )
            .catchError((_) => <JsonObject>[]),
        shop
            ._rows('/api/v1/vendor/shop/measurements', query: {'limit': '100'})
            .catchError((_) => <JsonObject>[]),
      ]);
      final variants = results[0]
          .where((v) => v['status'] != 'ARCHIVED')
          .toList();
      final codes = await Future.wait([
        for (final v in variants)
          shop
              ._rows(
                '/api/v1/vendor/shop/variants/{variantId}/identifiers',
                params: {'variantId': '${v['id']}'},
              )
              .catchError((_) => <JsonObject>[]),
      ]);
      final breaks = await Future.wait([
        for (final s in widget.sizes)
          shop
              ._rows(
                '/api/v1/vendor/shop/listings/{listingId}/quantity-breaks',
                params: {'listingId': s.listingId},
              )
              .catchError((_) => <JsonObject>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _variants = variants;
        _units = results[1].where((u) => u['status'] != 'ARCHIVED').toList();
        _fresh = results[2].where((f) => f['status'] != 'ARCHIVED').toList();
        _packs = results[3].where((p) => p['status'] != 'ARCHIVED').toList();
        _measures = results[4].where((x) => x['status'] == 'ACTIVE').toList();
        _codes.clear();
        for (var i = 0; i < variants.length; i++) {
          _codes['${variants[i]['id']}'] = codes[i]
              .where((c) => c['status'] != 'ARCHIVED')
              .toList();
        }
        _breaks.clear();
        for (var i = 0; i < widget.sizes.length; i++) {
          _breaks[widget.sizes[i].listingId] = breaks[i]
              .where((b) => b['status'] != 'ARCHIVED')
              .toList();
        }
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = _errorText(e, 'Couldn’t load the selling options.');
        });
      }
    }
  }

  String _variantName(Object? id) =>
      '${_variants.where((v) => v['id'] == id).firstOrNull?['name'] ?? ''}';

  String _measureName(Object? id) =>
      '${_measures.where((x) => x['id'] == id).firstOrNull?['display_name'] ?? ''}';

  List<(String, String)> get _sizeChoices => [
    for (final v in _variants) ('${v['id']}', '${v['name']}'),
  ];

  /// Runs a change, then reloads. Returns true when it went through.
  Future<bool> _run(
    Future<void> Function() change,
    String done,
    StateSetter? setSheet,
    void Function(String?) setError,
  ) async {
    if (widget.sample) {
      _sampleNote();
      return false;
    }
    try {
      await change();
      await _load();
      if (mounted) showVendorToast(context, done);
      return true;
    } catch (e) {
      setError(_errorText(e, 'Couldn’t save. Try again.'));
      return false;
    }
  }

  // ----- Ways to buy -----

  Future<void> _unitSheet([JsonObject? unit]) async {
    final m = _M(context);
    final name = TextEditingController(text: '${unit?['display_name'] ?? ''}');
    final price = TextEditingController(
      text: _minorText((unit?['price_minor'] as num?)?.toInt()),
    );
    final least = (unit?['minimum_order_quantity'] as num?)?.toInt() ?? 1;
    final minimum = TextEditingController(text: least > 1 ? '$least' : '');
    final maximum = TextEditingController(
      text: '${unit?['maximum_order_quantity'] ?? ''}',
    );
    String? variant =
        unit?['variant_ref']?.toString() ??
        _variants.firstOrNull?['id']?.toString();
    final common =
        _measures
            .where(
              (x) => {
                'COUNT',
                'LOCAL_CONTAINER',
                'PACKAGE',
                'MASS',
                'VOLUME',
              }.contains(x['measurement_family']),
            )
            .toList()
          ..sort((a, b) {
            int rank(JsonObject x) => x['code'] == 'PIECE'
                ? 0
                : x['scope'] != 'PLATFORM'
                ? 1
                : 2;
            return rank(a).compareTo(rank(b));
          });
    String? measure =
        unit?['measure_ref']?.toString() ??
        common
            .where((x) => x['code'] == 'PIECE')
            .firstOrNull?['id']
            ?.toString();
    var allMeasures = false, saving = false;
    var limits = least > 1 || unit?['maximum_order_quantity'] != null;
    String? error;
    Widget numberField(String label, TextEditingController c, String hint) =>
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _fieldLabel(m, label),
              TextField(
                controller: c,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: m.t(16, w: FontWeight.w600),
                decoration: _input(m, hint).copyWith(fillColor: m.card),
              ),
            ],
          ),
        );
    await _sheet<void>(context, (context, setSheet) {
      final shownMeasures = allMeasures ? common : common.take(8).toList();
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * .86,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: [
                  _sheetTitle(
                    m,
                    Icons.shopping_basket_outlined,
                    unit == null ? 'New way to buy' : 'Way to buy',
                    unit == null
                        ? 'A portion with its own price, like “1 cup” or “Half bag”.'
                        : null,
                  ),
                  _fieldLabel(m, 'What customers see'),
                  TextField(
                    controller: name,
                    autofocus: unit == null,
                    textCapitalization: TextCapitalization.sentences,
                    style: m.t(16, w: FontWeight.w600),
                    decoration: _input(m, 'e.g. 1 paint bucket'),
                  ),
                  _fieldLabel(m, 'Price'),
                  TextField(
                    controller: price,
                    keyboardType: TextInputType.number,
                    style: m.t(16, w: FontWeight.w600),
                    decoration: _input(m, '0', prefix: '₦ '),
                  ),
                  if (unit == null && _variants.length > 1) ...[
                    _fieldLabel(m, 'Size'),
                    _choiceChips(
                      m,
                      _sizeChoices,
                      variant,
                      (v) => setSheet(() => variant = v),
                    ),
                  ],
                  if (unit == null) ...[
                    _fieldLabel(m, 'Sold by the'),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        'How it’s counted. Most products are sold by the piece.',
                        style: m.t(13, c: m.muted),
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final x in shownMeasures)
                          ChoiceChip(
                            label: Text('${x['display_name']}'),
                            selected: measure == '${x['id']}',
                            showCheckmark: false,
                            selectedColor: m.teal,
                            backgroundColor: m.card,
                            side: BorderSide(
                              color: measure == '${x['id']}' ? m.teal : m.line,
                            ),
                            labelStyle: m.t(
                              14,
                              w: FontWeight.w600,
                              c: measure == '${x['id']}' ? m.onTeal : m.ink,
                            ),
                            onSelected: (_) =>
                                setSheet(() => measure = '${x['id']}'),
                          ),
                        if (!allMeasures && common.length > 8)
                          ActionChip(
                            label: Text('More (${common.length - 8})'),
                            onPressed: () => setSheet(() => allMeasures = true),
                          ),
                        ActionChip(
                          avatar: Icon(
                            Icons.add_rounded,
                            size: 18,
                            color: m.teal,
                          ),
                          label: const Text('New'),
                          onPressed: () async {
                            final made = await showNewMeasureSheet(
                              context,
                              widget.runtime,
                            );
                            if (made == null || made['id'] == null) return;
                            _measures = [..._measures, made];
                            common.insert(0, made);
                            setSheet(() => measure = '${made['id']}');
                          },
                        ),
                      ],
                    ),
                  ] else
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(
                        [
                          if (_variants.length > 1)
                            _variantName(unit['variant_ref']),
                          'Sold by the ${_measureName(unit['measure_ref']).toLowerCase()}',
                        ].join(' · '),
                        style: m.t(_Type.note, c: m.muted),
                      ),
                    ),
                  const SizedBox(height: 18),
                  // Order limits: folded until wanted, a soft card when open.
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    decoration: BoxDecoration(
                      color: limits
                          ? m.tint.withValues(alpha: m.dark ? .5 : .55)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: limits ? Colors.transparent : m.line,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        InkWell(
                          onTap: () => setSheet(() => limits = !limits),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.tune_rounded,
                                  size: 20,
                                  color: m.teal,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Order limits',
                                    style: m.t(15, w: FontWeight.w700),
                                  ),
                                ),
                                Icon(
                                  limits
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  color: m.muted,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (limits) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Stop orders that are too small or too big, like a promo of up to 2 per customer.',
                            style: m.t(13, c: m.muted).copyWith(height: 1.4),
                          ),
                          Row(
                            children: [
                              numberField('At least', minimum, '1'),
                              const SizedBox(width: 12),
                              numberField('At most', maximum, 'No limit'),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 14),
                    Text(error!, style: m.t(14, c: m.red)),
                  ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sheetButton(m, unit == null ? 'Add' : 'Save', () async {
                      final minor = parseNaira(price.text);
                      if (name.text.trim().isEmpty || minor == null) {
                        setSheet(() => error = 'Add a name and a price.');
                        return;
                      }
                      if (unit == null &&
                          (variant == null || measure == null)) {
                        setSheet(() => error = 'Choose what it’s sold by.');
                        return;
                      }
                      final min = int.tryParse(minimum.text.trim());
                      final max = int.tryParse(maximum.text.trim());
                      if (max != null && max < (min ?? 1)) {
                        setSheet(
                          () =>
                              error = '“At most” must be at least ${min ?? 1}.',
                        );
                        return;
                      }
                      setSheet(() {
                        saving = true;
                        error = null;
                      });
                      final ok = await _run(
                        () async {
                          if (unit == null) {
                            final family =
                                '${_measures.where((x) => x['id'] == measure).firstOrNull?['measurement_family'] ?? ''}';
                            final made = await shop._shop(
                              'POST',
                              '/api/v1/vendor/shop/products/{productId}/sell-units',
                              params: {'productId': _id},
                              body: {
                                'variant_id': variant,
                                'measure_id': measure,
                                'display_name': name.text.trim(),
                                'measurement_mode': switch (family) {
                                  'LOCAL_CONTAINER' => 'LOCAL_CONTAINER',
                                  'PACKAGE' => 'PACKAGE_COUNT',
                                  _ => 'FIXED',
                                },
                                'price_minor': minor,
                                'retail_enabled': true,
                                'minimum_order_qty': ?min,
                                'maximum_order_qty': ?max,
                              },
                            );
                            await _sellAtBranch('$variant', '${made['id']}');
                          } else {
                            await shop._shop(
                              'PATCH',
                              '/api/v1/vendor/shop/products/{productId}/sell-units/{sellUnitId}',
                              params: {
                                'productId': _id,
                                'sellUnitId': '${unit['id']}',
                              },
                              body: {
                                'display_name': name.text.trim(),
                                'price_minor': minor,
                                'minimum_order_qty': min ?? 1,
                                'maximum_order_qty': max,
                                'expected_version': unit['version'],
                              },
                            );
                          }
                        },
                        unit == null ? 'Added' : 'Saved',
                        setSheet,
                        (e) => setSheet(() => error = e),
                      );
                      if (!context.mounted) return;
                      if (ok) {
                        Navigator.pop(context);
                      } else {
                        setSheet(() => saving = false);
                      }
                    }, busy: saving),
                    if (unit != null && _units.length > 1)
                      _removeButton(m, 'Remove', () async {
                        final ok = await _run(
                          () => shop._shop(
                            'POST',
                            '/api/v1/vendor/shop/products/{productId}/sell-units/{sellUnitId}/archive',
                            params: {
                              'productId': _id,
                              'sellUnitId': '${unit['id']}',
                            },
                            body: {'expected_version': unit['version']},
                          ),
                          'Removed',
                          setSheet,
                          (e) => setSheet(() => error = e),
                        );
                        if (ok && context.mounted) Navigator.pop(context);
                      }),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  /// A new way to buy is switched on for this size at this branch.
  Future<void> _sellAtBranch(String variantId, String unitId) async {
    final size = widget.sizes
        .where((s) => '${s.variant['id']}' == variantId)
        .firstOrNull;
    if (size == null) return;
    final detail = await shop._shop(
      'GET',
      '/api/v1/vendor/shop/listings/{listingId}',
      params: {'listingId': size.listingId},
    );
    final listing = jsonObject(detail['listing'] ?? detail);
    final on = [
      for (final u in (detail['sell_units'] as List? ?? const []))
        if (jsonObject(u)['enabled'] == true)
          '${jsonObject(u)['sell_unit_ref']}',
    ];
    await shop._shop(
      'PATCH',
      '/api/v1/vendor/shop/listings/{listingId}',
      params: {'listingId': size.listingId},
      body: {
        'sell_unit_ids': [...on, unitId],
        'expected_version': listing['version'],
      },
    );
  }

  // ----- Fresh choices -----

  Future<void> _freshSheet([JsonObject? attribute]) async {
    final m = _M(context);
    final allowedTypes =
        catalogueVocabularyMap(
          'classAttributes',
        )['${widget.product['product_class']}'] ??
        catalogueVocabularyMap('classAttributes')['FRESH_PRODUCE']!;
    final used = {for (final f in _fresh) '${f['attribute_type']}'};
    final types = [
      for (final t in allowedTypes)
        if (!used.contains(t) || t == attribute?['attribute_type']) t,
    ];
    String? type =
        attribute?['attribute_type']?.toString() ?? types.firstOrNull;
    final picked = <String>{
      for (final o in (attribute?['options'] as List? ?? const []))
        '${jsonObject(o)['option_value'] ?? jsonObject(o)['value']}',
    };
    var required = attribute?['selection_required'] == true;
    var saving = false;
    String? error;
    if (type == null) {
      showVendorToast(context, 'Every choice for this product is set up.');
      return;
    }
    await _sheet<void>(context, (context, setSheet) {
      final options =
          catalogueVocabularyMap('FreshAttributeOptions')[type] ?? const [];
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: [
                  _sheetTitle(
                    m,
                    Icons.eco_outlined,
                    attribute == null ? 'New choice' : _words(type),
                    attribute == null
                        ? 'Something customers pick when they order, like how fish is cleaned.'
                        : null,
                  ),
                  if (attribute == null) ...[
                    _fieldLabel(m, 'Customers choose'),
                    _choiceChips(
                      m,
                      [for (final t in types) (t, _words(t))],
                      type,
                      (t) => setSheet(() {
                        type = t;
                        picked.clear();
                      }),
                    ),
                  ],
                  _fieldLabel(m, 'Options you offer'),
                  _chips(
                    m,
                    [for (final o in options) (o, _words(o))],
                    picked,
                    (code, on) => setSheet(
                      () => on ? picked.add(code) : picked.remove(code),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Customers must choose',
                              style: m.t(15, w: FontWeight.w600),
                            ),
                            Text(
                              required
                                  ? 'They can’t order without picking one'
                                  : 'They can skip it',
                              style: m.t(13, c: m.muted),
                            ),
                          ],
                        ),
                      ),
                      MenuSwitch(
                        value: required,
                        onChanged: (v) => setSheet(() => required = v),
                      ),
                    ],
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 14),
                    Text(error!, style: m.t(14, c: m.red)),
                  ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sheetButton(m, 'Save', () async {
                      if (picked.length < 2) {
                        setSheet(() => error = 'Offer at least two options.');
                        return;
                      }
                      setSheet(() {
                        saving = true;
                        error = null;
                      });
                      final ok = await _run(
                        () => shop._shop(
                          'PUT',
                          '/api/v1/vendor/shop/products/{productId}/fresh-attributes',
                          params: {'productId': _id},
                          body: {
                            'attribute_type': type,
                            'required': required,
                            'options': [
                              for (final o in options)
                                if (picked.contains(o))
                                  {
                                    'value': o,
                                    'display_name': _words(o),
                                    'is_default': false,
                                  },
                            ],
                            'expected_version': attribute?['version'] ?? 0,
                          },
                        ),
                        'Saved',
                        setSheet,
                        (e) => setSheet(() => error = e),
                      );
                      if (!context.mounted) return;
                      if (ok) {
                        Navigator.pop(context);
                      } else {
                        setSheet(() => saving = false);
                      }
                    }, busy: saving),
                    if (attribute != null)
                      _removeButton(m, 'Remove this choice', () async {
                        final ok = await _run(
                          () => shop._shop(
                            'POST',
                            '/api/v1/vendor/shop/products/{productId}/fresh-attributes/{attributeId}/archive',
                            params: {
                              'productId': _id,
                              'attributeId': '${attribute['id']}',
                            },
                            body: {'expected_version': attribute['version']},
                          ),
                          'Removed',
                          setSheet,
                          (e) => setSheet(() => error = e),
                        );
                        if (ok && context.mounted) Navigator.pop(context);
                      }),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  // ----- Packs -----

  Future<void> _packSheet([JsonObject? pack]) async {
    final m = _M(context);
    String? outer =
        pack?['parent_variant_ref']?.toString() ??
        _variants.lastOrNull?['id']?.toString();
    String? inner =
        pack?['child_variant_ref']?.toString() ??
        _variants.firstOrNull?['id']?.toString();
    final count = TextEditingController(
      text: '${pack?['units_per_parent'] ?? ''}',
    );
    var saving = false;
    String? error;
    await _sheet<void>(
      context,
      (context, setSheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetTitle(
                m,
                Icons.inventory_2_outlined,
                pack == null ? 'New pack' : 'Pack',
                'How your sizes fit inside each other, like a carton of 12 packs.',
              ),
              if (pack == null) ...[
                _fieldLabel(m, 'The bigger pack'),
                _choiceChips(
                  m,
                  _sizeChoices,
                  outer,
                  (v) => setSheet(() => outer = v),
                ),
                _fieldLabel(m, 'Holds how many'),
                TextField(
                  controller: count,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: _input(m, 'e.g. 12'),
                ),
                _fieldLabel(m, 'Of the smaller pack'),
                _choiceChips(
                  m,
                  _sizeChoices,
                  inner,
                  (v) => setSheet(() => inner = v),
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    '1 ${_variantName(pack['parent_variant_ref'])} holds ${pack['units_per_parent']} × ${_variantName(pack['child_variant_ref'])}',
                    style: m.t(18, w: FontWeight.w700),
                  ),
                ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: m.t(14, c: m.red)),
              ],
              const SizedBox(height: 18),
              if (pack == null)
                _sheetButton(m, 'Add pack', () async {
                  final n = int.tryParse(count.text.trim());
                  if (n == null || n < 2) {
                    setSheet(() => error = 'Say how many it holds.');
                    return;
                  }
                  if (outer == inner) {
                    setSheet(() => error = 'Choose two different sizes.');
                    return;
                  }
                  setSheet(() {
                    saving = true;
                    error = null;
                  });
                  final ok = await _run(
                    () => shop._shop(
                      'POST',
                      '/api/v1/vendor/shop/products/{productId}/packaging',
                      params: {'productId': _id},
                      body: {
                        'parent_variant_id': outer,
                        'child_variant_id': inner,
                        'units_per_parent': n,
                      },
                    ),
                    'Pack added',
                    setSheet,
                    (e) => setSheet(() => error = e),
                  );
                  if (!context.mounted) return;
                  if (ok) {
                    Navigator.pop(context);
                  } else {
                    setSheet(() => saving = false);
                  }
                }, busy: saving)
              else
                _removeButton(m, 'Remove this pack', () async {
                  final ok = await _run(
                    () => shop._shop(
                      'POST',
                      '/api/v1/vendor/shop/products/{productId}/packaging/{relationId}/archive',
                      params: {'productId': _id, 'relationId': '${pack['id']}'},
                      body: {'expected_version': pack['version']},
                    ),
                    'Removed',
                    setSheet,
                    (e) => setSheet(() => error = e),
                  );
                  if (ok && context.mounted) Navigator.pop(context);
                }),
            ],
          ),
        ),
      ),
    );
  }

  // ----- Barcodes -----

  static const _codeTypes = [
    ('BARCODE', 'Barcode'),
    ('INTERNAL_SKU', 'Your code (SKU)'),
    ('MANUFACTURER_CODE', 'Maker’s code'),
  ];

  Future<void> _codeSheet([JsonObject? code, String? variantId]) async {
    final m = _M(context);
    String? variant = variantId ?? _variants.firstOrNull?['id']?.toString();
    String type = '${code?['identifier_type'] ?? 'BARCODE'}';
    final value = TextEditingController(
      text: '${code?['identifier_value'] ?? ''}',
    );
    var saving = false;
    String? error;
    await _sheet<void>(
      context,
      (context, setSheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetTitle(
                m,
                Icons.qr_code_2_rounded,
                code == null ? 'New code' : _words(type),
                code == null
                    ? 'Type the number under the barcode. It helps staff find it fast.'
                    : null,
              ),
              if (code == null) ...[
                if (_variants.length > 1) ...[
                  _fieldLabel(m, 'Size'),
                  _choiceChips(
                    m,
                    _sizeChoices,
                    variant,
                    (v) => setSheet(() => variant = v),
                  ),
                ],
                _fieldLabel(m, 'Kind'),
                _choiceChips(
                  m,
                  _codeTypes,
                  type,
                  (v) => setSheet(() => type = v),
                ),
                _fieldLabel(m, 'Code'),
                TextField(
                  controller: value,
                  autofocus: true,
                  keyboardType: type == 'BARCODE'
                      ? TextInputType.number
                      : TextInputType.text,
                  textCapitalization: TextCapitalization.characters,
                  style: m.t(17, w: FontWeight.w600).copyWith(letterSpacing: 1),
                  decoration: _input(
                    m,
                    type == 'BARCODE' ? '5449000000996' : 'e.g. FNT-50',
                  ),
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    '${code['identifier_value']}',
                    style: m
                        .t(22, w: FontWeight.w700)
                        .copyWith(letterSpacing: 1.5),
                  ),
                ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: m.t(14, c: m.red)),
              ],
              const SizedBox(height: 18),
              if (code == null)
                _sheetButton(m, 'Add code', () async {
                  if (value.text.trim().length < 3 || variant == null) {
                    setSheet(() => error = 'Type the code.');
                    return;
                  }
                  setSheet(() {
                    saving = true;
                    error = null;
                  });
                  final ok = await _run(
                    () => shop._shop(
                      'POST',
                      '/api/v1/vendor/shop/variants/{variantId}/identifiers',
                      params: {'variantId': variant!},
                      body: {
                        'identifier_type': type,
                        'identifier_value': value.text.trim(),
                      },
                    ),
                    'Code added',
                    setSheet,
                    (e) => setSheet(() => error = e),
                  );
                  if (!context.mounted) return;
                  if (ok) {
                    Navigator.pop(context);
                  } else {
                    setSheet(() => saving = false);
                  }
                }, busy: saving)
              else
                _removeButton(m, 'Remove this code', () async {
                  final ok = await _run(
                    () => shop._shop(
                      'POST',
                      '/api/v1/vendor/shop/variants/{variantId}/identifiers/{identifierId}/archive',
                      params: {
                        'variantId': variantId!,
                        'identifierId': '${code['id']}',
                      },
                      body: {'expected_version': code['version']},
                    ),
                    'Removed',
                    setSheet,
                    (e) => setSheet(() => error = e),
                  );
                  if (ok && context.mounted) Navigator.pop(context);
                }),
            ],
          ),
        ),
      ),
    );
  }

  // ----- Price breaks -----

  Future<void> _breakSheet([JsonObject? tier, String? listingId]) async {
    final m = _M(context);
    String? listing = listingId ?? widget.sizes.firstOrNull?.listingId;
    final from = TextEditingController(text: '${tier?['min_quantity'] ?? ''}');
    final upTo = TextEditingController(text: '${tier?['max_quantity'] ?? ''}');
    final each = TextEditingController(
      text: _minorText((tier?['unit_price_minor'] as num?)?.toInt()),
    );
    var saving = false;
    String? error;
    int? baseFor(String? id) =>
        (widget.sizes
                    .where((s) => s.listingId == id)
                    .firstOrNull
                    ?.variant['retail_price_minor']
                as num?)
            ?.toInt();
    Widget numberField(
      String label,
      TextEditingController c,
      String hint,
      StateSetter setSheet, {
      bool autofocus = false,
    }) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _fieldLabel(m, label),
          TextField(
            controller: c,
            autofocus: autofocus,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setSheet(() {}),
            style: m.t(16, w: FontWeight.w600),
            decoration: _input(m, hint),
          ),
        ],
      ),
    );
    await _sheet<void>(context, (context, setSheet) {
      final min = int.tryParse(from.text.trim());
      final price = parseNaira(each.text);
      final base = baseFor(listing);
      final preview = min != null && price != null
          ? base != null && price < base
                ? 'Buying $min pays ${menuMoney(price)} each instead of ${menuMoney(base)}. They save ${menuMoney((base - price) * min)}.'
                : 'Buying $min pays ${menuMoney(price)} each.'
          : null;
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetTitle(
                m,
                Icons.local_offer_outlined,
                tier == null ? 'New price break' : 'Price break',
                tier == null
                    ? 'Customers pay less for each one when they buy more. They see it on the product.'
                    : null,
              ),
              if (tier == null) ...[
                if (widget.sizes.length > 1) ...[
                  _fieldLabel(m, 'Size'),
                  _choiceChips(
                    m,
                    [for (final s in widget.sizes) (s.listingId, s.name)],
                    listing,
                    (v) => setSheet(() => listing = v),
                  ),
                ],
                Row(
                  children: [
                    numberField(
                      'From',
                      from,
                      'e.g. 12',
                      setSheet,
                      autofocus: true,
                    ),
                    const SizedBox(width: 12),
                    numberField('Up to', upTo, 'Or more', setSheet),
                  ],
                ),
                _fieldLabel(m, 'Price for each'),
                TextField(
                  controller: each,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setSheet(() {}),
                  style: m.t(16, w: FontWeight.w600),
                  decoration: _input(
                    m,
                    base == null ? '0' : _minorText(base),
                    prefix: '₦ ',
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  child: preview == null
                      ? const SizedBox(width: double.infinity)
                      : Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(top: 14),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: m.tint.withValues(alpha: m.dark ? .5 : .6),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.visibility_outlined,
                                size: 18,
                                color: m.teal,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  preview,
                                  style: m
                                      .t(13.5, w: FontWeight.w600)
                                      .copyWith(height: 1.4),
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    '${_breakRange(tier)}: ${menuMoney((tier['unit_price_minor'] as num?)?.toInt())} each',
                    style: m.t(20, w: FontWeight.w800),
                  ),
                ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: m.t(14, c: m.red)),
              ],
              const SizedBox(height: 18),
              if (tier == null)
                _sheetButton(m, 'Add price break', () async {
                  final max = int.tryParse(upTo.text.trim());
                  if (min == null || min < 2 || price == null) {
                    setSheet(
                      () => error =
                          'Add from how many (2 or more) and the price for each.',
                    );
                    return;
                  }
                  if (base != null && price >= base) {
                    setSheet(
                      () => error =
                          'The price must be lower than ${menuMoney(base)}.',
                    );
                    return;
                  }
                  if (max != null && max < min) {
                    setSheet(() => error = '“Up to” must be $min or more.');
                    return;
                  }
                  setSheet(() {
                    saving = true;
                    error = null;
                  });
                  final ok = await _run(
                    () => shop._shop(
                      'POST',
                      '/api/v1/vendor/shop/listings/{listingId}/quantity-breaks',
                      params: {'listingId': listing!},
                      body: {
                        'min_quantity': min,
                        'max_quantity': ?max,
                        'unit_price_minor': price,
                        'wholesale_only': false,
                      },
                    ),
                    'Price break added',
                    setSheet,
                    (e) => setSheet(() => error = e),
                  );
                  if (!context.mounted) return;
                  if (ok) {
                    Navigator.pop(context);
                  } else {
                    setSheet(() => saving = false);
                  }
                }, busy: saving)
              else
                _removeButton(m, 'Remove this price break', () async {
                  final ok = await _run(
                    () => shop._shop(
                      'POST',
                      '/api/v1/vendor/shop/listings/{listingId}/quantity-breaks/{breakId}/archive',
                      params: {
                        'listingId': listingId!,
                        'breakId': '${tier['id']}',
                      },
                      body: {'expected_version': tier['version']},
                    ),
                    'Removed',
                    setSheet,
                    (e) => setSheet(() => error = e),
                  );
                  if (ok && context.mounted) Navigator.pop(context);
                }),
            ],
          ),
        ),
      );
    });
  }

  String _breakRange(JsonObject b) => b['max_quantity'] == null
      ? '${b['min_quantity']} or more'
      : '${b['min_quantity']}–${b['max_quantity']}';

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final multi = _variants.length > 1;
    final allCodes = [
      for (final v in _variants)
        for (final c in _codes['${v['id']}'] ?? const <JsonObject>[])
          ('${v['id']}', c),
    ];
    final allBreaks = [
      for (final s in widget.sizes)
        for (final b in _breaks[s.listingId] ?? const <JsonObject>[]) (s, b),
      if (widget.sample)
        for (final b in _breaks['sample'] ?? const <JsonObject>[]) (null, b),
    ];
    final blue = m.dark ? const Color(0xFF8AB4F8) : const Color(0xFF2F6DB5);
    final violet = m.dark ? const Color(0xFFC3B5F0) : const Color(0xFF6B54A8);
    final green = m.dark ? const Color(0xFF81C995) : const Color(0xFF2E7D4F);
    final media = [
      for (final r in (widget.product['media_refs'] as List? ?? const [])) '$r',
    ];
    final price =
        (widget.sizes.firstOrNull?.variant['retail_price_minor'] as num?)
            ?.toInt();
    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text('Selling options', style: m.t(18, w: FontWeight.w700)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: m.t(15, c: m.muted),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonal(
                      onPressed: _load,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: widget.sample ? () async {} : _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
                children: [
                  // The product, so it is clear what these options are for.
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          m.tint,
                          m.tint.withValues(alpha: m.dark ? .35 : .45),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            width: 60,
                            height: 60,
                            color: m.card,
                            child: media.isEmpty || widget.sample
                                ? Icon(
                                    Icons.shopping_bag_outlined,
                                    color: m.teal,
                                    size: 26,
                                  )
                                : IgnorePointer(
                                    child: FittedBox(
                                      fit: BoxFit.cover,
                                      clipBehavior: Clip.hardEdge,
                                      child: MediaPreview(
                                        runtime: widget.runtime,
                                        targetType: 'SHOP_PRODUCT',
                                        targetRef: _id,
                                        ref: media.first,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${widget.product['name'] ?? ''}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: m.t(17, w: FontWeight.w800),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'How customers can buy it',
                                style: m.t(13.5, c: m.muted),
                              ),
                            ],
                          ),
                        ),
                        if (price != null)
                          Text(
                            menuMoney(price),
                            style: m.t(16, w: FontWeight.w800, c: m.teal),
                          ),
                      ],
                    ),
                  ),
                  _OptionCard(
                    icon: Icons.shopping_basket_outlined,
                    color: m.teal,
                    title: 'Ways to buy',
                    about:
                        'The choices customers pick from, each with its own price.',
                    addLabel: 'Add a way to buy',
                    onAdd: () => _unitSheet(),
                    children: [
                      for (final u in _units)
                        _recordRow(
                          m,
                          title: '${u['display_name']}',
                          note: [
                            'Sold by the ${_measureName(u['measure_ref']).toLowerCase()}',
                            if (multi) _variantName(u['variant_ref']),
                            if (((u['minimum_order_quantity'] as num?) ?? 1) >
                                1)
                              'At least ${u['minimum_order_quantity']}',
                            if (u['maximum_order_quantity'] != null)
                              'Up to ${u['maximum_order_quantity']}',
                          ].join(' · '),
                          value: menuMoney((u['price_minor'] as num?)?.toInt()),
                          tag: u['status'] == 'PAUSED'
                              ? _tag(m, 'Paused')
                              : null,
                          onTap: () => _unitSheet(u),
                        ),
                    ],
                  ),
                  _OptionCard(
                    icon: Icons.local_offer_outlined,
                    color: m.amber,
                    title: 'Price breaks',
                    about: widget.sizes.isEmpty && !widget.sample
                        ? 'Put it on sale at this branch first.'
                        : 'A lower price for bigger orders, like “12 or more: ₦350 each”.',
                    addLabel: widget.sizes.isEmpty && !widget.sample
                        ? null
                        : 'Add a price break',
                    onAdd: () => _breakSheet(),
                    children: [
                      for (final (size, b) in allBreaks)
                        _recordRow(
                          m,
                          title: _breakRange(b),
                          note: widget.sizes.length > 1 && size != null
                              ? size.name
                              : null,
                          value:
                              '${menuMoney((b['unit_price_minor'] as num?)?.toInt())} each',
                          tag: b['wholesale_only'] == true
                              ? _tag(m, 'Wholesale', color: m.muted)
                              : null,
                          onTap: () => _breakSheet(b, size?.listingId),
                        ),
                    ],
                  ),
                  if (_freshProduct)
                    _OptionCard(
                      icon: Icons.eco_outlined,
                      color: green,
                      title: 'Customer choices',
                      about:
                          'Things customers pick, like “Cleaned or uncleaned”.',
                      addLabel: 'Add a choice',
                      onAdd: () => _freshSheet(),
                      children: [
                        for (final f in _fresh)
                          _recordRow(
                            m,
                            title: _words(f['attribute_type']),
                            note: [
                              for (final o
                                  in (f['options'] as List? ?? const []))
                                '${jsonObject(o)['display_name']}',
                            ].join(' · '),
                            tag: f['selection_required'] == true
                                ? _tag(m, 'Must choose', color: green)
                                : null,
                            onTap: () => _freshSheet(f),
                          ),
                      ],
                    ),
                  if (multi || _packs.isNotEmpty)
                    _OptionCard(
                      icon: Icons.inventory_2_outlined,
                      color: violet,
                      title: 'Packs',
                      about:
                          'How your sizes fit together, like “1 carton holds 12 packs”.',
                      addLabel: multi ? 'Add a pack' : null,
                      onAdd: () => _packSheet(),
                      children: [
                        for (final p in _packs)
                          _recordRow(
                            m,
                            title:
                                '1 ${_variantName(p['parent_variant_ref'])} holds ${p['units_per_parent']}',
                            note: _variantName(p['child_variant_ref']),
                            onTap: () => _packSheet(p),
                          ),
                      ],
                    ),
                  _OptionCard(
                    icon: Icons.qr_code_2_rounded,
                    color: blue,
                    title: 'Barcodes',
                    about:
                        'For your staff only, to find it fast. Customers don’t see it.',
                    addLabel: 'Add a barcode',
                    onAdd: () => _codeSheet(),
                    children: [
                      for (final (variantId, code) in allCodes)
                        _recordRow(
                          m,
                          title: '${code['identifier_value']}',
                          note: [
                            _codeTypes
                                    .where(
                                      (t) => t.$1 == code['identifier_type'],
                                    )
                                    .firstOrNull
                                    ?.$2 ??
                                _words(code['identifier_type']),
                            if (multi) _variantName(variantId),
                          ].join(' · '),
                          onTap: () => _codeSheet(code, variantId),
                        ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

/// One group of selling options: a coloured icon, a title, one line on
/// what it is for, its records, and a soft add tile at the foot.
class _OptionCard extends StatelessWidget {
  const _OptionCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.about,
    required this.children,
    required this.onAdd,
    this.addLabel,
  });
  final IconData icon;
  final Color color;
  final String title, about;
  final String? addLabel;
  final List<Widget> children;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    return Container(
      margin: const EdgeInsets.only(top: 16),
      decoration: m.box(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: m.dark ? .2 : .11),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: m.t(16, w: FontWeight.w700),
                          ),
                        ),
                        if (children.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: m.dark ? .2 : .11),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              '${children.length}',
                              style: m.t(12, w: FontWeight.w800, c: color),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      about,
                      style: m.t(13.5, c: m.muted).copyWith(height: 1.35),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (children.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (var i = 0; i < children.length; i++) ...[
              Divider(height: 1, color: m.line),
              children[i],
            ],
          ],
          if (addLabel != null) ...[
            const SizedBox(height: 10),
            Material(
              color: color.withValues(alpha: m.dark ? .14 : .07),
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                onTap: onAdd,
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  height: 48,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add_rounded, size: 20, color: color),
                      const SizedBox(width: 6),
                      Text(
                        addLabel!,
                        style: m.t(14.5, w: FontWeight.w700, c: color),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A new measure, from the "Sold by" chips: a name and its kind.
Future<JsonObject?> showNewMeasureSheet(
  BuildContext context,
  VendorRuntime runtime,
) async {
  const kinds = [
    (
      'LOCAL_CONTAINER',
      'Market measure',
      'Like a mudu, derica or paint bucket',
    ),
    ('COUNT', 'Count', 'Like tubers, heads or bunches'),
    ('PACKAGE', 'Pack', 'Like a carton, crate or bag'),
    ('MASS', 'Weight', 'An exact weight in grams'),
    ('VOLUME', 'Liquid', 'An exact amount in millilitres'),
  ];
  final m = _M(context);
  final shop = ShopKit(runtime, '');
  final name = TextEditingController();
  final amount = TextEditingController();
  var kind = 'LOCAL_CONTAINER';
  var saving = false;
  String? error;
  return _sheet<JsonObject>(context, (context, setSheet) {
    final exact = {'MASS', 'VOLUME'}.contains(kind);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sheetTitle(
              m,
              Icons.straighten_rounded,
              'New measure',
              'A unit your market sells in that isn’t in the list.',
            ),
            _fieldLabel(m, 'Name'),
            TextField(
              controller: name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              style: m.t(16, w: FontWeight.w600),
              decoration: _input(m, 'e.g. Mudu'),
            ),
            _fieldLabel(m, 'Kind'),
            _choiceChips(
              m,
              [for (final k in kinds) (k.$1, k.$2)],
              kind,
              (v) => setSheet(() => kind = v),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                kinds.firstWhere((k) => k.$1 == kind).$3,
                style: m.t(13, c: m.muted),
              ),
            ),
            if (exact) ...[
              _fieldLabel(
                m,
                kind == 'MASS' ? 'How many grams' : 'How many millilitres',
              ),
              TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: m.t(16, w: FontWeight.w600),
                decoration: _input(m, '1000'),
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: 12),
              Text(error!, style: m.t(14, c: m.red)),
            ],
            const SizedBox(height: 18),
            _sheetButton(m, 'Add measure', () async {
              final label = name.text.trim();
              final base = int.tryParse(amount.text.trim());
              if (label.length < 2 || (exact && base == null)) {
                setSheet(
                  () => error = exact
                      ? 'Add a name and the amount.'
                      : 'Add a name.',
                );
                return;
              }
              if (HomeSample.on) {
                showVendorToast(context, 'Sample shop. Nothing was saved.');
                Navigator.pop(context);
                return;
              }
              setSheet(() {
                saving = true;
                error = null;
              });
              try {
                final made = await shop._shop(
                  'POST',
                  '/api/v1/vendor/shop/measurements',
                  body: {
                    'code': label.toUpperCase().replaceAll(
                      RegExp(r'[^A-Z0-9]+'),
                      '_',
                    ),
                    'family': kind,
                    'display_name': label,
                    'base_quantity': ?(exact
                        ? base
                        : (kind == 'COUNT' ? 1 : null)),
                  },
                );
                if (context.mounted) {
                  Navigator.pop(
                    context,
                    jsonObject(made['measurement'] ?? made),
                  );
                }
              } catch (e) {
                setSheet(() {
                  saving = false;
                  error = _errorText(e, 'Couldn’t add it. Try again.');
                });
              }
            }, busy: saving),
          ],
        ),
      ),
    );
  });
}

// ===================== Food: prep time and delivery =====================

/// The dish's prep time and how it travels, loaded together.
class DishProfiles {
  DishProfiles(this.runtime, this.itemId);
  final VendorRuntime runtime;
  final String itemId;
  JsonObject prep = const {}, delivery = const {};
  bool prepSet = false, deliverySet = false;

  Future<JsonObject> _get(String path) async =>
      (await runtime.backend.foodCatalogueApi.request(
        'GET',
        path,
        pathParameters: {'itemId': itemId},
      )).object;

  Future<void> load() async {
    final results = await Future.wait([
      _get('/api/v1/vendor/food/items/{itemId}/prep-profile'),
      _get('/api/v1/vendor/food/items/{itemId}/logistics-profile'),
    ]);
    prep = jsonObject(results[0]['profile'] ?? const {});
    prepSet = results[0]['configured'] == true;
    delivery = jsonObject(results[1]['profile'] ?? const {});
    deliverySet = results[1]['configured'] == true;
  }

  String get prepText => prepSet
      ? '${prep['prep_min_minutes']}–${prep['prep_max_minutes']} min'
      : 'Not set';

  String get deliveryText {
    if (!deliverySet) return 'Not set';
    return [
      _words(delivery['temperature_class']),
      if (delivery['package_size_class'] != null)
        '${_words(delivery['package_size_class'])} bag',
      if (delivery['fragile'] == true) 'Fragile',
      if (delivery['spill_risk'] == true) 'Can spill',
    ].join(' · ');
  }

  Future<void> savePrep(int min, int max) =>
      runtime.backend.foodCatalogueApi.request(
        'PUT',
        '/api/v1/vendor/food/items/{itemId}/prep-profile',
        pathParameters: {'itemId': itemId},
        body: VendorPayload({
          'prep_min_minutes': min,
          'prep_max_minutes': max,
          'expected_version': prep['version'] ?? 0,
        }),
        command: VendorCommand.create(),
      );

  Future<void> saveDelivery(JsonObject fields) =>
      runtime.backend.foodCatalogueApi.request(
        'PUT',
        '/api/v1/vendor/food/items/{itemId}/logistics-profile',
        pathParameters: {'itemId': itemId},
        body: VendorPayload({
          ...fields,
          'expected_version': delivery['version'] ?? 0,
        }),
        command: VendorCommand.create(),
      );
}

/// Prep time: quick ranges to tap, or your own.
Future<bool> showPrepSheet(BuildContext context, DishProfiles p) async {
  final m = _M(context);
  const ranges = [(5, 10), (10, 20), (20, 30), (30, 45), (45, 60)];
  var min = (p.prep['prep_min_minutes'] as num?)?.toInt() ?? 10;
  var max = (p.prep['prep_max_minutes'] as num?)?.toInt() ?? 20;
  var saving = false;
  String? error;
  Widget stepper(String label, int value, ValueChanged<int> onChanged) =>
      Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            border: Border.all(color: m.line),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Text(label, style: m.t(13, c: m.muted)),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: value <= 0 ? null : () => onChanged(value - 5),
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  Text('$value', style: m.t(22, w: FontWeight.w800)),
                  IconButton(
                    onPressed: value >= 240 ? null : () => onChanged(value + 5),
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
              Text('minutes', style: m.t(12, c: m.muted)),
            ],
          ),
        ),
      );
  final saved = await _sheet<bool>(
    context,
    (context, setSheet) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sheetTitle(
              m,
              Icons.timer_outlined,
              'Prep time',
              'How long the kitchen takes. Customers see when to expect it.',
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (a, b) in ranges)
                  ChoiceChip(
                    label: Text('$a–$b min'),
                    selected: min == a && max == b,
                    showCheckmark: false,
                    selectedColor: m.teal,
                    backgroundColor: m.card,
                    side: BorderSide(
                      color: min == a && max == b ? m.teal : m.line,
                    ),
                    labelStyle: m.t(
                      14,
                      w: FontWeight.w600,
                      c: min == a && max == b ? m.onTeal : m.ink,
                    ),
                    onSelected: (_) => setSheet(() {
                      min = a;
                      max = b;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                stepper(
                  'Fastest',
                  min,
                  (v) => setSheet(() {
                    min = v;
                    if (max < min) max = min;
                  }),
                ),
                const SizedBox(width: 10),
                stepper(
                  'Slowest',
                  max,
                  (v) => setSheet(() {
                    max = v;
                    if (min > max) min = max;
                  }),
                ),
              ],
            ),
            if (error != null) ...[
              const SizedBox(height: 12),
              Text(error!, style: m.t(14, c: m.red)),
            ],
            const SizedBox(height: 18),
            _sheetButton(m, 'Save', () async {
              if (HomeSample.on) {
                showVendorToast(context, 'Sample menu. Nothing was saved.');
                Navigator.pop(context, false);
                return;
              }
              setSheet(() => saving = true);
              try {
                await p.savePrep(min, max);
                if (context.mounted) Navigator.pop(context, true);
              } catch (e) {
                setSheet(() {
                  saving = false;
                  error = _errorText(e, 'Couldn’t save. Try again.');
                });
              }
            }, busy: saving),
          ],
        ),
      ),
    ),
  );
  return saved == true;
}

/// How a dish travels: hot or cold, bag size, and care flags.
Future<bool> showDeliverySheet(BuildContext context, DishProfiles p) async {
  final m = _M(context);
  const temps = [
    ('HOT', 'Hot', Icons.local_fire_department_outlined),
    ('AMBIENT', 'Room temp', Icons.thermostat_outlined),
    ('COLD', 'Cold', Icons.ac_unit_rounded),
    ('FROZEN', 'Frozen', Icons.severe_cold_rounded),
  ];
  var temp = '${p.delivery['temperature_class'] ?? 'HOT'}';
  var size = '${p.delivery['package_size_class'] ?? 'SMALL'}';
  var fragile = p.delivery['fragile'] == true;
  var spill = p.delivery['spill_risk'] == true;
  var saving = false;
  String? error;
  Widget flag(String title, String note, bool value, ValueChanged<bool> on) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: m.t(15, w: FontWeight.w600)),
                  Text(note, style: m.t(13, c: m.muted)),
                ],
              ),
            ),
            MenuSwitch(value: value, onChanged: on),
          ],
        ),
      );
  final saved = await _sheet<bool>(
    context,
    (context, setSheet) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sheetTitle(
              m,
              Icons.delivery_dining_outlined,
              'Delivery',
              'Riders use this to carry it the right way.',
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                for (final (code, label, icon) in temps) ...[
                  if (code != 'HOT') const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      onTap: () => setSheet(() => temp = code),
                      borderRadius: BorderRadius.circular(16),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: temp == code ? m.tint : m.card,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: temp == code ? m.teal : m.line,
                            width: temp == code ? 1.5 : 1,
                          ),
                        ),
                        child: Column(
                          children: [
                            Icon(icon, color: temp == code ? m.teal : m.muted),
                            const SizedBox(height: 4),
                            FittedBox(
                              child: Text(
                                label,
                                style: m.t(
                                  12.5,
                                  w: FontWeight.w700,
                                  c: temp == code ? m.ink : m.muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            _fieldLabel(m, 'Bag size'),
            _choiceChips(
              m,
              const [
                ('SMALL', 'Small'),
                ('MEDIUM', 'Medium'),
                ('LARGE', 'Large'),
              ],
              size,
              (v) => setSheet(() => size = v),
            ),
            flag(
              'Fragile',
              'Handle with care',
              fragile,
              (v) => setSheet(() => fragile = v),
            ),
            flag(
              'Can spill',
              'Soups, stews, drinks',
              spill,
              (v) => setSheet(() => spill = v),
            ),
            if (error != null) ...[
              const SizedBox(height: 12),
              Text(error!, style: m.t(14, c: m.red)),
            ],
            const SizedBox(height: 18),
            _sheetButton(m, 'Save', () async {
              if (HomeSample.on) {
                showVendorToast(context, 'Sample menu. Nothing was saved.');
                Navigator.pop(context, false);
                return;
              }
              setSheet(() => saving = true);
              try {
                await p.saveDelivery({
                  'temperature_class': temp,
                  'package_size_class': size,
                  'fragile': fragile,
                  'spill_risk': spill,
                });
                if (context.mounted) Navigator.pop(context, true);
              } catch (e) {
                setSheet(() {
                  saving = false;
                  error = _errorText(e, 'Couldn’t save. Try again.');
                });
              }
            }, busy: saving),
          ],
        ),
      ),
    ),
  );
  return saved == true;
}

// ===================== Food: opening hours =====================

const _dayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _daysText(List<int> days) {
  final d = [...days]..sort();
  if (d.length == 7) return 'Every day';
  if (d.join() == '12345') return 'Mon–Fri';
  if (d.join() == '67') return 'Weekends';
  final contiguous = d.length > 2 && d.last - d.first == d.length - 1;
  if (contiguous) return '${_dayShort[d.first - 1]}–${_dayShort[d.last - 1]}';
  return d.map((x) => _dayShort[x - 1]).join(', ');
}

String _clock(Object? hhmm) {
  final parts = '${hhmm ?? ''}'.split(':');
  if (parts.length < 2) return '';
  final h = int.tryParse(parts[0]) ?? 0, mm = parts[1].padLeft(2, '0');
  final suffix = h < 12 ? 'am' : 'pm';
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return mm == '00' ? '$h12$suffix' : '$h12:$mm$suffix';
}

/// When the menu can be ordered from: a week at a glance, each set of
/// hours editable in a sheet.
class OpeningHoursScreen extends StatefulWidget {
  const OpeningHoursScreen({
    super.key,
    required this.runtime,
    required this.menuId,
  });
  final VendorRuntime runtime;
  final String menuId;
  @override
  State<OpeningHoursScreen> createState() => _OpeningHoursScreenState();
}

class _OpeningHoursScreenState extends State<OpeningHoursScreen> {
  List<JsonObject>? _rows;
  String? _error;
  bool get _sample => HomeSample.on;

  @override
  void initState() {
    super.initState();
    if (_sample) {
      _rows = [
        {
          'id': 's1',
          'days_of_week': [1, 2, 3, 4, 5],
          'start_local_time': '08:00',
          'end_local_time': '21:00',
        },
        {
          'id': 's2',
          'days_of_week': [6, 7],
          'start_local_time': '10:00',
          'end_local_time': '22:00',
        },
      ];
    } else {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final data = (await widget.runtime.backend.foodCatalogueApi.request(
        'GET',
        '/api/v1/vendor/food/menus/{menuId}/schedules',
        pathParameters: {'menuId': widget.menuId},
      )).data;
      final rows = MenuKit._list(data, 'schedules');
      if (mounted) {
        setState(() {
          _rows = rows.where((r) => r['status'] != 'ARCHIVED').toList();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _rows = [];
          _error = _errorText(e, 'Couldn’t load your hours.');
        });
      }
    }
  }

  List<int> _days(JsonObject r) => [
    for (final d in (r['days_of_week'] as List? ?? const []))
      (d as num).toInt(),
  ];

  Future<void> _edit([JsonObject? row]) async {
    final m = _M(context);
    final days = row == null ? <int>{1, 2, 3, 4, 5} : _days(row).toSet();
    var start = '${row?['start_local_time'] ?? '08:00'}'.substring(0, 5);
    var end = '${row?['end_local_time'] ?? '21:00'}'.substring(0, 5);
    var saving = false;
    String? error;
    Future<String?> pick(BuildContext context, String now) async {
      final parts = now.split(':');
      final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(
          hour: int.parse(parts[0]),
          minute: int.parse(parts[1]),
        ),
      );
      return t == null
          ? null
          : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    }

    Widget timeTile(
      BuildContext context,
      String label,
      String value,
      ValueChanged<String> on,
    ) => Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () async {
          final next = await pick(context, value);
          if (next != null) on(next);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          decoration: BoxDecoration(
            border: Border.all(color: m.line),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: m.t(13, c: m.muted)),
              const SizedBox(height: 2),
              Text(_clock(value), style: m.t(20, w: FontWeight.w800)),
            ],
          ),
        ),
      ),
    );

    await _sheet<void>(
      context,
      (context, setSheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetTitle(
                m,
                Icons.schedule_rounded,
                row == null ? 'New hours' : 'Hours',
              ),
              _fieldLabel(m, 'Days'),
              Row(
                children: [
                  for (var d = 1; d <= 7; d++) ...[
                    if (d > 1) const SizedBox(width: 6),
                    Expanded(
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => setSheet(
                          () => days.contains(d) ? days.remove(d) : days.add(d),
                        ),
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: days.contains(d) ? m.teal : m.card,
                              border: Border.all(
                                color: days.contains(d) ? m.teal : m.line,
                              ),
                            ),
                            child: Text(
                              _dayShort[d - 1].substring(0, 1),
                              style: m.t(
                                15,
                                w: FontWeight.w700,
                                c: days.contains(d) ? m.onTeal : m.ink,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              _fieldLabel(m, 'Time'),
              Row(
                children: [
                  timeTile(
                    context,
                    'Opens',
                    start,
                    (v) => setSheet(() => start = v),
                  ),
                  const SizedBox(width: 10),
                  timeTile(
                    context,
                    'Closes',
                    end,
                    (v) => setSheet(() => end = v),
                  ),
                ],
              ),
              if (end.compareTo(start) < 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Closes after midnight',
                    style: m.t(13, c: m.muted),
                  ),
                ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: m.t(14, c: m.red)),
              ],
              const SizedBox(height: 18),
              _sheetButton(m, 'Save', () async {
                if (days.isEmpty) {
                  setSheet(() => error = 'Pick at least one day.');
                  return;
                }
                if (start == end) {
                  setSheet(
                    () => error = 'Opening and closing can’t be the same.',
                  );
                  return;
                }
                if (_sample) {
                  showVendorToast(context, 'Sample menu. Nothing was saved.');
                  Navigator.pop(context);
                  return;
                }
                setSheet(() {
                  saving = true;
                  error = null;
                });
                try {
                  final body = {
                    'days_of_week': (days.toList()..sort()),
                    'start_local_time': start,
                    'end_local_time': end,
                  };
                  await widget.runtime.backend.foodCatalogueApi.request(
                    row == null ? 'POST' : 'PATCH',
                    row == null
                        ? '/api/v1/vendor/food/menus/{menuId}/schedules'
                        : '/api/v1/vendor/food/menus/{menuId}/schedules/{scheduleId}',
                    pathParameters: {
                      'menuId': widget.menuId,
                      if (row != null) 'scheduleId': '${row['id']}',
                    },
                    body: VendorPayload({
                      ...body,
                      if (row == null) 'label': 'CUSTOM',
                      if (row != null) 'expected_version': row['version'],
                    }),
                    command: VendorCommand.create(),
                  );
                  await _load();
                  if (context.mounted) Navigator.pop(context);
                } catch (e) {
                  setSheet(() {
                    saving = false;
                    error = _errorText(e, 'Couldn’t save. Try again.');
                  });
                }
              }, busy: saving),
              if (row != null)
                _removeButton(m, 'Remove these hours', () async {
                  if (_sample) {
                    Navigator.pop(context);
                    return;
                  }
                  try {
                    await widget.runtime.backend.foodCatalogueApi.request(
                      'POST',
                      '/api/v1/vendor/food/menus/{menuId}/schedules/{scheduleId}/archive',
                      pathParameters: {
                        'menuId': widget.menuId,
                        'scheduleId': '${row['id']}',
                      },
                      body: VendorPayload({'expected_version': row['version']}),
                      command: VendorCommand.create(),
                    );
                    await _load();
                    if (context.mounted) Navigator.pop(context);
                  } catch (e) {
                    setSheet(
                      () => error = _errorText(e, 'Couldn’t remove it.'),
                    );
                  }
                }),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final rows = _rows;
    final today = DateTime.now().weekday;
    String dayHours(int d) {
      final open = [
        for (final r in rows ?? const <JsonObject>[])
          if (_days(r).contains(d))
            '${_clock(r['start_local_time'])}–${_clock(r['end_local_time'])}',
      ];
      return open.isEmpty ? 'Closed' : open.join(', ');
    }

    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text('Opening hours', style: m.t(18, w: FontWeight.w700)),
      ),
      body: rows == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(_error!, style: m.t(14, c: m.red)),
                  ),
                if (rows.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: m.tint.withValues(alpha: .6),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.schedule_rounded, color: m.teal),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'No set hours. Customers can order whenever your branch is open.',
                            style: m.t(14).copyWith(height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                _group(m, 'This week'),
                _card(m, [
                  for (var d = 1; d <= 7; d++) ...[
                    if (d > 1) Divider(height: 1, color: m.line),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 52,
                            child: Text(
                              _dayShort[d - 1],
                              style: m.t(
                                _Type.value,
                                w: d == today
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                c: d == today ? m.teal : m.ink,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              rows.isEmpty ? 'Open with branch' : dayHours(d),
                              textAlign: TextAlign.right,
                              style: m.t(
                                _Type.value,
                                c: dayHours(d) == 'Closed' && rows.isNotEmpty
                                    ? m.muted
                                    : m.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ]),
                _group(m, 'Your hours', action: 'Add', onAction: () => _edit()),
                _card(m, [
                  if (rows.isEmpty)
                    _emptyLine(m, 'Add hours, like Mon–Fri 8am–9pm.')
                  else
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i > 0) Divider(height: 1, color: m.line),
                      _recordRow(
                        m,
                        title: _daysText(_days(rows[i])),
                        value:
                            '${_clock(rows[i]['start_local_time'])}–${_clock(rows[i]['end_local_time'])}',
                        onTap: () => _edit(rows[i]),
                      ),
                    ],
                ]),
              ],
            ),
    );
  }
}
