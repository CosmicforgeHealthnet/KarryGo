package main

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math/big"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/admin-backoffice-service/internal/config"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"github.com/jackc/pgx/v5"
)

func signGrant(t *testing.T, g renewalGrant, owner, reviewer ed25519.PrivateKey) []byte {
	t.Helper()
	document, err := json.Marshal(g)
	if err != nil {
		t.Fatal(err)
	}
	msg := append([]byte(lifecycleDomain), document...)
	raw, err := json.Marshal(signedGrant{Document: document,
		OwnerSignature:    base64.RawURLEncoding.EncodeToString(ed25519.Sign(owner, msg)),
		ReviewerSignature: base64.RawURLEncoding.EncodeToString(ed25519.Sign(reviewer, msg)),
	})
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func testGrant(now time.Time) renewalGrant {
	return renewalGrant{
		Environment: "staging", Product: "karryam", PolicyID: readPilotID, Approval: "test-approval",
		ScopeSHA256: strings.Repeat("a", 64), PolicyPromoterSHA256: strings.Repeat("b", 64),
		StartsAt: now.Add(-time.Hour), ExpiresAt: now.Add(30 * 24 * time.Hour),
		PolicyDays: 30, EnrollmentDays: 30, Workloads: []workloadGrant{
			{SHA256: strings.Repeat("c", 64), URI: "spiffe://test/karryam", Audience: "bridge"},
		},
	}
}

func TestLifecycleAuthorizationRequiresIndependentSignedBounds(t *testing.T) {
	now := time.Now().UTC().Truncate(time.Second)
	ownerPublic, owner, _ := ed25519.GenerateKey(rand.Reader)
	reviewerPublic, reviewer, _ := ed25519.GenerateKey(rand.Reader)
	g := testGrant(now)
	raw := signGrant(t, g, owner, reviewer)
	if _, err := verifyRenewalGrant(raw, ownerPublic, reviewerPublic, now); err != nil {
		t.Fatal(err)
	}
	if _, err := verifyRenewalGrant(signGrant(t, g, owner, owner), ownerPublic, ownerPublic, now); err == nil {
		t.Fatal("single signer passed independent authorization")
	}
	if _, err := verifyRenewalGrant([]byte(strings.Replace(string(raw), "test-approval", "unapproved", 1)), ownerPublic, reviewerPublic, now); err == nil {
		t.Fatal("tampered authorization accepted")
	}
	for name, modify := range map[string]func(*renewalGrant){
		"wrong environment":    func(g *renewalGrant) { g.Environment = "production" },
		"expired":              func(g *renewalGrant) { g.ExpiresAt = now },
		"too long":             func(g *renewalGrant) { g.ExpiresAt = now.Add(400 * 24 * time.Hour) },
		"unbounded enrollment": func(g *renewalGrant) { g.EnrollmentDays = 91 },
		"duplicate workload":   func(g *renewalGrant) { g.Workloads = append(g.Workloads, g.Workloads[0]) },
	} {
		t.Run(name, func(t *testing.T) {
			bad := testGrant(now)
			modify(&bad)
			if _, err := verifyRenewalGrant(signGrant(t, bad, owner, reviewer), ownerPublic, reviewerPublic, now); err == nil {
				t.Fatal("invalid grant accepted")
			}
		})
	}
}

func TestLifecycleDeadlinesAndStablePolicyScope(t *testing.T) {
	now := time.Now().UTC()
	g := testGrant(now)
	g.ExpiresAt = now.Add(29 * 24 * time.Hour)
	doc := adminpolicy.Document{ID: readPilotID, ApprovalReference: g.Approval, Version: 3,
		EffectiveAt: now.Add(-20 * 24 * time.Hour), ExpiresAt: now.Add(24 * time.Hour)}
	if !policyDue(doc, now) || !renewalDeadline(g, now).Equal(g.ExpiresAt) {
		t.Fatal("policy renewal exceeded its bounds")
	}
	certExpiry := now.Add(time.Hour)
	if !enrollmentDeadline(doc, g, certExpiry, now).Equal(certExpiry) ||
		!enrollmentDeadline(doc, g, now.Add(90*24*time.Hour), now).Equal(doc.ExpiresAt) {
		t.Fatal("enrollment exceeded cert or policy expiry")
	}
	next := doc
	next.Version++
	next.EffectiveAt, next.ExpiresAt = now, g.ExpiresAt
	if scopeDigest(next) != scopeDigest(doc) {
		t.Fatal("lifecycle changes altered scope identity")
	}
	next.Rules = []adminpolicy.Rule{{Capability: "other-operation"}}
	if scopeDigest(next) == scopeDigest(doc) {
		t.Fatal("changed entitlement has the same scope identity")
	}
}

func TestLifecycleDoesNotExtendRecordedOwnerAuthorization(t *testing.T) {
	now := initialRenewalApprovalEnds.Add(-time.Hour)
	ownerPub, owner, _ := ed25519.GenerateKey(rand.Reader)
	reviewerPub, reviewer, _ := ed25519.GenerateKey(rand.Reader)
	grant := testGrant(now)
	grant.Approval = initialRenewalApproval
	grant.ExpiresAt = initialRenewalApprovalEnds
	if _, err := verifyRenewalGrant(signGrant(t, grant, owner, reviewer), ownerPub, reviewerPub, now); err != nil {
		t.Fatal(err)
	}
	grant.ExpiresAt = grant.ExpiresAt.Add(time.Second)
	if _, err := verifyRenewalGrant(signGrant(t, grant, owner, reviewer), ownerPub, reviewerPub, now); err == nil {
		t.Fatal("signed grant exceeded the recorded owner authorization")
	}
}

func TestLifecycleWorkloadRequiresExactCertificateAndAudience(t *testing.T) {
	now := time.Now().UTC()
	cp, ck, _ := ed25519.GenerateKey(rand.Reader)
	ca := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "test-ca"},
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign,
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(time.Hour)}
	der, err := x509.CreateCertificate(rand.Reader, ca, ca, cp, ck)
	if err != nil {
		t.Fatal(err)
	}
	ca, err = x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	roots.AddCert(ca)
	w := testGrant(now)
	uri, err := url.Parse(w.Workloads[0].URI)
	if err != nil {
		t.Fatal(err)
	}
	p, _, _ := ed25519.GenerateKey(rand.Reader)
	template := &x509.Certificate{SerialNumber: big.NewInt(2), URIs: []*url.URL{uri},
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(time.Hour)}
	der, err = x509.CreateCertificate(rand.Reader, template, ca, p, ck)
	if err != nil {
		t.Fatal(err)
	}
	cert, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	w.Workloads[0].SHA256 = fmt.Sprintf("%x", sha256.Sum256(der))
	trust := config.Trust{WorkloadURI: uri.String(), Audience: w.Workloads[0].Audience}
	if _, _, err := approvedWorkload(cert, nil, roots, w, trust, now); err != nil {
		t.Fatal(err)
	}
	for _, bad := range []config.Trust{{WorkloadURI: "spiffe://test/other", Audience: trust.Audience},
		{WorkloadURI: trust.WorkloadURI, Audience: "other"}} {
		if _, _, err := approvedWorkload(cert, nil, roots, w, bad, now); err == nil {
			t.Fatal("wrong workload binding was accepted")
		}
	}
	if _, _, err := approvedWorkload(cert, nil, roots, w, trust, now.Add(2*time.Hour)); err == nil {
		t.Fatal("expired workload certificate accepted")
	}
}

func TestLifecycleEnrollmentPostgres(t *testing.T) {
	dsn := os.Getenv("ADMIN_BRIDGE_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("ADMIN_BRIDGE_TEST_DATABASE_URL is required")
	}
	ctx := context.Background()
	db, err := pgx.Connect(ctx, dsn)
	if err != nil {
		t.Fatal("cannot connect to disposable PostgreSQL")
	}
	defer db.Close(ctx)
	if _, err := db.Exec(ctx, `CREATE TEMP TABLE admin_remote_principals (
		principal text, certificate_sha256 text, product text, workload_uri text,
		audience text, expires_at timestamptz NOT NULL, revoked_at timestamptz,
		PRIMARY KEY (principal, certificate_sha256));
		CREATE TEMP TABLE admin_audit_entries (
		correlation_id uuid, product text, principal text, staff_ref text, permission text,
		policy_version text, target_service text, target_ref text, request_type text, market text,
		organization text, reason_code text, outcome text, source_version bigint,
		operation_status text, evidence_ref text CHECK (evidence_ref <> '')
		)`); err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC().Truncate(time.Second)
	w := testGrant(now).Workloads[0]
	w.AllowNew = true
	initial := now.Add(48 * time.Hour)
	if got, action, err := renewWorkload(ctx, db, w, initial, now, 3, "approved-grant"); err != nil || action != "workload_pre_enrolled" || !got.Equal(initial) {
		t.Fatalf("pre-enrollment: %s %s %v", got, action, err)
	}
	next := now.Add(25 * 24 * time.Hour)
	if got, action, err := renewWorkload(ctx, db, w, next, now, 3, "approved-grant"); err != nil || action != "workload_enrollment_renewed" || !got.Equal(next) {
		t.Fatalf("renewal: %s %s %v", got, action, err)
	}
	if got, action, err := renewWorkload(ctx, db, w, next, now, 3, "approved-grant"); err != nil || action != "enrollment_current" || !got.Equal(next) {
		t.Fatalf("repeat: %s %s %v", got, action, err)
	}
	var auditCount int
	if err := db.QueryRow(ctx, "SELECT count(*) FROM admin_audit_entries").Scan(&auditCount); err != nil || auditCount != 2 {
		t.Fatalf("audit count %d, error %v", auditCount, err)
	}
	noAudit := w
	noAudit.SHA256 = strings.Repeat("d", 64)
	if _, err := db.Exec(ctx, "DROP TABLE pg_temp.admin_audit_entries"); err != nil {
		t.Fatal(err)
	}
	// A temporary audit table shadows whatever real schema the test DSN has.
	if _, err := db.Exec(ctx, "CREATE TEMP TABLE admin_audit_entries (broken text)"); err != nil {
		t.Fatal(err)
	}
	if _, _, err := renewWorkload(ctx, db, noAudit, next, now, 3, "approved-grant"); err == nil {
		t.Fatal("enrollment silently bypassed missing audit storage")
	}
	var written bool
	if err := db.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM admin_remote_principals WHERE certificate_sha256=$1)", noAudit.SHA256).Scan(&written); err != nil || written {
		t.Fatal("enrollment committed without its audit record")
	}
	bad := w
	bad.Audience = "different"
	if _, _, err := renewWorkload(ctx, db, bad, next, now, 3, "approved-grant"); err == nil {
		t.Fatal("mismatched audience accepted")
	}
	if _, err := db.Exec(ctx, "UPDATE admin_remote_principals SET revoked_at=now()"); err != nil {
		t.Fatal(err)
	}
	if _, _, err := renewWorkload(ctx, db, w, next, now, 3, "approved-grant"); err == nil {
		t.Fatal("revoked enrollment was renewed")
	}
}
