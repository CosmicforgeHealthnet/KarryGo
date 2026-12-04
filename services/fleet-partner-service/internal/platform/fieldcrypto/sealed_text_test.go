package fieldcrypto

import (
	"context"
	"encoding/base64"
	"strings"
	"testing"
)

func installTestEnvelope(t *testing.T) {
	t.Helper()
	key := base64.StdEncoding.EncodeToString([]byte("0123456789abcdef0123456789abcdef"))
	if _, err := Configure("x2", []byte("x2:"+key)); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { SetDefault(nil) })
}

func TestBlindIndexIsKeyedDeterministicAndKindSeparated(t *testing.T) {
	if BlindIndex(BlindIndexEmail, "a@b.c") != nil {
		t.Fatal("no key must mean no index")
	}
	SetBlindIndexKey([]byte("k1"))
	t.Cleanup(func() { SetBlindIndexKey(nil) })
	a, b := BlindIndex(BlindIndexEmail, " A@B.c "), BlindIndex(BlindIndexEmail, "a@b.c")
	if a == nil || *a != *b {
		t.Fatal("email index must ignore case and surrounding space")
	}
	if p := BlindIndex(BlindIndexPhone, "a@b.c"); *p == *a {
		t.Fatal("kinds must not collide")
	}
	if BlindIndex(BlindIndexEmail, "  ") != nil {
		t.Fatal("empty value must not be indexed")
	}
	SetBlindIndexKey([]byte("k2"))
	if c := BlindIndex(BlindIndexEmail, "a@b.c"); *c == *a {
		t.Fatal("index must depend on the key")
	}
}

func TestSealTextRoundTripsAndKeepsLegacyAndEmpty(t *testing.T) {
	ctx := context.Background()
	if v, _ := SealText(ctx, "t.c", "plain"); v != "plain" {
		t.Fatal("without an envelope the value is stored as given")
	}
	installTestEnvelope(t)
	sealed, err := SealText(ctx, "t.c", "ada@example.com")
	if err != nil || !strings.HasPrefix(sealed, envelopePrefix) {
		t.Fatalf("sealed = %q %v", sealed, err)
	}
	if again, _ := SealText(ctx, "t.c", sealed); again != sealed {
		t.Fatal("an already sealed value must not be sealed twice")
	}
	if empty, _ := SealText(ctx, "t.c", ""); empty != "" {
		t.Fatal("empty stays empty")
	}
	if plain, err := OpenText(ctx, "t.c", sealed); err != nil || plain != "ada@example.com" {
		t.Fatalf("open = %q %v", plain, err)
	}
	if _, err := OpenText(ctx, "t.other", sealed); err == nil {
		t.Fatal("a value moved to another column must not open")
	}
	if legacy, _ := OpenText(ctx, "t.c", "legacy"); legacy != "legacy" {
		t.Fatal("legacy plaintext must read as is")
	}
}

func TestCoordinatesSealAsOnePair(t *testing.T) {
	ctx := context.Background()
	lat, lng := 6.5, 3.25
	if s, la, lo, _ := SealCoordinates(ctx, "t.loc", &lat, &lng); s != nil || la != &lat || lo != &lng {
		t.Fatal("without an envelope coordinates stay numeric")
	}
	installTestEnvelope(t)
	s, la, lo, err := SealCoordinates(ctx, "t.loc", &lat, &lng)
	if err != nil || s == nil || la != nil || lo != nil {
		t.Fatalf("seal = %v %v %v %v", s, la, lo, err)
	}
	var gotLat, gotLng *float64
	if err := OpenCoordinates(ctx, "t.loc", *s, &gotLat, &gotLng); err != nil || *gotLat != lat || *gotLng != lng {
		t.Fatalf("open = %v %v %v", gotLat, gotLng, err)
	}
}
