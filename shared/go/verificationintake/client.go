package verificationintake

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

// ErrPermanent marks a refusal that retrying cannot change (the request is
// malformed, conflicts with an earlier submission, or the caller is not
// allowed). The outbox dead-letters it at once.
var ErrPermanent = errors.New("verificationintake: permanent intake refusal")

// Client submits intake requests to verification-compliance-service.
type Client struct {
	BaseURL string
	Caller  string
	Secret  []byte
	HTTP    *http.Client
}

// Configured reports whether the intake is reachable.
func (c *Client) Configured() bool {
	return c != nil && strings.TrimSpace(c.BaseURL) != "" && c.Caller != "" && len(c.Secret) > 0
}

// Submit sends one request. The response case is returned on 200/201.
func (c *Client) Submit(ctx context.Context, req IntakeRequest) (IntakeResult, error) {
	var out IntakeResult
	if !c.Configured() {
		return out, errors.New("verificationintake: client not configured")
	}
	body, err := json.Marshal(req)
	if err != nil {
		return out, err
	}
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, strings.TrimRight(c.BaseURL, "/")+IntakePath, bytes.NewReader(body))
	if err != nil {
		return out, err
	}
	httpReq.Header.Set("Content-Type", "application/json")
	if err = serviceauth.SignRequest(httpReq, c.Caller, c.Secret, body, time.Now()); err != nil {
		return out, err
	}
	client := c.HTTP
	if client == nil {
		client = &http.Client{Timeout: 10 * time.Second}
	}
	resp, err := client.Do(httpReq)
	if err != nil {
		return out, err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode == http.StatusOK || resp.StatusCode == http.StatusCreated {
		var envelope struct {
			Data IntakeResult `json:"data"`
		}
		if err = json.Unmarshal(raw, &envelope); err != nil || envelope.Data.CaseID == "" {
			return out, fmt.Errorf("verificationintake: unreadable intake response")
		}
		return envelope.Data, nil
	}
	if resp.StatusCode >= 400 && resp.StatusCode < 500 && resp.StatusCode != http.StatusRequestTimeout && resp.StatusCode != http.StatusTooManyRequests && resp.StatusCode != http.StatusUnauthorized {
		return out, fmt.Errorf("%w: status %d", ErrPermanent, resp.StatusCode)
	}
	return out, fmt.Errorf("verificationintake: intake returned status %d", resp.StatusCode)
}
