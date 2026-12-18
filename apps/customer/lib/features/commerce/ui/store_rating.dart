import 'dart:async';

import 'package:flutter/material.dart';

import '../data/commerce_api.dart';

/// Store ratings for store cards. Like CommerceMedia, it is configured once by
/// the commerce controller; badges ask for their branch and the requests of
/// one screen go out together.
class StoreRatings {
  StoreRatings._();

  static CommerceApi? _api;
  static String? Function()? _token;
  static final Map<String, ({double average, int count})?> _known = {};
  static final Set<String> _pending = {};
  static final _changes = StreamController<void>.broadcast();
  static Timer? _batch;
  static int _generation = 0;

  static void configure({
    required CommerceApi api,
    required String? Function() accessToken,
  }) {
    _generation++;
    _batch?.cancel();
    _batch = null;
    _pending.clear();
    _known.clear();
    _api = api;
    _token = accessToken;
  }

  static ({double average, int count})? of(String branchId) => _known[branchId];

  /// Whether the server has answered for this store yet.
  static bool loaded(String branchId) => _known.containsKey(branchId);

  /// Drops a store's cached rating, after the customer rates it, and asks
  /// again so open badges update.
  static void forget(String branchId) {
    _known.remove(branchId);
    request(branchId);
  }

  static Stream<void> get changes => _changes.stream;

  static void request(String branchId) {
    if (branchId.isEmpty || _known.containsKey(branchId)) return;
    _pending.add(branchId);
    _batch ??= Timer(const Duration(milliseconds: 60), _flush);
  }

  static Future<void> _flush() async {
    _batch = null;
    final generation = _generation;
    final ids = _pending.toList();
    _pending.clear();
    final api = _api, token = _token?.call();
    if (ids.isEmpty || api == null || token == null) return;
    try {
      final ratings = await api.branchRatings(
        accessToken: token,
        branchIds: ids,
      );
      if (generation != _generation) return;
      for (final id in ids) {
        _known[id] = ratings[id];
      }
      _changes.add(null);
    } catch (_) {}
  }
}

/// "★ 4.6 (120)" for a store with ratings; nothing for one without.
class StoreRatingBadge extends StatefulWidget {
  const StoreRatingBadge({super.key, required this.branchId});
  final String branchId;

  @override
  State<StoreRatingBadge> createState() => _StoreRatingBadgeState();
}

class _StoreRatingBadgeState extends State<StoreRatingBadge> {
  StreamSubscription<void>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = StoreRatings.changes.listen((_) {
      if (mounted) setState(() {});
    });
    StoreRatings.request(widget.branchId);
  }

  @override
  void didUpdateWidget(covariant StoreRatingBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchId != widget.branchId) StoreRatings.request(widget.branchId);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rating = StoreRatings.of(widget.branchId);
    if (!StoreRatings.loaded(widget.branchId)) return const SizedBox.shrink();
    if (rating == null || rating.count == 0) return const _NewBadge();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.star_rounded, size: 18, color: Color(0xFFF5A623)),
        const SizedBox(width: 3),
        Text(
          rating.average.toStringAsFixed(1),
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
        const SizedBox(width: 3),
        Text(
          '(${rating.count})',
          style: TextStyle(
            fontSize: 13,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// A store with no ratings yet: a small teal pill instead of an empty space.
class _NewBadge extends StatelessWidget {
  const _NewBadge();

  @override
  Widget build(BuildContext context) {
    final teal = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF5FD6C4)
        : const Color(0xFF00806F);
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 3, 8, 3),
      decoration: BoxDecoration(
        color: teal.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_awesome_rounded, size: 12, color: teal),
          const SizedBox(width: 3),
          Text(
            'New',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: .2,
              color: teal,
            ),
          ),
        ],
      ),
    );
  }
}
