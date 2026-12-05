// Package adminresources exposes Referral's fixed, privacy-minimized owner
// projections. It never returns raw identity fingerprints, referral codes,
// fraud evidence payloads or wallet request bodies.
package adminresources

import (
	"context"
	"fmt"

	"cosmicforge/logistics/shared/go/adminowner"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const Owner = "referral-service"

type SourceReader struct{ *adminowner.SQLSource }

func Source() *SourceReader {
	return &SourceReader{adminowner.NewSQLSource(Owner, map[string]adminowner.SQLSpec{
		"persons":                    {Table: "referral_persons", StateColumn: "status", VersionColumn: "version", BindingColumns: []string{"home_actor_type", "home_actor_id"}, Dimensions: map[string]string{"home_actor_type": "home_actor_type"}, References: map[string]string{"home_actor": "home_actor_id"}},
		"accounts":                   {Table: "referral_actors", ReferenceExpression: "t.actor_type||':'||t.actor_id", StateColumn: "attribution_outcome", VersionColumn: "", UpdatedAtExpression: "t.created_at", BindingColumns: []string{"actor_type", "actor_id", "person_id"}, Dimensions: map[string]string{"actor_type": "actor_type", "is_new_account": "is_new_account", "attribution_outcome": "attribution_outcome"}, References: map[string]string{"person": "person_id"}},
		"referrals":                  {Table: "referrals", StateColumn: "status", VersionColumn: "version", BindingColumns: []string{"referrer_person_id", "referred_person_id"}, Dimensions: map[string]string{"code_source": "code_source"}, References: map[string]string{"referrer_person": "referrer_person_id", "referred_person": "referred_person_id"}},
		"tracks":                     {Table: "referral_tracks", ReferenceExpression: "t.referral_id||':'||t.model", StateColumn: "status", VersionColumn: "", BindingColumns: []string{"referral_id", "model"}, Dimensions: map[string]string{"model": "model", "window_starts_at": "window_starts_at", "window_ends_at": "window_ends_at"}, Counters: map[string]string{"jobs_required": "jobs_required", "jobs_counted": "jobs_counted"}, References: map[string]string{"referral": "referral_id"}},
		"rewards":                    {Table: "reward_ledger", StateColumn: "status", VersionColumn: "version", BindingColumns: []string{"person_id", "referral_id", "beneficiary_actor_type", "beneficiary_actor_id", "reverses_reward_id"}, Dimensions: map[string]string{"reward_type": "reward_type", "balance": "balance", "currency": "currency", "wallet_state": "wallet_state"}, Counters: map[string]string{"amount_minor": "amount_kobo"}, References: map[string]string{"person": "person_id", "referral": "referral_id", "beneficiary_actor": "beneficiary_actor_id", "reverses_reward": "reverses_reward_id", "wallet": "wallet_reference"}},
		"fraud-flags":                {Table: "fraud_flags", StateColumn: "status", VersionColumn: "version", UpdatedAtExpression: "COALESCE(t.resolved_at,t.created_at)", BindingColumns: []string{"person_id", "referral_id"}, Dimensions: map[string]string{"flag_type": "flag_type", "severity": "severity"}, References: map[string]string{"person": "person_id", "referral": "referral_id"}},
		"milestones":                 {Table: "(SELECT x.*,CASE x.milestone WHEN 'qualified_5' THEN 5 ELSE 10 END AS threshold FROM referral_milestones x)", ReferenceExpression: "t.person_id||':'||t.milestone", StateColumn: "milestone", VersionColumn: "", CreatedAtExpression: "t.achieved_at", UpdatedAtExpression: "t.achieved_at", BindingColumns: []string{"person_id", "milestone", "reward_id"}, Dimensions: map[string]string{"reward_type": "milestone"}, Counters: map[string]string{"threshold": "threshold"}, References: map[string]string{"person": "person_id", "reward": "reward_id"}},
		"reconciliation-mismatches":  {Table: "(SELECT m.*,a.person_id,CASE WHEN m.resolved_at IS NULL THEN 'OPEN' ELSE 'RESOLVED' END AS status,(m.posted_credit_kobo-m.posted_reversal_kobo+m.in_flight_credit_kobo-m.in_flight_reversal_kobo) AS referral_amount,(m.wallet_credit_kobo-m.wallet_reversal_kobo) AS wallet_amount,'WALLET_LEDGER_MISMATCH'::text AS reason FROM reconciliation_mismatches m JOIN referral_actors a ON a.actor_type=m.actor_type AND a.actor_id=m.actor_id)", StateColumn: "status", CreatedAtExpression: "t.first_seen_at", UpdatedAtExpression: "t.last_checked_at", BindingColumns: []string{"person_id", "actor_type", "actor_id"}, Dimensions: map[string]string{"reason": "reason"}, Counters: map[string]string{"referral_amount_minor": "referral_amount", "wallet_amount_minor": "wallet_amount"}, References: map[string]string{"person": "person_id"}},
		"admin-actions":              {Table: "referral_admin_actions", StateColumn: "action", CreatedAtExpression: "t.created_at", UpdatedAtExpression: "t.created_at", BindingColumns: []string{"subject_kind", "subject_id"}, Dimensions: map[string]string{"action": "action", "subject_kind": "subject_kind"}, References: map[string]string{"subject": "subject_id", "operator": "performed_by"}},
		"programmes":                 {Table: "referral_programme_overview", StateColumn: "status", VersionColumn: "version", BindingColumns: []string{"id"}, Counters: map[string]string{"campaigns_total": "campaigns_total", "campaigns_active": "campaigns_active", "campaigns_scheduled": "campaigns_scheduled", "campaigns_paused": "campaigns_paused"}},
		"campaigns":                  {Table: "referral_campaign_overview", StateColumn: "status", VersionColumn: "version", LabelColumn: "label", BindingColumns: []string{"id", "programme_id"}, Dimensions: identity(adminowner.ReferralCampaignDimensions()), Counters: campaignCounters, References: map[string]string{"programme": "programme_id"}, TimelineTable: "referral_campaign_events", TimelineParentColumn: "campaign_code", TimelineTypeColumn: "event_type"},
		"campaign-performance":       {Table: "referral_campaign_overview", StateColumn: "status", VersionColumn: "version", BindingColumns: []string{"id", "programme_id"}, Dimensions: map[string]string{"budget_exhausted_at": "budget_exhausted_at"}, Counters: identity(adminowner.ReferralCampaignPerformanceCounters()), References: map[string]string{"campaign": "id"}},
		"campaign-leaderboards":      {Table: leaderboardTable, StateColumn: "status", VersionColumn: "version", BindingColumns: []string{"id"}, Dimensions: map[string]string{"metric": "metric", "visibility": "visibility"}, Counters: map[string]string{"entries": "entries", "leaderboard_size": "leaderboard_size", "pages": "pages"}, References: map[string]string{"campaign": "id"}},
		"campaign-leaderboard-pages": {Table: leaderboardPageTable(), StateColumn: "status", VersionColumn: "version", BindingColumns: []string{"id", "campaign"}, Dimensions: identity(adminowner.ReferralLeaderboardPageDimensions()), Counters: map[string]string{"page": "page", "first_rank": "first_rank", "entries_on_page": "entries_on_page"}, References: map[string]string{"campaign": "campaign"}},
	})}
}

var readPermission = map[string]string{
	"persons": "referral.persons.read", "accounts": "referral.accounts.read", "referrals": "referral.referrals.read", "tracks": "referral.tracks.read", "rewards": "referral.rewards.read", "fraud-flags": "referral.fraud_flags.read", "milestones": "referral.milestones.read", "reconciliation-mismatches": "referral.reconciliation.read", "admin-actions": "referral.admin_actions.read",
	"programmes": "referral.programmes.read", "campaigns": "referral.campaigns.read", "campaign-leaderboards": "referral.campaign_leaderboards.read",
	"campaign-performance": "referral.campaign_performance.read", "campaign-leaderboard-pages": "referral.campaign_leaderboards.read",
}

// campaignCounters maps the disclosed counter names onto overview columns.
var campaignCounters = map[string]string{
	"budget_minor": "budget_minor", "spent_minor": "spent_minor", "remaining_minor": "remaining_minor",
	"live_config_version": "live_config_version", "current_config_version": "current_config_version", "terms_version": "terms_version", "leaderboard_size": "leaderboard_size",
	"referrer_bonus_minor": "referrer_bonus_kobo", "customer_welcome_credit_minor": "customer_welcome_credit_kobo", "first_booking_credit_minor": "first_booking_credit_kobo",
	"driver_welcome_credit_minor": "driver_welcome_credit_kobo", "driver_commission_bps": "driver_commission_bps", "driver_activation_jobs": "driver_activation_jobs",
	"driver_window_days": "driver_window_days", "milestone5_credit_minor": "milestone5_credit_kobo", "milestone10_bonus_minor": "milestone10_bonus_kobo",
}

func identity(names []string) map[string]string {
	out := map[string]string{}
	for _, name := range names {
		out[name] = name
	}
	return out
}

// leaderboardTable is one row per campaign that has run: the header of
// its live leaderboard.
const leaderboardTable = `(SELECT c.code AS id,c.status,c.version,c.created_at,c.updated_at,v.leaderboard_metric AS metric,v.leaderboard_visibility AS visibility,v.leaderboard_size,` +
	`(SELECT count(*) FROM referral_campaign_leaderboard(c.code)) AS entries,` +
	`(v.leaderboard_size+9)/10 AS pages` +
	` FROM referral_campaigns c JOIN referral_campaign_versions v ON v.campaign_code=c.code AND v.config_version=c.live_config_version)`

// leaderboardPageTable is one row per page ("<campaign code>:<page>") of
// every leaderboard that has run: ten ranks each, as
// "<rank>:<person id>:<metric>".
func leaderboardPageTable() string {
	size := adminowner.ReferralLeaderboardPageSize
	columns := ""
	for i := 1; i <= size; i++ {
		columns += fmt.Sprintf(",(SELECT l.rank||':'||l.person_id||':'||l.metric FROM referral_campaign_leaderboard(c.code) l WHERE l.rank=(g.page-1)*%d+%d) AS entry_%02d", size, i, i)
	}
	return fmt.Sprintf(`(SELECT c.code||':'||g.page AS id,c.code AS campaign,g.page,(g.page-1)*%[1]d+1 AS first_rank,c.status,c.version,c.created_at,c.updated_at,v.leaderboard_metric AS metric,`+
		`(SELECT count(*) FROM referral_campaign_leaderboard(c.code) l WHERE l.rank>(g.page-1)*%[1]d AND l.rank<=g.page*%[1]d) AS entries_on_page`, size) + columns +
		` FROM referral_campaigns c JOIN referral_campaign_versions v ON v.campaign_code=c.code AND v.config_version=c.live_config_version` +
		fmt.Sprintf(` CROSS JOIN LATERAL generate_series(1,(v.leaderboard_size+%d)/%d) AS g(page))`, size-1, size)
}

// requireGrant checks a current native grant. Read authorization runs inside
// read-only owner transactions (history/readback), where row locks are not
// permitted; mutations take a share lock so a concurrent revocation cannot
// interleave with the command transaction.
func requireGrant(ctx context.Context, tx pgx.Tx, staff, permission string, lock bool) error {
	var id string
	query := `SELECT id FROM referral_admin_staff_grants WHERE staff_ref=$1 AND permission=$2 AND revoked_at IS NULL AND (expires_at IS NULL OR expires_at>now()) ORDER BY id LIMIT 1`
	if lock {
		query += ` FOR SHARE`
	}
	return tx.QueryRow(ctx, query, staff, permission).Scan(&id)
}

// AuthorizeStaff is the deprecated native read check (adminowner.StaffAuthorizer),
// kept so the interface still compiles. Bridge-originated reads and commands
// are authorized by Centralized Admin; the shared handlers never call it.
func (s *SourceReader) AuthorizeStaff(ctx context.Context, tx pgx.Tx, staff, kind, _ string) error {
	permission := readPermission[kind]
	if permission == "" {
		return pgx.ErrNoRows
	}
	return requireGrant(ctx, tx, staff, permission, false)
}

func Runtime(ctx context.Context, db *pgxpool.Pool) (*adminowner.Handler, error) {
	p := adminowner.ReferralProfile()
	return adminowner.FromEnvironment(ctx, db, Source(), p.Definitions, Owner, p.Prefix, p.Path)
}

var _ adminowner.StaffAuthorizer = (*SourceReader)(nil)
