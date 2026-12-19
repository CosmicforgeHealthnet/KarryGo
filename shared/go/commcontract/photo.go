package commcontract

import (
	"errors"
	"strings"
)

// MaxPhotoURL bounds a chat photo address.
const MaxPhotoURL = 1024

// CleanPhotoURL accepts an account's chat photo: empty (no photo), an https
// URL, or a path on the Karryam gateway ("/api/v1/..."). Anything else, or
// anything with spaces or control characters, is refused.
func CleanPhotoURL(raw string) (string, error) {
	u := strings.TrimSpace(raw)
	if u == "" {
		return "", nil
	}
	if len(u) > MaxPhotoURL {
		return "", errors.New("photo address is too long")
	}
	for _, r := range u {
		if r <= ' ' || r == 0x7f {
			return "", errors.New("photo address has spaces or control characters")
		}
	}
	if !strings.HasPrefix(u, "https://") && !strings.HasPrefix(u, "/api/v1/") {
		return "", errors.New("photo address must be https or a gateway path")
	}
	return u, nil
}
