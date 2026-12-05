package security

import (
	"cosmicforge/logistics/services/admin-backoffice-service/internal/config"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"strings"
	"testing"
	"time"
)

// The staff assertion may carry the approval Centralized Admin decided. The
// Bridge checks it is HQ's decision for this requester, made by someone else,
// current and no longer than 24 hours.
func TestHQApprovalClaim(t *testing.T) {
	now := time.Now().UTC()
	pub, key, _ := ed25519.GenerateKey(rand.Reader)
	trust := config.Trust{Issuer: "hq-test", Audience: "karryam-test", PolicyVersion: "test-v1", AssertionLifetimeSeconds: 60, SessionLifetimeSeconds: 300, AllowedACR: []string{"mfa"}, StrongACR: []string{"mfa"}, StaffKeys: map[string]string{"one": base64.RawURLEncoding.EncodeToString(pub)}, StaffKeyExpires: map[string]int64{"one": now.Add(time.Hour).Unix()}}
	approval := func() *HQApproval {
		return &HQApproval{ApprovalID: "6f1d6a8e-2f4b-4f6e-9c1a-1d2e3f4a5b6c", RequesterRef: "staff-1", ApproverRef: "staff-2", ApprovedAt: now.Add(-time.Minute).Format(time.RFC3339), ExpiresAt: now.Add(time.Hour).Format(time.RFC3339), CommandDigest: "sha256:" + strings.Repeat("ab", 32)}
	}
	claims := func(a *HQApproval) Claims {
		return Claims{Issuer: trust.Issuer, Subject: "staff-1", Audience: trust.Audience, Product: "karryam", Roles: []string{"hq_staff"}, Permissions: []string{"taxi.admin.command.execute"}, Markets: []string{"NG"}, Organizations: []string{"org-1"}, SessionID: "session-1", AuthTime: now.Add(-10 * time.Second).Unix(), ACR: "mfa", JTI: "jti-1", IssuedAt: now.Unix(), NotBefore: now.Unix(), Expires: now.Add(time.Minute).Unix(), RequestDigest: strings.Repeat("a", 64), HQApproval: a}
	}
	c, err := Verify(sign(t, claims(approval()), key, "one"), trust, now)
	if err != nil {
		t.Fatal("valid HQ approval denied", err)
	}
	d, err := c.Decision(now)
	if err != nil || d == nil || d.ID != approval().ApprovalID || d.Requester != "staff-1" || d.Approver != "staff-2" || !d.ExpiresAt.After(d.ApprovedAt) {
		t.Fatal("decision not exposed", d, err)
	}
	if d.Check("staff-1", d.ID, now) != nil || d.Check("staff-1", "6f1d6a8e-2f4b-4f6e-9c1a-000000000000", now) == nil || d.Check("staff-2", d.ID, now) == nil {
		t.Fatal("decision binding wrong")
	}
	if none, err := (Claims{}).Decision(now); none != nil || err != nil {
		t.Fatal("absent approval must be nil")
	}
	refused := map[string]func(*HQApproval){
		"wrong_requester":   func(a *HQApproval) { a.RequesterRef = "staff-3" },
		"approver_is_actor": func(a *HQApproval) { a.ApproverRef = "staff-1" },
		"expired": func(a *HQApproval) {
			a.ApprovedAt, a.ExpiresAt = now.Add(-3*time.Hour).Format(time.RFC3339), now.Add(-time.Hour).Format(time.RFC3339)
		},
		"longer_than_24h": func(a *HQApproval) {
			a.ExpiresAt = now.Add(-time.Minute).Add(24*time.Hour + time.Minute).Format(time.RFC3339)
		},
		"approved_in_future": func(a *HQApproval) { a.ApprovedAt = now.Add(5 * time.Minute).Format(time.RFC3339) },
		"not_uuid":           func(a *HQApproval) { a.ApprovalID = "approval-1" },
		"uppercase_uuid":     func(a *HQApproval) { a.ApprovalID = strings.ToUpper(a.ApprovalID) },
		"bad_digest":         func(a *HQApproval) { a.CommandDigest = strings.Repeat("ab", 32) },
		"bad_time":           func(a *HQApproval) { a.ExpiresAt = "tomorrow" },
		"empty_approver":     func(a *HQApproval) { a.ApproverRef = "" },
	}
	for name, change := range refused {
		a := approval()
		change(a)
		if _, err := Verify(sign(t, claims(a), key, "one"), trust, now); err == nil {
			t.Fatal(name, "accepted")
		}
	}
	// Unknown fields inside the approval are refused like everywhere else.
	raw, _ := json.Marshal(claims(approval()))
	raw = []byte(strings.Replace(string(raw), `"command_digest"`, `"approver_tier":"SUPER","command_digest"`, 1))
	h, _ := json.Marshal(map[string]string{"alg": "EdDSA", "typ": "JWT", "kid": "one"})
	b := base64.RawURLEncoding.EncodeToString(h) + "." + base64.RawURLEncoding.EncodeToString(raw)
	if _, err := Verify(b+"."+base64.RawURLEncoding.EncodeToString(ed25519.Sign(key, []byte(b))), trust, now); err == nil {
		t.Fatal("unknown approval field accepted")
	}
}
