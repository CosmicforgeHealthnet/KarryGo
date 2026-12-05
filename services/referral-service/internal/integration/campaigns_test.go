package integration_test

import (
	"bytes"
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/referral-service/internal/database"
	"cosmicforge/logistics/services/referral-service/internal/features/admincommands"
	"cosmicforge/logistics/services/referral-service/internal/features/adminresources"
	referralhttp "cosmicforge/logistics/services/referral-service/internal/features/referrals/http"
	referralmodels "cosmicforge/logistics/services/referral-service/internal/features/referrals/models"
	referralusecases "cosmicforge/logistics/services/referral-service/internal/features/referrals/usecases"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/admincontext"
	contextfixture "cosmicforge/logistics/shared/go/admincontext/testfixture"
	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/adminpolicy"
	policyfixture "cosmicforge/logistics/shared/go/adminpolicy/testfixture"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/referralcontract"
)

const programmeID = "karryam"

func ensureProgramme(t *testing.T, p programme) {
	t.Helper()
	if _, err := p.pool.Exec(context.Background(), `INSERT INTO referral_programmes (id) VALUES ($1) ON CONFLICT DO NOTHING`, programmeID); err != nil {
		t.Fatal(err)
	}
}

// campaign runs one campaign command the way the owner command ledger
// does: inside a transaction, fenced on the campaign version.
func (p programme) campaign(t *testing.T, action, code string, version int64, params map[string]string) (string, error) {
	t.Helper()
	var next string
	err := database.WithinTx(context.Background(), p.pool, func(tx pgx.Tx) error {
		var err error
		_, _, next, err = p.svc.ApplyCampaignCommandInTx(context.Background(), tx, referralusecases.CampaignCommand{
			Action: action, ProgrammeID: programmeID, CampaignCode: code, ExpectedVersion: version,
			PerformedBy: "marketing-lead", Reason: "TEST", Params: params,
		})
		return err
	})
	return next, err
}

func (p programme) mustCampaign(t *testing.T, action, code string, version int64, params map[string]string) string {
	t.Helper()
	next, err := p.campaign(t, action, code, version, params)
	if err != nil {
		t.Fatalf("%s %s v%d: %v", action, code, version, err)
	}
	return next
}

func campaignVersion(t *testing.T, p programme, code string) int64 {
	t.Helper()
	var v int64
	if err := p.pool.QueryRow(context.Background(), `SELECT version FROM referral_campaigns WHERE code = $1`, code).Scan(&v); err != nil {
		t.Fatal(err)
	}
	return v
}

// launch creates and activates a campaign running from an hour ago for a
// week, with the given extra parameters.
func (p programme) launch(t *testing.T, code string, params map[string]string) {
	t.Helper()
	base := map[string]string{
		"name": "Campaign " + code, "audience": "BOTH", "budget_kobo": "100000000",
		"starts_at": p.clock.Now().Add(-time.Hour).Format(time.RFC3339), "ends_at": p.clock.Now().Add(7 * 24 * time.Hour).Format(time.RFC3339),
	}
	for k, v := range params {
		base[k] = v
	}
	p.mustCampaign(t, "CREATE_CAMPAIGN_DRAFT", code, 0, base)
	p.mustCampaign(t, "ACTIVATE_CAMPAIGN", code, 1, nil)
}

func signUpIn(t *testing.T, svc *referralusecases.Service, a account, linkCode, market string) {
	t.Helper()
	eventType := referralcontract.EventProviderRegistered
	if a.actorType == referralcontract.ActorCustomer {
		eventType = referralcontract.EventCustomerRegistered
	}
	payload := referralcontract.AccountRegistered{
		ActorType: a.actorType, ActorID: a.actorID, PhoneHash: referralcontract.HashPhone(testPepper, a.phone),
		LinkCode: linkCode, LocationState: market, SignupAt: time.Now().UTC(), IsNewAccount: true,
	}
	producer := producerFor(a.actorType)
	mustHandle(t, svc, producer, envelopeJSON(t, producer, eventType, a.actorID, payload))
}

type rewardRow struct {
	amount   int64
	campaign string
	version  int
	rate     int64
}

func rewardOf(t *testing.T, p programme, rewardType, beneficiary string) rewardRow {
	t.Helper()
	var r rewardRow
	err := p.pool.QueryRow(context.Background(), `SELECT amount_kobo, COALESCE(campaign_code,''), COALESCE(campaign_config_version,0), rate_bps
		FROM reward_ledger WHERE reward_type = $1 AND beneficiary_actor_id = $2`, rewardType, beneficiary).Scan(&r.amount, &r.campaign, &r.version, &r.rate)
	if err != nil {
		t.Fatalf("%s for %s: %v", rewardType, beneficiary, err)
	}
	return r
}

func TestCampaignLifecycleAndVersioning(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	ctx := context.Background()
	now := p.clock.Now()
	code := "DEC_DOUBLE"
	create := map[string]string{
		"name": "December double", "audience": "CUSTOMER", "markets": "Lagos, Cross River", "budget_kobo": "5000000",
		"starts_at": now.Add(24 * time.Hour).Format(time.RFC3339), "ends_at": now.Add(10 * 24 * time.Hour).Format(time.RFC3339),
		"rules": "referrer_bonus=100000;customer_welcome=30000", "leaderboard": "metric=REWARD_KOBO;size=5;visibility=PUBLIC",
		"images": "asset:media-1,url:https://cdn.example.test/dec.png", "headline": "Double bonus", "requires_terms": "true",
	}
	if next := p.mustCampaign(t, "CREATE_CAMPAIGN_DRAFT", code, 0, create); next != "DRAFT" {
		t.Fatalf("create -> %s", next)
	}
	if _, err := p.campaign(t, "CREATE_CAMPAIGN_DRAFT", code, 0, create); err == nil {
		t.Fatal("duplicate code accepted")
	}
	// Requires terms but has none: cannot be scheduled.
	if _, err := p.campaign(t, "SCHEDULE_CAMPAIGN", code, 1, nil); err == nil {
		t.Fatal("scheduled without the required terms")
	}
	body := "1. Eligibility.\n2. Rewards are paid by KarryAm.\n\tSubject to fraud checks."
	if _, err := p.campaign(t, "PUBLISH_CAMPAIGN_TERMS", code, 1, map[string]string{"title": "Terms", "body": body, "content_sha256": strings.Repeat("0", 64)}); err == nil {
		t.Fatal("terms with a wrong digest accepted")
	}
	p.mustCampaign(t, "PUBLISH_CAMPAIGN_TERMS", code, 1, map[string]string{"title": "Terms", "body": body, "content_sha256": referralmodels.TermsDigest(body)})
	p.mustCampaign(t, "UPDATE_CAMPAIGN_DRAFT", code, 2, map[string]string{"rules": "referrer_bonus=120000"})
	if _, err := p.campaign(t, "UPDATE_CAMPAIGN_DRAFT", code, 2, map[string]string{"name": "stale"}); err == nil {
		t.Fatal("stale campaign version accepted")
	}
	if next := p.mustCampaign(t, "SCHEDULE_CAMPAIGN", code, 3, nil); next != "SCHEDULED" {
		t.Fatalf("schedule -> %s", next)
	}
	// Editing a scheduled campaign returns it to DRAFT for re-approval.
	if next := p.mustCampaign(t, "UPDATE_CAMPAIGN_DRAFT", code, 4, map[string]string{"prizes": "1st: phone"}); next != "DRAFT" {
		t.Fatalf("edit of scheduled -> %s", next)
	}
	if next := p.mustCampaign(t, "ACTIVATE_CAMPAIGN", code, 5, nil); next != "ACTIVE" {
		t.Fatalf("activate -> %s", next)
	}
	// An active campaign cannot be edited: pause first.
	if _, err := p.campaign(t, "UPDATE_CAMPAIGN_DRAFT", code, 6, map[string]string{"name": "x"}); err == nil {
		t.Fatal("active campaign edited")
	}
	if _, err := p.campaign(t, "CANCEL_CAMPAIGN", code, 6, nil); err == nil {
		t.Fatal("active campaign cancelled")
	}
	p.mustCampaign(t, "PAUSE_CAMPAIGN", code, 6, nil)
	p.mustCampaign(t, "UPDATE_CAMPAIGN_DRAFT", code, 7, map[string]string{"rules": "referrer_bonus=150000"})
	// Resume keeps the approved (live) configuration.
	p.mustCampaign(t, "RESUME_CAMPAIGN", code, 8, nil)
	var live, current int
	if err := p.pool.QueryRow(ctx, `SELECT live_config_version, current_config_version FROM referral_campaigns WHERE code=$1`, code).Scan(&live, &current); err != nil || live != 4 || current != 5 {
		t.Fatalf("live=%d current=%d err=%v", live, current, err)
	}
	p.mustCampaign(t, "INCREASE_CAMPAIGN_BUDGET", code, 9, map[string]string{"amount_kobo": "1000000"})
	if next := p.mustCampaign(t, "END_CAMPAIGN", code, 10, nil); next != "ENDED" {
		t.Fatalf("end -> %s", next)
	}
	if _, err := p.campaign(t, "RESUME_CAMPAIGN", code, 11, nil); err == nil {
		t.Fatal("ended campaign resumed")
	}

	var budget int64
	var markets []string
	if err := p.pool.QueryRow(ctx, `SELECT c.budget_kobo, v.markets FROM referral_campaigns c JOIN referral_campaign_versions v ON v.campaign_code=c.code AND v.config_version=1 WHERE c.code=$1`, code).Scan(&budget, &markets); err != nil || budget != 6_000_000 || strings.Join(markets, ",") != "cross-river,lagos" {
		t.Fatalf("budget=%d markets=%v err=%v", budget, markets, err)
	}
	if n := countRows(t, p.pool, `SELECT count(*) FROM referral_campaign_periods WHERE campaign_code=$1 AND ended_at IS NOT NULL`, code); n != 2 {
		t.Fatalf("closed periods = %d, want 2 (pause, end)", n)
	}
	if n := countRows(t, p.pool, `SELECT count(*) FROM referral_campaign_events WHERE campaign_code=$1`, code); n != 11 {
		t.Fatalf("events = %d", n)
	}
	// Immutability: versions, terms, events and closed periods.
	for _, statement := range []string{
		`UPDATE referral_campaign_versions SET name='changed' WHERE campaign_code='DEC_DOUBLE' AND config_version=4`,
		`DELETE FROM referral_campaign_versions WHERE campaign_code='DEC_DOUBLE'`,
		`UPDATE referral_campaign_terms SET body='changed' WHERE campaign_code='DEC_DOUBLE'`,
		`DELETE FROM referral_campaign_events WHERE campaign_code='DEC_DOUBLE'`,
		`UPDATE referral_campaign_periods SET ended_at=now() WHERE campaign_code='DEC_DOUBLE'`,
		`DELETE FROM referral_campaign_periods WHERE campaign_code='DEC_DOUBLE'`,
	} {
		if _, err := p.pool.Exec(ctx, statement); err == nil {
			t.Fatalf("immutable campaign evidence changed: %s", statement)
		}
	}

	// CANCEL is allowed from DRAFT, and a cancelled campaign is final.
	p.mustCampaign(t, "CREATE_CAMPAIGN_DRAFT", "DRAFT_ONLY", 0, map[string]string{"name": "x", "audience": "DRIVER", "budget_kobo": "0", "starts_at": now.Format(time.RFC3339), "ends_at": now.Add(time.Hour).Format(time.RFC3339)})
	p.mustCampaign(t, "CANCEL_CAMPAIGN", "DRAFT_ONLY", 1, nil)
	if _, err := p.campaign(t, "ACTIVATE_CAMPAIGN", "DRAFT_ONLY", 2, nil); err == nil {
		t.Fatal("cancelled campaign activated")
	}
	// Bad parameters are refused.
	for name, params := range map[string]map[string]string{
		"reversed window": {"name": "x", "audience": "BOTH", "budget_kobo": "1", "starts_at": now.Format(time.RFC3339), "ends_at": now.Add(-time.Hour).Format(time.RFC3339)},
		"bad rule":        {"name": "x", "audience": "BOTH", "budget_kobo": "1", "starts_at": now.Format(time.RFC3339), "ends_at": now.Add(time.Hour).Format(time.RFC3339), "rules": "driver_commission_bps=20000"},
		"bad time":        {"name": "x", "audience": "BOTH", "budget_kobo": "1", "starts_at": "tomorrow", "ends_at": now.Add(time.Hour).Format(time.RFC3339)},
		"http image":      {"name": "x", "audience": "BOTH", "budget_kobo": "1", "starts_at": now.Format(time.RFC3339), "ends_at": now.Add(time.Hour).Format(time.RFC3339), "images": "url:http://x.test/a.png"},
	} {
		if _, err := p.campaign(t, "CREATE_CAMPAIGN_DRAFT", "BAD_"+strings.ToUpper(strings.ReplaceAll(name, " ", "_")), 0, params); err == nil {
			t.Fatalf("%s accepted", name)
		}
	}
}

// A running campaign re-prices rewards earned during it, recording which
// configuration priced each; outside it the standard amounts apply.
func TestCampaignPricesRewardsInsteadOfDefaults(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	ada := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, ada, "", "", true)
	p.bookings(t, ada.actorID, 5, p.clock.Now())

	// Before any campaign: standard amounts, no campaign recorded.
	bola := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, bola, codeOf(t, p.svc, ada), "", true)
	if r := rewardOf(t, p, "customer_welcome_credit", bola.actorID); r.amount != 20_000 || r.campaign != "" {
		t.Fatalf("pre-campaign welcome = %+v", r)
	}

	p.launch(t, "BIG_BONUS", map[string]string{"audience": "CUSTOMER", "rules": "referrer_bonus=120000;customer_welcome=40000;first_booking=0"})
	chidi := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, chidi, codeOf(t, p.svc, ada), "", true)
	if r := rewardOf(t, p, "customer_welcome_credit", chidi.actorID); r.amount != 40_000 || r.campaign != "BIG_BONUS" || r.version != 1 {
		t.Fatalf("campaign welcome = %+v", r)
	}
	// A campaign amount of zero means that reward is not granted at all.
	if n := countRows(t, p.pool, `SELECT count(*) FROM reward_ledger WHERE reward_type='first_booking_credit' AND beneficiary_actor_id=$1`, chidi.actorID); n != 0 {
		t.Fatalf("zero-amount first-booking credit granted %d times", n)
	}
	p.paidJob(t, chidi.actorID, referralcontract.ActorTaxi, "drv_"+uuid.NewString(), p.clock.Now(), 150_000)
	if r := rewardOf(t, p, "customer_referral_bonus", ada.actorID); r.amount != 120_000 || r.campaign != "BIG_BONUS" {
		t.Fatalf("campaign referrer bonus = %+v", r)
	}
	// The bonus still goes through the active-referrer decision.
	p.clock.Advance(61 * time.Minute)
	p.decideAndPost(t)
	if st, _, wallet := rewardStatus(t, p.pool, "customer_referral_bonus", ada.actorID); st != "available" || wallet != "posted" {
		t.Fatalf("bonus %s/%s", st, wallet)
	}

	// After the campaign ends, rewards are standard again; a job finished
	// during the campaign but settled after it still earns campaign terms.
	during := p.clock.Now().Add(-10 * time.Minute)
	p.mustCampaign(t, "END_CAMPAIGN", "BIG_BONUS", 2, nil)
	dayo := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, dayo, codeOf(t, p.svc, ada), "", true)
	if r := rewardOf(t, p, "customer_welcome_credit", dayo.actorID); r.amount != 20_000 || r.campaign != "" {
		t.Fatalf("post-campaign welcome = %+v", r)
	}
	p.paidJob(t, dayo.actorID, referralcontract.ActorTaxi, "drv_"+uuid.NewString(), during, 150_000)
	var amounts []int64
	rows, _ := p.pool.Query(context.Background(), `SELECT amount_kobo FROM reward_ledger WHERE reward_type='customer_referral_bonus' AND campaign_code='BIG_BONUS' ORDER BY created_at`)
	for rows.Next() {
		var a int64
		_ = rows.Scan(&a)
		amounts = append(amounts, a)
	}
	rows.Close()
	if len(amounts) != 2 {
		t.Fatalf("late-settled job inside the campaign window: campaign bonuses = %v", amounts)
	}
}

func TestCampaignAudienceAndMarketMatch(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	ada := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, ada, "", "", true)
	p.launch(t, "DRIVERS_ONLY", map[string]string{"audience": "DRIVER", "rules": "driver_welcome=90000;customer_welcome=99999"})
	p.launch(t, "LAGOS_ONLY", map[string]string{"audience": "CUSTOMER", "markets": "lagos", "rules": "customer_welcome=55000"})

	lagos, abuja, unknown := newAccount(referralcontract.ActorCustomer), newAccount(referralcontract.ActorCustomer), newAccount(referralcontract.ActorCustomer)
	signUpIn(t, p.svc, lagos, codeOf(t, p.svc, ada), " Lagos ")
	signUpIn(t, p.svc, abuja, codeOf(t, p.svc, ada), "Abuja")
	signUpIn(t, p.svc, unknown, codeOf(t, p.svc, ada), "")
	if r := rewardOf(t, p, "customer_welcome_credit", lagos.actorID); r.amount != 55_000 || r.campaign != "LAGOS_ONLY" {
		t.Fatalf("lagos = %+v", r)
	}
	for _, a := range []account{abuja, unknown} {
		// The driver campaign's customer amount never applies to customers.
		if r := rewardOf(t, p, "customer_welcome_credit", a.actorID); r.amount != 20_000 || r.campaign != "" {
			t.Fatalf("%s = %+v", a.actorID, r)
		}
	}
}

func TestCampaignBudgetExhaustionFallsBackToStandard(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	ada := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, ada, "", "", true)
	// Room for exactly one ₦300 welcome credit.
	p.launch(t, "SMALL_POT", map[string]string{"audience": "CUSTOMER", "budget_kobo": "50000", "rules": "customer_welcome=30000;first_booking=default"})
	first, second := newAccount(referralcontract.ActorCustomer), newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, first, codeOf(t, p.svc, ada), "", true)
	signUp(t, p.svc, second, codeOf(t, p.svc, ada), "", true)
	if r := rewardOf(t, p, "customer_welcome_credit", first.actorID); r.campaign != "SMALL_POT" || r.amount != 30_000 {
		t.Fatalf("first = %+v", r)
	}
	if r := rewardOf(t, p, "customer_welcome_credit", second.actorID); r.campaign != "" || r.amount != 20_000 {
		t.Fatalf("second (over budget) = %+v", r)
	}
	var exhausted *time.Time
	_ = p.pool.QueryRow(context.Background(), `SELECT budget_exhausted_at FROM referral_campaigns WHERE code='SMALL_POT'`).Scan(&exhausted)
	if exhausted == nil {
		t.Fatal("exhaustion not recorded")
	}
	var spent int64
	_ = p.pool.QueryRow(context.Background(), `SELECT spent_minor FROM referral_campaign_overview WHERE id='SMALL_POT'`).Scan(&spent)
	if spent != 30_000 {
		t.Fatalf("spent = %d", spent)
	}
	// More budget clears the flag and the campaign prices rewards again.
	p.mustCampaign(t, "INCREASE_CAMPAIGN_BUDGET", "SMALL_POT", 2, map[string]string{"amount_kobo": "30000"})
	third := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, third, codeOf(t, p.svc, ada), "", true)
	if r := rewardOf(t, p, "customer_welcome_credit", third.actorID); r.campaign != "SMALL_POT" {
		t.Fatalf("after top-up = %+v", r)
	}
	_ = p.pool.QueryRow(context.Background(), `SELECT budget_exhausted_at FROM referral_campaigns WHERE code='SMALL_POT'`).Scan(&exhausted)
	if exhausted != nil {
		t.Fatal("exhaustion flag survived a budget increase")
	}
	// A rejected campaign reward returns its budget.
	if _, err := p.pool.Exec(context.Background(), `UPDATE reward_ledger SET status='rejected' WHERE beneficiary_actor_id=$1`, first.actorID); err != nil {
		t.Fatal(err)
	}
	_ = p.pool.QueryRow(context.Background(), `SELECT spent_minor FROM referral_campaign_overview WHERE id='SMALL_POT'`).Scan(&spent)
	if spent != 30_000 {
		t.Fatalf("spent after rejection = %d, want 30000 (only the third)", spent)
	}
}

func TestCampaignTermsGateReferrerRewards(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	ada := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, ada, "", "", true)
	p.bookings(t, ada.actorID, 5, p.clock.Now())
	code := "TERMS_ONLY"
	now := p.clock.Now()
	p.mustCampaign(t, "CREATE_CAMPAIGN_DRAFT", code, 0, map[string]string{"name": "Opt in", "audience": "CUSTOMER", "budget_kobo": "10000000",
		"starts_at": now.Add(-time.Hour).Format(time.RFC3339), "ends_at": now.Add(48 * time.Hour).Format(time.RFC3339),
		"rules": "referrer_bonus=200000;customer_welcome=25000", "requires_terms": "true"})
	body := "Join the campaign to earn the bigger bonus."
	p.mustCampaign(t, "PUBLISH_CAMPAIGN_TERMS", code, 1, map[string]string{"title": "Opt-in terms", "body": body, "content_sha256": referralmodels.TermsDigest(body)})
	p.mustCampaign(t, "ACTIVATE_CAMPAIGN", code, 2, nil)

	bola := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, bola, codeOf(t, p.svc, ada), "", true)
	// The referred customer's credit is never gated on terms.
	if r := rewardOf(t, p, "customer_welcome_credit", bola.actorID); r.amount != 25_000 || r.campaign != code {
		t.Fatalf("referred credit = %+v", r)
	}
	p.paidJob(t, bola.actorID, referralcontract.ActorTaxi, "drv_"+uuid.NewString(), p.clock.Now(), 150_000)
	if r := rewardOf(t, p, "customer_referral_bonus", ada.actorID); r.amount != 50_000 || r.campaign != "" {
		t.Fatalf("referrer without acceptance = %+v", r)
	}
	// Accepting a stale version is refused; the live version is recorded.
	if _, err := p.svc.AcceptCampaignTerms(context.Background(), ada.actorType, ada.actorID, code, 2); err == nil {
		t.Fatal("stale terms version accepted")
	}
	view, err := p.svc.AcceptCampaignTerms(context.Background(), ada.actorType, ada.actorID, code, 1)
	if err != nil || !view.Accepted || view.Body != body {
		t.Fatalf("accept: %+v %v", view, err)
	}
	chidi := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, chidi, codeOf(t, p.svc, ada), "", true)
	p.paidJob(t, chidi.actorID, referralcontract.ActorTaxi, "drv_"+uuid.NewString(), p.clock.Now(), 150_000)
	if n := countRows(t, p.pool, `SELECT count(*) FROM reward_ledger WHERE reward_type='customer_referral_bonus' AND campaign_code=$1 AND amount_kobo=200000`, code); n != 1 {
		t.Fatalf("accepted referrer campaign bonuses = %d", n)
	}
	if _, err := p.pool.Exec(context.Background(), `DELETE FROM referral_campaign_terms_acceptances`); err == nil {
		t.Fatal("terms acceptance deleted")
	}
}

func TestCampaignDriverRules(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	ada, chidi := newAccount(referralcontract.ActorCustomer), newAccount(referralcontract.ActorHauling)
	signUp(t, p.svc, ada, "", "", true)
	start := p.clock.Now()
	p.bookings(t, ada.actorID, 5, start)
	p.launch(t, "DRIVER_BOOST", map[string]string{"audience": "DRIVER", "rules": "driver_commission_bps=2000;driver_activation_jobs=2;driver_window_days=30;driver_welcome=70000"})
	signUp(t, p.svc, chidi, codeOf(t, p.svc, ada), "", true)
	p.approve(t, chidi, start)
	for i := 1; i <= 2; i++ {
		p.paidJob(t, "cust_"+uuid.NewString(), referralcontract.ActorHauling, chidi.actorID, start.Add(time.Duration(i)*time.Minute), 750_000)
	}
	status, counted, windowStart, windowEnd := p.trackStatus(t, "provider")
	if status != "qualified" || counted != 2 || windowEnd.Sub(*windowStart) != 30*24*time.Hour {
		t.Fatalf("track %s/%d %v..%v", status, counted, windowStart, windowEnd)
	}
	var amount, rate int64
	var campaign string
	if err := p.pool.QueryRow(context.Background(), `SELECT amount_kobo, rate_bps, campaign_code FROM reward_ledger WHERE reward_type='provider_commission' LIMIT 1`).Scan(&amount, &rate, &campaign); err != nil || amount != 150_000 || rate != 2000 || campaign != "DRIVER_BOOST" {
		t.Fatalf("commission amount=%d rate=%d campaign=%s err=%v", amount, rate, campaign, err)
	}
	if r := rewardOf(t, p, "provider_welcome_credit", chidi.actorID); r.amount != 70_000 || r.campaign != "DRIVER_BOOST" {
		t.Fatalf("driver welcome = %+v", r)
	}
}

func TestCampaignLeaderboardRanking(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	p.launch(t, "TOP_REFERRERS", map[string]string{"audience": "CUSTOMER", "rules": "referrer_bonus=50000", "leaderboard": "metric=QUALIFIED_REFERRALS;size=2;visibility=PUBLIC", "prizes": "1st: N50,000"})
	referrers := []account{newAccount(referralcontract.ActorCustomer), newAccount(referralcontract.ActorCustomer), newAccount(referralcontract.ActorCustomer)}
	for i, r := range referrers {
		signUp(t, p.svc, r, "", "", true)
		// Referrer i brings in i+1 customers who each book once.
		for j := 0; j <= i; j++ {
			c := newAccount(referralcontract.ActorCustomer)
			signUp(t, p.svc, c, codeOf(t, p.svc, r), "", true)
			p.paidJob(t, c.actorID, referralcontract.ActorTaxi, "drv_"+uuid.NewString(), p.clock.Now(), 10_000)
		}
	}
	board, err := p.svc.CampaignLeaderboard(context.Background(), referrers[0].actorType, referrers[0].actorID, "TOP_REFERRERS")
	if err != nil {
		t.Fatal(err)
	}
	if len(board.Entries) != 2 || board.Entries[0].Metric != 3 || board.Entries[1].Metric != 2 || board.Entries[0].Rank != 1 {
		t.Fatalf("board = %+v", board)
	}
	top := codeOf(t, p.svc, referrers[2])
	if board.Entries[0].Display != referralmodels.MaskCode(top) || strings.Contains(board.Entries[0].Display, top) || board.Entries[0].PersonID != "" {
		t.Fatalf("app entry not masked: %+v", board.Entries[0])
	}
	admin, err := p.svc.AdminCampaignLeaderboard(context.Background(), "TOP_REFERRERS")
	if err != nil || admin.Entries[0].PersonID == "" {
		t.Fatalf("admin board %+v %v", admin, err)
	}
	// REWARD_KOBO ranks by campaign-priced referrer earnings instead.
	p.mustCampaign(t, "PAUSE_CAMPAIGN", "TOP_REFERRERS", 2, nil)
	p.mustCampaign(t, "UPDATE_CAMPAIGN_DRAFT", "TOP_REFERRERS", 3, map[string]string{"leaderboard": "metric=REWARD_KOBO;visibility=HQ_ONLY"})
	p.mustCampaign(t, "ACTIVATE_CAMPAIGN", "TOP_REFERRERS", 4, nil)
	if _, err := p.svc.CampaignLeaderboard(context.Background(), referrers[0].actorType, referrers[0].actorID, "TOP_REFERRERS"); err == nil {
		t.Fatal("HQ-only leaderboard shown in the app")
	}
	admin, err = p.svc.AdminCampaignLeaderboard(context.Background(), "TOP_REFERRERS")
	if err != nil || len(admin.Entries) != 2 || admin.Entries[0].Metric != 150_000 || admin.Metric != "REWARD_KOBO" {
		t.Fatalf("reward board %+v %v", admin, err)
	}

	// The admin projection: a header plus pages of ten "<rank>:<person>:<metric>".
	ctx := context.Background()
	tx, err := p.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	header, err := adminresources.Source().Read(ctx, tx, "campaign-leaderboards", "TOP_REFERRERS", false)
	if err != nil || adminowner.ValidateResource(header, adminowner.ReferralProfile().Definitions["campaign-leaderboards"]) != nil {
		t.Fatalf("header %+v %v", header, err)
	}
	counters := map[string]int64{}
	for _, c := range header.Counters {
		if c.Value != nil {
			counters[c.Name] = *c.Value
		}
	}
	if counters["entries"] != 2 || counters["leaderboard_size"] != 2 || counters["pages"] != 1 {
		t.Fatalf("header counters %v", counters)
	}
	page, err := adminresources.Source().Read(ctx, tx, "campaign-leaderboard-pages", "TOP_REFERRERS:1", false)
	if err != nil || adminowner.ValidateResource(page, adminowner.ReferralProfile().Definitions["campaign-leaderboard-pages"]) != nil {
		t.Fatalf("page %+v %v", page, err)
	}
	want := map[string]string{"metric": "REWARD_KOBO", "entry_01": "1:" + admin.Entries[0].PersonID + ":150000", "entry_02": "2:" + admin.Entries[1].PersonID + ":100000", "entry_03": ""}
	for _, d := range page.Dimensions {
		expected, check := want[d.Name]
		got := ""
		if d.Value != nil {
			got = *d.Value
		}
		if check && got != expected {
			t.Fatalf("%s = %q, want %q", d.Name, got, expected)
		}
	}
	if _, err := adminresources.Source().Read(ctx, tx, "campaign-leaderboard-pages", "TOP_REFERRERS:2", false); err == nil {
		t.Fatal("a page beyond the leaderboard size exists")
	}
	performance, err := adminresources.Source().Read(ctx, tx, "campaign-performance", "TOP_REFERRERS", false)
	if err != nil || adminowner.ValidateResource(performance, adminowner.ReferralProfile().Definitions["campaign-performance"]) != nil {
		t.Fatalf("performance %+v %v", performance, err)
	}
	for _, c := range performance.Counters {
		if c.Name == "referrals_qualified" && (c.Value == nil || *c.Value != 6) {
			t.Fatalf("qualified referrals %+v", c)
		}
	}
	for _, kind := range []string{"campaign-performance", "campaign-leaderboard-pages"} {
		ref := "TOP_REFERRERS"
		if kind == "campaign-leaderboard-pages" {
			ref += ":1"
		}
		if _, err := adminresources.Source().Binding(ctx, tx, kind, ref); err != nil {
			t.Fatalf("binding %s: %v", kind, err)
		}
	}
}

func TestCampaignScheduler(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	now := p.clock.Now()
	p.mustCampaign(t, "CREATE_CAMPAIGN_DRAFT", "AUTO_RUN", 0, map[string]string{"name": "Auto", "audience": "BOTH", "budget_kobo": "100",
		"starts_at": now.Add(time.Hour).Format(time.RFC3339), "ends_at": now.Add(3 * time.Hour).Format(time.RFC3339)})
	p.mustCampaign(t, "SCHEDULE_CAMPAIGN", "AUTO_RUN", 1, nil)
	if started, ended, err := p.svc.RunCampaignSchedule(context.Background(), 10); err != nil || started+ended != 0 {
		t.Fatalf("early pass started=%d ended=%d %v", started, ended, err)
	}
	p.clock.Advance(90 * time.Minute)
	if started, _, err := p.svc.RunCampaignSchedule(context.Background(), 10); err != nil || started != 1 {
		t.Fatalf("start pass %d %v", started, err)
	}
	var startedAt time.Time
	if err := p.pool.QueryRow(context.Background(), `SELECT started_at FROM referral_campaign_periods WHERE campaign_code='AUTO_RUN'`).Scan(&startedAt); err != nil || !startedAt.Equal(now.Add(time.Hour)) {
		t.Fatalf("period starts at the campaign's start: %v %v", startedAt, err)
	}
	p.clock.Advance(5 * time.Hour)
	if _, ended, err := p.svc.RunCampaignSchedule(context.Background(), 10); err != nil || ended != 1 {
		t.Fatalf("end pass %d %v", ended, err)
	}
	var status string
	var endedAt time.Time
	_ = p.pool.QueryRow(context.Background(), `SELECT c.status, p.ended_at FROM referral_campaigns c JOIN referral_campaign_periods p ON p.campaign_code=c.code WHERE c.code='AUTO_RUN'`).Scan(&status, &endedAt)
	if status != "ENDED" || !endedAt.Equal(now.Add(3*time.Hour)) || campaignVersion(t, p, "AUTO_RUN") != 4 {
		t.Fatalf("status=%s ended=%v version=%d", status, endedAt, campaignVersion(t, p, "AUTO_RUN"))
	}
}

// The HQ path: campaign commands go through the owner's immutable command
// ledger against the programme subject, with HQ approvals where declared,
// and campaigns read back through the privacy-minimized projection.
func TestCampaignAdminCommandsThroughOwnerLedger(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	ctx := context.Background()
	staff := "marketing-lead-" + uuid.NewString()
	for _, permission := range []string{"referral.campaign.manage", "referral.programmes.read", "referral.campaigns.read"} {
		if _, err := p.pool.Exec(ctx, `INSERT INTO referral_admin_staff_grants(id,staff_ref,permission,granted_by,approval_ref) VALUES($1,$2,$3,'test-owner','test-only-approval')`, uuid.NewString(), staff, permission); err != nil {
			t.Fatal(err)
		}
	}
	scope := adminpolicy.Scope{Product: "karryam", Market: "TEST-MARKET", Zone: "TEST-ZONE", Organization: "TEST-ORGANIZATION", Tenant: "TEST-TENANT"}
	spec := admincommands.Spec()
	policy := policyfixture.New(t, scope, spec.Owner, spec.Capability, spec.Contract)
	policy.Document.ID = "campaigns-" + uuid.NewString()
	rule := policy.Document.Rules[0]
	rule.Capability, rule.Permission = spec.ReadCapability, spec.ReadCapability
	policy.Document.Rules = append(policy.Document.Rules, rule)
	policy.Sign(t)
	issuer := contextfixture.New(t, spec.Owner)
	contexts := &admincontext.Store{DB: p.pool, Authority: issuer.Authority, Reader: adminresources.Source()}
	tx, err := p.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	binding, err := adminresources.Source().Binding(ctx, tx, "programmes", programmeID)
	_ = tx.Rollback(ctx)
	if err != nil {
		t.Fatal(err)
	}
	approval := issuer.Approval("campaigns-"+uuid.NewString(), "programmes", programmeID, spec.Capability, binding, scope)
	approval.Capabilities = append(approval.Capabilities, spec.ReadCapability)
	if err = contexts.Import(ctx, issuer.Sign(t, approval), time.Now()); err != nil {
		t.Fatal(err)
	}
	actor := adminpolicy.Actor{Product: "karryam", Staff: staff, Roles: []string{"staff"}, Permissions: []string{spec.Capability, spec.ReadCapability}, Markets: []string{scope.Market}, Zones: []string{scope.Zone}, Organizations: []string{scope.Organization}, Tenants: []string{scope.Tenant}}
	service := &admincommand.Service{Spec: spec, DB: p.pool, Policy: policy.Engine, Contexts: contexts, Executor: admincommands.Executor{Referral: p.svc}, WriteEnabled: true, ReadEnabled: true}
	// The decision ledger is append-only and survives test truncation, so
	// each run uses its own campaign code (the ledger's version key).
	code := "HQ_" + strings.ToUpper(strings.ReplaceAll(uuid.NewString(), "-", "")[:12])
	command := func(action string, version int64, params map[string]string) admincommand.Command {
		if params == nil {
			params = map[string]string{}
		}
		return admincommand.Command{ContractVersion: spec.Contract, OperationID: uuid.NewString(), SubjectKind: "programmes", SubjectID: programmeID, CaseRef: code, Action: action, ExpectedVersion: version, IdempotencyKey: uuid.NewString(), ReasonCode: "MARKETING_PLAN", Params: params, RequestedAt: time.Now().UTC().Add(-time.Second)}
	}
	approve := func(c admincommand.Command) admincommand.Command {
		c.Approval = &admincommand.Approval{ApprovalID: uuid.NewString(), ApproverRef: "marketing-manager", IntentDigest: c.IntentDigest(actor.Staff, "case-1", scope), ApprovedAt: time.Now().UTC().Add(-time.Second)}
		return c
	}
	now := time.Now().UTC().Truncate(time.Second)
	create := command("CREATE_CAMPAIGN_DRAFT", 0, map[string]string{"name": "HQ campaign", "audience": "BOTH", "budget_kobo": "100000",
		"starts_at": now.Add(-time.Minute).Format(time.RFC3339), "ends_at": now.Add(24 * time.Hour).Format(time.RFC3339)})
	receipt, err := service.Execute(ctx, actor, "case-1", scope, create)
	if err != nil || receipt.PriorState != "NONE" || receipt.ResultingState != "DRAFT" || receipt.RecordedVersion != 1 {
		t.Fatalf("create receipt %+v %v", receipt, err)
	}
	// Replay returns the original receipt without a second campaign.
	if again, err := service.Execute(ctx, actor, "case-1", scope, create); err != nil || again.DecisionID != receipt.DecisionID {
		t.Fatalf("replay %+v %v", again, err)
	}
	// Terms travel as a multi-line text block.
	body := strings.Repeat("Clause.\n", 400)
	body = strings.TrimSpace(body)
	terms := command("PUBLISH_CAMPAIGN_TERMS", 1, map[string]string{"title": "HQ terms", "body": body, "content_sha256": referralmodels.TermsDigest(body)})
	if receipt, err = service.Execute(ctx, actor, "case-1", scope, terms); err != nil || receipt.RecordedVersion != 2 {
		t.Fatalf("terms %+v %v", receipt, err)
	}
	// Activation without an HQ approval is refused before the owner runs.
	if _, err = service.Execute(ctx, actor, "case-1", scope, command("ACTIVATE_CAMPAIGN", 2, nil)); !errors.Is(err, admincommand.ErrInvalid) {
		t.Fatalf("unapproved activation: %v", err)
	}
	selfApproved := approve(command("ACTIVATE_CAMPAIGN", 2, nil))
	selfApproved.Approval.ApproverRef = actor.Staff
	if _, err = service.Execute(ctx, actor, "case-1", scope, selfApproved); err == nil {
		t.Fatal("self-approved activation accepted")
	}
	if receipt, err = service.Execute(ctx, actor, "case-1", scope, approve(command("ACTIVATE_CAMPAIGN", 2, nil))); err != nil || receipt.ResultingState != "ACTIVE" || receipt.ApprovalID == "" {
		t.Fatalf("approved activation %+v %v", receipt, err)
	}
	if _, err = service.Execute(ctx, actor, "case-1", scope, command("INCREASE_CAMPAIGN_BUDGET", 3, map[string]string{"amount_kobo": "5000"})); !errors.Is(err, admincommand.ErrInvalid) {
		t.Fatalf("unapproved budget increase: %v", err)
	}
	if receipt, err = service.Execute(ctx, actor, "case-1", scope, command("PAUSE_CAMPAIGN", 3, nil)); err != nil || receipt.ResultingState != "PAUSED" {
		t.Fatalf("pause %+v %v", receipt, err)
	}
	// An illegal transition is a domain refusal, not a version conflict.
	if _, err = service.Execute(ctx, actor, "case-1", scope, command("PAUSE_CAMPAIGN", 4, nil)); !errors.Is(err, admincommand.ErrConflict) && !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("double pause: %v", err)
	}
	history, err := service.History(ctx, actor, "case-1", scope, "programmes", programmeID)
	mine := 0
	for _, d := range history.Decisions {
		if d.CaseRef == code {
			mine++
		}
	}
	if err != nil || mine != 4 || history.CurrentState != "ACTIVE" {
		t.Fatalf("history %+v %v", history, err)
	}

	// The read projection: label, codes, digests, counters, timeline.
	tx, err = p.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	resource, err := adminresources.Source().Read(ctx, tx, "campaigns", code, true)
	if err != nil {
		t.Fatal(err)
	}
	if err := adminowner.ValidateResource(resource, adminowner.ReferralProfile().Definitions["campaigns"], true); err != nil {
		t.Fatalf("campaign projection violates the contract: %v %+v", err, resource)
	}
	if resource.Label == nil || *resource.Label != "HQ campaign" || *resource.Status != "PAUSED" || *resource.SourceVersion != 4 || len(resource.Timeline) != 4 {
		t.Fatalf("campaign resource %+v", resource)
	}
	for _, d := range resource.Dimensions {
		if d.Name == "terms_sha256" && (d.Value == nil || *d.Value != referralmodels.TermsDigest(body)) {
			t.Fatalf("terms digest %+v", d)
		}
	}
	board, err := adminresources.Source().Read(ctx, tx, "campaign-leaderboards", code, false)
	if err != nil {
		t.Fatal(err)
	}
	if err := adminowner.ValidateResource(board, adminowner.ReferralProfile().Definitions["campaign-leaderboards"]); err != nil {
		t.Fatalf("leaderboard projection violates the contract: %v", err)
	}
	perf, err := adminresources.Source().Read(ctx, tx, "campaign-performance", code, false)
	if err != nil || adminowner.ValidateResource(perf, adminowner.ReferralProfile().Definitions["campaign-performance"]) != nil {
		t.Fatalf("performance projection %+v %v", perf, err)
	}
	firstPage, err := adminresources.Source().Read(ctx, tx, "campaign-leaderboard-pages", code+":1", false)
	if err != nil || adminowner.ValidateResource(firstPage, adminowner.ReferralProfile().Definitions["campaign-leaderboard-pages"]) != nil {
		t.Fatalf("leaderboard page projection %+v %v", firstPage, err)
	}
	programme, err := adminresources.Source().Read(ctx, tx, "programmes", programmeID, false)
	if err != nil || adminowner.ValidateResource(programme, adminowner.ReferralProfile().Definitions["programmes"]) != nil {
		t.Fatalf("programme projection %+v %v", programme, err)
	}
}

func TestCampaignAppRoutesOverHTTP(t *testing.T) {
	p := newProgramme(t)
	ensureProgramme(t, p)
	customerSecret := []byte("customer-secret")
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(httpx.ErrorHandler())
	referralhttp.RegisterPublicRoutes(router.Group("/api/v1/referrals"), referralhttp.PublicOptions{Service: p.svc, CustomerTokenSecret: customerSecret})
	ada := newAccount(referralcontract.ActorCustomer)
	signUp(t, p.svc, ada, "", "", true)
	now := p.clock.Now()
	p.mustCampaign(t, "CREATE_CAMPAIGN_DRAFT", "APP_CAMPAIGN", 0, map[string]string{"name": "App campaign", "audience": "CUSTOMER", "budget_kobo": "1000",
		"starts_at": now.Add(-time.Hour).Format(time.RFC3339), "ends_at": now.Add(time.Hour).Format(time.RFC3339), "headline": "Refer and win",
		"leaderboard": "visibility=PUBLIC", "requires_terms": "true"})
	body := "Terms body"
	p.mustCampaign(t, "PUBLISH_CAMPAIGN_TERMS", "APP_CAMPAIGN", 1, map[string]string{"title": "T", "body": body, "content_sha256": referralmodels.TermsDigest(body)})
	p.mustCampaign(t, "ACTIVATE_CAMPAIGN", "APP_CAMPAIGN", 2, nil)
	p.launch(t, "DRIVER_THING", map[string]string{"audience": "DRIVER"})

	token, err := sharedauth.NewTokenSigner(customerSecret).Sign(sharedauth.Claims{Subject: ada.actorID, Role: "customer", Service: "customer", SessionID: "s", Type: sharedauth.TokenTypeAccess, IssuedAt: time.Now().Unix(), ExpiresAt: time.Now().Add(time.Hour).Unix()})
	if err != nil {
		t.Fatal(err)
	}
	do := func(method, path, payload string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(method, path, bytes.NewBufferString(payload))
		req.Header.Set("Authorization", "Bearer "+token)
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		return rec
	}
	rec := do(http.MethodGet, "/api/v1/referrals/campaigns", "")
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), "APP_CAMPAIGN") || strings.Contains(rec.Body.String(), "DRIVER_THING") || !strings.Contains(rec.Body.String(), "Refer and win") {
		t.Fatalf("list: %d %s", rec.Code, rec.Body.String())
	}
	if rec = do(http.MethodGet, "/api/v1/referrals/campaigns/APP_CAMPAIGN/terms", ""); rec.Code != 200 || !strings.Contains(rec.Body.String(), `"accepted":false`) {
		t.Fatalf("terms: %d %s", rec.Code, rec.Body.String())
	}
	if rec = do(http.MethodPost, "/api/v1/referrals/campaigns/APP_CAMPAIGN/terms/acceptance", `{"terms_version":1}`); rec.Code != 200 || !strings.Contains(rec.Body.String(), `"accepted":true`) {
		t.Fatalf("accept: %d %s", rec.Code, rec.Body.String())
	}
	if rec = do(http.MethodPost, "/api/v1/referrals/campaigns/APP_CAMPAIGN/terms/acceptance", `{}`); rec.Code != 400 {
		t.Fatalf("accept without version: %d", rec.Code)
	}
	if rec = do(http.MethodGet, "/api/v1/referrals/campaigns/APP_CAMPAIGN/leaderboard", ""); rec.Code != 200 || !strings.Contains(rec.Body.String(), `"entries":[]`) {
		t.Fatalf("leaderboard: %d %s", rec.Code, rec.Body.String())
	}
	if rec = do(http.MethodGet, "/api/v1/referrals/campaigns/DRIVER_THING/terms", ""); rec.Code != 404 {
		t.Fatalf("other audience's campaign: %d", rec.Code)
	}
	req := httptest.NewRequest(http.MethodGet, "/api/v1/referrals/campaigns", nil)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != 401 {
		t.Fatalf("unauthenticated: %d", rec.Code)
	}
}
