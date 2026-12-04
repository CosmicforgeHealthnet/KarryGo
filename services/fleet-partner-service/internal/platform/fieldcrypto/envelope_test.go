package fieldcrypto

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"strings"
	"testing"
)

func testSpec(ids ...string) ([]byte, map[string][]byte) {
	var parts []string
	keys := map[string][]byte{}
	for _, id := range ids {
		k := make([]byte, KeySize)
		_, _ = rand.Read(k)
		keys[id] = k
		parts = append(parts, id+":"+base64.StdEncoding.EncodeToString(k))
	}
	return []byte(strings.Join(parts, ",")), keys
}

func TestEnvelopeSealOpenAndLocationBinding(t *testing.T) {
	spec, _ := testSpec("k1")
	kms, err := ParseLocalKMS("k1", spec)
	if err != nil {
		t.Fatal(err)
	}
	e, _ := NewEnvelope(kms)
	ctx := context.Background()
	sealed, err := e.Seal(ctx, "t.c", []byte("secret value"))
	if err != nil {
		t.Fatal(err)
	}
	if !IsSealed(sealed) || bytes.Contains(sealed, []byte("secret")) {
		t.Fatalf("value not sealed: %s", sealed)
	}
	if id, ok := KeyIDOf(sealed); !ok || id != "k1" {
		t.Fatalf("key id = %q %v", id, ok)
	}
	plain, wasSealed, err := e.Open(ctx, "t.c", sealed)
	if err != nil || !wasSealed || string(plain) != "secret value" {
		t.Fatalf("open = %q %v %v", plain, wasSealed, err)
	}
	if _, _, err := e.Open(ctx, "t.other", sealed); err == nil {
		t.Fatal("sealed value opened in another column")
	}
	tampered := append([]byte(nil), sealed...)
	tampered[len(tampered)-2] ^= 1
	if _, _, err := e.Open(ctx, "t.c", tampered); err == nil {
		t.Fatal("tampered value opened")
	}
	// Legacy plaintext is passed through unchanged (read compatibility).
	if plain, wasSealed, err := e.Open(ctx, "t.c", []byte("legacy")); err != nil || wasSealed || string(plain) != "legacy" {
		t.Fatalf("legacy read = %q %v %v", plain, wasSealed, err)
	}
	if !e.NeedsReseal([]byte("legacy")) || e.NeedsReseal(sealed) {
		t.Fatal("NeedsReseal wrong")
	}
}

func TestEnvelopeKeyRotation(t *testing.T) {
	spec, _ := testSpec("old", "new")
	oldKMS, _ := ParseLocalKMS("old", spec)
	newKMS, _ := ParseLocalKMS("new", spec)
	oldE, _ := NewEnvelope(oldKMS)
	newE, _ := NewEnvelope(newKMS)
	ctx := context.Background()
	sealed, _ := oldE.Seal(ctx, "t.c", []byte("v"))
	if plain, _, err := newE.Open(ctx, "t.c", sealed); err != nil || string(plain) != "v" {
		t.Fatalf("rotated envelope cannot read old value: %v", err)
	}
	if !newE.NeedsReseal(sealed) {
		t.Fatal("value under retired key must need reseal")
	}
	onlyNew, _ := testSpec("new")
	retiredKMS, _ := ParseLocalKMS("new", onlyNew)
	retired, _ := NewEnvelope(retiredKMS)
	if _, _, err := retired.Open(ctx, "t.c", sealed); err == nil {
		t.Fatal("value opened after its key was removed")
	}
}

func TestParseLocalKMSRejectsBadConfiguration(t *testing.T) {
	good, _ := testSpec("k1")
	for name, c := range map[string]struct {
		id   string
		spec []byte
	}{
		"missing current id": {"k2", good},
		"short key":          {"k1", []byte("k1:" + base64.StdEncoding.EncodeToString([]byte("short")))},
		"not base64":         {"k1", []byte("k1:!!!")},
		"bad id":             {"k 1", []byte("k 1:" + base64.StdEncoding.EncodeToString(make([]byte, 32)))},
		"empty":              {"", nil},
	} {
		if _, err := ParseLocalKMS(c.id, c.spec); err == nil {
			t.Errorf("%s accepted", name)
		}
	}
	if e, err := Configure("", nil); err != nil || e != nil || Default() != nil {
		t.Fatal("empty configuration must install nothing")
	}
}
