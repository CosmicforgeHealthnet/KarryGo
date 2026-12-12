import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/network/vendor_command.dart';
import 'shop_product_form.dart';

/// Stock for one shop product at this branch. The vendor chooses how the
/// product works: Count stock (a number, sales take it down) or Don't count
/// (always available until marked sold out), and can switch at any time.
class ShopStockCard extends StatefulWidget {
  const ShopStockCard({
    super.key,
    required this.runtime,
    required this.branchId,
    required this.productId,
  });
  final VendorRuntime runtime;
  final String branchId, productId;
  @override
  State<ShopStockCard> createState() => _ShopStockCardState();
}

class _Size {
  _Size({
    required this.name,
    required this.listingId,
    required this.listingVersion,
    required this.tracked,
    required this.soldOut,
    this.basisId,
    this.onHand = 0,
    this.available = 0,
  });
  final String name, listingId;
  int listingVersion;
  bool tracked, soldOut;
  String? basisId;
  int onHand, available;
}

class _ShopStockCardState extends State<ShopStockCard> {
  List<_Size>? _sizes;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<JsonObject> _list(Object? data) {
    final list = data is List ? data : (data is Map ? data['items'] : null);
    return list is List ? list.map(jsonObject).toList() : [];
  }

  Future<void> _load() async {
    final app = widget.runtime.backend;
    try {
      final results = await Future.wait([
        app.shopCatalogueApi.request(
          'GET',
          '/api/v1/vendor/shop/products/{productId}/variants',
          pathParameters: {'productId': widget.productId},
        ),
        app.shopCatalogueApi.request(
          'GET',
          '/api/v1/vendor/shop/branches/{branchId}/listings',
          pathParameters: {'branchId': widget.branchId},
          query: {'product_id': widget.productId, 'limit': '50'},
        ),
        app.shopCatalogueApi.request(
          'GET',
          '/api/v1/vendor/shop/branches/{branchId}/inventory/balances',
          pathParameters: {'branchId': widget.branchId},
        ),
        app.inventoryApi.request(
          'GET',
          '/api/v1/vendor/inventory/branches/{branchId}/balances',
          pathParameters: {'branchId': widget.branchId},
        ),
      ]);
      final names = {
        for (final v in _list(results[0].data))
          v['id'].toString(): v['name'].toString(),
      };
      final basisOf = {
        for (final b in _list(results[2].data))
          b['listing_ref'].toString(): b['stock_basis_ref']?.toString(),
      };
      final live = {
        for (final b in _list(results[3].data))
          b['inventory_item_id'].toString(): b,
      };
      int number(String? basis, String key) =>
          (live[basis]?[key] as num?)?.toInt() ?? 0;
      final sizes = <_Size>[
        for (final l in _list(results[1].data))
          if (names.containsKey(l['variant_ref']) && l['status'] != 'ARCHIVED')
            _Size(
              name: names[l['variant_ref']]!,
              listingId: l['id'].toString(),
              listingVersion: (l['version'] as num?)?.toInt() ?? 0,
              tracked: l['stock_tracking'] != 'UNTRACKED',
              soldOut: l['sold_out'] == true,
              basisId: basisOf[l['id'].toString()],
              onHand: number(basisOf[l['id'].toString()], 'on_hand'),
              available: number(basisOf[l['id'].toString()], 'available'),
            ),
      ];
      if (mounted) setState(() => _sizes = sizes);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Stock could not be loaded. Tap refresh.');
      }
    }
  }

  void _fail(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        showCloseIcon: true,
        content: Text(
          e is ApiException
              ? e.message
              : 'This was not saved. Check your connection and try again.',
        ),
      ),
    );
  }

  Future<void> _patchListing(_Size size, JsonObject changes) async {
    final saved = (await widget.runtime.backend.shopCatalogueApi.request(
      'PATCH',
      '/api/v1/vendor/shop/listings/{listingId}',
      pathParameters: {'listingId': size.listingId},
      body: VendorPayload({
        ...changes,
        'expected_version': size.listingVersion,
      }),
      command: VendorCommand.create(),
    )).object;
    size.listingVersion =
        (saved['version'] as num?)?.toInt() ?? size.listingVersion + 1;
  }

  Future<String> _pieceMeasure() async {
    final data = (await widget.runtime.backend.shopCatalogueApi.request(
      'GET',
      '/api/v1/vendor/shop/measurements',
      query: {'limit': '100'},
    )).data;
    final all = _list(data);
    return all
        .firstWhere(
          (m) => m['code'] == 'PIECE' && m['status'] == 'ACTIVE',
          orElse: () => all.firstWhere(
            (m) =>
                m['measurement_family'] == 'COUNT' && m['status'] == 'ACTIVE',
          ),
        )['id']
        .toString();
  }

  /// Switch every size of this product between counting and not counting.
  Future<void> _setMode(bool tracked) async {
    final sizes = _sizes ?? [];
    if (_busy || sizes.every((s) => s.tracked == tracked)) return;
    setState(() => _busy = true);
    try {
      for (final size in sizes.where((s) => s.tracked != tracked)) {
        if (tracked && size.basisId == null) {
          // A counted size needs its stock record before it can hold a count.
          final measure = await _pieceMeasure();
          final basis = (await widget.runtime.backend.shopCatalogueApi.request(
            'PUT',
            '/api/v1/vendor/shop/branches/{branchId}/inventory/stock-bases',
            pathParameters: {'branchId': widget.branchId},
            body: VendorPayload({
              'listing_id': size.listingId,
              'measure_id': measure,
              'consumption_mode': 'SAME_UNIT',
              'allocation_policy': 'FIFO',
            }),
            command: VendorCommand.create(),
          )).object;
          size.basisId = basis['id'].toString();
        }
        await _patchListing(size, {
          'stock_tracking': tracked ? 'TRACKED' : 'UNTRACKED',
          'sold_out': false,
        });
        size
          ..tracked = tracked
          ..soldOut = false;
      }
      if (mounted) setState(() {});
    } catch (e) {
      _fail(e);
      await _load();
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (tracked) {
      // Ask once for what is on the shelf now.
      for (final size in sizes) {
        if (!mounted) break;
        await _typeCount(size, firstTime: true);
      }
    }
  }

  Future<void> _setCount(_Size size, int quantity) async {
    if (quantity < 0 || size.basisId == null) return;
    final onHand = size.onHand, available = size.available;
    setState(() {
      size.available += quantity - size.onHand;
      size.onHand = quantity;
    });
    try {
      await setShopStock(
        widget.runtime.backend.inventoryApi,
        branchId: widget.branchId,
        itemId: size.basisId!,
        quantity: quantity,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          size.onHand = onHand;
          size.available = available;
        });
      }
      _fail(e);
    }
  }

  Future<void> _typeCount(_Size size, {bool firstTime = false}) async {
    final value = await showDialog<int>(
      context: context,
      builder: (context) => _CountDialog(
        title: (_sizes?.length ?? 0) > 1
            ? 'How many ${size.name} do you have?'
            : 'How many do you have?',
        initial: firstTime ? null : size.onHand,
        cancelLabel: firstTime ? 'Later' : 'Cancel',
      ),
    );
    if (value != null && mounted) await _setCount(size, value);
  }

  Future<void> _setSoldOut(_Size size, bool soldOut) async {
    if (_busy || size.soldOut == soldOut) return;
    setState(() => size.soldOut = soldOut);
    try {
      await _patchListing(size, {'sold_out': soldOut});
    } catch (e) {
      if (mounted) setState(() => size.soldOut = !soldOut);
      _fail(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sizes = _sizes;
    final tracked = sizes == null || sizes.every((s) => s.tracked);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Stock',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          if (_error != null)
            Text(_error!, style: TextStyle(color: scheme.error))
          else if (sizes == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (sizes.isEmpty)
            Text(
              'This product is not on sale at this branch yet.',
              style: TextStyle(color: scheme.onSurfaceVariant),
            )
          else ...[
            StockModeChoice(
              tracked: tracked,
              onChanged: _busy ? null : _setMode,
            ),
            const SizedBox(height: 10),
            Text(
              tracked
                  ? 'Customers can only buy what you have. Sales take it down automatically.'
                  : 'Always available. Mark it sold out when you run out.',
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: scheme.onSurfaceVariant,
              ),
            ),
            for (final size in sizes) ...[
              const SizedBox(height: 18),
              if (sizes.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    size.name,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              if (size.tracked)
                _countRow(context, size)
              else
                _availabilityRow(size),
            ],
          ],
        ],
      ),
    );
  }

  Widget _countRow(BuildContext context, _Size size) {
    final scheme = Theme.of(context).colorScheme;
    final out = size.available <= 0;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _busy ? null : () => _typeCount(size),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${size.available}',
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            color: out ? scheme.error : scheme.onSurface,
                          ),
                        ),
                        TextSpan(
                          text: out ? '  out of stock' : '  in stock',
                          style: TextStyle(
                            fontSize: 14,
                            color: out ? scheme.error : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Tap to type a number',
                    style: TextStyle(fontSize: 12, color: scheme.primary),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton.filledTonal(
          tooltip: 'Remove one',
          onPressed: _busy || size.onHand <= 0
              ? null
              : () => _setCount(size, size.onHand - 1),
          icon: const Icon(Icons.remove_rounded),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(
          tooltip: 'Add one',
          onPressed: _busy ? null : () => _setCount(size, size.onHand + 1),
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    );
  }

  Widget _availabilityRow(_Size size) => SizedBox(
    width: double.infinity,
    child: SegmentedButton<bool>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(
          value: false,
          label: Text('Available'),
          icon: Icon(Icons.check_circle_outline_rounded),
        ),
        ButtonSegment(
          value: true,
          label: Text('Sold out'),
          icon: Icon(Icons.block_rounded),
        ),
      ],
      selected: {size.soldOut},
      onSelectionChanged: _busy
          ? null
          : (values) => _setSoldOut(size, values.single),
    ),
  );
}

class _CountDialog extends StatefulWidget {
  const _CountDialog({
    required this.title,
    required this.initial,
    required this.cancelLabel,
  });
  final String title, cancelLabel;
  final int? initial;
  @override
  State<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends State<_CountDialog> {
  late final _controller = TextEditingController(
    text: widget.initial?.toString() ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(context, int.tryParse(_controller.text));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: const InputDecoration(hintText: 'e.g. 24'),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.cancelLabel),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}

/// The two ways a shop product can work, as one clear choice.
class StockModeChoice extends StatelessWidget {
  const StockModeChoice({
    super.key,
    required this.tracked,
    required this.onChanged,
  });
  final bool tracked;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: SegmentedButton<bool>(
      showSelectedIcon: false,
      style: SegmentedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
      segments: const [
        ButtonSegment(
          value: true,
          label: Text('Count stock'),
          icon: Icon(Icons.inventory_2_outlined),
        ),
        ButtonSegment(
          value: false,
          label: Text("Don't count"),
          icon: Icon(Icons.all_inclusive_rounded),
        ),
      ],
      selected: {tracked},
      onSelectionChanged: onChanged == null
          ? null
          : (values) => onChanged!(values.single),
    ),
  );
}
