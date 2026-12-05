package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"os"

	"cosmicforge/logistics/shared/go/adminread"
)

// ensureKeyFile creates a new Ed25519 signing seed at path when no file is
// there, readable only by its owner. An existing file is never replaced or
// rotated: a policy already signed with it must stay verifiable. It reports
// whether a key was created. The key is never printed.
func ensureKeyFile(path string) (bool, error) {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if errors.Is(err, os.ErrExist) {
		if _, err := readKey(path); err != nil {
			return false, err
		}
		return false, nil
	}
	if err != nil {
		return false, err
	}
	seed := make([]byte, ed25519.SeedSize)
	if _, err := rand.Read(seed); err != nil {
		f.Close()
		os.Remove(path)
		return false, err
	}
	if _, err := f.WriteString(base64.RawURLEncoding.EncodeToString(seed) + "\n"); err != nil {
		f.Close()
		os.Remove(path)
		return false, err
	}
	return true, f.Close()
}

// publicKeysDocument is the trusted-keys file adminpolicy.LoadFiles reads
// (ADMIN_ACCESS_POLICY_KEYS_FILE and each owner's *_ACCESS_POLICY_KEYS_FILE):
// {"<key id>": "<base64url public key>"}.
func publicKeysDocument(key ed25519.PrivateKey, keyID string) ([]byte, error) {
	if !adminread.Opaque(keyID) {
		return nil, errors.New("key-id is not a valid opaque id")
	}
	raw, err := json.MarshalIndent(map[string]string{keyID: base64.RawURLEncoding.EncodeToString(key.Public().(ed25519.PublicKey))}, "", "  ")
	if err != nil {
		return nil, err
	}
	return append(raw, '\n'), nil
}
