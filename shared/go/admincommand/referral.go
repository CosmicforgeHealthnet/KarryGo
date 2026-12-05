package admincommand

// ReferralSpec contains only transitions already owned by Referral's native
// programme state machines. Paid reward reversal creates a Referral ledger
// take-back; Wallet remains the authority that posts the financial effect.
func ReferralSpec() Spec {
	return Spec{Owner: "referral-service", Domain: "referral", Segment: "referral", Contract: "referral.admin-command.v1", Capability: "referral.admin.command.execute", ReadCapability: "referral.admin.command.read", ApproveCapability: "referral.admin.command.approve", Actions: map[string]ActionSpec{
		"FREEZE_PERSON":       {SubjectKinds: kinds("persons"), VersionOf: VersionSubject},
		"CLEAR_PERSON":        {SubjectKinds: kinds("persons"), RequiresApproval: true, VersionOf: VersionSubject},
		"BLOCK_PERSON":        {SubjectKinds: kinds("persons"), RequiresApproval: true, VersionOf: VersionSubject, Params: map[string]ParamSpec{"reverse_paid": enum(false, "false", "true")}},
		"FREEZE_REFERRAL":     {SubjectKinds: kinds("referrals"), VersionOf: VersionSubject},
		"CLEAR_REFERRAL":      {SubjectKinds: kinds("referrals"), RequiresApproval: true, VersionOf: VersionSubject},
		"DISQUALIFY_REFERRAL": {SubjectKinds: kinds("referrals"), RequiresApproval: true, VersionOf: VersionSubject, Params: map[string]ParamSpec{"reverse_paid": enum(false, "false", "true")}},
		"RESOLVE_FRAUD_FLAG":  {SubjectKinds: kinds("fraud-flags"), RequiresApproval: true, VersionOf: VersionSubject, Params: map[string]ParamSpec{"outcome": enum(true, "CLEARED", "UPHELD")}},
		"REVERSE_REWARD":      {SubjectKinds: kinds("rewards"), RequiresApproval: true, VersionOf: VersionSubject},

		// Campaigns. The subject is the referral programme; the campaign code
		// is the case (case_ref), fenced on the campaign's own administrative
		// version (0 creates it). One signed programme context therefore
		// governs every campaign. Going live, an early end and more budget
		// need an independent HQ approval; drafting, terms, pausing,
		// resuming the already-approved configuration and cancelling a
		// campaign that never ran do not.
		"CREATE_CAMPAIGN_DRAFT":    {SubjectKinds: kinds("programmes"), RequiresCase: true, VersionOf: VersionCase, Params: campaignConfigParams(true)},
		"UPDATE_CAMPAIGN_DRAFT":    {SubjectKinds: kinds("programmes"), RequiresCase: true, VersionOf: VersionCase, Params: campaignConfigParams(false)},
		"PUBLISH_CAMPAIGN_TERMS":   {SubjectKinds: kinds("programmes"), RequiresCase: true, VersionOf: VersionCase, Params: map[string]ParamSpec{"title": {Kind: ParamText, Required: true, Max: 160}, "body": {Kind: ParamTextBlock, Required: true, Max: MaxTextBlock}, "content_sha256": {Kind: ParamText, Required: true, Max: 64}, "requires_acceptance": enum(false, "false", "true")}},
		"SCHEDULE_CAMPAIGN":        {SubjectKinds: kinds("programmes"), RequiresCase: true, RequiresApproval: true, VersionOf: VersionCase},
		"ACTIVATE_CAMPAIGN":        {SubjectKinds: kinds("programmes"), RequiresCase: true, RequiresApproval: true, VersionOf: VersionCase},
		"PAUSE_CAMPAIGN":           {SubjectKinds: kinds("programmes"), RequiresCase: true, VersionOf: VersionCase},
		"RESUME_CAMPAIGN":          {SubjectKinds: kinds("programmes"), RequiresCase: true, VersionOf: VersionCase},
		"END_CAMPAIGN":             {SubjectKinds: kinds("programmes"), RequiresCase: true, RequiresApproval: true, VersionOf: VersionCase},
		"CANCEL_CAMPAIGN":          {SubjectKinds: kinds("programmes"), RequiresCase: true, VersionOf: VersionCase},
		"INCREASE_CAMPAIGN_BUDGET": {SubjectKinds: kinds("programmes"), RequiresCase: true, RequiresApproval: true, VersionOf: VersionCase, Params: map[string]ParamSpec{"amount_kobo": {Kind: ParamUint, Required: true}}},
	}}
}

// campaignConfigParams is the compact campaign configuration encoding. Every
// value is a bounded single line; structured fields use small grammars that
// the Referral owner parses and validates:
//
//	markets      "ALL" or "lagos,abuja,cross-river"
//	starts_at    RFC 3339 instant, e.g. "2026-12-20T00:00:00Z" (also ends_at)
//	rules        "referrer_bonus=100000;customer_welcome=30000;first_booking=20000;
//	              driver_welcome=50000;driver_commission_bps=1500;
//	              driver_activation_jobs=3;driver_window_days=120;
//	              milestone5=200000;milestone10=1000000" (kobo; any subset;
//	              "key=default" restores the standard amount)
//	images       "asset:<media id>,asset:<media id>,url:https://..." or "none"
//	leaderboard  "metric=QUALIFIED_REFERRALS|REWARD_KOBO;size=1..50;visibility=PUBLIC|HQ_ONLY"
func campaignConfigParams(create bool) map[string]ParamSpec {
	text := func(max int) ParamSpec { return ParamSpec{Kind: ParamText, Required: false, Max: max} }
	out := map[string]ParamSpec{
		"name":           text(120),
		"description":    text(512),
		"audience":       enum(false, "CUSTOMER", "DRIVER", "BOTH"),
		"markets":        text(400),
		"starts_at":      text(25),
		"ends_at":        text(25),
		"rules":          text(512),
		"headline":       text(120),
		"body":           text(512),
		"images":         text(512),
		"share_message":  text(280),
		"leaderboard":    text(96),
		"prizes":         text(512),
		"requires_terms": enum(false, "false", "true"),
	}
	if create {
		for _, key := range []string{"name", "audience", "starts_at", "ends_at"} {
			p := out[key]
			p.Required = true
			out[key] = p
		}
		out["budget_kobo"] = ParamSpec{Kind: ParamUint, Required: true}
	}
	return out
}
