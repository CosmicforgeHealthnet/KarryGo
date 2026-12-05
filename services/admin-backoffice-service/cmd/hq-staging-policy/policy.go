package main

import (
	"errors"
	"sort"
	"time"

	"cosmicforge/logistics/services/admin-backoffice-service/internal/bridge"
	"cosmicforge/logistics/shared/go/adminpolicy"
)

// Options are the operator-chosen parts of the staging policy. Everything
// else (which capabilities exist, their owners and contracts) comes from the
// Bridge itself, so the policy cannot drift from what the Bridge checks.
type Options struct {
	ID, Environment, ApprovalReference, KeyID string
	Version                                   int64
	EffectiveAt, ExpiresAt                    time.Time
	Scopes                                    []adminpolicy.Scope
	Purposes                                  []string
	MediaMaxGrantSeconds                      int
	Analytics                                 *adminpolicy.Disclosure
}

// HQRole is the role Centralized Admin sends. It is recorded on each rule for
// readers of the policy; roles never authorize or deny.
const HQRole = "hq_staff"

// Build returns an APPROVED document enabling every Bridge capability for the
// given scopes and purposes.
func Build(o Options) (adminpolicy.Document, error) {
	if o.ApprovalReference == "" || len(o.Scopes) == 0 || len(o.Purposes) == 0 {
		return adminpolicy.Document{}, errors.New("approval-reference, scopes and purposes are required")
	}
	bindings, err := bridge.PolicyBindings()
	if err != nil {
		return adminpolicy.Document{}, err
	}
	owners := map[string]bool{}
	doc := adminpolicy.Document{SchemaVersion: 1, ID: o.ID, Version: o.Version, State: "APPROVED", Environment: o.Environment, ApprovalReference: o.ApprovalReference, EffectiveAt: o.EffectiveAt.UTC(), ExpiresAt: o.ExpiresAt.UTC(), Analytics: o.Analytics}
	for _, b := range bindings {
		owners[b.Owner] = true
		doc.Rules = append(doc.Rules, adminpolicy.Rule{
			Capability:     b.Capability,
			Owner:          b.Owner,
			Permission:     b.Capability,
			Roles:          []string{HQRole},
			Purposes:       append([]string(nil), o.Purposes...),
			SourceContract: b.SourceContract,
			// Owners resolve canonical scope from their own records; these
			// labels document that the owner, not the policy, supplies them.
			CanonicalFields: map[string]string{"market": "OWNER_CANONICAL_MARKET", "zone": "OWNER_CANONICAL_ZONE", "organization": "OWNER_CANONICAL_ORGANIZATION", "tenant": "OWNER_CANONICAL_TENANT"},
			Privacy:         "OWNER_MINIMIZED",
			Scopes:          append([]adminpolicy.Scope(nil), o.Scopes...),
		})
	}
	for owner := range owners {
		doc.ApprovedOwners = append(doc.ApprovedOwners, owner)
	}
	sort.Strings(doc.ApprovedOwners)
	if o.MediaMaxGrantSeconds > 0 {
		doc.Media = &adminpolicy.MediaDisclosure{MaxGrantSeconds: o.MediaMaxGrantSeconds, SourceCapabilities: bridge.MediaSourceCapabilities()}
	}
	return doc, nil
}
