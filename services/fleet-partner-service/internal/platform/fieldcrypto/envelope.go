package fieldcrypto

// Envelope encryption (spec 64.4). Every sealed value gets its own random
// 256-bit data key; the data key is wrapped by a key-encryption key (KEK)
// that a KMS holds and names with a key id. The stored value carries the key
// id and the wrapped data key, so:
//
//   - rotating the KEK is a configuration change (new FIELD_ENCRYPTION_KEY_ID)
//     plus a backfill that re-wraps old rows; nothing has to be decrypted with
//     a key that is no longer configured;
//   - the KEK itself never leaves the KMS adapter and is never stored in a
//     table this service owns.
//
// The only KMS adapter shipped is LocalKMS, which holds KEKs from process
// configuration. A cloud KMS adapter implements the same KMS interface; see
// docs/adr/ADR-007-w5-field-encryption-kms.md for why none is wired today.
//
// Wire format (ASCII, so it fits text and bytea columns alike):
//
//	fce1.<keyId>.<base64url(wrapped data key)>.<base64url(nonce || ciphertext)>
//
// The data ciphertext is bound to its location by additional authenticated
// data ("<table>.<column>"), so a sealed value copied into another column
// fails to open rather than decrypting somewhere it was never meant to be.

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"sync/atomic"
)

// envelopePrefix marks a sealed value. A stored value without it is legacy
// plaintext (or a legacy single-key ciphertext a caller knows how to read).
const envelopePrefix = "fce1."

// KMS wraps and unwraps data keys under named key-encryption keys.
type KMS interface {
	// CurrentKeyID is the KEK new values are sealed under.
	CurrentKeyID() string
	Wrap(ctx context.Context, keyID string, dataKey []byte) ([]byte, error)
	Unwrap(ctx context.Context, keyID string, wrapped []byte) ([]byte, error)
}

var keyIDPattern = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`)

// LocalKMS holds KEKs parsed from configuration. It is the development and
// self-hosted adapter; the KEKs live only in process memory.
type LocalKMS struct {
	current string
	keks    map[string][]byte
}

// ParseLocalKMS builds a LocalKMS from FIELD_ENCRYPTION_KEY_ID and
// FIELD_ENCRYPTION_KEYS ("id:base64,id2:base64"). Every key must decode to
// exactly 32 bytes and the current id must be present.
func ParseLocalKMS(currentKeyID string, spec []byte) (*LocalKMS, error) {
	currentKeyID = strings.TrimSpace(currentKeyID)
	if currentKeyID == "" || len(bytes.TrimSpace(spec)) == 0 {
		return nil, ErrNoKeysConfigured
	}
	keks := map[string][]byte{}
	for _, entry := range strings.Split(string(spec), ",") {
		entry = strings.TrimSpace(entry)
		if entry == "" {
			continue
		}
		id, encoded, ok := strings.Cut(entry, ":")
		id = strings.TrimSpace(id)
		if !ok || !keyIDPattern.MatchString(id) {
			return nil, fmt.Errorf("fieldcrypto: FIELD_ENCRYPTION_KEYS entry must be keyId:base64key")
		}
		key, err := decodeKey(strings.TrimSpace(encoded))
		if err != nil {
			return nil, fmt.Errorf("fieldcrypto: key %q: %w", id, err)
		}
		if _, dup := keks[id]; dup {
			return nil, fmt.Errorf("fieldcrypto: key %q listed twice", id)
		}
		keks[id] = key
	}
	if _, ok := keks[currentKeyID]; !ok {
		return nil, fmt.Errorf("fieldcrypto: FIELD_ENCRYPTION_KEY_ID %q has no key in FIELD_ENCRYPTION_KEYS", currentKeyID)
	}
	return &LocalKMS{current: currentKeyID, keks: keks}, nil
}

func decodeKey(encoded string) ([]byte, error) {
	for _, enc := range []*base64.Encoding{base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding} {
		if key, err := enc.DecodeString(encoded); err == nil {
			if len(key) != KeySize {
				return nil, fmt.Errorf("decodes to %d bytes, want %d", len(key), KeySize)
			}
			return key, nil
		}
	}
	return nil, errors.New("is not valid base64")
}

// CurrentKeyID implements KMS.
func (k *LocalKMS) CurrentKeyID() string { return k.current }

// Wrap implements KMS.
func (k *LocalKMS) Wrap(_ context.Context, keyID string, dataKey []byte) ([]byte, error) {
	kek, ok := k.keks[keyID]
	if !ok {
		return nil, ErrKeyVersionNotFound
	}
	return sealGCM(kek, dataKey, []byte("fce1-wrap:"+keyID))
}

// Unwrap implements KMS.
func (k *LocalKMS) Unwrap(_ context.Context, keyID string, wrapped []byte) ([]byte, error) {
	kek, ok := k.keks[keyID]
	if !ok {
		return nil, ErrKeyVersionNotFound
	}
	return openGCM(kek, wrapped, []byte("fce1-wrap:"+keyID))
}

// Envelope seals and opens field values through a KMS.
type Envelope struct{ kms KMS }

// NewEnvelope builds an envelope over kms.
func NewEnvelope(kms KMS) (*Envelope, error) {
	if kms == nil || !keyIDPattern.MatchString(kms.CurrentKeyID()) {
		return nil, ErrNoKeysConfigured
	}
	return &Envelope{kms: kms}, nil
}

// CurrentKeyID reports the KEK new values are sealed under.
func (e *Envelope) CurrentKeyID() string { return e.kms.CurrentKeyID() }

// IsSealed reports whether value is in the envelope format.
func IsSealed(value []byte) bool { return bytes.HasPrefix(value, []byte(envelopePrefix)) }

// KeyIDOf returns the KEK id a sealed value was wrapped under.
func KeyIDOf(value []byte) (string, bool) {
	parts := strings.Split(string(value), ".")
	if len(parts) != 4 || parts[0]+"." != envelopePrefix {
		return "", false
	}
	return parts[1], true
}

// Seal encrypts plaintext for the column named by location
// ("<table>.<column>").
func (e *Envelope) Seal(ctx context.Context, location string, plaintext []byte) ([]byte, error) {
	if e == nil {
		return nil, ErrNoKeysConfigured
	}
	keyID := e.kms.CurrentKeyID()
	dataKey := make([]byte, KeySize)
	if _, err := rand.Read(dataKey); err != nil {
		return nil, fmt.Errorf("fieldcrypto: generate data key: %w", err)
	}
	wrapped, err := e.kms.Wrap(ctx, keyID, dataKey)
	if err != nil {
		return nil, fmt.Errorf("fieldcrypto: wrap data key: %w", err)
	}
	sealed, err := sealGCM(dataKey, plaintext, dataAAD(keyID, location))
	if err != nil {
		return nil, err
	}
	enc := base64.RawURLEncoding
	return []byte(envelopePrefix + keyID + "." + enc.EncodeToString(wrapped) + "." + enc.EncodeToString(sealed)), nil
}

// Open decrypts a sealed value. A value that is not sealed is returned as is
// with sealed=false, so a column can hold a mix of legacy plaintext rows and
// sealed rows while the backfill catches up.
func (e *Envelope) Open(ctx context.Context, location string, value []byte) (plaintext []byte, sealed bool, err error) {
	if !IsSealed(value) {
		return value, false, nil
	}
	if e == nil {
		return nil, true, ErrNoKeysConfigured
	}
	parts := strings.Split(string(value), ".")
	if len(parts) != 4 {
		return nil, true, errors.New("fieldcrypto: malformed sealed value")
	}
	keyID := parts[1]
	enc := base64.RawURLEncoding
	wrapped, err := enc.DecodeString(parts[2])
	if err != nil {
		return nil, true, errors.New("fieldcrypto: malformed wrapped key")
	}
	body, err := enc.DecodeString(parts[3])
	if err != nil {
		return nil, true, errors.New("fieldcrypto: malformed ciphertext")
	}
	dataKey, err := e.kms.Unwrap(ctx, keyID, wrapped)
	if err != nil {
		return nil, true, fmt.Errorf("fieldcrypto: unwrap data key: %w", err)
	}
	plaintext, err = openGCM(dataKey, body, dataAAD(keyID, location))
	return plaintext, true, err
}

// NeedsReseal reports whether a stored value should be rewritten by the
// backfill: it is legacy (not sealed) or sealed under a retired KEK.
func (e *Envelope) NeedsReseal(value []byte) bool {
	keyID, ok := KeyIDOf(value)
	return !ok || keyID != e.kms.CurrentKeyID()
}

func dataAAD(keyID, location string) []byte { return []byte("fce1:" + keyID + ":" + location) }

func sealGCM(key, plaintext, aad []byte) ([]byte, error) {
	gcm, err := newGCM(key)
	if err != nil {
		return nil, err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return nil, fmt.Errorf("fieldcrypto: generate nonce: %w", err)
	}
	return gcm.Seal(nonce, nonce, plaintext, aad), nil
}

func openGCM(key, sealed, aad []byte) ([]byte, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, fmt.Errorf("fieldcrypto: build cipher: %w", err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, fmt.Errorf("fieldcrypto: build GCM: %w", err)
	}
	if len(sealed) < gcm.NonceSize() {
		return nil, errors.New("fieldcrypto: ciphertext too short")
	}
	plaintext, err := gcm.Open(nil, sealed[:gcm.NonceSize()], sealed[gcm.NonceSize():], aad)
	if err != nil {
		return nil, errors.New("fieldcrypto: authentication failed (tampered value, wrong key or wrong column)")
	}
	return plaintext, nil
}

var defaultEnvelope atomic.Pointer[Envelope]

// SetDefault installs the process envelope built from configuration at
// startup. Passing nil clears it (tests).
func SetDefault(e *Envelope) { defaultEnvelope.Store(e) }

// Default returns the process envelope, or nil when field encryption is not
// configured. Callers that may store plaintext when it is nil say so
// explicitly; callers holding data that must never be stored in clear refuse.
func Default() *Envelope { return defaultEnvelope.Load() }

// Configure parses configuration, installs the process envelope and returns
// it. Empty configuration installs nothing and returns (nil, nil).
func Configure(currentKeyID string, keys []byte) (*Envelope, error) {
	if strings.TrimSpace(currentKeyID) == "" && len(bytes.TrimSpace(keys)) == 0 {
		SetDefault(nil)
		return nil, nil
	}
	kms, err := ParseLocalKMS(currentKeyID, keys)
	if err != nil {
		return nil, err
	}
	e, err := NewEnvelope(kms)
	if err != nil {
		return nil, err
	}
	SetDefault(e)
	return e, nil
}
