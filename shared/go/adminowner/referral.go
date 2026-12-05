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
		"programmes":            {Kind: "programmes", Capability: "referral.programmes.read", SourceContract: "referral.admin-resources.v1", Dimensions: []string{}, Counters: []string{"campaigns_total", "campaigns_active", "campaigns_scheduled", "campaigns_paused"}, References: []string{}},
		"campaigns":             {Kind: "campaigns", Label: true, Capability: "referral.campaigns.read", SourceContract: "referral.admin-resources.v1", Dimensions: ReferralCampaignDimensions(), Counters: ReferralCampaignCounters(), References: []string{"programme"}},
		"campaign-leaderboards": {Kind: "campaign-leaderboards", Capability: "referral.campaign_leaderboards.read", SourceContract: "referral.admin-resources.v1", Dimensions: ReferralLeaderboardDimensions(), Counters: []string{"entries", "leaderboard_size"}, References: []string{"campaign"}},
	}}
}

// ReferralCampaignDimensions are a campaign's disclosed codes, UTC times and
// content digests (live configuration, else the draft).
func ReferralCampaignDimensions() []string {
	return []string{"audience", "markets", "starts_at", "ends_at", "activated_at", "ended_at", "budget_exhausted_at", "leaderboard_metric", "leaderboard_visibility", "requires_terms_acceptance", "content_sha256", "terms_sha256", "draft_content_sha256"}
}

// ReferralCampaignCounters are a campaign's budget, versions, reward rules
// (null = the programme's standard amount) and performance.
func ReferralCampaignCounters() []string {
	return []string{"budget_minor", "spent_minor", "remaining_minor", "live_config_version", "current_config_version", "terms_version", "leaderboard_size",
		"referrer_bonus_minor", "customer_welcome_credit_minor", "first_booking_credit_minor", "driver_welcome_credit_minor", "driver_commission_bps",
		"driver_activation_jobs", "driver_window_days", "milestone5_credit_minor", "milestone10_bonus_minor",
		"referrals_attributed", "referrals_qualified", "rewards_count", "terms_acceptances"}
}

// ReferralLeaderboardSize is the largest campaign leaderboard.
const ReferralLeaderboardSize = 50

// ReferralLeaderboardDimensions are the ranked entries, "rank_01".."rank_50",
// each "<person id>:<metric>", plus the metric and visibility.
func ReferralLeaderboardDimensions() []string {
	out := []string{"metric", "visibility"}
	for i := 1; i <= ReferralLeaderboardSize; i++ {
		out = append(out, fmt.Sprintf("rank_%02d", i))
	}
	return out
}
