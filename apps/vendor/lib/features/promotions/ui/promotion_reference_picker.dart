import 'dart:async';
import 'package:flutter/material.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../catalogue/state/catalogue_controller.dart';
import '../../catalogue/state/catalogue_resource.dart';
import '../../onboarding/ui/setup_design.dart';

Future<JsonObject?> pickPromotionItem(
  BuildContext context,
  VendorRuntime runtime, {
  bool variant = false,
}) async {
  final food = await settingsSheet<bool>(
    context,
    Builder(
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              'Where is it?',
              style: SettingsStyle(context).t(20, w: FontWeight.w700),
            ),
          ),
          SettingsGroup(
            children: [
              SettingsRow(
                'Food menu',
                icon: Icons.restaurant_outlined,
                onTap: () => Navigator.pop(context, true),
              ),
              SettingsRow(
                'Shop products',
                icon: Icons.shopping_bag_outlined,
                onTap: () => Navigator.pop(context, false),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  if (food == null || !context.mounted) return null;
  return Navigator.push<JsonObject>(
    context,
    setupRoute<JsonObject>(
      PromotionReferencePicker(
        runtime: runtime,
        variant: variant,
        resource: CatalogueResource(
          food ? CatalogueKind.menus : CatalogueKind.products,
          branchId: runtime.backend.scope.branchId,
          writable: false,
        ),
      ),
    ),
  );
}

class PromotionReferencePicker extends StatefulWidget {
  const PromotionReferencePicker({
    super.key,
    required this.runtime,
    required this.resource,
    this.variant = false,
    this.item,
  });
  final VendorRuntime runtime;
  final CatalogueResource resource;
  final bool variant;
  final JsonObject? item;
  @override
  State<PromotionReferencePicker> createState() =>
      _PromotionReferencePickerState();
}

class _PromotionReferencePickerState extends State<PromotionReferencePicker> {
  late final c = CatalogueController(widget.runtime.backend, widget.resource);
  @override
  void initState() {
    super.initState();
    unawaited(c.load());
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> choose(JsonObject row) async {
    final kind = widget.resource.kind;
    final isItem = [CatalogueKind.items, CatalogueKind.products].contains(kind);
    final isVariant = [
      CatalogueKind.foodVariants,
      CatalogueKind.shopVariants,
    ].contains(kind);
    if (isVariant || isItem && !widget.variant) {
      Navigator.pop(context, <String, dynamic>{
        'item_ref': isVariant ? widget.item!['id'] : row['id'],
        'variant_ref': isVariant ? row['id'] : '',
        'label': isVariant
            ? '${widget.item!['name']} · ${row['name']}'
            : row['name'],
      });
      return;
    }
    final child = widget.resource.child(row);
    if (child == null) return;
    final selected = await Navigator.push<JsonObject>(
      context,
      setupRoute<JsonObject>(
        PromotionReferencePicker(
          runtime: widget.runtime,
          resource: child,
          variant: widget.variant,
          item: isItem ? row : widget.item,
        ),
      ),
    );
    if (selected != null && mounted) Navigator.pop(context, selected);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) => GrowPage(
      children: [
        GrowTitle(
          widget.resource.title,
          subtitle: widget.item == null
              ? 'Tap to choose.'
              : 'For ${widget.item!['name']}.',
        ),
        if (c.loading && c.rows.isEmpty)
          const PremiumSkeleton()
        else if (c.error != null)
          GrowEmpty(
            icon: Icons.cloud_off_rounded,
            title: 'Couldn’t load this list',
            message: c.error!,
            action: 'Try again',
            onAction: c.load,
          )
        else if (c.rows.isEmpty)
          const GrowEmpty(
            icon: Icons.inventory_2_outlined,
            title: 'Nothing here yet',
            message: 'Add items to your catalogue first, then come back.',
          )
        else ...[
          SettingsGroup(
            children: [
              for (final row in c.rows)
                SettingsRow(
                  (row['name'] ?? row['display_name'] ?? 'Item').toString(),
                  onTap: () => choose(row),
                ),
            ],
          ),
          if (c.hasMore)
            SettingsAction(
              'Show more',
              secondary: true,
              busy: c.loading,
              onPressed: c.loading ? null : () => c.load(more: true),
            ),
        ],
      ],
    ),
  );
}
