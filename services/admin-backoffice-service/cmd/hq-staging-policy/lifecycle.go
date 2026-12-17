package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"time"

	"cosmicforge/logistics/services/admin-backoffice-service/internal/config"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

const lifecycleDomain = "karryam-staging-lifecycle-authorization-v1\n"
const alertWindow = 14 * 24 * time.Hour
const readPilotID = "karryam-staging-operations-readonly"
const initialRenewalApproval = "CF-KARRYAM-STAGING-RENEWAL-20261209-001"

var initialRenewalApprovalEnds = time.Date(2027, time.December, 9, 23, 59, 59, 0, time.UTC)

type lifecycleConfig struct {
	Authorization        string   `json:"authorization"`
	OwnerPublicKey       string   `json:"owner_public_key"`
	ReviewerPublicKey    string   `json:"reviewer_public_key"`
	Policy               string   `json:"policy"`
	PolicyKeys           string   `json:"policy_keys"`
	PolicySigner         string   `json:"policy_signer"`
	BridgeTrust          string   `json:"bridge_trust"`
	ClientCA             string   `json:"client_ca"`
	ServerCertificate    string   `json:"server_certificate"`
	DatabaseURLFile      string   `json:"database_url_file"`
	WorkloadCertificates []string `json:"workload_certificates"`
	PolicyPromoter       string   `json:"policy_promoter"`
	PendingDirectory     string   `json:"pending_directory"`
}

type renewalGrant struct {
	Environment          string          `json:"environment"`
	Product              string          `json:"product"`
	Approval             string          `json:"approval"`
	PolicyID             string          `json:"policy_id"`
	ScopeSHA256          string          `json:"scope_sha256"`
	PolicyPromoterSHA256 string          `json:"policy_promoter_sha256"`
	StartsAt             time.Time       `json:"starts_at"`
	ExpiresAt            time.Time       `json:"expires_at"`
	PolicyDays           int             `json:"policy_days"`
	EnrollmentDays       int             `json:"enrollment_days"`
	BridgeFeedOnly       bool            `json:"bridge_feed_only,omitempty"`
	Workloads            []workloadGrant `json:"workloads"`
}

type workloadGrant struct {
	SHA256   string `json:"sha256"`
	URI      string `json:"uri"`
	Audience string `json:"audience"`
	AllowNew bool   `json:"allow_new"`
}

type signedGrant struct {
	Document          json.RawMessage `json:"document"`
	OwnerSignature    string          `json:"owner_signature"`
	ReviewerSignature string          `json:"reviewer_signature"`
}

func decodeStrict(raw []byte, value any) error {
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	if err := d.Decode(value); err != nil {
		return err
	}
	if err := d.Decode(new(any)); err != io.EOF {
		return errors.New("trailing JSON")
	}
	return nil
}

func publicSigningKey(path string) (ed25519.PublicKey, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	key, err := base64.RawURLEncoding.DecodeString(string(bytes.TrimSpace(raw)))
	if err != nil || len(key) != ed25519.PublicKeySize {
		return nil, errors.New("invalid Ed25519 public key")
	}
	return ed25519.PublicKey(key), nil
}

func verifyRenewalGrant(raw []byte, owner, reviewer ed25519.PublicKey, now time.Time) (renewalGrant, error) {
	var envelope signedGrant
	var grant renewalGrant
	if len(raw) > 65536 || decodeStrict(raw, &envelope) != nil ||
		decodeStrict(envelope.Document, &grant) != nil ||
		len(owner) != ed25519.PublicKeySize || len(reviewer) != ed25519.PublicKeySize || bytes.Equal(owner, reviewer) {
		return renewalGrant{}, errors.New("invalid renewal authorization")
	}
	message := append([]byte(lifecycleDomain), envelope.Document...)
	for _, approval := range []struct {
		key       ed25519.PublicKey
		signature string
	}{{owner, envelope.OwnerSignature}, {reviewer, envelope.ReviewerSignature}} {
		signature, err := base64.RawURLEncoding.DecodeString(approval.signature)
		if err != nil || !ed25519.Verify(approval.key, message, signature) {
			return renewalGrant{}, errors.New("renewal authorization signature is invalid")
		}
	}
	if grant.Environment != "staging" || grant.Product != "karryam" || grant.PolicyID != readPilotID ||
		grant.Approval == "" || !validSHA256(grant.ScopeSHA256) || !validSHA256(grant.PolicyPromoterSHA256) || grant.StartsAt.IsZero() ||
		now.Before(grant.StartsAt) || !now.Before(grant.ExpiresAt) || grant.ExpiresAt.Sub(grant.StartsAt) > 366*24*time.Hour ||
		grant.PolicyDays < 1 || grant.PolicyDays > 90 || grant.EnrollmentDays < 1 || grant.EnrollmentDays > 90 ||
		len(grant.Workloads) < 1 || len(grant.Workloads) > 8 {
		return renewalGrant{}, errors.New("renewal authorization missing, expired or out of bounds")
	}
	if grant.Approval == initialRenewalApproval && grant.ExpiresAt.After(initialRenewalApprovalEnds) {
		return renewalGrant{}, errors.New("renewal authorization exceeds the recorded owner deadline")
	}
	seen := map[string]bool{}
	for _, w := range grant.Workloads {
		if !validSHA256(w.SHA256) || seen[w.SHA256] || w.URI == "" || w.Audience == "" {
			return renewalGrant{}, errors.New("invalid workload authorization")
		}
		seen[w.SHA256] = true
	}
	return grant, nil
}

func validSHA256(s string) bool {
	raw, err := hex.DecodeString(s)
	return err == nil && len(raw) == sha256.Size && hex.EncodeToString(raw) == s
}

func policyDocument(raw []byte) (adminpolicy.Document, string, error) {
	var envelope adminpolicy.Envelope
	var doc adminpolicy.Document
	if err := decodeStrict(raw, &envelope); err != nil {
		return doc, "", err
	}
	checksum := fmt.Sprintf("%x", sha256.Sum256(envelope.Document))
	return doc, checksum, decodeStrict(envelope.Document, &doc)
}

func scopeDigest(doc adminpolicy.Document) string {
	doc.Version, doc.EffectiveAt, doc.ExpiresAt = 0, time.Time{}, time.Time{}
	raw, _ := json.Marshal(doc)
	return fmt.Sprintf("%x", sha256.Sum256(raw))
}

func renewalDeadline(grant renewalGrant, now time.Time) time.Time {
	return minTime(grant.ExpiresAt, now.Add(time.Duration(grant.PolicyDays)*24*time.Hour))
}

func enrollmentDeadline(doc adminpolicy.Document, grant renewalGrant, certEnd, now time.Time) time.Time {
	return minTime(certEnd, minTime(doc.ExpiresAt, minTime(grant.ExpiresAt, now.Add(time.Duration(grant.EnrollmentDays)*24*time.Hour))))
}

func policyDue(doc adminpolicy.Document, now time.Time) bool {
	return doc.ExpiresAt.Sub(now) <= min(doc.ExpiresAt.Sub(doc.EffectiveAt)/3, 30*24*time.Hour)
}

func loadCertificate(path string) (*x509.Certificate, *x509.CertPool, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, nil, err
	}
	var leaf *x509.Certificate
	intermediates := x509.NewCertPool()
	for {
		block, rest := pem.Decode(raw)
		if block == nil {
			break
		}
		raw = rest
		if block.Type != "CERTIFICATE" {
			return nil, nil, errors.New("non-certificate block in public certificate file")
		}
		cert, err := x509.ParseCertificate(block.Bytes)
		if err != nil {
			return nil, nil, err
		}
		if leaf == nil {
			leaf = cert
		} else {
			intermediates.AddCert(cert)
		}
	}
	if leaf == nil || len(bytes.TrimSpace(raw)) != 0 {
		return nil, nil, errors.New("invalid public certificate file")
	}
	return leaf, intermediates, nil
}

func approvedWorkload(cert *x509.Certificate, chain, roots *x509.CertPool, grant renewalGrant, trust config.Trust, now time.Time) (workloadGrant, time.Time, error) {
	verified, err := cert.Verify(x509.VerifyOptions{Roots: roots, Intermediates: chain, CurrentTime: now,
		KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth}})
	if err != nil {
		return workloadGrant{}, time.Time{}, errors.New("workload certificate failed client verification")
	}
	if len(cert.URIs) != 1 || cert.URIs[0].String() != trust.WorkloadURI {
		return workloadGrant{}, time.Time{}, errors.New("workload URI does not match the Bridge")
	}
	var validityEnd time.Time
	for _, path := range verified {
		end := cert.NotAfter
		for _, issuer := range path {
			end = minTime(end, issuer.NotAfter)
		}
		if end.After(validityEnd) {
			validityEnd = end
		}
	}
	fingerprint := fmt.Sprintf("%x", sha256.Sum256(cert.Raw))
	for _, w := range grant.Workloads {
		if w.SHA256 == fingerprint && w.URI == trust.WorkloadURI && w.Audience == trust.Audience {
			return w, validityEnd, nil
		}
	}
	return workloadGrant{}, time.Time{}, errors.New("workload certificate is outside the renewal authorization")
}

func renewWorkload(ctx context.Context, db *pgx.Conn, w workloadGrant, deadline, now time.Time, policyVersion int64, authorizationDigest string) (time.Time, string, error) {
	tx, err := db.Begin(ctx)
	if err != nil {
		return time.Time{}, "", err
	}
	defer tx.Rollback(ctx)
	var current time.Time
	var uri, audience string
	var revoked *time.Time
	err = tx.QueryRow(ctx, `SELECT workload_uri, audience, expires_at, revoked_at
		FROM admin_remote_principals WHERE principal = $1 AND certificate_sha256 = $2 AND product = 'karryam'
		FOR UPDATE`, config.HQPrincipal, w.SHA256).Scan(&uri, &audience, &current, &revoked)
	action := "enrollment_current"
	switch {
	case errors.Is(err, pgx.ErrNoRows) && w.AllowNew && deadline.After(now):
		_, err = tx.Exec(ctx, `INSERT INTO admin_remote_principals
			(principal, certificate_sha256, workload_uri, product, audience, expires_at)
			VALUES ($1,$2,$3,'karryam',$4,$5)`, config.HQPrincipal, w.SHA256, w.URI, w.Audience, deadline)
		current, action = deadline, "workload_pre_enrolled"
	case err != nil:
		return time.Time{}, "", err
	case revoked != nil || uri != w.URI || audience != w.Audience || !current.After(now):
		return time.Time{}, "", errors.New("workload enrollment is revoked, expired or inconsistent")
	case current.Sub(now) <= alertWindow && deadline.After(current):
		_, err = tx.Exec(ctx, `UPDATE admin_remote_principals SET expires_at = $3
			WHERE principal = $1 AND certificate_sha256 = $2`, config.HQPrincipal, w.SHA256, deadline)
		current, action = deadline, "workload_enrollment_renewed"
	}
	if err != nil {
		return time.Time{}, "", err
	}
	if action != "enrollment_current" {
		// Commit expiry and append-only evidence together. A failed audit insert
		// leaves the enrollment unchanged.
		_, err = tx.Exec(ctx, `INSERT INTO admin_audit_entries
			(correlation_id,product,principal,staff_ref,permission,policy_version,target_service,target_ref,
			 request_type,market,organization,reason_code,outcome,source_version,operation_status,evidence_ref)
			VALUES ($1,'karryam',$2,'karryam-lifecycle','bridge.workload.renew',$3,'admin-backoffice-service',$4,
			 'credential_lifecycle','system','system','AUTHORIZED_RENEWAL','SUCCESS',$5,$6,$7)`,
			uuid.New(), config.HQPrincipal, fmt.Sprint(policyVersion), w.SHA256, policyVersion, action,
			authorizationDigest+"/"+current.UTC().Format(time.RFC3339))
		if err != nil {
			return time.Time{}, "", err
		}
	}
	return current, action, tx.Commit(ctx)
}

func acceptedPolicy(ctx context.Context, db *pgx.Conn, doc adminpolicy.Document, engine *adminpolicy.Engine) bool {
	var version int64
	var checksum string
	return db.QueryRow(ctx, `SELECT version, checksum FROM admin_policy_revisions WHERE policy_id = $1`, doc.ID).
		Scan(&version, &checksum) == nil && version == doc.Version && checksum == engine.Checksum()
}

func printApprovedScope(args []string, now time.Time) error {
	f := flag.NewFlagSet("lifecycle-scope", flag.ContinueOnError)
	policy := f.String("policy-file", "", "currently installed signed policy")
	keys := f.String("trusted-keys-file", "", "trusted policy signing keys")
	expected := f.String("accepted-checksum", "", "checksum from the accepted Bridge revision")
	if err := f.Parse(args); err != nil {
		return err
	}
	if os.Getenv("KARRYGO_DEPLOY_ENVIRONMENT") != "staging" || f.NArg() != 0 || !validSHA256(*expected) {
		return errors.New("staging and the accepted policy checksum are required")
	}
	raw, err := os.ReadFile(*policy)
	if err != nil {
		return errors.New("cannot read mounted policy")
	}
	doc, digest, err := policyDocument(raw)
	if err != nil || doc.ID != readPilotID || digest != *expected {
		return errors.New("mounted policy does not match the authorized read pilot")
	}
	engine, err := adminpolicy.LoadFiles(*policy, *keys, adminpolicy.Production, now)
	if err != nil || engine.Checksum() != digest {
		return errors.New("mounted policy is not valid")
	}
	fmt.Println(scopeDigest(doc))
	return nil
}

func runPolicyPromoter(ctx context.Context, path, approvedSHA256, authorizationDigest, input string, bridgeFeedOnly bool) error {
	if !filepath.IsAbs(path) {
		return errors.New("approved policy promoter is required")
	}
	promoter, err := os.ReadFile(path)
	if err != nil || fmt.Sprintf("%x", sha256.Sum256(promoter)) != approvedSHA256 {
		return errors.New("approved policy promoter hash does not match")
	}
	command := exec.CommandContext(ctx, path, input)
	command.Env = []string{"PATH=/usr/bin:/bin", "KARRYAM_RENEWAL_AUTHORIZATION_SHA256=" + authorizationDigest}
	if bridgeFeedOnly {
		command.Env = append(command.Env, "KARRYAM_RENEWAL_BRIDGE_FEED_ONLY=1")
	}
	if err := command.Run(); err != nil {
		return errors.New("policy promotion incomplete; inspect the protected release journal")
	}
	return nil
}

func promotePolicy(ctx context.Context, cfg lifecycleConfig, raw []byte, doc adminpolicy.Document, grant renewalGrant, authorizationDigest string) error {
	if !filepath.IsAbs(cfg.PendingDirectory) {
		return errors.New("absolute protected pending directory is required")
	}
	file, err := os.CreateTemp(cfg.PendingDirectory, fmt.Sprintf("policy-%d-", doc.Version+1))
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	_, writeErr := file.Write(raw)
	if err := errors.Join(writeErr, file.Sync(), file.Close()); err != nil {
		return err
	}
	return runPolicyPromoter(ctx, cfg.PolicyPromoter, grant.PolicyPromoterSHA256, authorizationDigest, file.Name(), grant.BridgeFeedOnly)
}

func runLifecycle(args []string, now time.Time) error {
	f := flag.NewFlagSet("lifecycle", flag.ContinueOnError)
	configPath := f.String("config", "", "protected staging lifecycle configuration")
	checkOnly := f.Bool("check-only", false, "verify commissioning without changing policy or enrollments")
	if err := f.Parse(args); err != nil {
		return err
	}
	if os.Getenv("KARRYGO_DEPLOY_ENVIRONMENT") != "staging" || *configPath == "" || f.NArg() != 0 {
		return errors.New("protected staging configuration is required")
	}
	raw, err := os.ReadFile(*configPath)
	var cfg lifecycleConfig
	if err != nil || decodeStrict(raw, &cfg) != nil {
		return errors.New("cannot read protected lifecycle configuration")
	}
	owner, err := publicSigningKey(cfg.OwnerPublicKey)
	if err != nil {
		return errors.New("cannot load owner approval trust")
	}
	reviewer, err := publicSigningKey(cfg.ReviewerPublicKey)
	if err != nil {
		return errors.New("cannot load independent approval trust")
	}
	raw, err = os.ReadFile(cfg.Authorization)
	if err != nil {
		return errors.New("cannot read renewal authorization")
	}
	grant, err := verifyRenewalGrant(raw, owner, reviewer, now)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Minute)
	defer cancel()
	authorizationDigest := fmt.Sprintf("%x", sha256.Sum256(raw))
	if !*checkOnly {
		if err := runPolicyPromoter(ctx, cfg.PolicyPromoter, grant.PolicyPromoterSHA256, authorizationDigest, "--resume", grant.BridgeFeedOnly); err != nil {
			return err
		}
	}
	var alerts []error
	if grant.ExpiresAt.Sub(now) <= alertWindow {
		alerts = append(alerts, errors.New("owner and independent authorization renewal due within 14 days"))
	}
	raw, err = os.ReadFile(cfg.Policy)
	if err != nil {
		return errors.New("cannot read active policy")
	}
	doc, mountedChecksum, err := policyDocument(raw)
	if err != nil || doc.ID != grant.PolicyID || doc.ApprovalReference != grant.Approval || scopeDigest(doc) != grant.ScopeSHA256 {
		return errors.New("active policy differs from the authorized scope")
	}
	engine, err := adminpolicy.LoadFiles(cfg.Policy, cfg.PolicyKeys, adminpolicy.Production, now)
	if err != nil || engine.Checksum() != mountedChecksum {
		return errors.New("active policy cannot be verified; authorized recovery required")
	}
	dsn, err := os.ReadFile(cfg.DatabaseURLFile)
	if err != nil {
		return errors.New("cannot read restricted Bridge DB configuration")
	}
	db, err := pgx.Connect(ctx, string(bytes.TrimSpace(dsn)))
	if err != nil {
		// Do not log DSNs or connection configuration.
		return errors.New("restricted Bridge DB connection failed")
	}
	defer db.Close(ctx)
	if !acceptedPolicy(ctx, db, doc, engine) {
		return errors.New("mounted policy does not match accepted Bridge policy")
	}
	var key ed25519.PrivateKey
	if *checkOnly || policyDue(doc, now) {
		var keyErr error
		key, keyErr = readKey(cfg.PolicySigner)
		if keyErr != nil || bytes.Equal(key.Public().(ed25519.PublicKey), owner) || bytes.Equal(key.Public().(ed25519.PublicKey), reviewer) {
			key = nil
			if *checkOnly {
				return errors.New("separate trusted policy signer unavailable")
			}
		}
	}
	// Verify the next eligible renewal in memory, even when commissioning before the renewal window.
	if *checkOnly {
		window := min(doc.ExpiresAt.Sub(doc.EffectiveAt)/3, 30*24*time.Hour)
		renewAt := now
		if !policyDue(doc, now) {
			renewAt = doc.ExpiresAt.Add(-window / 2)
		}
		if _, err := renewalCandidate(raw, key, engine, renewAt, renewalDeadline(grant, renewAt)); err != nil {
			return errors.New("could not sign a valid authorized successor")
		}
	}

	trustBytes, err := os.ReadFile(cfg.BridgeTrust)
	var trust config.Trust
	if err != nil || decodeStrict(trustBytes, &trust) != nil || trust.Audience == "" || trust.WorkloadURI == "" ||
		len(trust.StaffKeyExpires) == 0 || len(trust.ServiceKeyExpires) == 0 {
		return errors.New("cannot read Bridge workload and key expiry metadata")
	}
	for family, deadlines := range map[string]map[string]int64{"staff": trust.StaffKeyExpires, "HMAC": trust.ServiceKeyExpires} {
		for _, end := range deadlines {
			if time.Unix(end, 0).Sub(now) <= alertWindow {
				alerts = append(alerts, fmt.Errorf("%s signing key expires within 14 days", family))
				break
			}
		}
	}
	ca, err := os.ReadFile(cfg.ClientCA)
	roots := x509.NewCertPool()
	if err != nil || !roots.AppendCertsFromPEM(ca) || len(cfg.WorkloadCertificates) == 0 {
		return errors.New("approved workload certificates and client CA are required")
	}
	type verifiedWorkload struct {
		grant      workloadGrant
		validUntil time.Time
	}
	workloads := make([]verifiedWorkload, 0, len(cfg.WorkloadCertificates))
	for _, path := range cfg.WorkloadCertificates {
		cert, chain, err := loadCertificate(path)
		if err != nil {
			return errors.New("cannot read approved workload certificate")
		}
		workload, validityEnd, err := approvedWorkload(cert, chain, roots, grant, trust, now)
		if err != nil {
			return err
		}
		workloads = append(workloads, verifiedWorkload{workload, validityEnd})
	}
	serverCert, _, err := loadCertificate(cfg.ServerCertificate)
	if err != nil || serverCert.NotAfter.Sub(now) <= alertWindow {
		alerts = append(alerts, errors.New("Karryam Bridge server certificate is unreadable or expires within 14 days"))
	}
	if *checkOnly {
		for _, workload := range workloads {
			w := workload.grant
			var valid bool
			err := db.QueryRow(ctx, `SELECT revoked_at IS NULL AND expires_at > $3 AND workload_uri = $4 AND audience = $5
				FROM admin_remote_principals WHERE principal = $1 AND certificate_sha256 = $2 AND product = 'karryam'`,
				config.HQPrincipal, w.SHA256, now, w.URI, w.Audience).Scan(&valid)
			if !(err == nil && valid) && !(errors.Is(err, pgx.ErrNoRows) && w.AllowNew) {
				return errors.New("workload enrollment is absent, expired, revoked or inconsistent")
			}
		}
		if err := runPolicyPromoter(ctx, cfg.PolicyPromoter, grant.PolicyPromoterSHA256, authorizationDigest, "--check", grant.BridgeFeedOnly); err != nil {
			return errors.New("policy consumer readiness could not be verified")
		}
		if err := errors.Join(alerts...); err != nil {
			return err
		}
		fmt.Printf("event=karryam_lifecycle_preflight_ok revision=%d verified_workloads=%d\n", doc.Version, len(workloads))
		return nil
	}
	if policyDue(doc, now) {
		deadline := renewalDeadline(grant, now)
		if !deadline.After(doc.ExpiresAt) {
			alerts = append(alerts, errors.New("policy has reached its authorized expiry limit"))
		} else if key == nil {
			alerts = append(alerts, errors.New("separate trusted policy signer unavailable"))
		} else {
			candidate, err := renewalCandidate(raw, key, engine, now, deadline)
			if err != nil {
				return errors.New("could not sign a valid authorized successor")
			}
			if err := promotePolicy(ctx, cfg, candidate, doc, grant, authorizationDigest); err != nil {
				return err
			}
			expected, candidateChecksum, err := policyDocument(candidate)
			if err != nil {
				return errors.New("invalid promoted candidate")
			}
			loaded, err := adminpolicy.LoadFiles(cfg.Policy, cfg.PolicyKeys, adminpolicy.Production, now)
			if err != nil || loaded.Version() != expected.Version || loaded.Checksum() != candidateChecksum || !acceptedPolicy(ctx, db, expected, loaded) {
				return errors.New("promoted policy was not accepted by the Bridge")
			}
			doc = expected
			fmt.Printf("event=karryam_policy_renewed revision=%d expires=%s authorization=%s\n", doc.Version, doc.ExpiresAt.UTC().Format(time.RFC3339), authorizationDigest)
		}
	}
	for _, workload := range workloads {
		until, action, err := renewWorkload(ctx, db, workload.grant, enrollmentDeadline(doc, grant, workload.validUntil, now), now, doc.Version, authorizationDigest)
		if err != nil {
			return errors.New("approved workload enrollment could not be maintained")
		}
		fmt.Printf("event=karryam_%s expires=%s authorization=%s workload=%s\n",
			action, until.UTC().Format(time.RFC3339), authorizationDigest, workload.grant.SHA256)
		if workload.validUntil.Sub(now) <= alertWindow || until.Sub(now) <= alertWindow {
			alerts = append(alerts, errors.New("Karryam workload certificate or enrollment expires within 14 days"))
		}
	}
	return errors.Join(alerts...)
}
