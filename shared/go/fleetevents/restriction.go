package fleetevents

import (
	"context"
	"strings"
)

// Restriction subjects, matching the authority-restriction projections the
// Dispatch, Taxi and Hauling services already enforce at candidate and
// execution commit time.
const (
	SubjectOrganization = "ORGANIZATION"
	// SubjectProvider with a membership ID as the reference is how a
	// membership is restricted: the execution gates check
	// {PROVIDER, organizationMembershipId} scoped to the organization, so a
	// suspended membership blocks that organization's work without blocking
	// the provider's own independent work.
	SubjectProvider = "PROVIDER"
	SubjectAsset    = "ASSET"
)

// Restriction states.
const (
	StateApplied = "APPLIED"
	StateCleared = "CLEARED"
)

// RestrictionDecision is what a Fleet eligibility event means for an
// execution service's restriction projection.
type RestrictionDecision struct {
	OrganizationID   string
	SubjectType      string
	SubjectReference string
	State            string
	ReasonCode       string
	// OperationReference is derived from the event ID, so a redelivery maps to
	// the same restriction operation and is deduplicated by the projection.
	OperationReference string
	SourceReference    string
	SourceVersion      int64
}

// Why an eligibility event changes nothing.
const (
	SkipNotEligibilityEvent = "NOT_ELIGIBILITY_EVENT"
	SkipNoStateChange       = "NO_STATE_CHANGE"
	SkipOtherCategory       = "OTHER_SERVICE_CATEGORY"
	SkipNoPlatformReference = "NO_PLATFORM_REFERENCE"
	SkipNoOrganization      = "NO_ORGANIZATION"
)

var organizationApplied = map[string]string{
	"SUSPENDED": "ORGANIZATION_SUSPENDED", "RESTRICTED": "ORGANIZATION_RESTRICTED",
	"CLOSING_STARTED": "ORGANIZATION_CLOSING", "CLOSED": "ORGANIZATION_CLOSED",
}
var organizationCleared = map[string]bool{
	"ACTIVE": true, "ACTIVATED": true, "REACTIVATED": true, "REINSTATED": true,
}
var membershipApplied = map[string]string{
	"SUSPENDED": "MEMBERSHIP_SUSPENDED", "REMOVED": "MEMBERSHIP_ENDED", "ENDING": "MEMBERSHIP_ENDING",
	"ENDED": "MEMBERSHIP_ENDED", "EXPIRED": "MEMBERSHIP_ENDED", "CANCELLED": "MEMBERSHIP_ENDED",
	"INACTIVE": "MEMBERSHIP_INACTIVE",
}
var membershipCleared = map[string]bool{"ACTIVE": true, "ACTIVATED": true, "REACTIVATED": true}
var assetApplied = map[string]string{
	"BLOCKED": "ASSET_BLOCKED", "RESTRICTED": "ASSET_RESTRICTED", "RETIRED": "ASSET_RETIRED",
	"ARCHIVED": "ASSET_RETIRED",
}
var assetCleared = map[string]bool{
	"ACTIVE": true, "AVAILABLE": true, "UNBLOCKED": true, "RETURNED_TO_SERVICE": true, "RESTRICTION_CLEARED": true,
}

// RestrictionFor maps a Fleet event onto a restriction change for a service
// whose provider category is category ("DISPATCH", "TAXI", "HAULING").
//
// It returns ok=false with a skip reason when the event changes nothing for
// this service. It never guesses an identifier: an asset event without a
// platform vehicle reference is skipped, because a restriction keyed on
// Fleet's own asset ID would block nothing and look as if it did.
func RestrictionFor(env Envelope, category string) (RestrictionDecision, string, bool) {
	name := env.Name()
	family, verb := classify(name)
	if family == "" {
		return RestrictionDecision{}, SkipNotEligibilityEvent, false
	}
	status := strings.ToUpper(env.DataString("status", "newStatus", "toStatus"))
	if verb != "" && verb != "status_changed" && verb != "changed" && verb != "membership_changed" {
		status = strings.ToUpper(verb)
	}
	if other := strings.ToUpper(env.DataString("serviceCategory", "category")); other != "" && category != "" && !sameCategory(other, category) {
		return RestrictionDecision{}, SkipOtherCategory, false
	}
	decision := RestrictionDecision{
		OrganizationID:     env.OrganizationID,
		OperationReference: "fleet-event:" + env.EventID,
		SourceReference:    env.EventID,
		SourceVersion:      env.Aggregate.Version,
	}
	var applied map[string]string
	var cleared map[string]bool
	switch family {
	case "organization":
		applied, cleared = organizationApplied, organizationCleared
		decision.SubjectType = SubjectOrganization
		decision.SubjectReference = env.OrganizationID
		if decision.SubjectReference == "" && strings.EqualFold(env.Aggregate.Type, "organization") {
			decision.SubjectReference = env.Aggregate.ID
		}
		if decision.OrganizationID == "" {
			decision.OrganizationID = decision.SubjectReference
		}
	case "membership":
		applied, cleared = membershipApplied, membershipCleared
		decision.SubjectType = SubjectProvider
		decision.SubjectReference = env.DataString("membershipId", "organizationMembershipId")
		if decision.SubjectReference == "" {
			decision.SubjectReference = env.Aggregate.ID
		}
	case "asset":
		applied, cleared = assetApplied, assetCleared
		decision.SubjectType = SubjectAsset
		decision.SubjectReference = env.DataString("platformVehicleReference", "platformVehicleId",
			"vehicleReference", "vehicleId", "truckId")
		if decision.SubjectReference == "" {
			return RestrictionDecision{}, SkipNoPlatformReference, false
		}
	}
	if decision.OrganizationID == "" {
		return RestrictionDecision{}, SkipNoOrganization, false
	}
	if reason, ok := applied[status]; ok {
		decision.State = StateApplied
		decision.ReasonCode = reason
	} else if cleared[status] {
		decision.State = StateCleared
		decision.ReasonCode = "FLEET_" + status
	} else {
		return RestrictionDecision{}, SkipNoStateChange, false
	}
	if code := env.DataString("reasonCode"); code != "" && decision.State == StateApplied {
		decision.ReasonCode = code
	}
	return decision, "", true
}

// classify returns the event family and the verb after it.
func classify(name string) (string, string) {
	for _, family := range []struct{ prefix, family string }{
		{"organization.provider.", "membership"},
		{"provider_membership.", "membership"},
		{"organization.asset.", "asset"},
		{"provider_asset.", "asset"},
		{"asset.", "asset"},
		{"organization.", "organization"},
	} {
		if verb, ok := strings.CutPrefix(name, family.prefix); ok && verb != "" && !strings.Contains(verb, ".") {
			return family.family, verb
		}
	}
	return "", ""
}

func sameCategory(a, b string) bool {
	norm := func(v string) string {
		v = strings.ToUpper(strings.TrimSpace(v))
		if v == "HAULAGE" {
			return "HAULING"
		}
		return v
	}
	return norm(a) == norm(b)
}

// RestrictionApplier writes one decision into a service's restriction
// projection. It returns nil when clearing a restriction that never existed
// (nothing to clear), and a Permanent error for a decision the projection
// can never accept.
type RestrictionApplier func(ctx context.Context, decision RestrictionDecision) error

// RestrictionProcessor is the Processor the Dispatch, Taxi and Hauling
// receivers share: eligibility events become restriction changes, everything
// else is accepted and ignored.
func RestrictionProcessor(category string, apply RestrictionApplier) Processor {
	return func(ctx context.Context, env Envelope) (string, error) {
		decision, reason, ok := RestrictionFor(env, category)
		if !ok {
			return OutcomeIgnored + ":" + reason, nil
		}
		if err := apply(ctx, decision); err != nil {
			return "", err
		}
		return OutcomeApplied + ":" + decision.SubjectType + ":" + decision.State, nil
	}
}
