import '../../../shared/design/customer_colors.dart';
import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../auth/models/customer_auth_models.dart';
import '../../profile/ui/saved_locations/saved_location_form_screen.dart';
import '../models/cart.dart';
import '../state/commerce_controller.dart';
import 'food/food_cart_photo.dart';
import '../models/storefront.dart';
import 'basket/cheaper_basket_sheet.dart';
import 'basket/recurring_baskets_screen.dart';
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
    if (cart != null &&
        cart.isEditable &&
        cart.deliveryAddress == null &&
        saved != null) {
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
      backgroundColor: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Delivery address',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            for (final location in saved)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CustomerIcon(CustomerSymbol.pin),
                title: Text(
                  location.title.isNotEmpty ? location.title : location.address,
                ),
                subtitle: Text(
                  location.address,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(context, location),
              ),
            const SizedBox(height: 8),
            FigmaSecondaryButton(
              label: 'Add a new address',
              onPressed: () => Navigator.pop(context, 'new'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || picked == null) return;
    SavedLocation? location = picked is SavedLocation ? picked : null;
    if (picked == 'new') {
      final session = controller.session;
      if (session == null) return;
      final created = await Navigator.of(context).push<Object?>(
        MaterialPageRoute(
          builder: (_) => SavedLocationFormScreen(
            session: session,
            api: widget.scope.authApi,
            placesApi: widget.scope.placesApi,
          ),
        ),
      );
      location = created is SavedLocation ? created : null;
    }
    if (location != null) {
      await controller.setDeliveryAddress(_domain, location.id);
    }
  }

  Future<void> _editReceiver(Cart cart) async {
    final result = await showModalBottomSheet<({String name, String phone})?>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _ReceiverSheet(current: cart.receiver),
    );
    if (result == null) return;
    final controller = widget.scope.controller;
    if (result.name.isEmpty) {
      await controller.clearReceiver(_domain);
    } else {
      await controller.setReceiver(
        _domain,
        name: result.name,
        phone: result.phone,
      );
    }
  }

  Future<void> _clear() async {
    final confirm = await showJourneyConfirm(
      context,
      title: 'Clear your cart?',
      message: 'All items in this cart will be removed.',
      action: 'Clear cart',
      destructive: true,
    );
    if (!confirm) return;
    final cleared = await widget.scope.controller.clearCart(_domain);
    if (cleared && mounted) {
      showJourneyToast(context, 'Your cart has been cleared.');
    }
  }

  String _storeName(String branchId) {
    for (final storefront
        in widget.scope.controller.storefronts(_domain).storefronts) {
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
          backgroundColor: customerColor(
            context,
            CustomerFigmaColors.surface,
            role: CustomerColorRole.surface,
          ),
          appBar: commerceAppBar(
            context,
            'Your cart',
            actions: [
              if (cart != null && !cart.isEmpty && cart.isEditable)
                TextButton(
                  onPressed: busy ? null : _clear,
                  child: const Text('Clear'),
                ),
            ],
          ),
          body: cart == null
              ? CommerceMessage(
                  icon: Icons.shopping_cart_outlined,
                  title: controller.cartError ?? 'Loading your cart…',
                  actionLabel: controller.cartError == null
                      ? null
                      : 'Try again',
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
                      label: cart.deliveryAddress == null
                          ? 'Add a delivery address'
                          : 'Checkout',
                      onPressed: busy
                          ? null
                          : cart.deliveryAddress == null
                          ? _chooseAddress
                          : () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => CheckoutScreen(
                                  scope: widget.scope,
                                  domain: _domain,
                                ),
                              ),
                            ),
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
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        if (!cart.isEditable)
          const InlineError(
            'This cart has an open checkout. Finish it or wait for it to expire.',
            tone: JourneyTone.warning,
          ),
        for (final entry in byBranch.entries) ...[
          if (byBranch.length > 1 || _domain == CommerceDomain.shop)
            CommerceSectionTitle(_storeName(entry.key)),
          for (final item in entry.value)
            _CartItemTile(
              item: item,
              controller: controller,
              food: _domain == CommerceDomain.food,
              enabled: cart.isEditable && !busy,
              onQuantity: (quantity) =>
                  controller.setQuantity(_domain, item.id, quantity),
              onRemove: () => controller.removeItem(_domain, item.id),
            ),
        ],
        if (controller.cartError != null) InlineError(controller.cartError!),
        const SizedBox(height: 20),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const CustomerIcon(CustomerSymbol.pin, size: 22),
          title: Text(
            cart.deliveryAddress?.title ?? 'Delivery address',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            cart.deliveryAddress?.address ?? 'Choose an address',
            style: const TextStyle(fontSize: 13, height: 1.5),
          ),
          trailing: const CustomerIcon(CustomerSymbol.arrow, size: 18),
          onTap: cart.isEditable ? _chooseAddress : null,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const CustomerIcon(CustomerSymbol.person, size: 22),
          title: Text(
            cart.receiver?.name ?? 'Receiving it myself',
            style: const TextStyle(fontSize: 14),
          ),
          subtitle: cart.receiver == null ? null : Text(cart.receiver!.phone),
          trailing: Text(
            'Change',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: customerColor(
                context,
                const Color(0xFF006E64),
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
          onTap: cart.isEditable ? () => _editReceiver(cart) : null,
        ),
        if (_domain == CommerceDomain.shop && cart.isEditable) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FigmaSecondaryButton(
                  label: 'Find a cheaper basket',
                  onPressed: () {
                    if (!busy) {
                      showCheaperBasketSheet(
                        context,
                        controller: controller,
                        cart: cart,
                      );
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FigmaSecondaryButton(
                  label: 'Repeat orders',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          RecurringBasketsScreen(scope: widget.scope),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        const Divider(),
        const SizedBox(height: 14),
        _SummaryRow('Items', money(cart.estimatedSubtotalMinor)),
        FutureBuilder<DeliveryPreview?>(
          future: _previewFor(cart),
          builder: (context, snapshot) {
            final preview = snapshot.data;
            if (snapshot.connectionState != ConnectionState.done) {
              return const _SummaryRow('Delivery', 'Estimating...');
            }
            if (preview == null) {
              return _SummaryRow(
                'Delivery',
                cart.deliveryAddress == null
                    ? 'Add an address'
                    : 'Shown at checkout',
              );
            }
            if (!preview.serviceable) {
              return const _SummaryRow('Delivery', 'Not available here');
            }
            return _SummaryRow(
              'Delivery (about ${preview.completionMinutes} min)',
              '${money(preview.deliveryCustomerMinor)} est.',
            );
          },
        ),
        if (cart.items.any((item) => item.isMeasured))
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text(
              'Weighed items are priced when picked.',
              style: TextStyle(fontSize: 13),
            ),
          ),
      ],
    );
  }
}

class _CartItemTile extends StatelessWidget {
  const _CartItemTile({
    required this.item,
    required this.controller,
    required this.food,
    required this.enabled,
    required this.onQuantity,
    required this.onRemove,
  });
  final CartItem item;
  final CommerceController controller;
  final bool food, enabled;
  final ValueChanged<int> onQuantity;
  final VoidCallback onRemove;
  @override
  Widget build(BuildContext context) {
    final details = [
      if (item.variantName.isNotEmpty) item.variantName,
      if (item.sellUnitName.isNotEmpty) item.sellUnitName,
      for (final option in item.options) option.optionName,
    ];
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).dividerColor.withValues(alpha: .35),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ...[
            FoodCartPhoto(
              item: item,
              controller: controller,
              size: 78,
              domain: food ? CommerceDomain.food : CommerceDomain.shop,
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        item.displayName,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: enabled ? onRemove : null,
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.error,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(48, 32),
                      ),
                      child: const Text(
                        'Remove',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
                if (details.isNotEmpty)
                  Text(
                    details.join(' / '),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: 5),
                LayoutBuilder(
                  builder: (context, box) {
                    final price = Text(
                      money(item.estimatedTotalMinor),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    );
                    final stepper = QuantityStepper(
                      value: item.quantity,
                      min: 0,
                      onChanged: enabled ? onQuantity : null,
                    );
                    return box.maxWidth < 210
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              price,
                              Align(
                                alignment: Alignment.centerRight,
                                child: stepper,
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Expanded(child: price),
                              stepper,
                            ],
                          );
                  },
                ),
              ],
            ),
          ),
        ],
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

  bool get _valid =>
      !_someoneElse ||
      (_name.text.trim().isNotEmpty && _phone.text.trim().length >= 7);

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Who is receiving it?',
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
          ChoiceList<bool>(
            options: const [false, true],
            selected: _someoneElse,
            onChanged: (value) => setState(() => _someoneElse = value),
            title: (someoneElse) => someoneElse ? 'Someone else' : 'Me',
          ),
          if (_someoneElse) ...[
            FigmaTextField(controller: _name, label: 'Their name'),
            const SizedBox(height: 12),
            FigmaTextField(
              controller: _phone,
              label: 'Their phone number',
              keyboardType: TextInputType.phone,
            ),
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
