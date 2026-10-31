import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import '../../home/ui/widgets/home_service_art.dart';
import '../../wallet/models/wallet_models.dart';

class TripStatusLabel extends StatelessWidget {
  const TripStatusLabel({super.key, required this.label, required this.status});
  final String label, status;
  @override
  Widget build(BuildContext context) {
    final cancelled = const {
      'cancelled',
      'unmatched',
      'unknown',
    }.contains(status);
    final done = const {'completed', 'delivered'}.contains(status);
    final scheduled = status == 'scheduled';
    final (bg, ink) = cancelled
        ? (const Color(0xFFF9EEE9), const Color(0xFF985445))
        : done
        ? (const Color(0xFFECF5EC), const Color(0xFF356B4D))
        : scheduled
        ? (const Color(0xFFEEF1F8), const Color(0xFF4C6285))
        : (const Color(0xFFEDF4F1), const Color(0xFF326F60));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: customerColor(context, bg, role: CustomerColorRole.surface),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: customerColor(
            context,
            ink,
            role: CustomerColorRole.foreground,
          ),
        ),
      ),
    );
  }
}

class TripHistoryCard extends StatelessWidget {
  const TripHistoryCard({
    super.key,
    required this.service,
    required this.kind,
    required this.status,
    required this.statusLabel,
    required this.pickup,
    required this.dropoff,
    required this.fare,
    required this.date,
    required this.onTap,
    this.provider,
  });
  final String service, kind, status, statusLabel, pickup, dropoff;
  final int fare;
  final DateTime? date;
  final VoidCallback onTap;
  final String? provider;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 17),
    child: JourneyCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      service,
                      style: customerTextStyle(
                        context,
                        journeyTitle,
                      ).copyWith(fontSize: 21),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      date == null
                          ? 'Date unavailable'
                          : '${MaterialLocalizations.of(context).formatMediumDate(date!.toLocal())} · ${TimeOfDay.fromDateTime(date!.toLocal()).format(context)}',
                      style: customerTextStyle(
                        context,
                        journeyBody,
                      ).copyWith(fontSize: 13),
                    ),
                  ],
                ),
              ),
              HomeServiceArt(kind, width: 75),
            ],
          ),
          const SizedBox(height: 16),
          _stop(
            context,
            CustomerSymbol.pin,
            pickup.isEmpty ? 'Pickup address unavailable' : pickup,
          ),
          const SizedBox(height: 12),
          _stop(
            context,
            CustomerSymbol.arrow,
            dropoff.isEmpty ? 'Destination unavailable' : dropoff,
          ),
          if (provider != null && provider!.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              provider!,
              style: customerTextStyle(
                context,
                journeyBody,
              ).copyWith(fontSize: 13),
            ),
          ],
          Padding(
            padding: EdgeInsets.symmetric(vertical: 17),
            child: Divider(
              height: 1,
              color: customerColor(
                context,
                Color(0xFFE7EDE5),
                role: CustomerColorRole.border,
              ),
            ),
          ),
          Wrap(
            spacing: 14,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TripStatusLabel(label: statusLabel, status: status),
              Text(
                fare > 0 ? formatKobo(fare) : 'Fare unavailable',
                style: customerTextStyle(
                  context,
                  journeyTitle,
                ).copyWith(fontSize: 21),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  Widget _stop(BuildContext context, CustomerSymbol icon, String address) =>
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: CustomerIcon(
              icon,
              size: 18,
              color: customerColor(
                context,
                journeyMuted,
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              address,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: journeyBody.copyWith(
                fontSize: 15,
                color: customerColor(
                  context,
                  journeyInk,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          ),
        ],
      );
}

class TripReceiptHeader extends StatelessWidget {
  const TripReceiptHeader({
    super.key,
    required this.service,
    required this.kind,
    required this.status,
    required this.statusLabel,
    required this.fare,
    required this.reference,
    this.date,
  });
  final String service, kind, status, statusLabel, reference;
  final int fare;
  final DateTime? date;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(service, style: customerTextStyle(context, journeyTitle)),
                const SizedBox(height: 12),
                TripStatusLabel(label: statusLabel, status: status),
              ],
            ),
          ),
          HomeServiceArt(kind, width: 105),
        ],
      ),
      const SizedBox(height: 22),
      JourneyCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Trip fare',
              style: customerTextStyle(
                context,
                journeyBody,
              ).copyWith(fontSize: 14),
            ),
            const SizedBox(height: 8),
            Text(
              fare > 0 ? formatKobo(fare) : 'Not available',
              style: customerTextStyle(
                context,
                journeyTitle,
              ).copyWith(fontSize: 31),
            ),
            const SizedBox(height: 16),
            if (date != null)
              Text(
                '${MaterialLocalizations.of(context).formatMediumDate(date!.toLocal())} · ${TimeOfDay.fromDateTime(date!.toLocal()).format(context)}',
                style: customerTextStyle(
                  context,
                  journeyBody,
                ).copyWith(fontSize: 14),
              ),
            const SizedBox(height: 9),
            SelectableText(
              'Reference: $reference',
              style: customerTextStyle(
                context,
                journeyBody,
              ).copyWith(fontSize: 12),
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
    ],
  );
}

class TripReviewFields extends StatelessWidget {
  const TripReviewFields({
    super.key,
    required this.rating,
    required this.reviewController,
    required this.recommends,
    required this.readOnly,
    this.onRate,
    this.onRecommend,
    this.error,
    this.rider = false,
  });
  final int rating;
  final TextEditingController reviewController;
  final bool? recommends;
  final bool readOnly, rider;
  final ValueChanged<int>? onRate;
  final ValueChanged<bool>? onRecommend;
  final String? error;
  @override
  Widget build(BuildContext context) => JourneyCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          readOnly ? 'Your review' : 'How was the trip?',
          style: customerTextStyle(
            context,
            journeyTitle,
          ).copyWith(fontSize: 23),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            for (var i = 1; i <= 5; i++)
              Expanded(
                child: IconButton(
                  tooltip: '$i stars',
                  onPressed: onRate == null ? null : () => onRate!(i),
                  icon: CustomerIcon(
                    CustomerSymbol.star,
                    size: 31,
                    color: customerColor(
                      context,
                      i <= rating
                          ? const Color(0xFFA4792F)
                          : const Color(0xFFB4C2B9),
                      role: CustomerColorRole.foreground,
                    ),
                    accent: customerColor(
                      context,
                      i <= rating
                          ? const Color(0xFFE9C677)
                          : const Color(0xFFF0F3EE),
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        JourneyField(
          label: 'Your experience',
          hint: 'What went well? What could be better?',
          controller: reviewController,
          maxLines: 3,
          readOnly: readOnly,
        ),
        const SizedBox(height: 22),
        Text(
          rider
              ? 'Would you choose this rider again?'
              : 'Would you choose this driver again?',
          style: customerTextStyle(context, journeyBody).copyWith(
            color: customerColor(context, journeyInk, role: CustomerColorRole.foreground),
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            for (final v in [true, false])
              ChoiceChip(
                label: Text(v ? 'Yes, I would' : 'Not this time'),
                selected: recommends == v,
                selectedColor: customerColor(
                  context,
                  const Color(0xFFE5F1E8),
                  role: CustomerColorRole.surface,
                ),
                labelStyle: TextStyle(
                  color: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 14,
                ),
                onSelected: onRecommend == null ? null : (_) => onRecommend!(v),
              ),
          ],
        ),
        if (error != null) ...[
          const SizedBox(height: 15),
          JourneyNotice(error!, tone: JourneyTone.error),
        ],
      ],
    ),
  );
}
