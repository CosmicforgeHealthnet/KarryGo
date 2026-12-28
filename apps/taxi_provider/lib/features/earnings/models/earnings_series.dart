import '../../home/models/provider_booking.dart';

/// Earnings in one hour or one day.
class EarningsBucket {
  const EarningsBucket({
    required this.start,
    this.earnedKobo = 0,
    this.trips = 0,
  });

  final DateTime start;
  final int earnedKobo;
  final int trips;
}

/// A period's completed trips spread over its hours (Today) or days.
///
/// Counts what the server's report counts, the same way: completed trips, by
/// the time they were requested, at their final fare. So the bars add up to
/// the total shown above them.
class EarningsSeries {
  const EarningsSeries({
    required this.buckets,
    required this.hourly,
    required this.complete,
  });

  final List<EarningsBucket> buckets;
  final bool hourly;

  /// False when the trip history stops short of the period's start, so the
  /// earliest bars may be missing trips.
  final bool complete;

  /// The server returns at most this many of the latest trips.
  static const historyLimit = 100;

  /// Midnight at the start of a period of [days] calendar days ending today.
  static DateTime startOf(int days, DateTime now) =>
      DateTime(now.year, now.month, now.day - (days - 1));

  factory EarningsSeries.from(
    List<ProviderBooking> trips, {
    required int days,
    required DateTime now,
  }) {
    final hourly = days == 1;
    final from = startOf(days, now);
    final count = hourly ? 24 : days;
    final earned = List.filled(count, 0);
    final completed = List.filled(count, 0);
    var reachesStart = trips.length < historyLimit;
    for (final trip in trips) {
      final at = trip.createdAt;
      if (at == null) continue;
      if (at.isBefore(from)) {
        reachesStart = true;
        continue;
      }
      if (trip.status != BookingStatus.completed || at.isAfter(now)) continue;
      final i = hourly
          ? at.hour
          : DateTime.utc(
              at.year,
              at.month,
              at.day,
            ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
      earned[i] += trip.fareFinalKobo ?? 0;
      completed[i]++;
    }
    return EarningsSeries(
      hourly: hourly,
      complete: reachesStart,
      buckets: [
        for (var i = 0; i < count; i++)
          EarningsBucket(
            start: hourly
                ? DateTime(from.year, from.month, from.day, i)
                : DateTime(from.year, from.month, from.day + i),
            earnedKobo: earned[i],
            trips: completed[i],
          ),
      ],
    );
  }

  int get totalKobo => buckets.fold(0, (sum, b) => sum + b.earnedKobo);

  /// Index of the highest-earning bucket, or null when nothing was earned.
  int? get best {
    int? best;
    for (var i = 0; i < buckets.length; i++) {
      if (buckets[i].earnedKobo >
          (best == null ? 0 : buckets[best].earnedKobo)) {
        best = i;
      }
    }
    return best;
  }
}
