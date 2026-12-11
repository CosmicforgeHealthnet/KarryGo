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

  static void configure({
    required CommerceApi api,
    required String? Function() accessToken,
  }) {
    _api = api;
    _token = accessToken;
  }

  static ({double average, int count})? of(String branchId) => _known[branchId];

  static Stream<void> get changes => _changes.stream;

  static void request(String branchId) {
    if (branchId.isEmpty || _known.containsKey(branchId)) return;
    _pending.add(branchId);
    _batch ??= Timer(const Duration(milliseconds: 60), _flush);
  }

  static Future<void> _flush() async {
    _batch = null;
    final ids = _pending.toList();
    _pending.clear();
    final api = _api, token = _token?.call();
    if (ids.isEmpty || api == null || token == null) return;
    try {
      final ratings = await api.branchRatings(
        accessToken: token,
        branchIds: ids,
      );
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
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rating = StoreRatings.of(widget.branchId);
    if (rating == null || rating.count == 0) return const SizedBox.shrink();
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
