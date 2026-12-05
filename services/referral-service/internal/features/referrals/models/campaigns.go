package referralmodels

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Campaign statuses. DRAFT -> SCHEDULED -> ACTIVE <-> PAUSED -> ENDED, and
// CANCELLED from DRAFT or SCHEDULED. ENDED and CANCELLED are final.
const (
	CampaignDraft     = "DRAFT"
	CampaignScheduled = "SCHEDULED"
	CampaignActive    = "ACTIVE"
	CampaignPaused    = "PAUSED"
	CampaignEnded     = "ENDED"
	CampaignCancelled = "CANCELLED"
)

// Campaign audiences: which side of the programme a campaign re-prices. The
// reward follows the referred person's account type, like every reward.
const (
	AudienceCustomer = "CUSTOMER"
	AudienceDriver   = "DRIVER"
	AudienceBoth     = "BOTH"
)

// Leaderboard metrics and visibility.
const (
	LeaderboardQualifiedReferrals = "QUALIFIED_REFERRALS"
	LeaderboardRewardKobo         = "REWARD_KOBO"
	LeaderboardPublic             = "PUBLIC"
	LeaderboardHQOnly             = "HQ_ONLY"
)

// Campaign administrative actions (the owner command dictionary).
const (
	ActionCreateCampaignDraft    = "CREATE_CAMPAIGN_DRAFT"
	ActionUpdateCampaignDraft    = "UPDATE_CAMPAIGN_DRAFT"
	ActionSetCampaignTerms       = "PUBLISH_CAMPAIGN_TERMS"
	ActionScheduleCampaign       = "SCHEDULE_CAMPAIGN"
	ActionActivateCampaign       = "ACTIVATE_CAMPAIGN"
	ActionPauseCampaign          = "PAUSE_CAMPAIGN"
	ActionResumeCampaign         = "RESUME_CAMPAIGN"
	ActionEndCampaign            = "END_CAMPAIGN"
	ActionCancelCampaign         = "CANCEL_CAMPAIGN"
	ActionIncreaseCampaignBudget = "INCREASE_CAMPAIGN_BUDGET"
)

// IsCampaignAction reports a campaign command.
func IsCampaignAction(action string) bool {
	switch action {
	case ActionCreateCampaignDraft, ActionUpdateCampaignDraft, ActionSetCampaignTerms, ActionScheduleCampaign,
		ActionActivateCampaign, ActionPauseCampaign, ActionResumeCampaign, ActionEndCampaign, ActionCancelCampaign,
		ActionIncreaseCampaignBudget:
		return true
	}
	return false
}

// Limits on campaign content.
const (
	MaxCampaignAmountKobo = 100_000_000
	MaxCampaignBudgetKobo = 10_000_000_000_000
	MaxLeaderboardSize    = 50
	MaxTermsBody          = 6000
)

var (
	ErrCampaignInvalid    = errors.New("invalid campaign configuration")
	ErrCampaignTransition = errors.New("campaign transition not allowed")
	campaignCodePattern   = regexp.MustCompile(`^[A-Z0-9][A-Z0-9_-]{2,39}$`)
	marketPattern         = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{0,39}$`)
	assetPattern          = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$`)
	whitespace            = regexp.MustCompile(`\s+`)
)

// ValidCampaignCode is the campaign identity: also the command case_ref.
func ValidCampaignCode(code string) bool { return campaignCodePattern.MatchString(code) }

// MarketKey normalizes a market (state) name the way the database does:
// trimmed, lower-cased, inner whitespace collapsed to '-'.
func MarketKey(value string) string {
	return strings.ToLower(whitespace.ReplaceAllString(strings.TrimSpace(value), "-"))
}

// CampaignRules are a campaign's reward amounts. Nil means "the programme's
// standard amount applies" for that reward.
type CampaignRules struct {
	ReferrerBonusKobo         *int64 `json:"referrer_bonus_kobo,omitempty"`
	CustomerWelcomeCreditKobo *int64 `json:"customer_welcome_credit_kobo,omitempty"`
	FirstBookingCreditKobo    *int64 `json:"first_booking_credit_kobo,omitempty"`
	DriverWelcomeCreditKobo   *int64 `json:"driver_welcome_credit_kobo,omitempty"`
	DriverCommissionBPS       *int64 `json:"driver_commission_bps,omitempty"`
	DriverActivationJobs      *int64 `json:"driver_activation_jobs,omitempty"`
	DriverWindowDays          *int64 `json:"driver_window_days,omitempty"`
	Milestone5CreditKobo      *int64 `json:"milestone5_credit_kobo,omitempty"`
	Milestone10BonusKobo      *int64 `json:"milestone10_bonus_kobo,omitempty"`
}

// ruleKeys is the compact rules encoding: "key=value;key=value". Each key
// has an inclusive range.
var ruleKeys = map[string]struct {
	field    func(*CampaignRules) **int64
	min, max int64
}{
	"referrer_bonus":         {func(r *CampaignRules) **int64 { return &r.ReferrerBonusKobo }, 0, MaxCampaignAmountKobo},
	"customer_welcome":       {func(r *CampaignRules) **int64 { return &r.CustomerWelcomeCreditKobo }, 0, MaxCampaignAmountKobo},
	"first_booking":          {func(r *CampaignRules) **int64 { return &r.FirstBookingCreditKobo }, 0, MaxCampaignAmountKobo},
	"driver_welcome":         {func(r *CampaignRules) **int64 { return &r.DriverWelcomeCreditKobo }, 0, MaxCampaignAmountKobo},
	"driver_commission_bps":  {func(r *CampaignRules) **int64 { return &r.DriverCommissionBPS }, 0, 10_000},
	"driver_activation_jobs": {func(r *CampaignRules) **int64 { return &r.DriverActivationJobs }, 1, 100},
	"driver_window_days":     {func(r *CampaignRules) **int64 { return &r.DriverWindowDays }, 1, 365},
	"milestone5":             {func(r *CampaignRules) **int64 { return &r.Milestone5CreditKobo }, 0, MaxCampaignAmountKobo},
	"milestone10":            {func(r *CampaignRules) **int64 { return &r.Milestone10BonusKobo }, 0, MaxCampaignAmountKobo},
}

// ParseCampaignRules decodes the compact rules parameter. An empty string is
// "no overrides"; a key given as "key=" or "key=default" removes an override.
func ParseCampaignRules(raw string, base CampaignRules) (CampaignRules, error) {
	out := base
	if strings.TrimSpace(raw) == "" {
		return out, nil
	}
	seen := map[string]bool{}
	for _, part := range strings.Split(raw, ";") {
		key, value, ok := strings.Cut(strings.TrimSpace(part), "=")
		spec, known := ruleKeys[key]
		if !ok || !known || seen[key] {
			return out, fmt.Errorf("%w: rule %q", ErrCampaignInvalid, part)
		}
		seen[key] = true
		target := spec.field(&out)
		if value == "" || value == "default" {
			*target = nil
			continue
		}
		n, err := strconv.ParseInt(value, 10, 64)
		if err != nil || n < spec.min || n > spec.max || (len(value) > 1 && value[0] == '0') {
			return out, fmt.Errorf("%w: rule %q out of range", ErrCampaignInvalid, key)
		}
		*target = &n
	}
	return out, nil
}

// CampaignConfig is one immutable configuration version of a campaign.
type CampaignConfig struct {
	Code                  string        `json:"code"`
	Version               int           `json:"version"`
	Name                  string        `json:"name"`
	Description           string        `json:"description"`
	Audience              string        `json:"audience"`
	Markets               []string      `json:"markets"`
	StartsAt              time.Time     `json:"starts_at"`
	EndsAt                time.Time     `json:"ends_at"`
	Rules                 CampaignRules `json:"rules"`
	Headline              string        `json:"headline"`
	Body                  string        `json:"body"`
	ImageAssetIDs         []string      `json:"image_asset_ids"`
	ImageURL              string        `json:"image_url"`
	ShareMessageTemplate  string        `json:"share_message_template"`
	LeaderboardMetric     string        `json:"leaderboard_metric"`
	LeaderboardSize       int           `json:"leaderboard_size"`
	LeaderboardPrizes     string        `json:"leaderboard_prizes"`
	LeaderboardVisibility string        `json:"leaderboard_visibility"`
	RequiresTerms         bool          `json:"requires_terms_acceptance"`
	TermsVersion          *int          `json:"terms_version"`
}

// NewCampaignConfig is the starting point of a draft: standard amounts, an
// HQ-only top-10 leaderboard of qualified referrals.
func NewCampaignConfig(code string) CampaignConfig {
	return CampaignConfig{Code: code, Markets: []string{}, ImageAssetIDs: []string{}, LeaderboardMetric: LeaderboardQualifiedReferrals, LeaderboardSize: 10, LeaderboardVisibility: LeaderboardHQOnly}
}

// Configuration parameter keys accepted by CREATE/UPDATE_CAMPAIGN_DRAFT.
var configParams = []string{"name", "description", "audience", "markets", "starts_at", "ends_at", "rules", "headline", "body", "images", "share_message", "leaderboard", "prizes", "requires_terms"}

// ConfigParamKeys lists the configuration parameters (for the dictionary).
func ConfigParamKeys() []string { return append([]string{}, configParams...) }

// ApplyConfigParams returns the next configuration version: base with the
// given parameters applied. Absent parameters carry over unchanged.
func ApplyConfigParams(base CampaignConfig, params map[string]string) (CampaignConfig, error) {
	next := base
	next.Markets = append([]string{}, base.Markets...)
	next.ImageAssetIDs = append([]string{}, base.ImageAssetIDs...)
	var err error
	for key, value := range params {
		switch key {
		case "name":
			next.Name = value
		case "description":
			next.Description = value
		case "audience":
			next.Audience = value
		case "markets":
			if next.Markets, err = ParseMarkets(value); err != nil {
				return base, err
			}
		case "starts_at":
			if next.StartsAt, err = parseInstant(value); err != nil {
				return base, err
			}
		case "ends_at":
			if next.EndsAt, err = parseInstant(value); err != nil {
				return base, err
			}
		case "rules":
			if next.Rules, err = ParseCampaignRules(value, base.Rules); err != nil {
				return base, err
			}
		case "headline":
			next.Headline = value
		case "body":
			next.Body = value
		case "images":
			if next.ImageAssetIDs, next.ImageURL, err = ParseImages(value); err != nil {
				return base, err
			}
		case "share_message":
			next.ShareMessageTemplate = value
		case "leaderboard":
			if next.LeaderboardMetric, next.LeaderboardSize, next.LeaderboardVisibility, err = ParseLeaderboard(value, base); err != nil {
				return base, err
			}
		case "prizes":
			next.LeaderboardPrizes = value
		case "requires_terms":
			next.RequiresTerms = value == "true"
		case "budget_kobo":
			// Handled by the campaign row, not the configuration.
		default:
			return base, fmt.Errorf("%w: unknown parameter %q", ErrCampaignInvalid, key)
		}
	}
	return next, nil
}

func parseInstant(value string) (time.Time, error) {
	t, err := time.Parse(time.RFC3339, value)
	if err != nil {
		return time.Time{}, fmt.Errorf("%w: %q is not an RFC 3339 time", ErrCampaignInvalid, value)
	}
	return t.UTC().Truncate(time.Second), nil
}

// ParseMarkets decodes "ALL" (every market) or a comma-separated list of
// market (state) names.
func ParseMarkets(raw string) ([]string, error) {
	if strings.TrimSpace(raw) == "ALL" {
		return []string{}, nil
	}
	seen := map[string]bool{}
	out := []string{}
	for _, part := range strings.Split(raw, ",") {
		key := MarketKey(part)
		if !marketPattern.MatchString(key) {
			return nil, fmt.Errorf("%w: market %q", ErrCampaignInvalid, part)
		}
		if !seen[key] {
			seen[key] = true
			out = append(out, key)
		}
	}
	if len(out) > 40 {
		return nil, fmt.Errorf("%w: too many markets", ErrCampaignInvalid)
	}
	sort.Strings(out)
	return out, nil
}

// ParseImages decodes "asset:<media id>,...,url:https://..." -- Media asset
// ids and at most one public HTTPS image URL. "none" clears them.
func ParseImages(raw string) ([]string, string, error) {
	ids, link := []string{}, ""
	if strings.TrimSpace(raw) == "none" {
		return ids, link, nil
	}
	for _, part := range strings.Split(raw, ",") {
		part = strings.TrimSpace(part)
		switch {
		case strings.HasPrefix(part, "asset:") && assetPattern.MatchString(strings.TrimPrefix(part, "asset:")):
			if len(ids) >= 8 {
				return nil, "", fmt.Errorf("%w: at most 8 image assets", ErrCampaignInvalid)
			}
			ids = append(ids, strings.TrimPrefix(part, "asset:"))
		case strings.HasPrefix(part, "url:") && link == "":
			u, err := url.Parse(strings.TrimPrefix(part, "url:"))
			if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil {
				return nil, "", fmt.Errorf("%w: image url must be https", ErrCampaignInvalid)
			}
			link = u.String()
		default:
			return nil, "", fmt.Errorf("%w: image %q", ErrCampaignInvalid, part)
		}
	}
	return ids, link, nil
}

// ParseLeaderboard decodes "metric=...;size=...;visibility=...". Omitted
// keys keep their current value.
func ParseLeaderboard(raw string, base CampaignConfig) (string, int, string, error) {
	metric, size, visibility := base.LeaderboardMetric, base.LeaderboardSize, base.LeaderboardVisibility
	seen := map[string]bool{}
	for _, part := range strings.Split(raw, ";") {
		key, value, ok := strings.Cut(strings.TrimSpace(part), "=")
		if !ok || seen[key] {
			return "", 0, "", fmt.Errorf("%w: leaderboard %q", ErrCampaignInvalid, part)
		}
		seen[key] = true
		switch key {
		case "metric":
			metric = value
		case "size":
			n, err := strconv.Atoi(value)
			if err != nil {
				return "", 0, "", fmt.Errorf("%w: leaderboard size", ErrCampaignInvalid)
			}
			size = n
		case "visibility":
			visibility = value
		default:
			return "", 0, "", fmt.Errorf("%w: leaderboard key %q", ErrCampaignInvalid, key)
		}
	}
	return metric, size, visibility, nil
}

// Validate checks a configuration before it is stored.
func (c CampaignConfig) Validate() error {
	fail := func(what string) error { return fmt.Errorf("%w: %s", ErrCampaignInvalid, what) }
	switch {
	case !ValidCampaignCode(c.Code):
		return fail("code")
	case strings.TrimSpace(c.Name) == "" || len(c.Name) > 120:
		return fail("name")
	case len(c.Description) > 512:
		return fail("description")
	case c.Audience != AudienceCustomer && c.Audience != AudienceDriver && c.Audience != AudienceBoth:
		return fail("audience")
	case c.StartsAt.IsZero() || c.EndsAt.IsZero() || !c.EndsAt.After(c.StartsAt):
		return fail("starts_at must be before ends_at")
	case c.EndsAt.Sub(c.StartsAt) > 366*24*time.Hour:
		return fail("a campaign can run at most 366 days")
	case len(c.Headline) > 120 || len(c.Body) > 512 || len(c.ShareMessageTemplate) > 280 || len(c.LeaderboardPrizes) > 512:
		return fail("creative too long")
	case c.LeaderboardMetric != LeaderboardQualifiedReferrals && c.LeaderboardMetric != LeaderboardRewardKobo:
		return fail("leaderboard metric")
	case c.LeaderboardVisibility != LeaderboardPublic && c.LeaderboardVisibility != LeaderboardHQOnly:
		return fail("leaderboard visibility")
	case c.LeaderboardSize < 1 || c.LeaderboardSize > MaxLeaderboardSize:
		return fail("leaderboard size")
	}
	for _, m := range c.Markets {
		if !marketPattern.MatchString(m) {
			return fail("market")
		}
	}
	return nil
}

// ContentDigest fingerprints everything a configuration says, so HQ can
// verify exactly what is live without the free text crossing the
// administrative read boundary.
func (c CampaignConfig) ContentDigest() string {
	copy := c
	copy.Version = 0
	raw, _ := json.Marshal(copy)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

// Matches reports whether the campaign re-prices a reward of this model
// (customer or provider) earned in this market. A market-scoped campaign
// never matches an unknown market.
func (c CampaignConfig) Matches(model, market string) bool {
	switch c.Audience {
	case AudienceCustomer:
		if model != ModelCustomer {
			return false
		}
	case AudienceDriver:
		if model != ModelProvider {
			return false
		}
	case AudienceBoth:
	default:
		return false
	}
	if len(c.Markets) == 0 {
		return true
	}
	key := MarketKey(market)
	for _, m := range c.Markets {
		if m == key && key != "" {
			return true
		}
	}
	return false
}

// AmountFor is the campaign's amount for a reward type, and the commission
// rate for a commission. ok is false when the campaign leaves that reward at
// the programme's standard amount.
func (c CampaignConfig) AmountFor(rewardType string, platformFeeKobo int64) (amount int64, rateBPS int64, ok bool) {
	pick := func(v *int64) (int64, int64, bool) {
		if v == nil {
			return 0, 0, false
		}
		return *v, 0, true
	}
	switch rewardType {
	case RewardCustomerReferralBonus:
		return pick(c.Rules.ReferrerBonusKobo)
	case RewardCustomerWelcomeCredit:
		return pick(c.Rules.CustomerWelcomeCreditKobo)
	case RewardFirstBookingCredit:
		return pick(c.Rules.FirstBookingCreditKobo)
	case RewardProviderWelcomeCredit:
		return pick(c.Rules.DriverWelcomeCreditKobo)
	case RewardMilestoneFreeDelivery:
		return pick(c.Rules.Milestone5CreditKobo)
	case RewardMilestoneBonus:
		return pick(c.Rules.Milestone10BonusKobo)
	case RewardProviderCommission:
		if c.Rules.DriverCommissionBPS == nil {
			return 0, 0, false
		}
		return Commission(platformFeeKobo, *c.Rules.DriverCommissionBPS), *c.Rules.DriverCommissionBPS, true
	}
	return 0, 0, false
}

// ReferrerSide reports a reward paid to the referrer (bonus, commission,
// milestones). Only those can require campaign terms acceptance: the
// referrer opts into a campaign; the person they bring in cannot have
// accepted anything before signing up.
func ReferrerSide(rewardType string) bool {
	switch rewardType {
	case RewardCustomerReferralBonus, RewardProviderCommission, RewardMilestoneFreeDelivery, RewardMilestoneBonus:
		return true
	}
	return false
}

// CampaignTransition is the lifecycle table: the status an action moves a
// campaign to. Configuration edits on a SCHEDULED campaign send it back to
// DRAFT so the new configuration is scheduled (and approved) again.
func CampaignTransition(status, action string) (string, error) {
	allowed := map[string]map[string]string{
		ActionUpdateCampaignDraft:    {CampaignDraft: CampaignDraft, CampaignScheduled: CampaignDraft, CampaignPaused: CampaignPaused},
		ActionSetCampaignTerms:       {CampaignDraft: CampaignDraft, CampaignScheduled: CampaignDraft, CampaignPaused: CampaignPaused},
		ActionScheduleCampaign:       {CampaignDraft: CampaignScheduled},
		ActionActivateCampaign:       {CampaignDraft: CampaignActive, CampaignScheduled: CampaignActive, CampaignPaused: CampaignActive},
		ActionPauseCampaign:          {CampaignActive: CampaignPaused},
		ActionResumeCampaign:         {CampaignPaused: CampaignActive},
		ActionEndCampaign:            {CampaignActive: CampaignEnded, CampaignPaused: CampaignEnded},
		ActionCancelCampaign:         {CampaignDraft: CampaignCancelled, CampaignScheduled: CampaignCancelled},
		ActionIncreaseCampaignBudget: {CampaignDraft: CampaignDraft, CampaignScheduled: CampaignScheduled, CampaignActive: CampaignActive, CampaignPaused: CampaignPaused},
	}
	next, ok := allowed[action][status]
	if !ok {
		return "", fmt.Errorf("%w: %s from %s", ErrCampaignTransition, action, status)
	}
	return next, nil
}

// TermsDigest is the SHA-256 of a terms body, as HQ computes it.
func TermsDigest(body string) string {
	sum := sha256.Sum256([]byte(body))
	return hex.EncodeToString(sum[:])
}

// MaskCode hides most of a referral code for a public leaderboard: the
// first two and last two characters stay.
func MaskCode(code string) string {
	if len(code) <= 4 {
		return strings.Repeat("*", len(code))
	}
	return code[:2] + strings.Repeat("*", len(code)-4) + code[len(code)-2:]
}
