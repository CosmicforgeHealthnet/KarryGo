import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/network/vendor_command.dart';
import '../../../core/network/vendor_feature_api.dart';
import '../../orders/ui/order_design.dart';
import '../state/catalogue_controller.dart';
import 'catalogue_fields.dart';

/// One simple screen to put a shop product on sale: name, category, price and
/// how many are in stock. Behind the scenes it creates the product, each size,
/// the branch listing and the opening stock, so the vendor never has to.
Future<String?> openShopProductForm(
  BuildContext context, {
  required VendorRuntime runtime,
  required String branchId,
  required String currency,
}) => orderPage<String>(
  context,
  _ShopProductForm(runtime: runtime, branchId: branchId, currency: currency),
);

class _Size {
  final name = TextEditingController();
  final price = TextEditingController();
  final stock = TextEditingController(text: '');
  String? variantId, sellUnitId, listingId, basisId;
  bool stocked = false;
  void dispose() {
    name.dispose();
    price.dispose();
    stock.dispose();
  }
}

class _ShopProductForm extends StatefulWidget {
  const _ShopProductForm({
    required this.runtime,
    required this.branchId,
    required this.currency,
  });
  final VendorRuntime runtime;
  final String branchId;
  final String currency;
  @override
  State<_ShopProductForm> createState() => _ShopProductFormState();
}

class _ShopProductFormState extends State<_ShopProductForm> {
  static const _weights = [
    ('Under 1 kg', 700),
    ('1 – 5 kg', 3000),
    ('5 – 15 kg', 10000),
    ('Over 15 kg', 25000),
  ];

  final _name = TextEditingController();
  final _sizes = [_Size()];
  List<JsonObject> _categories = [];
  String? _categoryId, _error, _productId, _step;

  /// Rough weight of one item, in grams. Riders need it to pick a vehicle.
  int? _weight;

  /// Count stock (customers cannot buy more than you have) or not (always
  /// available until you mark it sold out, e.g. fresh market produce).
  bool _countStock = true;
  int? _productVersion;
  bool _loading = true, _saving = false, _tried = false;

  VendorFeatureApi get _api => widget.runtime.backend.shopCatalogueApi;
  String get _symbol => widget.currency == 'NGN' ? '₦' : '${widget.currency} ';

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  @override
  void dispose() {
    _name.dispose();
    for (final s in _sizes) {
      s.dispose();
    }
    super.dispose();
  }

  Future<JsonObject> _send(
    String method,
    String path, {
    Map<String, String> params = const {},
    JsonObject? body,
    Map<String, String> query = const {},
  }) async {
    final response = await _api.request(
      method,
      path,
      pathParameters: params,
      query: query,
      body: body == null ? null : VendorPayload(body),
      command: method == 'GET' ? null : VendorCommand.create(),
    );
    final data = response.data;
    return data is Map ? jsonObject(data) : {'items': data};
  }

  Future<void> _loadCategories() async {
    try {
      final data = await _send(
        'GET',
        '/api/v1/vendor/shop/categories',
        query: {'limit': '100'},
      );
      final list = (data['items'] as List? ?? [])
          .map(jsonObject)
          .where((c) => c['status'] != 'ARCHIVED');
      if (!mounted) return;
      setState(() {
        _categories = list.toList();
        _categoryId ??= _categories.length == 1
            ? _categories.first['id'].toString()
            : null;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = CatalogueController.message(e);
        });
      }
    }
  }

  Future<void> _newCategory() async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => const _NewCategoryDialog(),
    );
    if (name == null || name.isEmpty || !mounted) return;
    await _createCategory(name);
  }

  Future<void> _createCategory(String name) async {
    try {
      final created = await _send(
        'POST',
        '/api/v1/vendor/shop/categories',
        body: {'name': name},
      );
      if (!mounted) return;
      setState(() {
        _categories = [..._categories, created];
        _categoryId = created['id'].toString();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(CatalogueController.message(e))));
      }
    }
  }

  String? get _problem {
    if (_name.text.trim().isEmpty) return 'Enter the product name';
    if (_categoryId == null) return 'Choose a category';
    if (_weight == null) return 'Choose how heavy one item is';
    for (var i = 0; i < _sizes.length; i++) {
      final s = _sizes[i];
      if (_sizes.length > 1 && s.name.text.trim().isEmpty) {
        return 'Name size ${i + 1}, e.g. 1 litre';
      }
      if ((catalogueMinor(s.price.text) ?? 0) <= 0) {
        return _sizes.length > 1
            ? 'Enter a price for size ${i + 1}'
            : 'Enter the price';
      }
    }
    return null;
  }

  Future<String> _sellingModel() async {
    final data = await _send(
      'GET',
      '/api/v1/vendor/shop/branches/{branchId}/operating-models',
      params: {'branchId': widget.branchId},
    );
    final config = jsonObject(data['configuration'] ?? {});
    final models = (config['models'] as List? ?? []).map(jsonObject);
    final primary = config['primary_model']?.toString();
    if (primary != null && primary.isNotEmpty) return primary;
    if (models.isNotEmpty) return models.first['operating_model'].toString();
    final eligible = (data['eligible_capabilities'] as List? ?? [])
        .map((e) => e.toString())
        .toList();
    if (eligible.isEmpty) {
      throw StateError(
        'This branch is not set up to sell shop products yet. Add a shop business type for it in Settings.',
      );
    }
    await _send(
      'PUT',
      '/api/v1/vendor/shop/branches/{branchId}/operating-models',
      params: {'branchId': widget.branchId},
      body: {
        'models': [eligible.first],
        'primary_model': eligible.first,
        'expected_version': config['version'] ?? 0,
      },
    );
    return eligible.first;
  }

  Future<String> _pieceMeasure() async {
    final data = await _send(
      'GET',
      '/api/v1/vendor/shop/measurements',
      query: {'limit': '100'},
    );
    final all = (data['items'] as List? ?? []).map(jsonObject);
    final piece = all.firstWhere(
      (m) => m['code'] == 'PIECE' && m['status'] == 'ACTIVE',
      orElse: () => all.firstWhere(
        (m) => m['measurement_family'] == 'COUNT' && m['status'] == 'ACTIVE',
        orElse: () => throw StateError(
          'Stock units are unavailable right now. Try again shortly.',
        ),
      ),
    );
    return piece['id'].toString();
  }

  Future<void> _save() async {
    setState(() => _tried = true);
    if (_problem != null || _saving) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      _status('Getting things ready…');
      final model = await _sellingModel();
      final measure = await _pieceMeasure();
      final name = _name.text.trim();
      if (_productId == null) {
        _status('Creating product…');
        final product = await _send(
          'POST',
          '/api/v1/vendor/shop/products',
          body: {
            'name': name,
            'category_id': _categoryId,
            'product_class': 'PACKAGED',
            'operating_models': [model],
          },
        );
        _productId = product['id'].toString();
        _productVersion = product['version'] as int?;
      }
      for (var i = 0; i < _sizes.length; i++) {
        final s = _sizes[i];
        final label = _sizes.length == 1 ? 'Regular' : s.name.text.trim();
        final price = catalogueMinor(s.price.text)!;
        final stock = int.tryParse(s.stock.text.trim()) ?? 0;
        _status(_sizes.length == 1 ? 'Setting price…' : 'Adding $label…');
        s.variantId ??= (await _send(
          'POST',
          '/api/v1/vendor/shop/products/{productId}/variants',
          params: {'productId': _productId!},
          body: {
            'name': label,
            'package_level': 'EACH',
            'pack_quantity': 1,
            'retail_price_minor': price,
            'net_weight_grams': _weight,
          },
        ))['id'].toString();
        s.sellUnitId ??= (await _send(
          'POST',
          '/api/v1/vendor/shop/products/{productId}/sell-units',
          params: {'productId': _productId!},
          body: {
            'variant_id': s.variantId,
            'measure_id': measure,
            'display_name': _sizes.length == 1 ? name : label,
            'measurement_mode': 'FIXED',
            'price_minor': price,
          },
        ))['id'].toString();
        s.listingId ??= (await _send(
          'POST',
          '/api/v1/vendor/shop/branches/{branchId}/listings',
          params: {'branchId': widget.branchId},
          body: {
            'variant_id': s.variantId,
            'operating_model': model,
            'retail_enabled': true,
            // Out of stock stays visible, labelled, so customers know it exists.
            'auto_hide_unavailable': false,
            'stock_tracking': _countStock ? 'TRACKED' : 'UNTRACKED',
            'sell_unit_ids': [s.sellUnitId],
          },
        ))['id'].toString();
        if (!_countStock) continue;
        _status('Saving stock…');
        s.basisId ??= (await _send(
          'PUT',
          '/api/v1/vendor/shop/branches/{branchId}/inventory/stock-bases',
          params: {'branchId': widget.branchId},
          body: {
            'listing_id': s.listingId,
            'measure_id': measure,
            'consumption_mode': 'SAME_UNIT',
            'allocation_policy': 'FIFO',
          },
        ))['id'].toString();
        if (stock > 0 && !s.stocked) {
          await setShopStock(
            widget.runtime.backend.inventoryApi,
            branchId: widget.branchId,
            itemId: s.basisId!,
            quantity: stock,
          );
          s.stocked = true;
        }
      }
      _status('Putting it on sale…');
      final current = await _send(
        'GET',
        '/api/v1/vendor/shop/products/{productId}',
        params: {'productId': _productId!},
      );
      if (current['status'] != 'ACTIVE') {
        await _send(
          'PATCH',
          '/api/v1/vendor/shop/products/{productId}',
          params: {'productId': _productId!},
          body: {
            'status': 'ACTIVE',
            'expected_version': current['version'] ?? _productVersion,
          },
        );
      }
      if (mounted) Navigator.pop(context, _productId);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _productId == null
              ? CatalogueController.message(e)
              : '${CatalogueController.message(e)} Your progress is kept — tap Try again.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _step = null;
        });
      }
    }
  }

  void _status(String text) {
    if (mounted) setState(() => _step = text);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final problem = _problem;
    final multi = _sizes.length > 1;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: const Text('Add product'),
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Text(
                  'Customers will see this in your shop.',
                  style: TextStyle(
                    fontSize: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                _Label('Product name'),
                TextField(
                  controller: _name,
                  enabled: _productId == null,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: _input(
                    context,
                    hint: 'e.g. Peak Milk 400g',
                    error: _tried && _name.text.trim().isEmpty,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 24),
                _Label('Category'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _categories.isEmpty
                        ? 'Where this shows in your shop, like an aisle. Tap New to create one, e.g. Drinks.'
                        : 'Where this shows in your shop, like an aisle. Tap one to choose it.',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in _categories)
                      ChoiceChip(
                        label: Text(c['name'].toString()),
                        selected: _categoryId == c['id'],
                        showCheckmark: true,
                        onSelected: _productId != null
                            ? null
                            : (_) => setState(
                                () => _categoryId = c['id'].toString(),
                              ),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('New category'),
                      onPressed: _productId != null ? null : _newCategory,
                    ),
                  ],
                ),
                if (_tried && _categoryId == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _categories.isEmpty
                          ? 'Tap New to create your first category, e.g. Drinks.'
                          : 'Choose a category.',
                      style: TextStyle(fontSize: 12, color: scheme.error),
                    ),
                  ),
                const SizedBox(height: 24),
                _Label('How heavy is one?'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'So we send the right rider, bike or car.',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (label, grams) in _weights)
                      ChoiceChip(
                        label: Text(label),
                        selected: _weight == grams,
                        onSelected: _productId != null
                            ? null
                            : (_) => setState(() => _weight = grams),
                      ),
                  ],
                ),
                if (_tried && _weight == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Choose how heavy one item is.',
                      style: TextStyle(fontSize: 12, color: scheme.error),
                    ),
                  ),
                const SizedBox(height: 24),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: SwitchListTile(
                    value: _countStock,
                    onChanged: _productId != null
                        ? null
                        : (value) => setState(() => _countStock = value),
                    contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                    title: const Text(
                      'Count stock',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      _countStock
                          ? 'Customers can only buy what you have.'
                          : 'Always available. Mark it sold out when you run out.',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                for (var i = 0; i < _sizes.length; i++)
                  _sizeCard(context, i, multi),
                if (!_saving)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setState(() => _sizes.add(_Size())),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add another size'),
                    ),
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: scheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ],
            ),
      bottomNavigationBar: _loading
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_tried && problem != null && !_saving)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        problem,
                        style: TextStyle(fontSize: 13, color: scheme.error),
                      ),
                    ),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(_step ?? 'Saving…'),
                              ],
                            )
                          : Text(
                              _error != null && _productId != null
                                  ? 'Try again'
                                  : 'Add product',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _sizeCard(BuildContext context, int i, bool multi) {
    final scheme = Theme.of(context).colorScheme;
    final s = _sizes[i];
    final locked = s.listingId != null;
    final fields = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Label('Price'),
              TextField(
                controller: s.price,
                enabled: !locked,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                decoration: _input(
                  context,
                  hint: '0',
                  prefix: _symbol,
                  error: _tried && (catalogueMinor(s.price.text) ?? 0) <= 0,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        if (_countStock) ...[
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Label('In stock'),
                TextField(
                  controller: s.stock,
                  enabled: !s.stocked,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: _input(context, hint: '0', suffix: 'pcs'),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    if (!multi) return fields;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Size ${i + 1}',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (!locked && !_saving)
                IconButton(
                  tooltip: 'Remove size',
                  onPressed: () => setState(() => _sizes.removeAt(i).dispose()),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 4),
                _Label('Size name'),
                TextField(
                  controller: s.name,
                  enabled: !locked,
                  decoration: _input(
                    context,
                    hint: i == 0 ? 'e.g. 50cl' : 'e.g. 1 litre',
                    error: _tried && s.name.text.trim().isEmpty,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 14),
                fields,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

InputDecoration _input(
  BuildContext context, {
  required String hint,
  String? prefix,
  String? suffix,
  bool error = false,
}) {
  final scheme = Theme.of(context).colorScheme;
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    hintText: hint,
    prefixText: prefix,
    suffixText: suffix,
    filled: true,
    fillColor: scheme.surfaceContainerLowest,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    enabledBorder: border(error ? scheme.error : scheme.outlineVariant),
    disabledBorder: border(scheme.outlineVariant.withValues(alpha: .5)),
    focusedBorder: border(scheme.primary, 1.6),
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    ),
  );
}

class _NewCategoryDialog extends StatefulWidget {
  const _NewCategoryDialog();
  @override
  State<_NewCategoryDialog> createState() => _NewCategoryDialogState();
}

class _NewCategoryDialogState extends State<_NewCategoryDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New category'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'A group of similar products, like an aisle.',
          style: TextStyle(
            fontSize: 13,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'e.g. Drinks'),
          onSubmitted: (_) => _submit(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Create')),
    ],
  );
}

/// Set how many of a shop item are in stock at a branch. A stock count is how
/// a vendor states the number on the shelf; it lands in the same stock record
/// checkout reserves from.
Future<void> setShopStock(
  VendorFeatureApi api, {
  required String branchId,
  required String itemId,
  required int quantity,
}) {
  // A branch holds one open count at a time, so quick taps wait their turn.
  final next = _stockQueue
      .catchError((_) {})
      .then(
        (_) => _setShopStock(
          api,
          branchId: branchId,
          itemId: itemId,
          quantity: quantity,
        ),
      );
  _stockQueue = next;
  return next;
}

Future<void> _stockQueue = Future.value();

Future<void> _setShopStock(
  VendorFeatureApi api, {
  required String branchId,
  required String itemId,
  required int quantity,
}) async {
  final count = (await api.request(
    'POST',
    '/api/v1/vendor/inventory/stocktakes',
    body: VendorPayload({
      'branch_id': branchId,
      'stocktake_type': 'CYCLE_COUNT',
      'inventory_item_ids': [itemId],
    }),
    command: VendorCommand.create(),
  )).object;
  final id = count['id'].toString();
  try {
    await api.request(
      'PUT',
      '/api/v1/vendor/inventory/stocktakes/{stocktakeId}/items/{inventoryItemId}/count',
      pathParameters: {'stocktakeId': id, 'inventoryItemId': itemId},
      body: VendorPayload({'counted_quantity': quantity}),
      command: VendorCommand.create(),
    );
    await api.request(
      'POST',
      '/api/v1/vendor/inventory/stocktakes/{stocktakeId}/post',
      pathParameters: {'stocktakeId': id},
      command: VendorCommand.create(),
    );
  } catch (_) {
    // A branch holds one open count at a time; never leave this one open.
    try {
      await api.request(
        'POST',
        '/api/v1/vendor/inventory/stocktakes/{stocktakeId}/cancel',
        pathParameters: {'stocktakeId': id},
        command: VendorCommand.create(),
      );
    } catch (_) {}
    rethrow;
  }
}
