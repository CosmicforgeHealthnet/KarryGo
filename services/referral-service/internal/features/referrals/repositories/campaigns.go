package referralrepositories

import (
	"context"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/referral-service/internal/database"
	referralmodels "cosmicforge/logistics/services/referral-service/internal/features/referrals/models"
)

// Campaign is a campaign's mutable head row.
type Campaign struct {
	Code                 string
	ProgrammeID          string
	Status               string
	Version              int64
	CurrentConfigVersion int
	LiveConfigVersion    *int
	BudgetKobo           int64
	BudgetExhaustedAt    *time.Time
	ActivatedAt          *time.Time
	EndedAt              *time.Time
	CreatedAt            time.Time
	UpdatedAt            time.Time
}

// CampaignTerms is one immutable terms version.
type CampaignTerms struct {
	CampaignCode  string
	Version       int
	Title         string
	Body          string
	ContentSHA256 string
	CreatedAt     time.Time
}

// LeaderboardRow is one ranked entry.
type LeaderboardRow struct {
	Rank      int64
	PersonID  string
	Metric    int64
	ReachedAt time.Time
}

const campaignColumns = `code, programme_id, status, version, current_config_version, live_config_version, budget_kobo,
	budget_exhausted_at, activated_at, ended_at, created_at, updated_at`

func scanCampaign(row pgx.Row) (Campaign, error) {
	var c Campaign
	err := row.Scan(&c.Code, &c.ProgrammeID, &c.Status, &c.Version, &c.CurrentConfigVersion, &c.LiveConfigVersion, &c.BudgetKobo,
		&c.BudgetExhaustedAt, &c.ActivatedAt, &c.EndedAt, &c.CreatedAt, &c.UpdatedAt)
	return c, notFound(err)
}

// ProgrammeExists reports whether the programme subject exists.
func (s *Store) ProgrammeExists(ctx context.Context, q database.Querier, id string) (bool, error) {
	var ok bool
	err := q.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM referral_programmes WHERE id = $1)`, id).Scan(&ok)
	return ok, err
}

// GetCampaign reads a campaign head, optionally locking it.
func (s *Store) GetCampaign(ctx context.Context, q database.Querier, code string, lock bool) (Campaign, error) {
	query := `SELECT ` + campaignColumns + ` FROM referral_campaigns WHERE code = $1`
	if lock {
		query += ` FOR UPDATE`
	}
	return scanCampaign(q.QueryRow(ctx, query, code))
}

// InsertCampaign creates a campaign head at version 1.
func (s *Store) InsertCampaign(ctx context.Context, q database.Querier, c Campaign, createdBy string) error {
	_, err := q.Exec(ctx, `INSERT INTO referral_campaigns (code, programme_id, status, version, current_config_version, budget_kobo, created_by)
		VALUES ($1, $2, $3, 1, $4, $5, $6)`, c.Code, c.ProgrammeID, c.Status, c.CurrentConfigVersion, c.BudgetKobo, createdBy)
	if err != nil {
		return fmt.Errorf("insert campaign: %w", err)
	}
	return nil
}

// UpdateCampaign writes a campaign head's mutable fields and bumps its
// version, fenced on the version the caller read.
func (s *Store) UpdateCampaign(ctx context.Context, q database.Querier, c Campaign, expectedVersion int64) error {
	tag, err := q.Exec(ctx, `UPDATE referral_campaigns SET status = $3, version = version + 1, current_config_version = $4,
		live_config_version = $5, budget_kobo = $6, budget_exhausted_at = $7, activated_at = $8, ended_at = $9, updated_at = now()
		WHERE code = $1 AND version = $2`,
		c.Code, expectedVersion, c.Status, c.CurrentConfigVersion, c.LiveConfigVersion, c.BudgetKobo, c.BudgetExhaustedAt, c.ActivatedAt, c.EndedAt)
	if err != nil {
		return fmt.Errorf("update campaign: %w", err)
	}
	if tag.RowsAffected() != 1 {
		return ErrNotFound
	}
	return nil
}

const configColumns = `campaign_code, config_version, name, description, audience, markets, starts_at, ends_at,
	referrer_bonus_kobo, customer_welcome_credit_kobo, first_booking_credit_kobo, driver_welcome_credit_kobo,
	driver_commission_bps, driver_activation_jobs, driver_window_days, milestone5_credit_kobo, milestone10_bonus_kobo,
	headline, body, image_asset_ids, image_url, share_message_template, leaderboard_metric, leaderboard_size,
	leaderboard_prizes, leaderboard_visibility, requires_terms_acceptance, terms_version`

func scanConfig(row pgx.Row) (referralmodels.CampaignConfig, error) {
	var c referralmodels.CampaignConfig
	var bps, jobs, days *int64
	err := row.Scan(&c.Code, &c.Version, &c.Name, &c.Description, &c.Audience, &c.Markets, &c.StartsAt, &c.EndsAt,
		&c.Rules.ReferrerBonusKobo, &c.Rules.CustomerWelcomeCreditKobo, &c.Rules.FirstBookingCreditKobo, &c.Rules.DriverWelcomeCreditKobo,
		&bps, &jobs, &days, &c.Rules.Milestone5CreditKobo, &c.Rules.Milestone10BonusKobo,
		&c.Headline, &c.Body, &c.ImageAssetIDs, &c.ImageURL, &c.ShareMessageTemplate, &c.LeaderboardMetric, &c.LeaderboardSize,
		&c.LeaderboardPrizes, &c.LeaderboardVisibility, &c.RequiresTerms, &c.TermsVersion)
	c.Rules.DriverCommissionBPS, c.Rules.DriverActivationJobs, c.Rules.DriverWindowDays = bps, jobs, days
	c.StartsAt, c.EndsAt = c.StartsAt.UTC(), c.EndsAt.UTC()
	return c, notFound(err)
}

// GetCampaignConfig reads one configuration version.
func (s *Store) GetCampaignConfig(ctx context.Context, q database.Querier, code string, version int) (referralmodels.CampaignConfig, error) {
	return scanConfig(q.QueryRow(ctx, `SELECT `+configColumns+` FROM referral_campaign_versions WHERE campaign_code = $1 AND config_version = $2`, code, version))
}

// InsertCampaignConfig appends a configuration version.
func (s *Store) InsertCampaignConfig(ctx context.Context, q database.Querier, c referralmodels.CampaignConfig, createdBy string) error {
	r := c.Rules
	_, err := q.Exec(ctx, `INSERT INTO referral_campaign_versions (`+configColumns+`, content_sha256, created_by)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,$25,$26,$27,$28,$29,$30)`,
		c.Code, c.Version, c.Name, c.Description, c.Audience, c.Markets, c.StartsAt, c.EndsAt,
		r.ReferrerBonusKobo, r.CustomerWelcomeCreditKobo, r.FirstBookingCreditKobo, r.DriverWelcomeCreditKobo,
		r.DriverCommissionBPS, r.DriverActivationJobs, r.DriverWindowDays, r.Milestone5CreditKobo, r.Milestone10BonusKobo,
		c.Headline, c.Body, c.ImageAssetIDs, c.ImageURL, c.ShareMessageTemplate, c.LeaderboardMetric, c.LeaderboardSize,
		c.LeaderboardPrizes, c.LeaderboardVisibility, c.RequiresTerms, c.TermsVersion, c.ContentDigest(), createdBy)
	if err != nil {
		return fmt.Errorf("insert campaign version: %w", err)
	}
	return nil
}

// LatestTermsVersion is the newest terms version of a campaign (0 if none).
func (s *Store) LatestTermsVersion(ctx context.Context, q database.Querier, code string) (int, error) {
	var v int
	err := q.QueryRow(ctx, `SELECT COALESCE(max(terms_version), 0) FROM referral_campaign_terms WHERE campaign_code = $1`, code).Scan(&v)
	return v, err
}

// InsertCampaignTerms appends a terms version.
func (s *Store) InsertCampaignTerms(ctx context.Context, q database.Querier, t CampaignTerms, createdBy string) error {
	_, err := q.Exec(ctx, `INSERT INTO referral_campaign_terms (campaign_code, terms_version, title, body, content_sha256, created_by)
		VALUES ($1, $2, $3, $4, $5, $6)`, t.CampaignCode, t.Version, t.Title, t.Body, t.ContentSHA256, createdBy)
	if err != nil {
		return fmt.Errorf("insert campaign terms: %w", err)
	}
	return nil
}

// GetCampaignTerms reads one terms version.
func (s *Store) GetCampaignTerms(ctx context.Context, q database.Querier, code string, version int) (CampaignTerms, error) {
	var t CampaignTerms
	err := q.QueryRow(ctx, `SELECT campaign_code, terms_version, title, body, content_sha256, created_at
		FROM referral_campaign_terms WHERE campaign_code = $1 AND terms_version = $2`, code, version).
		Scan(&t.CampaignCode, &t.Version, &t.Title, &t.Body, &t.ContentSHA256, &t.CreatedAt)
	return t, notFound(err)
}

// RecordCampaignEvent appends a lifecycle event.
func (s *Store) RecordCampaignEvent(ctx context.Context, q database.Querier, code, eventType string, campaignVersion int64, configVersion int, performedBy, reason string) error {
	_, err := q.Exec(ctx, `INSERT INTO referral_campaign_events (campaign_code, event_type, campaign_version, config_version, performed_by, reason)
		VALUES ($1, $2, $3, $4, $5, $6)`, code, eventType, campaignVersion, configVersion, performedBy, reason)
	if err != nil {
		return fmt.Errorf("record campaign event: %w", err)
	}
	return nil
}

// OpenCampaignPeriod starts a running period with a configuration.
func (s *Store) OpenCampaignPeriod(ctx context.Context, q database.Querier, code string, configVersion int, at time.Time) error {
	_, err := q.Exec(ctx, `INSERT INTO referral_campaign_periods (campaign_code, config_version, started_at) VALUES ($1, $2, $3)`, code, configVersion, at)
	if err != nil {
		return fmt.Errorf("open campaign period: %w", err)
	}
	return nil
}

// CloseCampaignPeriod ends the open running period, if any.
func (s *Store) CloseCampaignPeriod(ctx context.Context, q database.Querier, code string, at time.Time) error {
	_, err := q.Exec(ctx, `UPDATE referral_campaign_periods SET ended_at = GREATEST($2, started_at) WHERE campaign_code = $1 AND ended_at IS NULL`, code, at)
	if err != nil {
		return fmt.Errorf("close campaign period: %w", err)
	}
	return nil
}

// CampaignCandidates lists the configurations that were in force at a
// moment, newest period first: periods containing the moment whose
// configuration had not reached its end time.
func (s *Store) CampaignCandidates(ctx context.Context, q database.Querier, at time.Time) ([]referralmodels.CampaignConfig, error) {
	rows, err := q.Query(ctx, `SELECT `+prefixed("v.", configColumns)+`
		FROM referral_campaign_periods p
		JOIN referral_campaign_versions v ON v.campaign_code = p.campaign_code AND v.config_version = p.config_version
		WHERE p.started_at <= $1 AND (p.ended_at IS NULL OR p.ended_at > $1) AND v.ends_at > $1
		ORDER BY p.started_at DESC, p.campaign_code`, at)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []referralmodels.CampaignConfig
	for rows.Next() {
		c, err := scanConfig(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

func prefixed(prefix, columns string) string {
	out := ""
	field := ""
	flush := func() {
		if field != "" {
			if out != "" {
				out += ", "
			}
			out += prefix + field
			field = ""
		}
	}
	for _, r := range columns {
		switch r {
		case ',':
			flush()
		case ' ', '\n', '\t':
		default:
			field += string(r)
		}
	}
	flush()
	return out
}

// CampaignSpent is a campaign's net committed reward spend: every
// campaign-priced reward not rejected, less its take-backs.
func (s *Store) CampaignSpent(ctx context.Context, q database.Querier, code string) (int64, error) {
	var spent int64
	err := q.QueryRow(ctx, `SELECT COALESCE(sum(amount_kobo), 0) FROM reward_ledger WHERE campaign_code = $1 AND status <> 'rejected'`, code).Scan(&spent)
	return spent, err
}

// MarkCampaignBudgetExhausted records the first time a reward did not fit
// the remaining budget. It does not change the administrative version.
func (s *Store) MarkCampaignBudgetExhausted(ctx context.Context, q database.Querier, code string, at time.Time) error {
	_, err := q.Exec(ctx, `UPDATE referral_campaigns SET budget_exhausted_at = $2, updated_at = now() WHERE code = $1 AND budget_exhausted_at IS NULL`, code, at)
	return err
}

// PersonAcceptedTerms reports whether any of a person's accounts accepted a
// terms version.
func (s *Store) PersonAcceptedTerms(ctx context.Context, q database.Querier, code string, termsVersion int, personID string) (bool, error) {
	var ok bool
	err := q.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM referral_campaign_terms_acceptances
		WHERE campaign_code = $1 AND terms_version = $2 AND person_id = $3)`, code, termsVersion, personID).Scan(&ok)
	return ok, err
}

// RecordTermsAcceptance records an account's acceptance, once.
func (s *Store) RecordTermsAcceptance(ctx context.Context, q database.Querier, code string, termsVersion int, actorType, actorID, personID string) error {
	_, err := q.Exec(ctx, `INSERT INTO referral_campaign_terms_acceptances (campaign_code, terms_version, actor_type, actor_id, person_id)
		VALUES ($1, $2, $3, $4, $5) ON CONFLICT DO NOTHING`, code, termsVersion, actorType, actorID, personID)
	return err
}

// CampaignsDue lists campaigns whose scheduled start or end has passed.
func (s *Store) CampaignsDue(ctx context.Context, q database.Querier, now time.Time, limit int) ([]string, error) {
	rows, err := q.Query(ctx, `SELECT c.code FROM referral_campaigns c
		JOIN referral_campaign_versions v ON v.campaign_code = c.code AND v.config_version = c.live_config_version
		WHERE (c.status = 'SCHEDULED' AND v.starts_at <= $1) OR (c.status IN ('SCHEDULED', 'ACTIVE', 'PAUSED') AND v.ends_at <= $1)
		ORDER BY c.code LIMIT $2`, now, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var code string
		if err := rows.Scan(&code); err != nil {
			return nil, err
		}
		out = append(out, code)
	}
	return out, rows.Err()
}

// VisibleCampaigns lists ACTIVE and SCHEDULED campaigns with their live
// configuration, for the apps.
func (s *Store) VisibleCampaigns(ctx context.Context, q database.Querier) ([]Campaign, []referralmodels.CampaignConfig, error) {
	rows, err := q.Query(ctx, `SELECT `+prefixed("c.", campaignColumns)+`, `+prefixed("v.", configColumns)+`
		FROM referral_campaigns c
		JOIN referral_campaign_versions v ON v.campaign_code = c.code AND v.config_version = c.live_config_version
		WHERE c.status IN ('ACTIVE', 'SCHEDULED') ORDER BY v.starts_at, c.code LIMIT 100`)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	var heads []Campaign
	var configs []referralmodels.CampaignConfig
	for rows.Next() {
		var c Campaign
		var v referralmodels.CampaignConfig
		var bps, jobs, days *int64
		if err := rows.Scan(&c.Code, &c.ProgrammeID, &c.Status, &c.Version, &c.CurrentConfigVersion, &c.LiveConfigVersion, &c.BudgetKobo,
			&c.BudgetExhaustedAt, &c.ActivatedAt, &c.EndedAt, &c.CreatedAt, &c.UpdatedAt,
			&v.Code, &v.Version, &v.Name, &v.Description, &v.Audience, &v.Markets, &v.StartsAt, &v.EndsAt,
			&v.Rules.ReferrerBonusKobo, &v.Rules.CustomerWelcomeCreditKobo, &v.Rules.FirstBookingCreditKobo, &v.Rules.DriverWelcomeCreditKobo,
			&bps, &jobs, &days, &v.Rules.Milestone5CreditKobo, &v.Rules.Milestone10BonusKobo,
			&v.Headline, &v.Body, &v.ImageAssetIDs, &v.ImageURL, &v.ShareMessageTemplate, &v.LeaderboardMetric, &v.LeaderboardSize,
			&v.LeaderboardPrizes, &v.LeaderboardVisibility, &v.RequiresTerms, &v.TermsVersion); err != nil {
			return nil, nil, err
		}
		v.Rules.DriverCommissionBPS, v.Rules.DriverActivationJobs, v.Rules.DriverWindowDays = bps, jobs, days
		v.StartsAt, v.EndsAt = v.StartsAt.UTC(), v.EndsAt.UTC()
		heads = append(heads, c)
		configs = append(configs, v)
	}
	return heads, configs, rows.Err()
}

// Leaderboard runs the shared leaderboard definition.
func (s *Store) Leaderboard(ctx context.Context, q database.Querier, code string) ([]LeaderboardRow, error) {
	rows, err := q.Query(ctx, `SELECT rank, person_id, metric, reached_at FROM referral_campaign_leaderboard($1)`, code)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []LeaderboardRow
	for rows.Next() {
		var r LeaderboardRow
		if err := rows.Scan(&r.Rank, &r.PersonID, &r.Metric, &r.ReachedAt); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// CodesForPersons maps persons to their referral codes.
func (s *Store) CodesForPersons(ctx context.Context, q database.Querier, persons []string) (map[string]string, error) {
	rows, err := q.Query(ctx, `SELECT person_id, code FROM referral_codes WHERE person_id = ANY ($1)`, persons)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]string{}
	for rows.Next() {
		var person, code string
		if err := rows.Scan(&person, &code); err != nil {
			return nil, err
		}
		out[person] = code
	}
	return out, rows.Err()
}
