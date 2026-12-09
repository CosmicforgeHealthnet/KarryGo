package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"reflect"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/adminpolicy"
)

func TestRenewalPreservesAlreadyAcceptedRules(t *testing.T) {
	now := time.Date(2026, 12, 8, 8, 0, 0, 0, time.UTC)
	pub, key, err := ed25519.GenerateKey(nil)
	if err != nil {
		t.Fatal(err)
	}
	doc, err := Build(Options{
		ID: "karryam-staging-operations-readonly", Environment: adminpolicy.Production, Version: 4, ApprovalReference: "test-approval",
		EffectiveAt: now.Add(-29 * 24 * time.Hour), ExpiresAt: now.Add(24 * time.Hour),
		Scopes:   []adminpolicy.Scope{{Product: "karryam", Market: "NG", Zone: "LAG", Organization: "org", Tenant: "tenant"}},
		Purposes: []string{"event-sync"}, MediaMaxGrantSeconds: 240,
	})
	if err != nil {
		t.Fatal(err)
	}
	doc.Rules = doc.Rules[:1]
	payload, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	raw, err := json.Marshal(adminpolicy.Envelope{Document: payload, KeyID: "test-signer",
		Signature: base64.RawURLEncoding.EncodeToString(ed25519.Sign(key, append([]byte(adminpolicy.SigningDomain), payload...)))})
	if err != nil {
		t.Fatal(err)
	}
	accepted, err := adminpolicy.Verify(raw, map[string]ed25519.PublicKey{"test-signer": pub}, adminpolicy.Production, now)
	if err != nil {
		t.Fatal(err)
	}
	deadline := now.Add(10 * 24 * time.Hour)
	next, err := renewalCandidate(raw, key, accepted, now, deadline)
	if err != nil {
		t.Fatal(err)
	}
	var envelope adminpolicy.Envelope
	var renewed adminpolicy.Document
	if err := json.Unmarshal(next, &envelope); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(envelope.Document, &renewed); err != nil {
		t.Fatal(err)
	}
	doc.Version++
	doc.EffectiveAt, doc.ExpiresAt = now, deadline
	if !reflect.DeepEqual(doc, renewed) {
		t.Fatal("renewal changed fields outside version, effective date and expiry")
	}
	for _, invalid := range []struct {
		name       string
		now, until time.Time
	}{
		{"too early", now.Add(-20 * 24 * time.Hour), deadline},
		{"expired", now.Add(25 * time.Hour), deadline},
		{"no authorized extension", now, now.Add(time.Hour)},
	} {
		t.Run(invalid.name, func(t *testing.T) {
			if _, err := renewalCandidate(raw, key, accepted, invalid.now, invalid.until); err == nil {
				t.Fatal("accepted invalid renewal")
			}
		})
	}
	t.Run("expired read pilot needs fresh approval and preserves its rules", func(t *testing.T) {
		recoveryTime := now.Add(48 * time.Hour)
		for _, invalid := range []struct {
			at      time.Time
			version int64
			ref     string
		}{
			{now, 4, "fresh-approval"},
			{recoveryTime, 3, "fresh-approval"},
			{recoveryTime, 4, "test-approval"},
			{recoveryTime, 4, ""},
		} {
			if _, err := expiredReadPilot(raw, invalid.at, invalid.version, invalid.ref); err == nil {
				t.Fatal("accepted invalid expired policy reissue")
			}
		}
		historical, err := expiredReadPilot(raw, recoveryTime, 4, "fresh-approval")
		if err != nil {
			t.Fatal(err)
		}
		candidate, err := successorCandidate(raw, key, accepted, historical.EffectiveAt, recoveryTime, deadline, "fresh-approval")
		if err != nil {
			t.Fatal(err)
		}
		if err := json.Unmarshal(candidate, &envelope); err != nil {
			t.Fatal(err)
		}
		var reissued adminpolicy.Document
		if err := json.Unmarshal(envelope.Document, &reissued); err != nil {
			t.Fatal(err)
		}
		historical.Version++
		historical.EffectiveAt, historical.ExpiresAt, historical.ApprovalReference = recoveryTime, deadline, "fresh-approval"
		if !reflect.DeepEqual(reissued, historical) {
			t.Fatal("expired-policy reissue changed fields outside version, dates and approval")
		}
	})
	_, other, err := ed25519.GenerateKey(nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := renewalCandidate(raw, other, accepted, now, deadline); err == nil {
		t.Fatal("accepted unrelated signer")
	}
}
