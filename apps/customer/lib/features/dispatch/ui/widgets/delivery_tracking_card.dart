import 'package:flutter/material.dart';
import '../../../hauling/models/hauling_models.dart';

class DeliveryTrackingCard extends StatelessWidget {
  const DeliveryTrackingCard({
    super.key,
    required this.provider,
    required this.avatarUrl,
    required this.imageHeaders,
    required this.pickup,
    required this.dropoff,
    required this.inDelivery,
    required this.fareKobo,
    this.pickupEta,
    this.dropoffEta,
  });
  final ProviderSnapshot? provider;
  final String? avatarUrl;
  final Map<String, String> imageHeaders;
  final String pickup, dropoff;
  final bool inDelivery;
  final int fareKobo;
  final DateTime? pickupEta, dropoffEta;
  @override
  Widget build(BuildContext context) {
    final p = provider;
    final name = p?.displayName.trim();
    final initials = (name ?? '')
        .split(' ')
        .where((x) => x.isNotEmpty)
        .take(2)
        .map((x) => x[0])
        .join()
        .toUpperCase();
    final fallback = Container(
      color: const Color(0xFFE3F2ED),
      alignment: Alignment.center,
      child: Text(
        initials.isEmpty ? 'R' : initials,
        style: const TextStyle(
          color: Color(0xFF007F78),
          fontWeight: FontWeight.w700,
          fontSize: 18,
        ),
      ),
    );
    final photo = p?.profilePhotoUrl;
    final publicPhoto = photo != null && Uri.tryParse(photo)?.scheme == 'https';
    final imageUrl = publicPhoto ? photo : avatarUrl;
    final eta = inDelivery ? dropoffEta : pickupEta;
    final minutes = eta?.difference(DateTime.now()).inMinutes;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE4ECE8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox.square(
                dimension: 52,
                child: ClipOval(
                  child: imageUrl == null
                      ? fallback
                      : Image.network(
                          imageUrl,
                          headers: publicPhoto ? null : imageHeaders,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => fallback,
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name?.isNotEmpty == true ? name! : 'Your rider',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                        color: Color(0xFF102D39),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      p != null && p.rating > 0
                          ? '\u2605 ${p.rating.toStringAsFixed(1)} \u00b7 ${p.totalTrips} deliveries'
                          : 'Your KarryGo delivery rider',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF647778),
                      ),
                    ),
                  ],
                ),
              ),
              if (minutes != null && minutes >= 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE3F2ED),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    minutes < 1 ? 'Arriving' : '${minutes + 1} min',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF007F78),
                    ),
                  ),
                ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1),
          ),
          _stop(
            'PICKUP',
            pickup,
            !inDelivery,
            const Color(0xFF102D39),
            Icons.inventory_2_outlined,
          ),
          const SizedBox(height: 14),
          _stop(
            'DROP-OFF',
            dropoff,
            inDelivery,
            const Color(0xFF007F78),
            Icons.location_on_outlined,
          ),
          if (fareKobo > 0) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Divider(height: 1),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text(
                    'Delivery fee',
                    style: TextStyle(fontSize: 12, color: Color(0xFF647778)),
                  ),
                ),
                Text(
                  '\u20a6${(fareKobo / 100).toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF102D39),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _stop(
    String title,
    String address,
    bool active,
    Color color,
    IconData icon,
  ) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: color.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, size: 18, color: color),
      ),
      const SizedBox(width: 11),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 10,
                letterSpacing: 1,
                fontWeight: FontWeight.w700,
                color: active ? color : const Color(0xFF53615F),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              address,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                height: 1.35,
                color: Color(0xFF102D39),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
