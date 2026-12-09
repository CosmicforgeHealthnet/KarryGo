package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"math"
	"os"
	"time"

	"cosmicforge/logistics/shared/go/adminpolicy"
)

// renewExisting stages a candidate from the policy the Bridge actually accepted.
// The deploy and verification transaction remains with the authorized operator.
func stageSuccessor(mode string, args []string, now time.Time) error {
	flags := flag.NewFlagSet(mode, flag.ContinueOnError)
	input := flags.String("policy-file", "", "currently installed signed policy")
	trust := flags.String("trusted-keys-file", "", "Bridge trusted public keys")
	signing := flags.String("private-key-file", "", "existing protected policy signer")
	checksum := flags.String("accepted-checksum", "", "checksum from the current Bridge revision record")
	until := flags.String("authorized-until", "", "RFC3339 owner authorization deadline")
	approval := flags.String("approval-reference", "", "fresh owner approval reference for an expired policy")
	version := flags.Int64("accepted-version", 0, "accepted database revision for an expired policy")
	output := flags.String("out", "", "new candidate file in a protected staging directory")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if os.Getenv("KARRYGO_DEPLOY_ENVIRONMENT") != "staging" {
		return errors.New("staging environment required")
	}
	if flags.NArg() != 0 || *input == "" || *trust == "" || *signing == "" || len(*checksum) != 64 || *output == "" {
		return errors.New("policy, trusted keys, signer, accepted checksum and new output are required")
	}
	deadline, err := time.Parse(time.RFC3339, *until)
	if err != nil || !deadline.After(now) {
		return errors.New("a current owner authorization deadline is required")
	}
	raw, err := os.ReadFile(*input)
	if err != nil {
		return errors.New("baseline policy is unreadable")
	}
	verificationTime := now
	if mode == "reissue-expired" {
		document, err := expiredReadPilot(raw, now, *version, *approval)
		if err != nil {
			return err
		}
		verificationTime = document.EffectiveAt
	} else if *approval != "" || *version != 0 {
		return errors.New("expired-policy flags require reissue-expired")
	}
	approved, err := adminpolicy.LoadFiles(*input, *trust, adminpolicy.Production, verificationTime)
	if err != nil || approved.Checksum() != *checksum {
		return errors.New("the baseline must verify under the trusted key and match the accepted checksum")
	}
	key, err := readKey(*signing)
	if err != nil {
		return errors.New("the existing signing key is unreadable or invalid")
	}
	candidate, err := successorCandidate(raw, key, approved, verificationTime, now, deadline, *approval)
	if err != nil {
		return err
	}
	// Refuse to overwrite any file, including the mounted policy or a prior
	// candidate. The separate installer may consume the candidate after review.
	file, err := os.OpenFile(*output, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return errors.New("cannot create a new protected candidate file")
	}
	_, writeErr := file.Write(append(candidate, '\n'))
	if err := errors.Join(writeErr, file.Sync(), file.Close()); err != nil {
		_ = os.Remove(*output)
		return errors.New("candidate write failed")
	}
	return nil
}

func renewalCandidate(raw []byte, key ed25519.PrivateKey, accepted *adminpolicy.Engine, now, deadline time.Time) ([]byte, error) {
	return successorCandidate(raw, key, accepted, now, now, deadline, "")
}

// The historical instant only verifies the accepted expired baseline.
func expiredReadPilot(raw []byte, now time.Time, version int64, approval string) (adminpolicy.Document, error) {
	var envelope adminpolicy.Envelope
	var document adminpolicy.Document
	if len(raw) > adminpolicy.MaxDocumentBytes || json.Unmarshal(raw, &envelope) != nil ||
		json.Unmarshal(envelope.Document, &document) != nil ||
		document.ID != "karryam-staging-operations-readonly" || document.Version != version || version < 1 ||
		document.ExpiresAt.After(now) || approval == "" || approval == document.ApprovalReference {
		return adminpolicy.Document{}, errors.New("an expired staging read pilot, its accepted revision and a fresh owner approval reference are required")
	}
	return document, nil
}

func successorCandidate(raw []byte, key ed25519.PrivateKey, accepted *adminpolicy.Engine, verificationTime, now, deadline time.Time, approval string) ([]byte, error) {
	var envelope adminpolicy.Envelope
	if err := json.Unmarshal(raw, &envelope); err != nil {
		return nil, errors.New("invalid policy envelope")
	}
	// Verify these exact bytes with the signer as well. This prevents a file
	// replacement between reads and refuses accidental use of another key.
	keys := map[string]ed25519.PublicKey{envelope.KeyID: key.Public().(ed25519.PublicKey)}
	verified, err := adminpolicy.Verify(raw, keys, adminpolicy.Production, verificationTime)
	if err != nil || verified.Checksum() != accepted.Checksum() {
		return nil, errors.New("signer or baseline differs from the accepted policy")
	}
	var document adminpolicy.Document
	if err := json.Unmarshal(envelope.Document, &document); err != nil {
		return nil, errors.New("invalid policy document")
	}
	lifetime := min(document.ExpiresAt.Sub(document.EffectiveAt), 90*24*time.Hour)
	window := min(lifetime/3, 30*24*time.Hour)
	effective := now.UTC().Truncate(time.Second)
	expiry := minTime(effective.Add(lifetime), deadline.UTC())
	if window <= 0 || document.ExpiresAt.Sub(now) > window || !expiry.After(effective) || !expiry.After(document.ExpiresAt) || document.Version == math.MaxInt64 {
		return nil, errors.New("policy is not due, owner authorization would not extend its validity, or its version is exhausted")
	}
	// Only lifecycle fields vary. Policy rules, scope tuples, purposes,
	// owners and disclosure settings come from the baseline.
	document.Version++
	document.EffectiveAt, document.ExpiresAt = effective, expiry
	if approval != "" {
		document.ApprovalReference = approval
	}
	envelope.Document, err = json.Marshal(document)
	if err != nil {
		return nil, err
	}
	envelope.Signature = base64.RawURLEncoding.EncodeToString(ed25519.Sign(key, append([]byte(adminpolicy.SigningDomain), envelope.Document...)))
	candidate, err := json.Marshal(envelope)
	if err != nil {
		return nil, err
	}
	if _, err := adminpolicy.Verify(candidate, keys, adminpolicy.Production, now); err != nil {
		return nil, errors.New("renewal candidate did not verify")
	}
	return candidate, nil
}

func minTime(a, b time.Time) time.Time {
	if a.Before(b) {
		return a
	}
	return b
}
