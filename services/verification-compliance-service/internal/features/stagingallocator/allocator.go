// Package stagingallocator lets the staging HQ see and decide every
// verification record without a person signing each one by hand.
//
// Every record HQ reads or decides needs a source-owner authorization context
// (admincontext): an owner-signed statement that ties the live record to a
// scope. On production a person signs each one. On STAGING ONLY this worker
// signs them automatically with a staging owner key, then imports them through
// the same admincontext.Store checks as a hand-signed one (live fingerprint,
// source contract and canonical links must match). It is off unless the
// service declares APP_ENV=staging and the staging key file is configured.
package stagingallocator

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/admincontext"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"cosmicforge/logistics/shared/go/adminpolicyenv"
)

const (
	prefix        = "VERIFICATION_COMPLIANCE_ADMIN_STAGING_ALLOCATOR_"
	owner         = "verification-compliance-service"
	approvalRef   = "KARRYAM-STAGING-AUTO-ALLOCATION"
	lifetime      = 365 * 24 * time.Hour
	batch         = 200
	commandRun    = "verification.admin.command.execute"
	commandRead   = "verification.admin.command.read"
	commandReview = "verification.admin.command.approve"
)

// kind is one owner resource collection: its table and the capabilities its
// records are opened for. Decidable case families also carry the command
// capabilities, so HQ can run the verification decisions on them.
type kind struct {
	name, table  string
	capabilities []string
}

var kinds = []kind{
	{"verification-cases", "verification_case_index", []string{"verification.cases.read"}},
	{"verification-outcomes", "verification_outcome_feed", []string{"verification.outcomes.read"}},
	{"provider-cases", "provider_verification_cases", []string{"verification.provider_cases.read", commandRun, commandRead, commandReview}},
	{"provider-case-documents", "provider_verification_case_documents", []string{"verification.provider_case_documents.read"}},
	{"provider-case-history", "provider_verification_case_history", []string{"verification.provider_case_history.read"}},
	{"vendor-cases", "vendor_verification_cases", []string{"verification.vendor_cases.read", commandRun, commandRead, commandReview}},
	{"vendor-case-findings", "vendor_case_automation_findings", []string{"verification.findings.read"}},
	{"organization-submissions", "organization_verification_submissions", []string{"verification.organization_submissions.read", commandRun, commandRead, commandReview}},
	{"asset-capability-cases", "asset_capability_cases", []string{"verification.asset_cases.read"}},
}

// Allocator signs and imports missing contexts for the one staging scope.
type Allocator struct {
	key   ed25519.PrivateKey
	keyID string
	scope adminpolicy.Scope
}

// FromEnvironment returns nil (off) outside staging or without a key file.
func FromEnvironment() (*Allocator, error) {
	keyFile := os.Getenv(prefix + "KEY_FILE")
	if keyFile == "" {
		return nil, nil
	}
	if os.Getenv("APP_ENV") != "staging" {
		return nil, errors.New("the staging allocator runs on staging only")
	}
	raw, err := os.ReadFile(keyFile)
	if err != nil {
		return nil, errors.New("staging allocator key file unavailable")
	}
	seed, err := base64.RawURLEncoding.DecodeString(strings.TrimSpace(string(raw)))
	if err != nil || len(seed) != ed25519.SeedSize {
		return nil, errors.New("staging allocator key must be a base64url 32-byte seed")
	}
	keyID := os.Getenv(prefix + "KEY_ID")
	parts := strings.Split(os.Getenv(prefix+"SCOPE"), ":")
	if keyID == "" || len(parts) != 4 {
		return nil, errors.New("staging allocator needs KEY_ID and SCOPE=market:zone:organization:tenant")
	}
	return &Allocator{
		key:   ed25519.NewKeyFromSeed(seed),
		keyID: keyID,
		scope: adminpolicy.Scope{Product: "karryam", Market: parts[0], Zone: parts[1], Organization: parts[2], Tenant: parts[3]},
	}, nil
}

// Pass allocates up to one batch of records per collection that have no
// context of this allocator yet. Records that only carry an older context
// (the November 2026 one-week delegation, long expired, read-only) get one
// too, so they can be read and decided like every newer record.
func (a *Allocator) Pass(ctx context.Context, store *admincontext.Store) error {
	if store == nil || store.DB == nil || store.Reader == nil {
		return errors.New("verification admin contexts are not configured")
	}
	allocated := 0
	for _, k := range kinds {
		rows, err := store.DB.Query(ctx, fmt.Sprintf(`SELECT t.id::text FROM %s t WHERE NOT EXISTS (
		 SELECT 1 FROM admin_owner_context_heads h WHERE h.owner=$1 AND h.resource_kind=$2 AND h.resource_ref=t.id::text
		 AND h.context_id='staging-'||$2||'-'||t.id::text) LIMIT %d`, k.table, batch), owner, k.name)
		if err != nil {
			return fmt.Errorf("%s: %w", k.name, err)
		}
		var refs []string
		for rows.Next() {
			var ref string
			if err := rows.Scan(&ref); err == nil {
				refs = append(refs, ref)
			}
		}
		rows.Close()
		for _, ref := range refs {
			if err := a.allocate(ctx, store, k, ref); err != nil {
				log.Printf("staging allocator %s/%s skipped: %v", k.name, ref, err)
				continue
			}
			allocated++
		}
	}
	if allocated > 0 {
		log.Printf("staging allocator: %d verification records allocated", allocated)
	}
	return nil
}

func (a *Allocator) allocate(ctx context.Context, store *admincontext.Store, k kind, ref string) error {
	tx, err := store.DB.Begin(ctx)
	if err != nil {
		return err
	}
	binding, err := store.Reader.Binding(ctx, tx, k.name, ref)
	_ = tx.Rollback(ctx)
	if err != nil {
		return err
	}
	// A record's own organization or tenant binding is kept; only the empty
	// dimensions take the staging scope.
	scope := a.scope
	for _, pair := range []struct{ native, target *string }{
		{&binding.Canonical.Market, &scope.Market}, {&binding.Canonical.Zone, &scope.Zone},
		{&binding.Canonical.Organization, &scope.Organization}, {&binding.Canonical.Tenant, &scope.Tenant},
	} {
		if *pair.native != "" {
			*pair.target = *pair.native
		}
	}
	now := time.Now().UTC()
	doc, err := json.Marshal(admincontext.Approval{
		SchemaVersion: 1, ID: "staging-" + k.name + "-" + ref, Revision: 1, Owner: owner,
		Environment: adminpolicyenv.Environment, State: "APPROVED",
		ResourceKind: k.name, ResourceRef: ref, SourceContract: binding.SourceContract,
		BindingFingerprint: binding.Fingerprint, Scope: scope, Capabilities: k.capabilities,
		ProvenanceRef: approvalRef, ApprovalRef: approvalRef,
		EffectiveAt: now.Add(-time.Minute), ExpiresAt: now.Add(lifetime),
	})
	if err != nil {
		return err
	}
	envelope, err := json.Marshal(admincontext.Envelope{
		Document: doc, KeyID: a.keyID,
		Signature: base64.RawURLEncoding.EncodeToString(ed25519.Sign(a.key, append([]byte(admincontext.SigningDomain), doc...))),
	})
	if err != nil {
		return err
	}
	return store.Import(ctx, envelope, now)
}
