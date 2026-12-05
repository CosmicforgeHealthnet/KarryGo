package referralusecases

import (
	"context"
	"errors"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/referral-service/internal/database"
	referralmodels "cosmicforge/logistics/services/referral-service/internal/features/referrals/models"
	referralrepositories "cosmicforge/logistics/services/referral-service/internal/features/referrals/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
)

// SystemScheduler is the performer recorded for scheduler transitions.
const SystemScheduler = "system:campaign-scheduler"

// CampaignCommand is one campaign administrative command, already
// authorized and validated against the owner dictionary by the caller.
type CampaignCommand struct {
	Action          string
	ProgrammeID     string
	CampaignCode    string
	ExpectedVersion int64
	PerformedBy     string
	Reason          string
	Params          map[string]string
}

// ApplyCampaignCommandInTx runs one campaign lifecycle transition inside the
// caller's transaction (the shared immutable command ledger's). It returns
// the campaign's prior administrative version and the prior and resulting
// statuses. Nothing here moves money.
func (s *Service) ApplyCampaignCommandInTx(ctx context.Context, tx pgx.Tx, cmd CampaignCommand) (int64, string, string, error) {
	if !referralmodels.IsCampaignAction(cmd.Action) {
		return 0, "", "", apperrors.BadRequest("Unsupported campaign action.", nil)
	}
	if !referralmodels.ValidCampaignCode(cmd.CampaignCode) {
		return 0, "", "", apperrors.BadRequest("Campaign codes are 3-40 upper-case letters, digits, '_' or '-'.", nil)
	}
	if strings.TrimSpace(cmd.PerformedBy) == "" || strings.TrimSpace(cmd.Reason) == "" {
		return 0, "", "", apperrors.BadRequest("performed_by and reason are required.", nil)
	}
	ok, err := s.store.ProgrammeExists(ctx, tx, cmd.ProgrammeID)
	if err != nil {
		return 0, "", "", err
	}
	if !ok {
		return 0, "", "", apperrors.NotFound("No such referral programme.", nil)
	}
	now := s.now().Truncate(time.Second)
	if cmd.Action == referralmodels.ActionCreateCampaignDraft {
		return s.createCampaign(ctx, tx, cmd, now)
	}

	campaign, err := s.store.GetCampaign(ctx, tx, cmd.CampaignCode, true)
	if errors.Is(err, referralrepositories.ErrNotFound) {
		return 0, "", "", apperrors.NotFound("No such campaign.", nil)
	}
	if err != nil {
		return 0, "", "", err
	}
	if campaign.ProgrammeID != cmd.ProgrammeID {
		return 0, "", "", apperrors.NotFound("No such campaign.", nil)
	}
	prior := campaign.Status
	if campaign.Version != cmd.ExpectedVersion {
		return campaign.Version, prior, prior, apperrors.Conflict("The campaign changed; read it again before deciding.", nil)
	}
	next, err := referralmodels.CampaignTransition(campaign.Status, cmd.Action)
	if err != nil {
		return campaign.Version, prior, prior, apperrors.Conflict("That action is not allowed while the campaign is "+campaign.Status+".", nil)
	}
	reject := func(message string) (int64, string, string, error) {
		return campaign.Version, prior, prior, apperrors.BadRequest(message, nil)
	}
	current, err := s.store.GetCampaignConfig(ctx, tx, campaign.Code, campaign.CurrentConfigVersion)
	if err != nil {
		return 0, "", "", err
	}

	switch cmd.Action {
	case referralmodels.ActionUpdateCampaignDraft:
		if len(cmd.Params) == 0 {
			return reject("Give at least one change.")
		}
		updated, err := referralmodels.ApplyConfigParams(current, cmd.Params)
		if err != nil {
			return reject(err.Error())
		}
		updated.Version = current.Version + 1
		if err := updated.Validate(); err != nil {
			return reject(err.Error())
		}
		if err := s.store.InsertCampaignConfig(ctx, tx, updated, cmd.PerformedBy); err != nil {
			return 0, "", "", err
		}
		campaign.CurrentConfigVersion = updated.Version
		if campaign.Status == referralmodels.CampaignScheduled {
			// The scheduled configuration is no longer what was approved.
			campaign.LiveConfigVersion = nil
		}

	case referralmodels.ActionSetCampaignTerms:
		body := cmd.Params["body"]
		if referralmodels.TermsDigest(body) != cmd.Params["content_sha256"] {
			return reject("content_sha256 does not match the terms body.")
		}
		if len(body) > referralmodels.MaxTermsBody || strings.TrimSpace(cmd.Params["title"]) == "" {
			return reject("Terms need a title and a body of at most 6000 characters.")
		}
		latest, err := s.store.LatestTermsVersion(ctx, tx, campaign.Code)
		if err != nil {
			return 0, "", "", err
		}
		terms := referralrepositories.CampaignTerms{CampaignCode: campaign.Code, Version: latest + 1, Title: cmd.Params["title"], Body: body, ContentSHA256: cmd.Params["content_sha256"]}
		if err := s.store.InsertCampaignTerms(ctx, tx, terms, cmd.PerformedBy); err != nil {
			return 0, "", "", err
		}
		updated := current
		updated.Version = current.Version + 1
		updated.TermsVersion = &terms.Version
		if v := cmd.Params["requires_acceptance"]; v != "" {
			updated.RequiresTerms = v == "true"
		}
		if err := s.store.InsertCampaignConfig(ctx, tx, updated, cmd.PerformedBy); err != nil {
			return 0, "", "", err
		}
		campaign.CurrentConfigVersion = updated.Version
		if campaign.Status == referralmodels.CampaignScheduled {
			campaign.LiveConfigVersion = nil
		}

	case referralmodels.ActionScheduleCampaign:
		if !current.StartsAt.After(now) {
			return reject("The start time has passed; activate the campaign instead, or move its start.")
		}
		if err := readyToRun(current); err != nil {
			return reject(err.Error())
		}
		v := current.Version
		campaign.LiveConfigVersion = &v

	case referralmodels.ActionActivateCampaign:
		if !current.EndsAt.After(now) {
			return reject("The end time has passed; move it before activating.")
		}
		if err := readyToRun(current); err != nil {
			return reject(err.Error())
		}
		if err := s.store.CloseCampaignPeriod(ctx, tx, campaign.Code, now); err != nil {
			return 0, "", "", err
		}
		v := current.Version
		campaign.LiveConfigVersion = &v
		if err := s.store.OpenCampaignPeriod(ctx, tx, campaign.Code, v, now); err != nil {
			return 0, "", "", err
		}
		if campaign.ActivatedAt == nil {
			campaign.ActivatedAt = &now
		}

	case referralmodels.ActionPauseCampaign:
		if err := s.store.CloseCampaignPeriod(ctx, tx, campaign.Code, now); err != nil {
			return 0, "", "", err
		}

	case referralmodels.ActionResumeCampaign:
		live, err := s.store.GetCampaignConfig(ctx, tx, campaign.Code, *campaign.LiveConfigVersion)
		if err != nil {
			return 0, "", "", err
		}
		if !live.EndsAt.After(now) {
			return reject("The campaign's end time has passed.")
		}
		// Resuming keeps the approved configuration; edits made while paused
		// go live only through ACTIVATE_CAMPAIGN, which needs an approval.
		if err := s.store.OpenCampaignPeriod(ctx, tx, campaign.Code, live.Version, now); err != nil {
			return 0, "", "", err
		}

	case referralmodels.ActionEndCampaign:
		if err := s.store.CloseCampaignPeriod(ctx, tx, campaign.Code, now); err != nil {
			return 0, "", "", err
		}
		campaign.EndedAt = &now

	case referralmodels.ActionCancelCampaign:
		// Only DRAFT or SCHEDULED campaigns can be cancelled: they never ran.
		campaign.LiveConfigVersion = nil

	case referralmodels.ActionIncreaseCampaignBudget:
		amount, err := strconv.ParseInt(cmd.Params["amount_kobo"], 10, 64)
		if err != nil || amount <= 0 || campaign.BudgetKobo+amount > referralmodels.MaxCampaignBudgetKobo {
			return reject("amount_kobo must be a positive amount within the budget limit.")
		}
		campaign.BudgetKobo += amount
		campaign.BudgetExhaustedAt = nil
	}

	campaign.Status = next
	if err := s.store.UpdateCampaign(ctx, tx, campaign, cmd.ExpectedVersion); err != nil {
		return 0, "", "", err
	}
	if err := s.store.RecordCampaignEvent(ctx, tx, campaign.Code, cmd.Action, cmd.ExpectedVersion+1, campaign.CurrentConfigVersion, cmd.PerformedBy, cmd.Reason); err != nil {
		return 0, "", "", err
	}
	return cmd.ExpectedVersion, prior, next, nil
}

// readyToRun checks what a configuration needs before it can go live.
func readyToRun(c referralmodels.CampaignConfig) error {
	if err := c.Validate(); err != nil {
		return err
	}
	if c.RequiresTerms && c.TermsVersion == nil {
		return errors.New("This campaign requires terms acceptance but has no terms yet.")
	}
	return nil
}

func (s *Service) createCampaign(ctx context.Context, tx pgx.Tx, cmd CampaignCommand, now time.Time) (int64, string, string, error) {
	if cmd.ExpectedVersion != 0 {
		return 0, "", "", apperrors.Conflict("A new campaign is created at version 0.", nil)
	}
	if _, err := s.store.GetCampaign(ctx, tx, cmd.CampaignCode, true); err == nil {
		return 0, "", "", apperrors.Conflict("A campaign with that code already exists.", nil)
	} else if !errors.Is(err, referralrepositories.ErrNotFound) {
		return 0, "", "", err
	}
	budget, err := strconv.ParseInt(cmd.Params["budget_kobo"], 10, 64)
	if err != nil || budget < 0 || budget > referralmodels.MaxCampaignBudgetKobo {
		return 0, "", "", apperrors.BadRequest("budget_kobo must be a whole number of kobo within the limit.", nil)
	}
	config, err := referralmodels.ApplyConfigParams(referralmodels.NewCampaignConfig(cmd.CampaignCode), cmd.Params)
	if err != nil {
		return 0, "", "", apperrors.BadRequest(err.Error(), nil)
	}
	config.Version = 1
	if err := config.Validate(); err != nil {
		return 0, "", "", apperrors.BadRequest(err.Error(), nil)
	}
	campaign := referralrepositories.Campaign{Code: cmd.CampaignCode, ProgrammeID: cmd.ProgrammeID, Status: referralmodels.CampaignDraft, CurrentConfigVersion: 1, BudgetKobo: budget}
	if err := s.store.InsertCampaign(ctx, tx, campaign, cmd.PerformedBy); err != nil {
		return 0, "", "", err
	}
	if err := s.store.InsertCampaignConfig(ctx, tx, config, cmd.PerformedBy); err != nil {
		return 0, "", "", err
	}
	if err := s.store.RecordCampaignEvent(ctx, tx, campaign.Code, cmd.Action, 1, 1, cmd.PerformedBy, cmd.Reason); err != nil {
		return 0, "", "", err
	}
	return 0, "NONE", referralmodels.CampaignDraft, nil
}

// CampaignAdminState is a campaign's current administrative version and
// status, for command history.
func (s *Service) CampaignAdminState(ctx context.Context, q database.Querier, code string) (int64, string, error) {
	c, err := s.store.GetCampaign(ctx, q, code, false)
	if err != nil {
		return 0, "", err
	}
	return c.Version, c.Status, nil
}

// RunCampaignSchedule starts scheduled campaigns whose start has come and
// ends campaigns whose end has come. The period closes at the campaign's own
// end time, not when the worker noticed, so a late pass never stretches a
// campaign. Every transition bumps the administrative version.
func (s *Service) RunCampaignSchedule(ctx context.Context, batch int) (started, ended int, err error) {
	if batch <= 0 {
		batch = 100
	}
	now := s.now().Truncate(time.Second)
	codes, err := s.store.CampaignsDue(ctx, s.store.Pool(), now, batch)
	if err != nil {
		return 0, 0, err
	}
	for _, code := range codes {
		err := database.WithinTx(ctx, s.store.Pool(), func(tx pgx.Tx) error {
			// Same subject lock the command ledger takes, so an operator
			// command and the scheduler never interleave on one campaign.
			if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1,0))`, "referral-service|programmes|"+mustProgramme(ctx, tx, code)); err != nil {
				return err
			}
			campaign, err := s.store.GetCampaign(ctx, tx, code, true)
			if err != nil || campaign.LiveConfigVersion == nil {
				return err
			}
			live, err := s.store.GetCampaignConfig(ctx, tx, code, *campaign.LiveConfigVersion)
			if err != nil {
				return err
			}
			expected := campaign.Version
			event := ""
			switch {
			case campaign.Status != referralmodels.CampaignEnded && campaign.Status != referralmodels.CampaignCancelled && !live.EndsAt.After(now):
				if err := s.store.CloseCampaignPeriod(ctx, tx, code, live.EndsAt); err != nil {
					return err
				}
				if campaign.Status == referralmodels.CampaignScheduled {
					campaign.Status = referralmodels.CampaignCancelled // never started: its whole window passed unscheduled
					event = "SCHEDULE_LAPSED"
				} else {
					campaign.Status = referralmodels.CampaignEnded
					event = "ENDED_ON_SCHEDULE"
					ends := live.EndsAt
					campaign.EndedAt = &ends
				}
				ended++
			case campaign.Status == referralmodels.CampaignScheduled && !live.StartsAt.After(now):
				if err := s.store.OpenCampaignPeriod(ctx, tx, code, live.Version, live.StartsAt); err != nil {
					return err
				}
				starts := live.StartsAt
				campaign.ActivatedAt = &starts
				campaign.Status = referralmodels.CampaignActive
				event = "STARTED_ON_SCHEDULE"
				started++
			default:
				return nil
			}
			if err := s.store.UpdateCampaign(ctx, tx, campaign, expected); err != nil {
				return err
			}
			return s.store.RecordCampaignEvent(ctx, tx, code, event, expected+1, campaign.CurrentConfigVersion, SystemScheduler, event)
		})
		if err != nil {
			return started, ended, err
		}
	}
	return started, ended, nil
}

func mustProgramme(ctx context.Context, tx pgx.Tx, code string) string {
	var programme string
	_ = tx.QueryRow(ctx, `SELECT programme_id FROM referral_campaigns WHERE code = $1`, code).Scan(&programme)
	return programme
}

// campaignRequest describes one reward about to be granted.
type campaignRequest struct {
	RewardType string
	Model      string
	Market     string
	PersonID   string // the beneficiary
	At         time.Time
	FeeKobo    int64
}

// campaignPick is the campaign that priced a reward.
type campaignPick struct {
	Code    string
	Version int
	Amount  int64
	RateBPS int64
}

// campaignFor finds the campaign configuration that prices a reward: the
// newest running period containing the moment it was earned, whose
// audience and market match, that sets an amount for this reward, whose
// terms the referrer accepted (when required), and whose remaining budget
// covers the whole amount. Outside any matching campaign the programme's
// standard amount applies unchanged.
//
// Budget is all-or-nothing per reward: a reward that does not fit is priced
// at the standard amount and the campaign is marked exhausted; smaller
// rewards that still fit keep using it until Marketing raises the budget.
func (s *Service) campaignFor(ctx context.Context, tx pgx.Tx, req campaignRequest) (campaignPick, bool, error) {
	candidates, err := s.store.CampaignCandidates(ctx, tx, req.At)
	if err != nil || len(candidates) == 0 {
		return campaignPick{}, false, err
	}
	for _, c := range candidates {
		if !c.Matches(req.Model, req.Market) {
			continue
		}
		amount, rate, ok := c.AmountFor(req.RewardType, req.FeeKobo)
		if !ok {
			continue
		}
		if c.RequiresTerms && referralmodels.ReferrerSide(req.RewardType) {
			if c.TermsVersion == nil {
				continue
			}
			accepted, err := s.store.PersonAcceptedTerms(ctx, tx, c.Code, *c.TermsVersion, req.PersonID)
			if err != nil {
				return campaignPick{}, false, err
			}
			if !accepted {
				continue
			}
		}
		if amount > 0 {
			head, err := s.store.GetCampaign(ctx, tx, c.Code, true)
			if err != nil {
				return campaignPick{}, false, err
			}
			spent, err := s.store.CampaignSpent(ctx, tx, c.Code)
			if err != nil {
				return campaignPick{}, false, err
			}
			if spent+amount > head.BudgetKobo {
				if err := s.store.MarkCampaignBudgetExhausted(ctx, tx, c.Code, s.now()); err != nil {
					return campaignPick{}, false, err
				}
				continue
			}
		}
		return campaignPick{Code: c.Code, Version: c.Version, Amount: amount, RateBPS: rate}, true, nil
	}
	return campaignPick{}, false, nil
}

// campaignRule finds a structural driver rule (activation jobs, window
// days) from the newest matching running campaign at a moment. These shape
// a track and spend no budget.
func (s *Service) campaignRule(ctx context.Context, q pgx.Tx, at time.Time, market string, rule func(referralmodels.CampaignRules) *int64) (int64, bool, error) {
	candidates, err := s.store.CampaignCandidates(ctx, q, at)
	if err != nil {
		return 0, false, err
	}
	for _, c := range candidates {
		if c.Matches(referralmodels.ModelProvider, market) {
			if v := rule(c.Rules); v != nil {
				return *v, true, nil
			}
		}
	}
	return 0, false, nil
}

// priceReward applies the campaign in force (if any) to a reward about to be
// granted and records which campaign priced it.
func (s *Service) priceReward(ctx context.Context, tx pgx.Tx, reward *referralmodels.Reward, market string, at time.Time) error {
	pick, ok, err := s.campaignFor(ctx, tx, campaignRequest{RewardType: reward.RewardType, Model: reward.Model, Market: market, PersonID: reward.PersonID, At: at, FeeKobo: reward.BasisKobo})
	if err != nil || !ok {
		return err
	}
	reward.AmountKobo = pick.Amount
	if reward.RewardType == referralmodels.RewardProviderCommission {
		reward.RateBPS = pick.RateBPS
	}
	reward.CampaignCode, reward.CampaignConfigVersion = pick.Code, pick.Version
	return nil
}

// marketOf is an account's market (state), "" when unknown.
func (s *Service) marketOf(ctx context.Context, q database.Querier, actorType, actorID string) (string, error) {
	actor, err := s.store.GetActor(ctx, q, actorType, actorID)
	if errors.Is(err, referralrepositories.ErrNotFound) {
		return "", nil
	}
	return actor.LocationState, err
}

// homeMarketOf is the market of a person's home account.
func (s *Service) homeMarketOf(ctx context.Context, q database.Querier, personID string) (string, error) {
	person, err := s.store.GetPerson(ctx, q, personID, false)
	if err != nil {
		return "", err
	}
	return s.marketOf(ctx, q, person.HomeActorType, person.HomeActorID)
}
