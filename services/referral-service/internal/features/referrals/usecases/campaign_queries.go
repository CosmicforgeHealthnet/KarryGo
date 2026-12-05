package referralusecases

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/referral-service/internal/database"
	referralmodels "cosmicforge/logistics/services/referral-service/internal/features/referrals/models"
	referralrepositories "cosmicforge/logistics/services/referral-service/internal/features/referrals/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
)

// CampaignView is what the apps show about a running or upcoming campaign.
// Amounts are what this campaign pays; nil means the standard amount.
type CampaignView struct {
	Code                  string                       `json:"code"`
	Status                string                       `json:"status"`
	Name                  string                       `json:"name"`
	Description           string                       `json:"description"`
	Audience              string                       `json:"audience"`
	StartsAt              time.Time                    `json:"starts_at"`
	EndsAt                time.Time                    `json:"ends_at"`
	Headline              string                       `json:"headline"`
	Body                  string                       `json:"body"`
	ImageAssetIDs         []string                     `json:"image_asset_ids"`
	ImageURL              string                       `json:"image_url"`
	ShareMessage          string                       `json:"share_message"`
	Rules                 referralmodels.CampaignRules `json:"rules"`
	LeaderboardPublic     bool                         `json:"leaderboard_public"`
	LeaderboardPrizes     string                       `json:"leaderboard_prizes"`
	RequiresTerms         bool                         `json:"requires_terms_acceptance"`
	TermsVersion          *int                         `json:"terms_version"`
	TermsAccepted         bool                         `json:"terms_accepted"`
	BudgetExhausted       bool                         `json:"budget_exhausted"`
	ConfigurationVersion  int                          `json:"configuration_version"`
	ConfigurationChecksum string                       `json:"configuration_sha256"`
}

// TermsView is a campaign's live terms and whether this person accepted them.
type TermsView struct {
	CampaignCode  string    `json:"campaign_code"`
	TermsVersion  int       `json:"terms_version"`
	Title         string    `json:"title"`
	Body          string    `json:"body"`
	ContentSHA256 string    `json:"content_sha256"`
	PublishedAt   time.Time `json:"published_at"`
	Accepted      bool      `json:"accepted"`
	Required      bool      `json:"required"`
}

// LeaderboardEntry is one ranked referrer. Display is a masked referral code:
// no names leave the service.
type LeaderboardEntry struct {
	Rank     int64  `json:"rank"`
	Display  string `json:"display"`
	Metric   int64  `json:"metric"`
	IsMe     bool   `json:"is_me"`
	PersonID string `json:"person_id,omitempty"`
}

// LeaderboardView is a campaign's ranking.
type LeaderboardView struct {
	CampaignCode string             `json:"campaign_code"`
	Metric       string             `json:"metric"`
	Size         int                `json:"size"`
	Prizes       string             `json:"prizes"`
	Visibility   string             `json:"visibility"`
	Entries      []LeaderboardEntry `json:"entries"`
	AsOf         time.Time          `json:"as_of"`
}

type accountPerson struct {
	actorType, actorID, personID, market string
	model                                string
}

func (s *Service) accountPerson(ctx context.Context, q database.Querier, actorType, actorID string) (accountPerson, error) {
	actor, err := s.store.GetActor(ctx, q, actorType, actorID)
	if errors.Is(err, referralrepositories.ErrNotFound) {
		return accountPerson{}, apperrors.NotFound("Your referral account is being set up. Please try again shortly.", nil)
	}
	if err != nil {
		return accountPerson{}, err
	}
	return accountPerson{actorType: actorType, actorID: actorID, personID: actor.PersonID, market: actor.LocationState, model: referralmodels.ModelForActor(actorType)}, nil
}

// Campaigns lists the running and upcoming campaigns that apply to this
// account's side of the programme and market.
func (s *Service) Campaigns(ctx context.Context, actorType, actorID string) ([]CampaignView, error) {
	pool := s.store.Pool()
	who, err := s.accountPerson(ctx, pool, actorType, actorID)
	if err != nil {
		return nil, err
	}
	heads, configs, err := s.store.VisibleCampaigns(ctx, pool)
	if err != nil {
		return nil, err
	}
	views := []CampaignView{}
	for i, c := range configs {
		if !c.Matches(who.model, who.market) {
			continue
		}
		view, err := s.campaignView(ctx, pool, heads[i], c, who.personID)
		if err != nil {
			return nil, err
		}
		views = append(views, view)
	}
	return views, nil
}

func (s *Service) campaignView(ctx context.Context, q database.Querier, head referralrepositories.Campaign, c referralmodels.CampaignConfig, personID string) (CampaignView, error) {
	view := CampaignView{
		Code: c.Code, Status: head.Status, Name: c.Name, Description: c.Description, Audience: c.Audience,
		StartsAt: c.StartsAt, EndsAt: c.EndsAt, Headline: c.Headline, Body: c.Body, ImageAssetIDs: c.ImageAssetIDs,
		ImageURL: c.ImageURL, ShareMessage: c.ShareMessageTemplate, Rules: c.Rules,
		LeaderboardPublic: c.LeaderboardVisibility == referralmodels.LeaderboardPublic, LeaderboardPrizes: c.LeaderboardPrizes,
		RequiresTerms: c.RequiresTerms, TermsVersion: c.TermsVersion, BudgetExhausted: head.BudgetExhaustedAt != nil,
		ConfigurationVersion: c.Version, ConfigurationChecksum: c.ContentDigest(),
	}
	if c.TermsVersion != nil {
		accepted, err := s.store.PersonAcceptedTerms(ctx, q, c.Code, *c.TermsVersion, personID)
		if err != nil {
			return view, err
		}
		view.TermsAccepted = accepted
	}
	return view, nil
}

// liveCampaign is a visible (ACTIVE or SCHEDULED) campaign that applies to
// the account.
func (s *Service) liveCampaign(ctx context.Context, q database.Querier, code string, who accountPerson) (referralrepositories.Campaign, referralmodels.CampaignConfig, error) {
	head, err := s.store.GetCampaign(ctx, q, code, false)
	if errors.Is(err, referralrepositories.ErrNotFound) || err == nil && (head.LiveConfigVersion == nil || (head.Status != referralmodels.CampaignActive && head.Status != referralmodels.CampaignScheduled)) {
		return head, referralmodels.CampaignConfig{}, apperrors.NotFound("No such campaign.", nil)
	}
	if err != nil {
		return head, referralmodels.CampaignConfig{}, err
	}
	config, err := s.store.GetCampaignConfig(ctx, q, code, *head.LiveConfigVersion)
	if err != nil {
		return head, config, err
	}
	if !config.Matches(who.model, who.market) {
		return head, config, apperrors.NotFound("No such campaign.", nil)
	}
	return head, config, nil
}

// CampaignTerms returns a campaign's live terms for the account.
func (s *Service) CampaignTerms(ctx context.Context, actorType, actorID, code string) (TermsView, error) {
	pool := s.store.Pool()
	who, err := s.accountPerson(ctx, pool, actorType, actorID)
	if err != nil {
		return TermsView{}, err
	}
	_, config, err := s.liveCampaign(ctx, pool, code, who)
	if err != nil {
		return TermsView{}, err
	}
	if config.TermsVersion == nil {
		return TermsView{}, apperrors.NotFound("This campaign has no terms.", nil)
	}
	terms, err := s.store.GetCampaignTerms(ctx, pool, code, *config.TermsVersion)
	if err != nil {
		return TermsView{}, err
	}
	accepted, err := s.store.PersonAcceptedTerms(ctx, pool, code, terms.Version, who.personID)
	if err != nil {
		return TermsView{}, err
	}
	return TermsView{CampaignCode: code, TermsVersion: terms.Version, Title: terms.Title, Body: terms.Body, ContentSHA256: terms.ContentSHA256, PublishedAt: terms.CreatedAt, Accepted: accepted, Required: config.RequiresTerms}, nil
}

// AcceptCampaignTerms records the account's acceptance of the exact live
// terms version it was shown. A stale version is refused so nobody accepts
// terms they did not read.
func (s *Service) AcceptCampaignTerms(ctx context.Context, actorType, actorID, code string, termsVersion int) (TermsView, error) {
	pool := s.store.Pool()
	err := database.WithinTx(ctx, pool, func(tx pgx.Tx) error {
		who, err := s.accountPerson(ctx, tx, actorType, actorID)
		if err != nil {
			return err
		}
		_, config, err := s.liveCampaign(ctx, tx, code, who)
		if err != nil {
			return err
		}
		if config.TermsVersion == nil || *config.TermsVersion != termsVersion {
			return apperrors.Conflict("These terms have been updated. Please read the latest version.", nil)
		}
		return s.store.RecordTermsAcceptance(ctx, tx, code, termsVersion, actorType, actorID, who.personID)
	})
	if err != nil {
		return TermsView{}, err
	}
	return s.CampaignTerms(ctx, actorType, actorID, code)
}

// CampaignLeaderboard is the app view: only for PUBLIC leaderboards, with
// masked codes.
func (s *Service) CampaignLeaderboard(ctx context.Context, actorType, actorID, code string) (LeaderboardView, error) {
	pool := s.store.Pool()
	who, err := s.accountPerson(ctx, pool, actorType, actorID)
	if err != nil {
		return LeaderboardView{}, err
	}
	_, config, err := s.liveCampaign(ctx, pool, code, who)
	if err != nil {
		return LeaderboardView{}, err
	}
	if config.LeaderboardVisibility != referralmodels.LeaderboardPublic {
		return LeaderboardView{}, apperrors.NotFound("This leaderboard is not public.", nil)
	}
	return s.leaderboard(ctx, pool, config, who.personID, false)
}

// AdminCampaignLeaderboard is the operator view: any visibility, person ids
// included, for ENDED campaigns too.
func (s *Service) AdminCampaignLeaderboard(ctx context.Context, code string) (LeaderboardView, error) {
	pool := s.store.Pool()
	head, err := s.store.GetCampaign(ctx, pool, code, false)
	if errors.Is(err, referralrepositories.ErrNotFound) || err == nil && head.LiveConfigVersion == nil {
		return LeaderboardView{}, apperrors.NotFound("This campaign has not run.", nil)
	}
	if err != nil {
		return LeaderboardView{}, err
	}
	config, err := s.store.GetCampaignConfig(ctx, pool, code, *head.LiveConfigVersion)
	if err != nil {
		return LeaderboardView{}, err
	}
	return s.leaderboard(ctx, pool, config, "", true)
}

func (s *Service) leaderboard(ctx context.Context, q database.Querier, config referralmodels.CampaignConfig, me string, admin bool) (LeaderboardView, error) {
	rows, err := s.store.Leaderboard(ctx, q, config.Code)
	if err != nil {
		return LeaderboardView{}, err
	}
	persons := make([]string, 0, len(rows))
	for _, r := range rows {
		persons = append(persons, r.PersonID)
	}
	codes, err := s.store.CodesForPersons(ctx, q, persons)
	if err != nil {
		return LeaderboardView{}, err
	}
	view := LeaderboardView{CampaignCode: config.Code, Metric: config.LeaderboardMetric, Size: config.LeaderboardSize, Prizes: config.LeaderboardPrizes, Visibility: config.LeaderboardVisibility, Entries: []LeaderboardEntry{}, AsOf: s.now()}
	for _, r := range rows {
		entry := LeaderboardEntry{Rank: r.Rank, Display: referralmodels.MaskCode(codes[r.PersonID]), Metric: r.Metric, IsMe: me != "" && r.PersonID == me}
		if admin {
			entry.PersonID = r.PersonID
		}
		view.Entries = append(view.Entries, entry)
	}
	return view, nil
}
