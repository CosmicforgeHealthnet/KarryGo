import '../../../shared/design/customer_colors.dart';
import '../state/commerce_controller.dart';
import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import 'food/food_design.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../models/catalogue.dart';
import '../models/storefront.dart';
import 'commerce_scope.dart';
import 'food_store_screen.dart';
import 'shop_store_screen.dart';
import 'widgets/commerce_widgets.dart';

/// Search dishes or products. Results are limited to branches that deliver
/// to the chosen location, so every result can actually be ordered.
class CommerceSearchScreen extends StatefulWidget {
  const CommerceSearchScreen({
    super.key,
    required this.scope,
    required this.domain,
  });

  final CommerceScope scope;
  final CommerceDomain domain;

  @override
  State<CommerceSearchScreen> createState() => _CommerceSearchScreenState();
}

class _CommerceSearchScreenState extends State<CommerceSearchScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<String> _suggestions = const [];
  List<SearchHit>? _hits;
  bool _searching = false;
  String? _error;
  int _searchId = 0;

  Map<String, Storefront> get _deliverable => {
    for (final storefront
        in widget.scope.controller.storefronts(widget.domain).storefronts)
      storefront.branchId: storefront,
  };

  void _onChanged(String text) {
    _debounce?.cancel();
    _searchId++;
    setState(() {
      _hits = null;
      _searching = false;
      _error = null;
    });
    if (text.trim().length < 2) {
      setState(() => _suggestions = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final token = widget.scope.controller.accessToken();
      if (token == null) return;
      try {
        final suggestions = await widget.scope.controller.api.suggestions(
          accessToken: token,
          domain: widget.domain,
          query: text.trim(),
        );
        if (mounted && _query.text == text) {
          setState(() => _suggestions = suggestions);
        }
      } catch (_) {}
    });
  }

  Future<void> _search(String text) async {
    final request = ++_searchId;
    final query = text.trim();
    if (query.isEmpty) return;
    final controller = widget.scope.controller;
    final token = controller.accessToken();
    if (token == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _query.text = query;
      _suggestions = const [];
      _searching = true;
      _error = null;
    });
    try {
      final location = controller.location;
      final hits = await controller.api.search(
        accessToken: token,
        domain: widget.domain,
        query: query,
        latitude: location?.latitude,
        longitude: location?.longitude,
      );
      if (mounted && request == _searchId) {
        setState(
          () => _hits = hits
              .where((hit) => _deliverable.containsKey(hit.branchRef))
              .toList(),
        );
      }
    } catch (error) {
      if (mounted && request == _searchId) {
        setState(() => _error = CommerceController.errorMessage(error));
      }
    } finally {
      if (mounted && request == _searchId) setState(() => _searching = false);
    }
  }

  void _open(SearchHit hit) {
    final storefront = _deliverable[hit.branchRef];
    if (storefront == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => widget.domain == CommerceDomain.food
            ? FoodStoreScreen(
                scope: widget.scope,
                storefront: storefront,
                initialQuery: hit.itemRef.isEmpty ? null : hit.name,
              )
            : ShopStoreScreen(
                scope: widget.scope,
                storefront: storefront,
                initialQuery: hit.name,
              ),
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hits = _hits;
    return Scaffold(
      backgroundColor: customerColor(
        context,
        CustomerFigmaColors.surface,
        role: CustomerColorRole.surface,
      ),
      appBar: commerceAppBar(context, 'Search'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _query,
            autofocus: true,
            onChanged: _onChanged,
            onSubmitted: _search,
            textInputAction: TextInputAction.search,
            style: customerTextStyle(context, journeyBody).copyWith(
              color: customerColor(
                context,
                journeyInk,
                role: CustomerColorRole.foreground,
              ),
            ),
            decoration: InputDecoration(
              hintText: widget.domain == CommerceDomain.food
                  ? 'Jollof rice, pizza…'
                  : 'Rice, milk, detergent…',
              prefixIcon: const Padding(
                padding: EdgeInsets.all(14),
                child: CustomerIcon(CustomerSymbol.search),
              ),
              filled: true,
              fillColor: customerColor(
                context,
                Colors.white,
                role: CustomerColorRole.surface,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(28),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          for (final suggestion in _suggestions)
            ListTile(
              leading: const CustomerIcon(CustomerSymbol.search, size: 18),
              title: Text(suggestion),
              onTap: () => _search(suggestion),
            ),
          const SizedBox(height: 12),
          if (widget.domain == CommerceDomain.food &&
              hits == null &&
              !_searching &&
              _error == null &&
              _suggestions.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 35, horizontal: 12),
              child: Column(
                children: [
                  FoodSymbol('restaurant', size: 50),
                  SizedBox(height: 22),
                  Text(
                    'A favourite in mind?',
                    style: TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w700,
                      color: customerColor(
                        context,
                        journeyInk,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Search for a dish or a restaurant. We will show results for your delivery area.',
                    textAlign: TextAlign.center,
                    style: customerTextStyle(context, journeyBody),
                  ),
                ],
              ),
            ),
          if (_searching)
            const Padding(
              padding: EdgeInsets.all(40),
              child: CommerceMessage.loading(),
            )
          else if (_error != null)
            CommerceMessage(
              icon: Icons.wifi_off_rounded,
              title: 'Search failed',
              body: _error,
              actionLabel: 'Try again',
              onAction: () => _search(_query.text),
            )
          else if (hits != null && hits.isEmpty)
            const CommerceMessage(
              icon: Icons.search_off,
              title: 'Nothing found near you',
              body: 'Try a different word or change your location.',
            )
          else if (hits != null)
            for (final hit in hits)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: CommerceCard(
                  onTap: hit.available ? () => _open(hit) : null,
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              hit.name,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              _deliverable[hit.branchRef]?.displayName ?? '',
                              style: TextStyle(
                                color: customerColor(
                                  context,
                                  CustomerFigmaColors.muted,
                                  role: CustomerColorRole.foreground,
                                ),
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hit.priceMinor != null) Text(money(hit.priceMinor!)),
                      if (!hit.available) ...[
                        const SizedBox(width: 8),
                        const StatusPill('Unavailable', tone: PillTone.bad),
                      ],
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
