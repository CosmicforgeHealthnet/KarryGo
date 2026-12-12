import 'dart:convert';
import 'store_rating.dart';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../../core/config/customer_app_config.dart';
import '../data/commerce_api.dart';
import '../data/commerce_delivery_handover_api.dart';
import '../models/orders.dart';

/// "How was your order?" on a delivered food or shop order. Rating the shop or
/// restaurant goes to Vendor; rating a KarryGo rider goes to Dispatch, which
/// owns the delivery.
class OrderRatingCard extends StatefulWidget {
  const OrderRatingCard({
    super.key,
    required this.order,
    required this.api,
    required this.accessToken,
    this.missionRef,
  });
  final ParentOrder order;
  final CommerceApi api;
  final String? Function() accessToken;

  /// The KarryGo delivery to rate the rider on; null for a shop's own rider.
  final String? missionRef;

  @override
  State<OrderRatingCard> createState() => _OrderRatingCardState();
}

class _OrderRatingCardState extends State<OrderRatingCard> {
  int? _rated;
  bool _loading = true;

  VendorOrder? get _delivered => widget.order.vendorOrders
      .where((v) => v.status == 'DELIVERED' || v.status == 'COMPLETED')
      .firstOrNull;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = widget.accessToken();
    if (token == null) return;
    try {
      final reviews = await widget.api.orderReviews(
        accessToken: token,
        orderId: widget.order.id,
      );
      if (!mounted) return;
      setState(() {
        _rated = reviews.isEmpty
            ? null
            : (reviews.first['rating'] as num?)?.toInt();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _rate() async {
    final vendorOrder = _delivered;
    if (vendorOrder == null) return;
    final result = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _RatingSheet(
        food: widget.order.domain.toUpperCase() == 'FOOD',
        rateRider: widget.missionRef != null,
        onSubmit: (store, tags, comment, rider) async {
          final token = widget.accessToken();
          if (token == null) throw StateError('Sign in again to rate.');
          await widget.api.submitOrderReview(
            accessToken: token,
            orderId: widget.order.id,
            vendorOrderId: vendorOrder.id,
            rating: store,
            tags: tags,
            comment: comment,
          );
          StoreRatings.forget(vendorOrder.branchId);
          if (rider != null && widget.missionRef != null) {
            await _rateRider(token, widget.missionRef!, rider);
          }
        },
      ),
    );
    if (result != null && mounted) setState(() => _rated = result);
  }

  /// The rider's rating is best-effort: the store rating is already saved.
  Future<void> _rateRider(String token, String missionRef, int rating) async {
    try {
      final base = CustomerAppConfig.fromEnvironment().dispatchApiBaseUrl;
      final booking = await CommerceDeliveryHandoverApi(
        dispatchApiBaseUrl: base,
      ).bookingFor(missionRef: missionRef, accessToken: token);
      if (booking.isEmpty) return;
      await http.post(
        Uri.parse('$base/bookings/$booking/review'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'rating': rating, 'review_text': ''}),
      );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _delivered == null) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final rated = _rated;
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colors.primary.withValues(alpha: .25)),
      ),
      child: rated != null
          ? Row(
              children: [
                Icon(Icons.favorite_rounded, color: colors.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Thanks for rating this order.',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                _Stars(value: rated, size: 18),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'How was your order?',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Your rating helps others choose, and helps the '
                  '${widget.order.domain.toUpperCase() == 'FOOD' ? 'restaurant' : 'shop'} improve.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _rate,
                  icon: const Icon(Icons.star_rounded),
                  label: const Text('Rate your order'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

typedef _Submit =
    Future<void> Function(
      int store,
      List<String> tags,
      String comment,
      int? rider,
    );

class _RatingSheet extends StatefulWidget {
  const _RatingSheet({
    required this.food,
    required this.rateRider,
    required this.onSubmit,
  });
  final bool food, rateRider;
  final _Submit onSubmit;

  @override
  State<_RatingSheet> createState() => _RatingSheetState();
}

class _RatingSheetState extends State<_RatingSheet> {
  int _store = 0, _rider = 0;
  final Set<String> _tags = {};
  final _comment = TextEditingController();
  bool _saving = false;
  String? _error;

  List<String> get _options => _store == 0
      ? const []
      : _store >= 4
      ? (widget.food
            ? const ['Tasty', 'Hot and fresh', 'Good portion', 'Well packed']
            : const ['Good quality', 'Fresh', 'Well packed', 'Good value'])
      : (widget.food
            ? const ['Cold', 'Small portion', 'Wrong item', 'Poorly packed']
            : const ['Missing item', 'Wrong item', 'Damaged', 'Not fresh']);

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
        _store,
        _tags.where(_options.contains).toList(),
        _comment.text.trim(),
        widget.rateRider && _rider > 0 ? _rider : null,
      );
      if (mounted) Navigator.pop(context, _store);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString().contains('already')
              ? 'You have already rated this order.'
              : 'Your rating was not saved. Check your connection and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final heading = TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w700,
      color: colors.onSurface,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Rate your order',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(height: 20),
            Text(widget.food ? 'The restaurant' : 'The shop', style: heading),
            const SizedBox(height: 8),
            _Stars(
              value: _store,
              size: 40,
              onChanged: (v) => setState(() => _store = v),
            ),
            if (_options.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in _options)
                    FilterChip(
                      label: Text(tag),
                      selected: _tags.contains(tag),
                      showCheckmark: false,
                      onSelected: (on) => setState(
                        () => on ? _tags.add(tag) : _tags.remove(tag),
                      ),
                    ),
                ],
              ),
            ],
            if (widget.rateRider) ...[
              const SizedBox(height: 22),
              Text('Your rider', style: heading),
              const SizedBox(height: 8),
              _Stars(
                value: _rider,
                size: 34,
                onChanged: (v) => setState(() => _rider = v),
              ),
            ],
            const SizedBox(height: 20),
            TextField(
              controller: _comment,
              maxLines: 3,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: 'Anything to add? (optional)',
                filled: true,
                fillColor: colors.surfaceContainerHighest.withValues(alpha: .5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: colors.error)),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _store == 0 || _saving ? null : _submit,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: Text(
                _saving
                    ? 'Saving…'
                    : _store == 0
                    ? 'Tap the stars to rate'
                    : 'Submit rating',
              ),
            ),
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: const Text('Not now'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stars extends StatelessWidget {
  const _Stars({required this.value, required this.size, this.onChanged});
  final int value;
  final double size;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: onChanged == null
        ? MainAxisAlignment.end
        : MainAxisAlignment.center,
    mainAxisSize: onChanged == null ? MainAxisSize.min : MainAxisSize.max,
    children: [
      for (var i = 1; i <= 5; i++)
        GestureDetector(
          onTap: onChanged == null ? null : () => onChanged!(i),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: onChanged == null ? 0 : 4,
            ),
            child: Icon(
              i <= value ? Icons.star_rounded : Icons.star_outline_rounded,
              size: size,
              color: i <= value
                  ? const Color(0xFFF5A623)
                  : Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
    ],
  );
}
