package customer

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	urlpkg "net/url"
	"strings"

	"cosmicforge/logistics/shared/go/serviceauth"
)

// Reviewer returns what a vendor may show beside a customer's review: their
// first name and profile photo. Either may be empty.
func (c *Client) Reviewer(ctx context.Context, customerID string) (string, string, error) {
	customerID = strings.TrimSpace(customerID)
	if c == nil || c.baseURL == "" || len(c.secret) == 0 || customerID == "" {
		return "", "", errors.New("customer reviewer lookup unavailable")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet,
		c.baseURL+"/api/v1/customer/internal/customers/"+urlpkg.PathEscape(customerID)+"/reviewer", nil)
	if err != nil {
		return "", "", err
	}
	if err := serviceauth.SignRequest(req, "vendor-service", c.secret, nil, c.now().UTC()); err != nil {
		return "", "", err
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", "", errors.New("customer reviewer lookup: " + resp.Status)
	}
	var body struct {
		Data struct {
			FirstName string `json:"first_name"`
			PhotoURL  string `json:"photo_url"`
		} `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 16<<10)).Decode(&body); err != nil {
		return "", "", err
	}
	photo := body.Data.PhotoURL
	if !strings.HasPrefix(photo, "https://") {
		photo = ""
	}
	return strings.TrimSpace(body.Data.FirstName), photo, nil
}
