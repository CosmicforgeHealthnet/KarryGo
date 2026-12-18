package mediaclient

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

// PrivateAPIPath is the media platform's signed private object API.
const PrivateAPIPath = "/api/v1/media-files/internal/media"

var objectID = regexp.MustCompile(`^mobj_[0-9a-f]{32}$`)

// ObjectID reports whether ref is a private media object id ("mobj_...").
func ObjectID(ref string) bool { return objectID.MatchString(ref) }

// Private reads private media objects with a signed request: a one-time
// download authorization, then the bytes. Only the object's owner, or a
// service the media platform lists as a document reviewer, is authorized.
type Private struct {
	base, service string
	secret        []byte
	httpClient    *http.Client
}

func NewPrivate(baseURL, serviceName string, secret []byte) *Private {
	base := strings.TrimRight(baseURL, "/")
	if !strings.HasSuffix(base, PrivateAPIPath) {
		base += PrivateAPIPath
	}
	return &Private{base: base, service: serviceName, secret: secret, httpClient: &http.Client{Timeout: 20 * time.Second}}
}

func (p *Private) signed(ctx context.Context, method, path string, headers map[string]string) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, method, p.base+path, http.NoBody)
	if err != nil {
		return nil, err
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	if err := serviceauth.SignRequest(req, p.service, p.secret, nil, time.Now()); err != nil {
		return nil, err
	}
	return p.httpClient.Do(req)
}

// Content opens one object's bytes. The caller must close the body.
func (p *Private) Content(ctx context.Context, id string) (io.ReadCloser, string, error) {
	if !ObjectID(id) {
		return nil, "", ErrNotFound
	}
	res, err := p.signed(ctx, http.MethodPost, "/objects/"+url.PathEscape(id)+"/download-authorizations", nil)
	if err != nil {
		return nil, "", err
	}
	var grant struct {
		Data struct {
			Token string `json:"downloadToken"`
		} `json:"data"`
	}
	raw, _ := io.ReadAll(io.LimitReader(res.Body, 64<<10))
	res.Body.Close()
	switch {
	case res.StatusCode == http.StatusNotFound || res.StatusCode == http.StatusForbidden:
		return nil, "", ErrNotFound
	case res.StatusCode != http.StatusOK:
		return nil, "", fmt.Errorf("media download authorization: status %d", res.StatusCode)
	}
	if json.NewDecoder(bytes.NewReader(raw)).Decode(&grant) != nil || grant.Data.Token == "" {
		return nil, "", fmt.Errorf("media download authorization: no grant")
	}
	res, err = p.signed(ctx, http.MethodGet, "/objects/"+url.PathEscape(id)+"/content", map[string]string{"X-Download-Token": grant.Data.Token})
	if err != nil {
		return nil, "", err
	}
	if res.StatusCode == http.StatusOK {
		return res.Body, res.Header.Get("Content-Type"), nil
	}
	res.Body.Close()
	if res.StatusCode == http.StatusNotFound {
		return nil, "", ErrNotFound
	}
	return nil, "", fmt.Errorf("media content: status %d", res.StatusCode)
}
