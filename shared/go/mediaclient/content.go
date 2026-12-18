package mediaclient

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
)

// ErrNotFound: the file does not exist (or no longer exists).
var ErrNotFound = errors.New("media file not found")

// Content opens the bytes of one stored file. The caller must close the body.
// Only the file's owner, or a service the media platform lists as a document
// reviewer, may read it.
func (c *Client) Content(ctx context.Context, id string) (io.ReadCloser, string, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, c.endpoint("/files/"+url.PathEscape(id)+"/content"), nil)
	if err != nil {
		return nil, "", err
	}
	c.authorize(request)
	response, err := c.httpClient.Do(request)
	if err != nil {
		return nil, "", err
	}
	if response.StatusCode == http.StatusOK {
		return response.Body, response.Header.Get("Content-Type"), nil
	}
	response.Body.Close()
	if response.StatusCode == http.StatusNotFound {
		return nil, "", ErrNotFound
	}
	return nil, "", fmt.Errorf("media content: status %d", response.StatusCode)
}

var assetPath = regexp.MustCompile(`(?:^|/)(?:files/)?([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})/(?:content|download)$`)

// AssetID reads the file id out of a stored address such as
// "/files/<id>/content" or "/<id>/download" (absolute URLs too).
func AssetID(address string) (string, bool) {
	if u, err := url.Parse(address); err == nil && u.Path != "" {
		address = u.Path
	}
	m := assetPath.FindStringSubmatch(address)
	if m == nil {
		return "", false
	}
	return m[1], true
}
