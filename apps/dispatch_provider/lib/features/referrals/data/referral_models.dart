/// The rider's referral dashboard, as referral-service reports it.
///
/// The payload is the same one the hauling and taxi driver apps read: a single
/// `GET /me/dashboard` on referral-service, authorized with the rider's own
/// login token.
class ReferralTotals {
  const ReferralTotals({
    this.earnedKobo = 0,
    this.pendingKobo = 0,
    this.heldKobo = 0,
    this.takenBackKobo = 0,
    this.netKobo = 0,
  });

  final int earnedKobo;
  final int pendingKobo;
  final int heldKobo;
  final int takenBackKobo;
  final int netKobo;

  factory ReferralTotals.fromJson(Map<String, dynamic>? json) => ReferralTotals(
    earnedKobo: _int(json?['earned_kobo']),
    pendingKobo: _int(json?['pending_kobo']),
    heldKobo: _int(json?['held_kobo']),
    takenBackKobo: _int(json?['taken_back_kobo']),
    netKobo: _int(json?['net_kobo']),
  );
}

/// One person this rider referred. Nothing identifies them: only how far they
/// have got and what they have earned the rider.
class ReferralEntry {
  const ReferralEntry({
    required this.id,
    required this.kind,
    required this.joinedAt,
    required this.stage,
    required this.jobsRequired,
    required this.jobsCounted,
    required this.earnedKobo,
    required this.pendingKobo,
    this.earningUntil,
  });

  final String id;

  /// "driver" or "customer".
  final String kind;
  final DateTime joinedAt;

  /// signed_up, in_progress, earning, qualified, ended, under_review or
  /// not_eligible.
  final String stage;
  final int jobsRequired;
  final int jobsCounted;
  final DateTime? earningUntil;
  final int earnedKobo;
  final int pendingKobo;

  bool get isDriver => kind == 'driver';

  /// A human label for [stage]. An unrecognised stage is shown as-is rather
  /// than guessed at, so a new server stage never reads as the wrong one.
  String get stageLabel => switch (stage) {
    'signed_up' => 'Signed up',
    'in_progress' => 'Getting started',
    'earning' => 'Earning',
    'qualified' => 'Qualified',
    'ended' => 'Window ended',
    'under_review' => 'Under review',
    'not_eligible' => 'Not eligible',
    _ => stage.replaceAll('_', ' '),
  };

  factory ReferralEntry.fromJson(Map<String, dynamic> json) => ReferralEntry(
    id: json['id'] as String? ?? '',
    kind: json['kind'] as String? ?? 'customer',
    joinedAt:
        DateTime.tryParse(json['joined_at'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    stage: json['stage'] as String? ?? 'signed_up',
    jobsRequired: _int(json['jobs_required']),
    jobsCounted: _int(json['jobs_counted']),
    earningUntil: DateTime.tryParse(
      json['earning_until'] as String? ?? '',
    )?.toLocal(),
    earnedKobo: _int(json['earned_kobo']),
    pendingKobo: _int(json['pending_kobo']),
  );
}

class ReferralMilestone {
  const ReferralMilestone({
    required this.referrals,
    required this.amountKobo,
    required this.badge,
    this.achievedAt,
  });

  final int referrals;
  final int amountKobo;
  final bool badge;
  final DateTime? achievedAt;

  bool get achieved => achievedAt != null;

  factory ReferralMilestone.fromJson(Map<String, dynamic> json) =>
      ReferralMilestone(
        referrals: _int(json['referrals']),
        amountKobo: _int(json['amount_kobo']),
        badge: json['badge'] as bool? ?? false,
        achievedAt: DateTime.tryParse(
          json['achieved_at'] as String? ?? '',
        )?.toLocal(),
      );
}

class ReferralDashboard {
  const ReferralDashboard({
    required this.code,
    required this.shareLink,
    required this.status,
    required this.qualifiedCustomerReferrals,
    required this.powerUser,
    required this.earnings,
    required this.promotional,
    required this.referrals,
    required this.milestones,
    required this.customerBonusKobo,
    required this.commissionBps,
    required this.activationJobs,
    required this.windowDays,
  });

  final String code;
  final String shareLink;

  /// active, frozen (under review) or blocked.
  final String status;
  final int qualifiedCustomerReferrals;
  final bool powerUser;
  final ReferralTotals earnings;
  final ReferralTotals promotional;
  final List<ReferralEntry> referrals;
  final List<ReferralMilestone> milestones;
  final int customerBonusKobo;
  final int commissionBps;
  final int activationJobs;
  final int windowDays;

  bool get frozen => status == 'frozen';
  bool get blocked => status == 'blocked';

  factory ReferralDashboard.fromJson(Map<String, dynamic> json) {
    final rules = json['rules'] is Map
        ? Map<String, dynamic>.from(json['rules'] as Map)
        : const <String, dynamic>{};
    List<Map<String, dynamic>> list(String key) =>
        (json[key] as List? ?? const [])
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
    Map<String, dynamic>? map(String key) => json[key] is Map
        ? Map<String, dynamic>.from(json[key] as Map)
        : null;
    return ReferralDashboard(
      code: json['code'] as String? ?? '',
      shareLink: json['share_link'] as String? ?? '',
      status: json['status'] as String? ?? 'active',
      qualifiedCustomerReferrals: _int(json['qualified_customer_referrals']),
      powerUser: json['power_user'] as bool? ?? false,
      earnings: ReferralTotals.fromJson(map('earnings')),
      promotional: ReferralTotals.fromJson(map('promotional')),
      referrals: list('referrals').map(ReferralEntry.fromJson).toList(),
      milestones: list('milestones').map(ReferralMilestone.fromJson).toList(),
      customerBonusKobo: _int(rules['customer_referral_bonus_kobo']),
      commissionBps: _int(rules['provider_commission_bps']),
      activationJobs: _int(rules['provider_activation_jobs']),
      windowDays: _int(rules['provider_window_days']),
    );
  }
}

int _int(Object? value) => (value as num?)?.toInt() ?? 0;
