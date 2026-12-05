package referralmodels

import (
	"errors"
	"strings"
	"testing"
	"time"
)

func TestParseCampaignRules(t *testing.T) {
	rules, err := ParseCampaignRules("referrer_bonus=100000;driver_commission_bps=1500;driver_window_days=120", CampaignRules{})
	if err != nil || *rules.ReferrerBonusKobo != 100000 || *rules.DriverCommissionBPS != 1500 || *rules.DriverWindowDays != 120 || rules.CustomerWelcomeCreditKobo != nil {
		t.Fatalf("rules = %+v err = %v", rules, err)
	}
	// Later edits carry earlier overrides and can restore the standard amount.
	next, err := ParseCampaignRules("referrer_bonus=default;milestone10=0", rules)
	if err != nil || next.ReferrerBonusKobo != nil || *next.Milestone10BonusKobo != 0 || *next.DriverCommissionBPS != 1500 {
		t.Fatalf("next = %+v err = %v", next, err)
	}
	for _, bad := range []string{"unknown=1", "referrer_bonus=-1", "driver_commission_bps=10001", "driver_activation_jobs=0", "referrer_bonus", "referrer_bonus=1;referrer_bonus=2", "referrer_bonus=007", "referrer_bonus=100000001"} {
		if _, err := ParseCampaignRules(bad, CampaignRules{}); !errors.Is(err, ErrCampaignInvalid) {
			t.Fatalf("%q accepted", bad)
		}
	}
}

func TestParseMarketsImagesLeaderboard(t *testing.T) {
	if m, err := ParseMarkets("ALL"); err != nil || len(m) != 0 {
		t.Fatalf("ALL = %v %v", m, err)
	}
	if m, err := ParseMarkets(" Lagos ,cross river,lagos"); err != nil || strings.Join(m, ",") != "cross-river,lagos" {
		t.Fatalf("markets = %v %v", m, err)
	}
	if _, err := ParseMarkets("lagos,!x"); err == nil {
		t.Fatal("bad market accepted")
	}
	ids, link, err := ParseImages("asset:media-1,asset:media-2,url:https://cdn.example.test/a.png")
	if err != nil || len(ids) != 2 || link != "https://cdn.example.test/a.png" {
		t.Fatalf("images = %v %q %v", ids, link, err)
	}
	for _, bad := range []string{"url:http://x.test/a.png", "url:https://a.test/x,url:https://b.test/y", "file:x"} {
		if _, _, err := ParseImages(bad); err == nil {
			t.Fatalf("%q accepted", bad)
		}
	}
	metric, size, vis, err := ParseLeaderboard("metric=REWARD_KOBO;size=25", NewCampaignConfig("ABC"))
	if err != nil || metric != LeaderboardRewardKobo || size != 25 || vis != LeaderboardHQOnly {
		t.Fatalf("leaderboard = %s %d %s %v", metric, size, vis, err)
	}
}

func validConfig() CampaignConfig {
	c := NewCampaignConfig("DEC_26")
	c.Name, c.Audience = "December", AudienceCustomer
	c.StartsAt = time.Date(2026, 12, 1, 0, 0, 0, 0, time.UTC)
	c.EndsAt = c.StartsAt.Add(30 * 24 * time.Hour)
	return c
}

func TestCampaignConfigValidateAndDigest(t *testing.T) {
	c := validConfig()
	if err := c.Validate(); err != nil {
		t.Fatal(err)
	}
	for name, mutate := range map[string]func(*CampaignConfig){
		"code":      func(c *CampaignConfig) { c.Code = "x" },
		"name":      func(c *CampaignConfig) { c.Name = " " },
		"audience":  func(c *CampaignConfig) { c.Audience = "EVERYONE" },
		"window":    func(c *CampaignConfig) { c.EndsAt = c.StartsAt },
		"too long":  func(c *CampaignConfig) { c.EndsAt = c.StartsAt.Add(400 * 24 * time.Hour) },
		"size":      func(c *CampaignConfig) { c.LeaderboardSize = 51 },
		"metric":    func(c *CampaignConfig) { c.LeaderboardMetric = "TRIPS" },
		"headline":  func(c *CampaignConfig) { c.Headline = strings.Repeat("x", 121) },
		"bad mkt":   func(c *CampaignConfig) { c.Markets = []string{"Lagos State"} },
		"visibilty": func(c *CampaignConfig) { c.LeaderboardVisibility = "ALL" },
	} {
		bad := validConfig()
		mutate(&bad)
		if err := bad.Validate(); !errors.Is(err, ErrCampaignInvalid) {
			t.Fatalf("%s accepted", name)
		}
	}
	other := c
	other.Version = 9
	if c.ContentDigest() != other.ContentDigest() {
		t.Fatal("digest depends on the version number")
	}
	other.Headline = "changed"
	if c.ContentDigest() == other.ContentDigest() {
		t.Fatal("digest ignores content")
	}
	updated, err := ApplyConfigParams(c, map[string]string{"headline": "Hi", "rules": "referrer_bonus=1"})
	if err != nil || updated.Headline != "Hi" || c.Headline != "" || *updated.Rules.ReferrerBonusKobo != 1 {
		t.Fatalf("apply = %+v %v", updated, err)
	}
	if _, err := ApplyConfigParams(c, map[string]string{"colour": "red"}); err == nil {
		t.Fatal("unknown parameter accepted")
	}
}

func TestCampaignMatchesAudienceAndMarket(t *testing.T) {
	c := validConfig()
	if !c.Matches(ModelCustomer, "") || c.Matches(ModelProvider, "") {
		t.Fatal("customer audience")
	}
	c.Audience = AudienceDriver
	if c.Matches(ModelCustomer, "") || !c.Matches(ModelProvider, "") {
		t.Fatal("driver audience")
	}
	c.Audience, c.Markets = AudienceBoth, []string{"cross-river", "lagos"}
	if !c.Matches(ModelCustomer, " Cross  River") || !c.Matches(ModelProvider, "LAGOS") || c.Matches(ModelCustomer, "Abuja") || c.Matches(ModelCustomer, "") {
		t.Fatal("market scope")
	}
}

func TestCampaignAmounts(t *testing.T) {
	c := validConfig()
	if _, _, ok := c.AmountFor(RewardCustomerReferralBonus, 0); ok {
		t.Fatal("unset rule overrides the standard amount")
	}
	bonus, bps := int64(90000), int64(2500)
	c.Rules.ReferrerBonusKobo, c.Rules.DriverCommissionBPS = &bonus, &bps
	if amount, _, ok := c.AmountFor(RewardCustomerReferralBonus, 0); !ok || amount != 90000 {
		t.Fatal("bonus")
	}
	if amount, rate, ok := c.AmountFor(RewardProviderCommission, 400000); !ok || amount != 100000 || rate != 2500 {
		t.Fatalf("commission %d %d", amount, rate)
	}
	if !ReferrerSide(RewardMilestoneBonus) || ReferrerSide(RewardCustomerWelcomeCredit) {
		t.Fatal("referrer side")
	}
}

func TestCampaignTransitions(t *testing.T) {
	legal := [][3]string{
		{CampaignDraft, ActionScheduleCampaign, CampaignScheduled},
		{CampaignDraft, ActionActivateCampaign, CampaignActive},
		{CampaignScheduled, ActionActivateCampaign, CampaignActive},
		{CampaignScheduled, ActionUpdateCampaignDraft, CampaignDraft},
		{CampaignActive, ActionPauseCampaign, CampaignPaused},
		{CampaignPaused, ActionResumeCampaign, CampaignActive},
		{CampaignPaused, ActionActivateCampaign, CampaignActive},
		{CampaignPaused, ActionEndCampaign, CampaignEnded},
		{CampaignActive, ActionEndCampaign, CampaignEnded},
		{CampaignDraft, ActionCancelCampaign, CampaignCancelled},
		{CampaignScheduled, ActionCancelCampaign, CampaignCancelled},
		{CampaignActive, ActionIncreaseCampaignBudget, CampaignActive},
	}
	for _, l := range legal {
		if next, err := CampaignTransition(l[0], l[1]); err != nil || next != l[2] {
			t.Fatalf("%s from %s = %s %v", l[1], l[0], next, err)
		}
	}
	illegal := [][2]string{
		{CampaignActive, ActionUpdateCampaignDraft}, {CampaignActive, ActionCancelCampaign}, {CampaignEnded, ActionResumeCampaign},
		{CampaignCancelled, ActionActivateCampaign}, {CampaignDraft, ActionPauseCampaign}, {CampaignEnded, ActionIncreaseCampaignBudget},
		{CampaignScheduled, ActionScheduleCampaign}, {CampaignDraft, ActionEndCampaign},
	}
	for _, i := range illegal {
		if _, err := CampaignTransition(i[0], i[1]); !errors.Is(err, ErrCampaignTransition) {
			t.Fatalf("%s from %s allowed", i[1], i[0])
		}
	}
}

func TestMaskCode(t *testing.T) {
	if got := MaskCode("ADA7Q2X"); got != "AD***2X" {
		t.Fatalf("mask = %s", got)
	}
	if got := MaskCode("AB"); got != "**" {
		t.Fatalf("short mask = %s", got)
	}
}
