package adminowner

import "fmt"

// ReferralProfile exposes only privacy-minimized Referral owner records. Raw
// identity fingerprints, codes, free-form fraud evidence and wallet payloads
// are deliberately absent. Geography and tenant authority are supplied only
// by a separately signed owner context because Referral's person records do
// not canonically own those relationships.
func ReferralProfile() Profile {
	return Profile{Owner: "referral-service", Domain: "referral", Prefix: "REFERRAL", Path: "/internal/referral/v1/admin-owner", Definitions: map[string]Definition{
		"persons":                   {Kind: "persons", Capability: "referral.persons.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"home_actor_type"}, References: []string{"home_actor"}},
		"accounts":                  {Kind: "accounts", Capability: "referral.accounts.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"actor_type", "is_new_account", "attribution_outcome"}, References: []string{"person"}},
		"referrals":                 {Kind: "referrals", Capability: "referral.referrals.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"code_source"}, References: []string{"referrer_person", "referred_person"}},
		"tracks":                    {Kind: "tracks", Capability: "referral.tracks.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"model", "window_starts_at", "window_ends_at"}, Counters: []string{"jobs_required", "jobs_counted"}, References: []string{"referral"}},
		"rewards":                   {Kind: "rewards", Capability: "referral.rewards.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"reward_type", "balance", "currency", "wallet_state"}, Counters: []string{"amount_minor"}, References: []string{"person", "referral", "beneficiary_actor", "reverses_reward", "wallet"}},
		"fraud-flags":               {Kind: "fraud-flags", Capability: "referral.fraud_flags.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"flag_type", "severity"}, References: []string{"person", "referral"}},
		"milestones":                {Kind: "milestones", Capability: "referral.milestones.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"reward_type"}, Counters: []string{"threshold"}, References: []string{"person", "reward"}},
		"reconciliation-mismatches": {Kind: "reconciliation-mismatches", Capability: "referral.reconciliation.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"reason"}, Counters: []string{"referral_amount_minor", "wallet_amount_minor"}, References: []string{"person"}},
		"admin-actions":             {Kind: "admin-actions", Capability: "referral.admin_actions.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"action", "subject_kind"}, References: []string{"subject", "operator"}},
		// Campaigns. Free text (name, creative, prizes, terms) never crosses
		// this boundary: HQ authored it and verifies it by content digest. The
		// campaign name is the label.
		"programmes": {Kind: "programmes", Capability: "referral.programmes.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{}, Counters: []string{"campaigns_total", "campaigns_active", "campaigns_scheduled", "campaigns_paused"}, References: []string{}},
		"campaigns":  {Kind: "campaigns", Label: true, Capability: "referral.campaigns.read", SourceContract: "referral.admin-resources.v1", Dimensions: ReferralCampaignDimensions(), Counters: ReferralCampaignCounters(), References: []string{"programme"}},
		// Performance is its own record so the campaign stays within the
		// snapshot's 16-counter cap.
		"campaign-performance": {Kind: "campaign-performance", Capability: "referral.campaign_performance.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"budget_exhausted_at"}, Counters: ReferralCampaignPerformanceCounters(), References: []string{"campaign"}},
		// The leaderboard header; its entries are paged, ten per record.
		"campaign-leaderboards":      {Kind: "campaign-leaderboards", Capability: "referral.campaign_leaderboards.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{"metric", "visibility"}, Counters: []string{"entries", "leaderboard_size", "pages"}, References: []string{"campaign"}},
		"campaign-leaderboard-pages": {Kind: "campaign-leaderboard-pages", Capability: "referral.campaign_leaderboards.read", SourceContract: "referral.admin-resources.v1", Dimensions: ReferralLeaderboardPageDimensions(), Counters: []string{"page", "first_rank", "entries_on_page"}, References: []string{"campaign"}},
	}}
}

// ReferralCampaignDimensions are a campaign's disclosed codes, UTC times and
// content digests (live configuration, else the draft).
func ReferralCampaignDimensions() []string {
	return []string{"audience", "markets", "starts_at", "ends_at", "activated_at", "ended_at", "budget_exhausted_at", "leaderboard_metric", "leaderboard_visibility", "requires_terms_acceptance", "content_sha256", "terms_sha256", "draft_content_sha256"}
}

// ReferralCampaignCounters are a campaign's budget, versions and reward
// rules (null = the programme's standard amount). Exactly 16, the snapshot
// cap; performance lives on campaign-performance.
func ReferralCampaignCounters() []string {
	return []string{"budget_minor", "spent_minor", "remaining_minor", "live_config_version", "current_config_version", "terms_version", "leaderboard_size",
		"referrer_bonus_minor", "customer_welcome_credit_minor", "first_booking_credit_minor", "driver_welcome_credit_minor", "driver_commission_bps",
		"driver_activation_jobs", "driver_window_days", "milestone5_credit_minor", "milestone10_bonus_minor"}
}

// ReferralCampaignPerformanceCounters are a campaign's budget use and
// results.
func ReferralCampaignPerformanceCounters() []string {
	return []string{"budget_minor", "spent_minor", "remaining_minor", "rewards_count", "referrals_attributed", "referrals_qualified", "terms_acceptances"}
}

// ReferralLeaderboardSize is the largest campaign leaderboard.
const ReferralLeaderboardSize = 50

// ReferralLeaderboardPageSize is how many ranks one leaderboard page holds.
const ReferralLeaderboardPageSize = 10

// ReferralLeaderboardPageDimensions are one page's entries, "entry_01" ..
// "entry_10", each "<rank>:<person id>:<metric>", plus the metric.
func ReferralLeaderboardPageDimensions() []string {
	out := []string{"metric"}
	for i := 1; i <= ReferralLeaderboardPageSize; i++ {
		out = append(out, fmt.Sprintf("entry_%02d", i))
	}
	return out
}

// SnapshotCap is the pinned OwnerResourcesSnapshot maxItems for each of
// dimensions, counters and references.
const SnapshotCap = 16
