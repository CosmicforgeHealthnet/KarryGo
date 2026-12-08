package trip

import (
	"bytes"
	"image"
	"image/png"
	"io"
	"os"
	"path/filepath"
	"testing"
)

func TestPrivateProofReadRestrictsOwnerAndTrip(t *testing.T) {
	root := t.TempDir()
	storage := NewLocalProofStorage(root, "")
	path := filepath.Join(root, "trips", "rider-one", "trip-one", "proof")
	if err := os.MkdirAll(path, 0700); err != nil {
		t.Fatal(err)
	}
	var b bytes.Buffer
	if err := png.Encode(&b, image.NewRGBA(image.Rect(0, 0, 2, 2))); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(path, "photo.png"), b.Bytes(), 0600); err != nil {
		t.Fatal(err)
	}
	ref := "local-private://trips/rider-one/trip-one/proof/photo.png"
	f, ct, err := storage.OpenProofFile("rider-one", "trip-one", ref)
	if err != nil {
		t.Fatal(err)
	}
	got, _ := io.ReadAll(f)
	f.Close()
	if ct != "image/png" || !bytes.Equal(got, b.Bytes()) {
		t.Fatal("incorrect evidence response")
	}
	for _, v := range []struct{ owner, trip, ref string }{{"rider-two", "trip-one", ref}, {"rider-one", "trip-two", ref}, {"rider-one", "trip-one", "local-private://trips/rider-one/trip-one/proof/../../secret.png"}} {
		if f, _, err := storage.OpenProofFile(v.owner, v.trip, v.ref); err == nil {
			f.Close()
			t.Fatal("unauthorized evidence accepted")
		}
	}
}
