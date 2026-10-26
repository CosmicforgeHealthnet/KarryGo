import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../auth/models/customer_auth_models.dart';
import '../../profile/ui/saved_locations/saved_location_form_screen.dart';
import '../models/cart.dart';
import '../models/storefront.dart';
import 'checkout_screen.dart';
import 'commerce_scope.dart';
import 'widgets/commerce_widgets.dart';

class CartScreen extends StatefulWidget {
  const CartScreen({super.key, required this.scope, required this.domain});

  final CommerceScope scope;
  final CommerceDomain domain;

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  Future<DeliveryPreview?>? _preview;
  int? _previewVersion;

  CommerceDomain get _domain => widget.domain;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureAddress());
  }

  /// Uses the browsing location as the delivery address when it is a saved one.
  Future<void> _ensureAddress() async {
    final controller = widget.scope.controller;
    final cart = controller.cart(_domain) ?? await controller.openCart(_domain);
    final saved = controller.location?.savedLocationId;
    if (cart != null && cart.isEditable && cart.deliveryAddress == null && saved != null) {
      await controller.setDeliveryAddress(_domain, saved);
    }
  }

  Future<DeliveryPreview?> _previewFor(Cart cart) {
    if (_previewVersion != cart.version) {
      _previewVersion = cart.version;
      _preview = widget.scope.controller.deliveryPreview(_domain);
    }
    return _preview!;
  }

  Future<void> _chooseAddress() async {
    final controller = widget.scope.controller;
    final saved = await controller.loadSavedLocations();
    if (!mounted) return;
    final picked = await showModalBottomSheet<Object>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(20),
          children: [
            const Text('Delivery address', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final location in saved)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.location_on_outlined, color: CustomerFigmaColors.primary),
                title: Text(location.title.isNotEmpty ? location.title : location.address),
                subtitle: Text(location.address, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(context, location),
              ),
            const SizedBox(height: 8),
            FigmaSecondaryButton(label: 'Add a new address', onPressed: () => Navigator.pop(context, 'new')),
          ],
        ),
      ),
    );
    if (!mounted || picked == null) return;
    SavedLocation? location = picked is SavedLocation ? picked : null;
    if (picked == 'new') {
      final session = controller.session;
      if (session == null) return;
      final created = await Navigator.of(context).push<Object?>(MaterialPageRoute(
        builder: (_) => SavedLocationFormScreen(
          session: session,
          api: widget.scope.authApi,
          placesApi: widget.scope.placesApi,
        ),
      ));
      location = created is SavedLocation ? created : null;
    }
    if (location != null) await controller.setDeliveryAddress(_domain, location.id);
  }

  Future<void> _editReceiver(Cart cart) async {
    final result = await showModalBottomSheet<({String name, String phone})?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _ReceiverSheet(current: cart.receiver),
    );
    if (result == null) return;
    final controller = widget.scope.controller;
    if (result.name.isEmpty) {
      await controller.clearReceiver(_domain);
    } else {
      await controller.setReceiver(_domain, name: result.name, phone: result.phone);
    }
  }

  Future<void> _clear() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear your cart?'),
        content: const Text('All items will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Clear')),
        ],
      ),
    );
    if (confirm == true) await widget.scope.controller.clearCart(_domain);
  }

  String _storeName(String branchId) {
    for (final storefront in widget.scope.controller.storefronts(_domain).storefronts) {
      if (storefront.branchId == branchId) return storefront.displayName;
    }
    return 'Shop';
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.scope.controller;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final cart = controller.cart(_domain);
        final busy = controller.cartBusy(_domain);
        return Scaffold(
          backgroundColor: CustomerFigmaColors.surface,
          appBar: commerceAppBar(context, 'Your cart', actions: [
            if (cart != null && !cart.isEmpty && cart.isEditable)
              TextButton(onPressed: busy ? null : _clear, child: const Text('Clear')),
          ]),
          body: cart == null
              ? CommerceMessage(
                  icon: Icons.shopping_cart_outlined,
                  title: controller.cartError ?? 'Loading your cart…',
                  actionLabel: controller.cartError == null ? null : 'Try again',
                  onAction: () => controller.openCart(_domain),
                )
              : cart.isEmpty
                  ? const CommerceMessage(
                      icon: Icons.shopping_cart_outlined,
                      title: 'Your cart is empty',
                      body: 'Add something you like to get started.',
                    )
                  : _body(cart, busy),
          bottomNavigationBar: cart == null || cart.isEmpty
              ? null
              : SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: FigmaPrimaryButton(
                      label: cart.deliveryAddress == null ? 'Add a delivery address' : 'Go to checkout',
                      onPressed: busy
                          ? null
                          : cart.deliveryAddress == null
                              ? _chooseAddress
                              : () => Navigator.of(context).push(MaterialPageRoute(
                                    builder: (_) => CheckoutScreen(scope: widget.scope, domain: _domain),
                                  )),
                    ),
                  ),
                ),
        );
      },
    );
  }

  Widget _body(Cart cart, bool busy) {
    final controller = widget.scope.controller;
    final byBranch = <String, List<CartItem>>{};
    for (final item in cart.items) {
      byBranch.putIfAbsent(item.branchId, () => []).add(item);
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (!cart.isEditable)
          const InlineError('A checkout is already open for this cart. Finish it, or wait a few minutes for it to expire.'),
        for (final entry in byBranch.entries) ...[
          if (byBranch.length > 1 || _domain == CommerceDomain.shop) CommerceSectionTitle(_storeName(entry.key)),
          for (final item in entry.value)
            _CartItemTile(
              item: item,
              enabled: cart.isEditable && !busy,
              onQuantity: (quantity) => controller.setQuantity(_domain, item.id, quantity),
              onRemove: () => controller.removeItem(_domain, item.id),
            ),
        ],
        if (controller.cartError != null) InlineError(controller.cartError!),
        const CommerceSectionTitle('Delivery'),
        CommerceCard(
          onTap: cart.isEditable ? _chooseAddress : null,
          child: Row(
            children: [
              const Icon(Icons.location_on_outlined, color: CustomerFigmaColors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  cart.deliveryAddress == null
                      ? 'Choose a delivery address'
                      : '${cart.deliveryAddress!.title}\n${cart.deliveryAddress!.address}',
                ),
              ),
              const Icon(Icons.chevron_right, color: CustomerFigmaColors.muted),
            ],
          ),
        ),
        const SizedBox(height: 10),
        CommerceCard(
          onTap: cart.isEditable ? () => _editReceiver(cart) : null,
          child: Row(
            children: [
              const Icon(Icons.person_outline, color: CustomerFigmaColors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(cart.receiver == null
                    ? 'Receiving it myself'
                    : 'Receiver: ${cart.receiver!.name}\n${cart.receiver!.phone}'),
              ),
              const Text('Change', style: TextStyle(color: CustomerFigmaColors.primary)),
            ],
          ),
        ),
        const CommerceSectionTitle('Summary'),
        CommerceCard(
          child: Column(
            children: [
              _SummaryRow('Items', money(cart.estimatedSubtotalMinor)),
              FutureBuilder<DeliveryPreview?>(
                future: _previewFor(cart),
                builder: (context, snapshot) {
                  final preview = snapshot.data;
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const _SummaryRow('Delivery', 'Estimating…');
                  }
                  if (preview == null) {
                    return _SummaryRow('Delivery', cart.deliveryAddress == null ? 'Add an address' : 'Shown at checkout');
                  }
                  if (!preview.serviceable) {
                    return const _SummaryRow('Delivery', 'Not available to this address');
                  }
                  return _SummaryRow(
                    'Delivery (about ${preview.completionMinutes} min)',
                    '${money(preview.deliveryCustomerMinor)} est.',
                  );
                },
              ),
              if (cart.items.any((item) => item.isMeasured))
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Weighed items are priced when picked, so the total may change slightly.',
                      style: TextStyle(color: CustomerFigmaColors.muted, fontSize: 12)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CartItemTile extends StatelessWidget {
  const _CartItemTile({required this.item, required this.enabled, required this.onQuantity, required this.onRemove});

  final CartItem item;
  final bool enabled;
  final ValueChanged<int> onQuantity;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final details = [
      if (item.variantName.isNotEmpty) item.variantName,
      if (item.sellUnitName.isNotEmpty) item.sellUnitName,
      for (final option in item.options) option.optionName,
      if (item.isMeasured && item.expectedMeasureQuantity != null) 'about ${item.expectedMeasureQuantity}',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CommerceCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (details.isNotEmpty)
                    Text(details.join(', '), style: const TextStyle(color: CustomerFigmaColors.muted, fontSize: 13)),
                  const SizedBox(height: 4),
                  Text(money(item.estimatedTotalMinor), style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            Column(
              children: [
                QuantityStepper(value: item.quantity, min: 0, onChanged: enabled ? onQuantity : null),
                TextButton(onPressed: enabled ? onRemove : null, child: const Text('Remove')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(value),
        ],
      ),
    );
  }
}

/// Who receives the delivery: the customer, or someone they name.
class _ReceiverSheet extends StatefulWidget {
  const _ReceiverSheet({required this.current});

  final CartReceiver? current;

  @override
  State<_ReceiverSheet> createState() => _ReceiverSheetState();
}

class _ReceiverSheetState extends State<_ReceiverSheet> {
  late bool _someoneElse = widget.current != null;
  late final _name = TextEditingController(text: widget.current?.name);
  late final _phone = TextEditingController(text: widget.current?.phone);

  bool get _valid => !_someoneElse || (_name.text.trim().isNotEmpty && _phone.text.trim().length >= 7);

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Who is receiving it?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ChoiceList<bool>(
            options: const [false, true],
            selected: _someoneElse,
            onChanged: (value) => setState(() => _someoneElse = value),
            title: (someoneElse) => someoneElse ? 'Someone else' : 'Me',
          ),
          if (_someoneElse) ...[
            FigmaTextField(controller: _name, label: 'Their name'),
            const SizedBox(height: 12),
            FigmaTextField(controller: _phone, label: 'Their phone number', keyboardType: TextInputType.phone),
          ],
          const SizedBox(height: 16),
          ListenableBuilder(
            listenable: Listenable.merge([_name, _phone]),
            builder: (context, _) => FigmaPrimaryButton(
              label: 'Save',
              onPressed: _valid
                  ? () => Navigator.of(context).pop(
                        _someoneElse
                            ? (name: _name.text.trim(), phone: _phone.text.trim())
                            : (name: '', phone: ''),
                      )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
