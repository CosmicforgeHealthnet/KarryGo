import 'package:flutter/material.dart';
import '../../models/cart.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../models/storefront.dart';
import '../../state/commerce_controller.dart';
import 'food_design.dart';

class FoodCartPhoto extends StatefulWidget {
  const FoodCartPhoto({
    super.key,
    required this.item,
    required this.controller,
    this.size = 76,
    this.domain = CommerceDomain.food,
  });
  final CartItem item;
  final CommerceDomain domain;
  final CommerceController controller;
  final double size;
  @override
  State<FoodCartPhoto> createState() => _FoodCartPhotoState();
}

class _FoodCartPhotoState extends State<FoodCartPhoto> {
  late Future<List<String>> _media = widget.controller.catalogueMediaFor(
    widget.domain,
    widget.item.branchId,
    widget.item.itemRef,
    widget.item.displayName,
  );
  @override
  void didUpdateWidget(covariant FoodCartPhoto old) {
    super.didUpdateWidget(old);
    if (old.domain != widget.domain ||
        old.item.itemRef != widget.item.itemRef ||
        old.item.branchId != widget.item.branchId ||
        old.controller != widget.controller) {
      _media = widget.controller.catalogueMediaFor(
        widget.domain,
        widget.item.branchId,
        widget.item.itemRef,
        widget.item.displayName,
      );
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.size,
    height: widget.size,
    child: FutureBuilder<List<String>>(
      future: _media,
      builder: (context, snapshot) => FoodPhoto(
        refs: snapshot.data ?? const [],
        height: widget.size,
        label: widget.item.displayName,
        radius: 14,
        fallbackSymbol: widget.domain == CommerceDomain.food
            ? CustomerSymbol.food
            : CustomerSymbol.shop,
      ),
    ),
  );
}

class FoodOrderPhoto extends StatefulWidget {
  const FoodOrderPhoto({
    super.key,
    required this.branchId,
    required this.itemRef,
    required this.label,
    required this.controller,
    this.size = 58,
    this.domain = CommerceDomain.food,
  });
  final String branchId, itemRef, label;
  final CommerceDomain domain;
  final CommerceController controller;
  final double size;
  @override
  State<FoodOrderPhoto> createState() => _FoodOrderPhotoState();
}

class _FoodOrderPhotoState extends State<FoodOrderPhoto> {
  late Future<List<String>> _media = widget.controller.catalogueMediaFor(
    widget.domain,
    widget.branchId,
    widget.itemRef,
    widget.label,
  );
  @override
  void didUpdateWidget(covariant FoodOrderPhoto old) {
    super.didUpdateWidget(old);
    if (old.domain != widget.domain ||
        old.branchId != widget.branchId ||
        old.itemRef != widget.itemRef ||
        old.controller != widget.controller) {
      _media = widget.controller.catalogueMediaFor(
        widget.domain,
        widget.branchId,
        widget.itemRef,
        widget.label,
      );
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.size,
    height: widget.size,
    child: FutureBuilder<List<String>>(
      future: _media,
      builder: (context, snapshot) => FoodPhoto(
        refs: snapshot.data ?? const [],
        height: widget.size,
        label: widget.label,
        radius: 12,
        fallbackSymbol: widget.domain == CommerceDomain.food
            ? CustomerSymbol.food
            : CustomerSymbol.shop,
      ),
    ),
  );
}
