import 'package:flutter/material.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import 'order_detail_screen.dart';

const _gold = Color(0xFFF5A623);

/// What customers said about one branch: the average, how the stars split,
/// and every rating with its comment.
class ReviewsScreen extends StatefulWidget {
  const ReviewsScreen({
    super.key,
    required this.runtime,
    required this.branchId,
    required this.branchName,
  });
  final VendorRuntime runtime;
  final String branchId, branchName;

  @override
  State<ReviewsScreen> createState() => _ReviewsScreenState();
}

class _ReviewsScreenState extends State<ReviewsScreen> {
  JsonObject? _summary;
  List<JsonObject> _reviews = [];
  String? _error;
  bool _loading = true;
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _summary == null;
      _error = null;
    });
    try {
      final data = (await widget.runtime.backend.ordersApi.request(
        'GET',
        '/api/v1/vendor/commerce/orders/reviews',
        query: {'branch_id': widget.branchId, 'limit': '100'},
      )).object;
      if (!mounted) return;
      setState(() {
        _summary = jsonObject(data['summary'] ?? {});
        _reviews = (data['items'] as List? ?? []).map(jsonObject).toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e is ApiException
              ? e.message
              : 'Reviews couldn’t be loaded. Pull down to try again.';
        });
      }
    }
  }

  int _rating(JsonObject r) => (r['rating'] as num?)?.toInt() ?? 0;

  List<JsonObject> get _shown => switch (_filter) {
    '5' => _reviews.where((r) => _rating(r) == 5).toList(),
    '4' => _reviews.where((r) => _rating(r) == 4).toList(),
    'low' => _reviews.where((r) => _rating(r) <= 3).toList(),
    'comments' =>
      _reviews.where((r) => '${r['comment'] ?? ''}'.trim().isNotEmpty).toList(),
    _ => _reviews,
  };

  void _openOrder(JsonObject review) {
    final id = '${review['vendor_order_id'] ?? ''}';
    if (id.isEmpty) return;
    Navigator.push(
      context,
      setupRoute<void>(
        OrderDetailScreen(runtime: widget.runtime, id: id, onChanged: () {}),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final shown = _shown;
    return GrowPage(
      onRefresh: _load,
      children: [
        GrowTitle('Reviews', subtitle: widget.branchName),
        if (_loading)
          const PremiumSkeleton(detail: true)
        else if (_error != null)
          GrowNotice(
            _error!,
            tone: GrowTone.danger,
            action: 'Try again',
            onAction: _load,
          )
        else if (_reviews.isEmpty)
          const GrowEmpty(
            icon: Icons.star_outline_rounded,
            title: 'No reviews yet',
            message:
                'Customers can rate an order after it’s delivered. Their reviews show here.',
          )
        else ...[
          _Summary(summary: _summary ?? const {}),
          const SizedBox(height: 24),
          GrowFilters(
            const {
              'all': 'All',
              '5': '5 ★',
              '4': '4 ★',
              'low': '3 ★ and below',
              'comments': 'With comments',
            },
            selected: _filter,
            onSelect: (v) => setState(() => _filter = v),
          ),
          const SizedBox(height: 16),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Text(
                'No reviews match this filter.',
                textAlign: TextAlign.center,
                style: st.t(14, c: st.muted),
              ),
            )
          else
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: st.box(),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  children: [
                    for (final (i, review) in shown.indexed) ...[
                      if (i > 0) Divider(height: 1, indent: 72, color: st.line),
                      _ReviewRow(
                        review: review,
                        onTap: () => _openOrder(review),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.summary});
  final JsonObject summary;

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final count = (summary['count'] as num?)?.toInt() ?? 0;
    final average = (summary['average'] as num?)?.toDouble() ?? 0;
    final stars = (summary['stars'] as List? ?? const [])
        .map((v) => (v as num?)?.toInt() ?? 0)
        .toList();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: st.box(),
      child: Row(
        children: [
          SizedBox(
            width: 104,
            child: Column(
              children: [
                Text(
                  average.toStringAsFixed(1),
                  style: st
                      .t(36, w: FontWeight.w700)
                      .copyWith(height: 1.1, letterSpacing: -.6),
                ),
                const SizedBox(height: 6),
                _Stars(value: average.round(), size: 15),
                const SizedBox(height: 6),
                Text(
                  count == 1 ? '1 review' : '${growNumber(count)} reviews',
                  style: st.t(13, c: st.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              children: [
                for (var star = 5; star >= 1; star--)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 14,
                          child: Text('$star', style: st.t(13, c: st.muted)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              minHeight: 6,
                              value: count == 0 || stars.length < 5
                                  ? 0
                                  : stars[star - 1] / count,
                              backgroundColor: st.line,
                              color: _gold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({required this.review, required this.onTap});
  final JsonObject review;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final rating = (review['rating'] as num?)?.toInt() ?? 0;
    final name = '${review['reviewer_name'] ?? ''}'.trim();
    final photo = '${review['reviewer_photo_url'] ?? ''}'.trim();
    final tags = (review['tags'] as List? ?? const [])
        .map((t) => '$t')
        .where((t) => t.isNotEmpty)
        .toList();
    final comment = '${review['comment'] ?? ''}'.trim();
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GrowAvatar(
              name.isEmpty ? 'Customer' : name,
              photo: photo.isEmpty ? null : photo,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name.isEmpty ? 'Customer' : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: st.t(15, w: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        growAgo(review['created_at']),
                        style: st.t(13, c: st.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _Stars(value: rating, size: 15),
                  if (comment.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(comment, style: st.t(14).copyWith(height: 1.45)),
                  ],
                  if (tags.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(tags.join(' · '), style: st.t(13, c: st.muted)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stars extends StatelessWidget {
  const _Stars({required this.value, required this.size});
  final int value;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 1; i <= 5; i++)
        Icon(
          i <= value ? Icons.star_rounded : Icons.star_outline_rounded,
          size: size,
          color: i <= value ? _gold : SettingsStyle(context).line,
        ),
    ],
  );
}
