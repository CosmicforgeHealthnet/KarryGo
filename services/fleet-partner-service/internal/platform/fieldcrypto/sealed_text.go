package fieldcrypto

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"strings"
	"sync/atomic"
)

// Personal contact and location columns (spec 64.4, X2).
//
// Those columns are sealed in place with the process envelope: the column
// keeps its name and type (text) and holds either a sealed value or, for a
// row the backfill has not reached yet (or when no key is configured), the
// legacy plaintext. Readers call OpenText, which accepts both. Columns that
// features search by equality also get a deterministic keyed blind index
// (BlindIndex) in a sibling <column>_bidx column, so the search compares the
// index instead of the value. Searches keep a fallback branch for rows with
// no index yet (legacy plaintext), which the backfill removes over time.

// Blind index kinds. The kind is part of the HMAC input, so the same text
// indexed as an email and as a name never produce the same index.
const (
	BlindIndexEmail = "email"
	BlindIndexPhone = "phone"
)

var blindIndexKey atomic.Pointer[[]byte]

// SetBlindIndexKey installs the HMAC key for blind indexes. A nil or empty
// key disables indexing: writes store no index and searches use their
// legacy fallback branch only.
func SetBlindIndexKey(key []byte) {
	if len(key) == 0 {
		blindIndexKey.Store(nil)
		return
	}
	k := append([]byte(nil), key...)
	blindIndexKey.Store(&k)
}

// NormalizeForIndex is the canonical form an indexed value is hashed in:
// emails are trimmed and lowered, phones trimmed.
func NormalizeForIndex(kind, value string) string {
	value = strings.TrimSpace(value)
	if kind == BlindIndexEmail {
		value = strings.ToLower(value)
	}
	return value
}

// BlindIndex returns the deterministic keyed index of value, or nil when
// the value is empty or no key is configured (stored as NULL).
func BlindIndex(kind, value string) *string {
	key := blindIndexKey.Load()
	value = NormalizeForIndex(kind, value)
	if key == nil || value == "" {
		return nil
	}
	mac := hmac.New(sha256.New, *key)
	mac.Write([]byte("fleet-bidx:v1:" + kind + ":" + value))
	out := hex.EncodeToString(mac.Sum(nil))
	return &out
}

// SealText seals value for location with the process envelope. An empty
// value, or a process without a configured envelope, is stored as given:
// that is the documented plaintext fallback (ADR-014) and the backfill seals
// it once a key is configured.
func SealText(ctx context.Context, location, value string) (string, error) {
	e := Default()
	if e == nil || value == "" || IsSealed([]byte(value)) {
		return value, nil
	}
	sealed, err := e.Seal(ctx, location, []byte(value))
	if err != nil {
		return "", err
	}
	return string(sealed), nil
}

// SealOptionalText is SealText for a nullable column.
func SealOptionalText(ctx context.Context, location string, value *string) (*string, error) {
	if value == nil {
		return nil, nil
	}
	sealed, err := SealText(ctx, location, *value)
	if err != nil {
		return nil, err
	}
	return &sealed, nil
}

// OpenText returns the plaintext of a stored value: sealed values are
// opened, legacy plaintext is returned as is.
func OpenText(ctx context.Context, location, stored string) (string, error) {
	plain, _, err := Default().Open(ctx, location, []byte(stored))
	if err != nil {
		return "", err
	}
	return string(plain), nil
}

// OpenTextInto opens each pointed-to stored value in place, keyed by its
// location. Nil pointers are skipped. It is the one-line read path for a
// repository that scanned several sealed columns.
func OpenTextInto(ctx context.Context, fields map[string]*string) error {
	for location, p := range fields {
		if p == nil || *p == "" {
			continue
		}
		plain, err := OpenText(ctx, location, *p)
		if err != nil {
			return err
		}
		*p = plain
	}
	return nil
}
