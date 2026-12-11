import 'package:flutter/material.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/network/vendor_command.dart';
import 'shop_product_form.dart';

/// Stock at this branch for each size of one shop product, with − / + to
/// change it. Reads and writes the stock record checkout reserves from.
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

class _Row {
  _Row(this.name, this.itemId, this.onHand, this.available);
  _Row.untracked(this.name, this.listingId, this.listingVersion, this.soldOut)
    : itemId = '',
      onHand = 0,
      available = 0,
      untracked = true;
  final String name, itemId;
  int onHand, available;
  bool busy = false;

  // A size whose stock is not counted: always available until sold out.
  bool untracked = false, soldOut = false;
  String listingId = '';
  int listingVersion = 0;
}

class _ShopStockCardState extends State<ShopStockCard> {
  List<_Row>? _rows;
  String? _error;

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
          '/api/v1/vendor/shop/branches/{branchId}/inventory/balances',
          pathParameters: {'branchId': widget.branchId},
        ),
        app.inventoryApi.request(
          'GET',
          '/api/v1/vendor/inventory/branches/{branchId}/balances',
          pathParameters: {'branchId': widget.branchId},
        ),
        app.shopCatalogueApi.request(
          'GET',
          '/api/v1/vendor/shop/branches/{branchId}/listings',
          pathParameters: {'branchId': widget.branchId},
          query: {'product_id': widget.productId, 'limit': '50'},
        ),
      ]);
      final names = {
        for (final v in _list(results[0].data))
          v['id'].toString(): v['name'].toString(),
      };
      final live = {
        for (final b in _list(results[2].data))
          b['inventory_item_id'].toString(): b,
      };
      final rows = <_Row>[
        for (final listing in _list(results[3].data))
          if (listing['stock_tracking'] == 'UNTRACKED' &&
              names.containsKey(listing['variant_ref']))
            _Row.untracked(
              names[listing['variant_ref']]!,
              listing['id'].toString(),
              (listing['version'] as num?)?.toInt() ?? 0,
              listing['sold_out'] == true,
            ),
        for (final link in _list(results[1].data))
          if (names.containsKey(link['variant_ref']) &&
              link['stock_basis_ref'] != null)
            _Row(
              names[link['variant_ref']]!,
              link['stock_basis_ref'].toString(),
              (live[link['stock_basis_ref']]?['on_hand'] as num?)?.toInt() ?? 0,
              (live[link['stock_basis_ref']]?['available'] as num?)?.toInt() ??
                  0,
            ),
      ];
      if (mounted) setState(() => _rows = rows);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Stock could not be loaded. Pull to refresh.');
      }
    }
  }

  Future<void> _setSoldOut(_Row row, bool soldOut) async {
    if (row.busy) return;
    setState(() {
      row.busy = true;
      row.soldOut = soldOut;
    });
    try {
      final saved = (await widget.runtime.backend.shopCatalogueApi.request(
        'PATCH',
        '/api/v1/vendor/shop/listings/{listingId}',
        pathParameters: {'listingId': row.listingId},
        body: VendorPayload({
          'sold_out': soldOut,
          'expected_version': row.listingVersion,
        }),
        command: VendorCommand.create(),
      )).object;
      row.listingVersion =
          (saved['version'] as num?)?.toInt() ?? row.listingVersion + 1;
    } catch (e) {
      if (mounted) {
        setState(() => row.soldOut = !soldOut);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ApiException
                  ? e.message
                  : 'This was not saved. Check your connection and try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => row.busy = false);
    }
  }

  Future<void> _change(_Row row, int delta) async {
    if (row.busy || row.available + delta < 0) return;
    setState(() {
      row.busy = true;
      row.onHand += delta;
      row.available += delta;
    });
    try {
      await setShopStock(
        widget.runtime.backend.inventoryApi,
        branchId: widget.branchId,
        itemId: row.itemId,
        quantity: row.onHand,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          row.onHand -= delta;
          row.available -= delta;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ApiException
                  ? e.message
                  : 'Stock was not changed. Check your connection and try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => row.busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = _rows;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'In stock',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(_error!, style: TextStyle(color: scheme.error)),
            )
          else if (rows == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'This product is not on sale at this branch yet.',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            )
          else
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (rows.length > 1 || row.name != 'Regular')
                            Text(
                              row.name,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          Text(
                            row.untracked
                                ? (row.soldOut
                                      ? 'Sold out'
                                      : 'Always available')
                                : row.available <= 0
                                ? 'Out of stock'
                                : '${row.available} left',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color:
                                  (row.untracked
                                      ? row.soldOut
                                      : row.available <= 0)
                                  ? scheme.error
                                  : scheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (row.untracked) ...[
                      Text(
                        'Sold out',
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      Switch(
                        value: row.soldOut,
                        onChanged: row.busy
                            ? null
                            : (value) => _setSoldOut(row, value),
                      ),
                    ] else ...[
                      IconButton.outlined(
                        tooltip: 'Remove one',
                        onPressed: row.busy || row.available <= 0
                            ? null
                            : () => _change(row, -1),
                        icon: const Icon(Icons.remove_rounded, size: 18),
                      ),
                      const SizedBox(width: 4),
                      IconButton.outlined(
                        tooltip: 'Add one',
                        onPressed: row.busy ? null : () => _change(row, 1),
                        icon: const Icon(Icons.add_rounded, size: 18),
                      ),
                    ],
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
