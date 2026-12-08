package profile

import (
	"context"
	"io"
	"strings"
	"testing"
)

func TestPrivateAvatarReadIsRestrictedToOwner(t *testing.T) {
	u := NewLocalAvatarUploader(t.TempDir(), "")
	ref, err := u.Upload(context.Background(), "profiles/rider-one/avatar_test.png", strings.NewReader("photo"))
	if err != nil {
		t.Fatal(err)
	}
	f, ct, err := u.OpenAvatar("rider-one", ref)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	b, _ := io.ReadAll(f)
	if string(b) != "photo" || ct != "image/png" {
		t.Fatal("incorrect photo response")
	}
	for _, v := range []struct{ owner, ref string }{{"rider-two", ref}, {"rider-one", "local-private://profiles/rider-one/../../secret.png"}, {"rider-one", "local-private://profiles/rider-one/avatar_../secret.png"}} {
		if f, _, err := u.OpenAvatar(v.owner, v.ref); err == nil {
			f.Close()
			t.Fatal("unauthorized file accepted")
		}
	}
}
