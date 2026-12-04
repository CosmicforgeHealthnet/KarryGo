// Package realtime is Fleet's realtime delivery to its own staff (Section 60,
// notification-service "register realtime audience"; gap 60-8).
//
// Fleet does not run sockets. notification-service owns the websocket hub
// and, since X4, a realtime-audience API. Fleet:
//
//   - registers each organization's ACTIVE staff as one audience
//     ("fleet-org-<org>-operations"), re-registering only when the staff list
//     changed and removing the audience when no active staff remain;
//   - publishes the configured event families to it, as the
//     "notification-realtime" consumer of the existing signed event-delivery
//     worker, so per-aggregate ordering, retry, dead-lettering and replay are
//     the ones every other consumer gets;
//   - issues its staff a realtime token for their own recipient identity.
//
// Publications carry references only (event id, type, aggregate, version,
// organization, time). A board refetches the resource through Fleet's own
// authorized API, so nothing a staff member could not read leaks through the
// socket. Backfilled deliveries are acknowledged without publishing, as the
// event contract requires for side effects.
package realtime

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/serviceauth"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
)

// ConsumerName is the event-delivery consumer that feeds realtime.
const ConsumerName = "notification-realtime"

// RecipientType is the hub recipient type of a Fleet organization user.
const RecipientType = "fleet_organization_user"

// AudienceType is the audience type Fleet registers.
const AudienceType = "organization_staff"

// WebSocketPath is notification-service's websocket route.
const WebSocketPath = "/api/v1/notifications/ws"

const audienceBase = "/api/v1/notifications/realtime/audiences/"

// AudienceKey is the notification-service audience key of an organization.
func AudienceKey(organizationID string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(organizationID) {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9', r == '_', r == '-':
			b.WriteRune(r)
		default:
			b.WriteRune('-')
		}
	}
	return "fleet-org-" + b.String() + "-operations"
}

// Notifier calls notification-service, signed as fleet-partner-service.
type Notifier struct {
	BaseURL string
	Secret  []byte
	Client  *http.Client
	Now     func() time.Time
}

// Configured reports whether the notifier can call.
func (n *Notifier) Configured() bool { return n != nil && n.BaseURL != "" && len(n.Secret) > 0 }

func (n *Notifier) call(ctx context.Context, method, path string, body any, out any) (int, error) {
	var raw []byte
	if body != nil {
		var err error
		if raw, err = json.Marshal(body); err != nil {
			return 0, err
		}
	}
	req, err := http.NewRequestWithContext(ctx, method, strings.TrimRight(n.BaseURL, "/")+path, bytes.NewReader(raw))
	if err != nil {
		return 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	now := time.Now().UTC()
	if n.Now != nil {
		now = n.Now()
	}
	if err := serviceauth.SignRequest(req, config.ServiceName, n.Secret, raw, now); err != nil {
		return 0, err
	}
	client := n.Client
	if client == nil {
		client = &http.Client{Timeout: 5 * time.Second}
	}
	resp, err := client.Do(req)
	if err != nil {
		return 0, fmt.Errorf("realtime: notification-service call did not complete")
	}
	defer resp.Body.Close()
	payload, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if out != nil && resp.StatusCode >= 200 && resp.StatusCode < 300 {
		_ = json.Unmarshal(payload, out)
	}
	return resp.StatusCode, nil
}

// Token issues a realtime token for one organization user.
func (n *Notifier) Token(ctx context.Context, organizationUserID string) (string, int, error) {
	var out struct {
		Data struct {
			Token     string `json:"token"`
			ExpiresIn int    `json:"expires_in"`
		} `json:"data"`
	}
	status, err := n.call(ctx, http.MethodPost, "/api/v1/notifications/realtime/token",
		map[string]string{"recipient_type": RecipientType, "recipient_id": organizationUserID}, &out)
	if err != nil {
		return "", 0, err
	}
	if status < 200 || status >= 300 || out.Data.Token == "" {
		return "", 0, fmt.Errorf("realtime: token request returned %d", status)
	}
	return out.Data.Token, out.Data.ExpiresIn, nil
}

// Deliverer publishes one delivered event to its organization's audience.
type Deliverer struct {
	Pool     *pgxpool.Pool
	Notifier *Notifier
}

// Deliver implements events.Deliverer.
func (d *Deliverer) Deliver(ctx context.Context, delivery events.Delivery) events.DeliveryResult {
	if d == nil || !d.Notifier.Configured() {
		return events.DeliveryResult{Err: errors.New("realtime: notification-service is not configured")}
	}
	var stored events.Envelope
	if err := json.Unmarshal(delivery.StoredEnvelope, &stored); err != nil {
		return events.DeliveryResult{Permanent: true, Err: fmt.Errorf("realtime: stored envelope unreadable: %w", err)}
	}
	org := stored.OrganizationID
	if org == "" || delivery.Backfill {
		// Platform-scoped events have no organization audience; backfills
		// must not re-trigger side effects.
		return events.DeliveryResult{StatusCode: http.StatusNoContent, Accepted: true}
	}
	key, active, err := d.SyncAudience(ctx, org)
	if err != nil {
		return events.DeliveryResult{Err: err}
	}
	if !active {
		return events.DeliveryResult{StatusCode: http.StatusNoContent, Accepted: true}
	}
	wire := stored.Wire()
	status, err := d.Notifier.call(ctx, http.MethodPost, audienceBase+url.PathEscape(key)+"/publish", map[string]any{
		"idempotency_key": wire.EventID, "event_type": wire.EventType,
		"data": map[string]any{"eventId": wire.EventID, "eventType": wire.EventType, "aggregateType": wire.Aggregate.Type,
			"aggregateId": wire.Aggregate.ID, "aggregateVersion": wire.Aggregate.Version, "organizationId": org,
			"occurredAt": wire.OccurredAt},
	}, nil)
	if err != nil {
		return events.DeliveryResult{Err: err}
	}
	if status == http.StatusNotFound {
		// notification-service lost the audience: forget what we registered
		// so the retry registers it again.
		_, _ = d.Pool.Exec(ctx, `UPDATE fleet_partner_realtime_audiences SET members_hash = '', updated_at = now() WHERE organization_id = $1`, org)
		return events.DeliveryResult{StatusCode: status, Err: errors.New("realtime: audience missing in notification-service")}
	}
	return events.ClassifyDeliveryStatus(status)
}

// SyncAudience registers, updates or removes the organization's audience so
// it matches the organization's ACTIVE staff, calling notification-service
// only when the staff list changed. It reports the audience key and whether
// the audience is active (has members).
func (d *Deliverer) SyncAudience(ctx context.Context, organizationID string) (string, bool, error) {
	key := AudienceKey(organizationID)
	rows, err := d.Pool.Query(ctx, `SELECT id FROM fleet_partner_organization_users
		WHERE organization_id = $1 AND status = 'ACTIVE' ORDER BY id`, organizationID)
	if err != nil {
		return key, false, err
	}
	members, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return key, false, err
	}
	sum := sha256.Sum256([]byte(strings.Join(members, "\n")))
	hash := hex.EncodeToString(sum[:])
	var current string
	var removed *time.Time
	err = d.Pool.QueryRow(ctx, `SELECT members_hash, removed_at FROM fleet_partner_realtime_audiences WHERE organization_id = $1`,
		organizationID).Scan(&current, &removed)
	known := err == nil
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return key, false, err
	}
	if len(members) == 0 {
		if known && removed == nil {
			status, err := d.Notifier.call(ctx, http.MethodDelete, audienceBase+url.PathEscape(key), nil, nil)
			if err != nil {
				return key, false, err
			}
			if result := events.ClassifyDeliveryStatus(status); !result.Accepted {
				return key, false, result.Err
			}
			if _, err := d.Pool.Exec(ctx, `UPDATE fleet_partner_realtime_audiences SET members_hash = '', member_count = 0,
				removed_at = now(), updated_at = now() WHERE organization_id = $1`, organizationID); err != nil {
				return key, false, err
			}
		}
		return key, false, nil
	}
	if known && removed == nil && current == hash {
		return key, true, nil
	}
	list := make([]map[string]string, 0, len(members))
	for _, id := range members {
		list = append(list, map[string]string{"recipient_type": RecipientType, "recipient_id": id})
	}
	status, err := d.Notifier.call(ctx, http.MethodPut, audienceBase+url.PathEscape(key), map[string]any{
		"audience_type": AudienceType, "organization_id": organizationID, "members": list}, nil)
	if err != nil {
		return key, false, err
	}
	if result := events.ClassifyDeliveryStatus(status); !result.Accepted {
		return key, false, result.Err
	}
	_, err = d.Pool.Exec(ctx, `INSERT INTO fleet_partner_realtime_audiences (organization_id, audience_key, members_hash, member_count)
		VALUES ($1, $2, $3, $4)
		ON CONFLICT (organization_id) DO UPDATE SET members_hash = EXCLUDED.members_hash, member_count = EXCLUDED.member_count,
		  synced_at = now(), removed_at = NULL, updated_at = now()`, organizationID, key, hash, len(members))
	return key, true, err
}
