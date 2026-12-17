// Command hq-staging-policy builds the signed access policy that switches on
// every Bridge capability for the staging HQ principal.
//
// Centralized Admin (HQ) decides who may act: the staff assertion's
// permissions and HQ approvals. The policy only says which capabilities are
// on, which owner and source contract each is bound to, which purposes are
// accepted and which exact scopes are served. It carries no role rules.
//
// Without -private-key-file it prints the unsigned document for governance to
// sign. With it, it writes the signed envelope. Private keys are read from a
// file outside the repository and are never printed. -generate-key-file
// creates that file first when it is missing (never replacing one), and
// -public-keys-out writes the matching trusted-keys file for the verifiers.
package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/adminpolicy"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "lifecycle-scope" {
		if err := printApprovedScope(os.Args[2:], time.Now().UTC()); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	if len(os.Args) > 1 && os.Args[1] == "lifecycle" {
		if err := runLifecycle(os.Args[2:], time.Now().UTC()); err != nil {
			fmt.Fprintln(os.Stderr, "KARRYAM_LIFECYCLE_ALERT:", err)
			os.Exit(1)
		}
		return
	}
	if len(os.Args) > 1 && (os.Args[1] == "renew-existing" || os.Args[1] == "reissue-expired") {
		if err := stageSuccessor(os.Args[1], os.Args[2:], time.Now().UTC()); err != nil {
			fmt.Fprintln(os.Stderr, "hq-staging-policy "+os.Args[1]+":", err)
			os.Exit(1)
		}
		return
	}
	var opts Options
	var scopes, purposes, effective, expires, keyFile, analyticsFile, out, generateKey, publicOut string
	flag.StringVar(&opts.ID, "id", "karryam-hq-staging-access", "policy id")
	flag.Int64Var(&opts.Version, "version", 1, "policy version (increase on every change)")
	flag.StringVar(&opts.Environment, "environment", adminpolicy.Production, "PRODUCTION (staging runs production builds) or TEST_ONLY")
	flag.StringVar(&opts.ApprovalReference, "approval-reference", "", "governance approval reference for this policy (required)")
	flag.StringVar(&scopes, "scopes", "", "comma-separated market:zone:organization:tenant tuples served (required)")
	flag.StringVar(&purposes, "purposes", "", "comma-separated purpose codes HQ sends (required)")
	flag.StringVar(&effective, "effective-at", "", "RFC3339 start (default now)")
	flag.StringVar(&expires, "expires-at", "", "RFC3339 end (default 90 days after start)")
	flag.IntVar(&opts.MediaMaxGrantSeconds, "media-max-grant-seconds", 900, "media case grant lifetime; 0 leaves media disclosure off")
	flag.StringVar(&analyticsFile, "analytics-disclosure-file", "", "JSON adminpolicy.Disclosure set by the privacy owner; empty leaves analytics reports blocked")
	flag.StringVar(&keyFile, "private-key-file", "", "file holding the base64url Ed25519 private key or seed; empty prints the unsigned document")
	flag.StringVar(&opts.KeyID, "key-id", "", "signing key id (required with -private-key-file)")
	flag.StringVar(&out, "out", "", "output file (default stdout)")
	flag.StringVar(&generateKey, "generate-key-file", "", "create this signing key file if it does not exist (never replaced) and sign with it")
	flag.StringVar(&publicOut, "public-keys-out", "", "also write the trusted-keys file ({key id: public key}) for -key-id")
	flag.Parse()
	if generateKey != "" {
		if keyFile != "" && keyFile != generateKey {
			fmt.Fprintln(os.Stderr, "hq-staging-policy: -generate-key-file and -private-key-file name different files")
			os.Exit(1)
		}
		created, err := ensureKeyFile(generateKey)
		if err != nil {
			fmt.Fprintln(os.Stderr, "hq-staging-policy: signing key:", err)
			os.Exit(1)
		}
		fmt.Fprintln(os.Stderr, map[bool]string{true: "SIGNING_KEY_GENERATED", false: "SIGNING_KEY_PRESENT"}[created])
		keyFile = generateKey
	}
	if publicOut != "" {
		if err := writePublicKeys(keyFile, opts.KeyID, publicOut); err != nil {
			fmt.Fprintln(os.Stderr, "hq-staging-policy: public keys:", err)
			os.Exit(1)
		}
	}
	if err := run(opts, scopes, purposes, effective, expires, keyFile, analyticsFile, out); err != nil {
		fmt.Fprintln(os.Stderr, "hq-staging-policy:", err)
		os.Exit(1)
	}
}

func run(opts Options, scopes, purposes, effective, expires, keyFile, analyticsFile, out string) error {
	var err error
	opts.EffectiveAt = time.Now().UTC().Truncate(time.Second)
	if effective != "" {
		if opts.EffectiveAt, err = time.Parse(time.RFC3339, effective); err != nil {
			return fmt.Errorf("effective-at: %w", err)
		}
	}
	opts.ExpiresAt = opts.EffectiveAt.Add(90 * 24 * time.Hour)
	if expires != "" {
		if opts.ExpiresAt, err = time.Parse(time.RFC3339, expires); err != nil {
			return fmt.Errorf("expires-at: %w", err)
		}
	}
	for _, s := range split(scopes) {
		parts := strings.Split(s, ":")
		if len(parts) != 4 {
			return fmt.Errorf("scope %q is not market:zone:organization:tenant", s)
		}
		opts.Scopes = append(opts.Scopes, adminpolicy.Scope{Product: "karryam", Market: parts[0], Zone: parts[1], Organization: parts[2], Tenant: parts[3]})
	}
	opts.Purposes = split(purposes)
	if analyticsFile != "" {
		raw, err := os.ReadFile(analyticsFile)
		if err != nil {
			return err
		}
		var d adminpolicy.Disclosure
		if err := json.Unmarshal(raw, &d); err != nil {
			return fmt.Errorf("analytics disclosure: %w", err)
		}
		opts.Analytics = &d
	}
	doc, err := Build(opts)
	if err != nil {
		return err
	}
	raw, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		return err
	}
	if keyFile != "" {
		if opts.KeyID == "" {
			return errors.New("key-id is required to sign")
		}
		key, err := readKey(keyFile)
		if err != nil {
			return err
		}
		compact, err := json.Marshal(doc)
		if err != nil {
			return err
		}
		// Compact on purpose: indenting would also re-indent the embedded
		// document, so the signed bytes would no longer match.
		raw, err = json.Marshal(adminpolicy.Envelope{Document: compact, KeyID: opts.KeyID, Signature: base64.RawURLEncoding.EncodeToString(ed25519.Sign(key, append([]byte(adminpolicy.SigningDomain), compact...)))})
		if err != nil {
			return err
		}
	}
	raw = append(raw, '\n')
	if out == "" {
		_, err = os.Stdout.Write(raw)
		return err
	}
	return os.WriteFile(out, raw, 0o600)
}

func writePublicKeys(keyFile, keyID, out string) error {
	if keyFile == "" {
		return errors.New("needs -private-key-file or -generate-key-file")
	}
	key, err := readKey(keyFile)
	if err != nil {
		return err
	}
	raw, err := publicKeysDocument(key, keyID)
	if err != nil {
		return err
	}
	return os.WriteFile(out, raw, 0o644)
}

func split(v string) []string {
	var out []string
	for _, s := range strings.Split(v, ",") {
		if s = strings.TrimSpace(s); s != "" {
			out = append(out, s)
		}
	}
	return out
}

func readKey(path string) (ed25519.PrivateKey, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	b, err := base64.RawURLEncoding.DecodeString(strings.TrimSpace(string(raw)))
	if err != nil {
		return nil, errors.New("private key file is not base64url")
	}
	switch len(b) {
	case ed25519.SeedSize:
		return ed25519.NewKeyFromSeed(b), nil
	case ed25519.PrivateKeySize:
		return ed25519.PrivateKey(b), nil
	}
	return nil, errors.New("private key file must hold a 32-byte seed or 64-byte private key")
}
