// Package realtimeaudiences lets an internal service register a named
// realtime audience, keep its members in step, remove it, and publish to it
// over notification-service's existing websocket hub (X4, Fleet gap 60-8;
// spec Section 60, notification-service "register realtime audience").
//
// An audience belongs to the service that registered it: its key is unique
// per (source service, audience key), and no other caller can read, change
// or publish to it. Members are recipients in the hub's own vocabulary
// (recipient type + id), the same pair /realtime/token issues tokens for, so a
// member that holds a realtime token receives the audience's publications on
// its existing socket.
//
// Delivery is the hub's: in-memory per process, best effort. A publish is
// recorded once per idempotency key, so a retried publish is never sent
// twice; a client that was not connected re-reads its state from the owning
// service (publications carry references, not business data).
package realtimeaudiences

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	messageclients "cosmicforge/logistics/services/notification-service/internal/features/messages/clients"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// Limits on one audience.
const (
	MaxMembers    = 5000
	maxDataBytes  = 16 << 10
	statusActive  = "ACTIVE"
	statusRemoved = "REMOVED"
)

var (
	keyPattern       = regexp.MustCompile(`^[a-z0-9][a-z0-9_:-]{0,127}$`)
	recipientPattern = regexp.MustCompile(`^[A-Za-z0-9_:-]{1,128}$`)
	typePattern      = regexp.MustCompile(`^[a-z0-9_]{1,64}$`)
)

// Member is one recipient of an audience.
type Member struct {
	RecipientType string `json:"recipient_type"`
	RecipientID   string `json:"recipient_id"`
}

// Audience is the stored audience.
type Audience struct {
	AudienceKey    string    `json:"audience_key"`
	AudienceType   string    `json:"audience_type"`
	OrganizationID string    `json:"organization_id,omitempty"`
	Status         string    `json:"status"`
	Version        int64     `json:"version"`
	MembersHash    string    `json:"members_hash"`
	MemberCount    int       `json:"member_count"`
	UpdatedAt      time.Time `json:"updated_at"`
}

// RegisterInput replaces an audience's definition and members.
type RegisterInput struct {
	AudienceType   string   `json:"audience_type"`
	OrganizationID string   `json:"organization_id"`
	Members        []Member `json:"members"`
}

// PublishInput is one publication.
type PublishInput struct {
	IdempotencyKey string         `json:"idempotency_key"`
	EventType      string         `json:"event_type"`
	Title          string         `json:"title"`
	Body           string         `json:"body"`
	Data           map[string]any `json:"data"`
}

// PublishResult reports a publication.
type PublishResult struct {
	AudienceKey    string `json:"audience_key"`
	RecipientCount int    `json:"recipient_count"`
	Duplicate      bool   `json:"duplicate"`
}

// Service owns audiences.
type Service struct {
	db  *pgxpool.Pool
	hub messageclients.RealtimeSender
	now func() time.Time
}

// NewService builds the service.
func NewService(db *pgxpool.Pool, hub messageclients.RealtimeSender) *Service {
	return &Service{db: db, hub: hub, now: func() time.Time { return time.Now().UTC() }}
}

func validationError(field, message string) error {
	return apperrors.Validation("Check the audience.", []apperrors.FieldViolation{{Field: field, Message: message}})
}

func normalizeMembers(members []Member) ([]Member, string, error) {
	seen := map[string]bool{}
	out := make([]Member, 0, len(members))
	for _, m := range members {
		m.RecipientType = strings.TrimSpace(m.RecipientType)
		m.RecipientID = strings.TrimSpace(m.RecipientID)
		// The realtime token encodes type and id with "." separators, so a
		// member containing "." could never connect.
		if !typePattern.MatchString(m.RecipientType) || !recipientPattern.MatchString(m.RecipientID) {
			return nil, "", validationError("members", "Each member needs a recipient_type and recipient_id without dots.")
		}
		k := m.RecipientType + "\x00" + m.RecipientID
		if seen[k] {
			continue
		}
		seen[k] = true
		out = append(out, m)
	}
	if len(out) > MaxMembers {
		return nil, "", validationError("members", "Too many members.")
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].RecipientType != out[j].RecipientType {
			return out[i].RecipientType < out[j].RecipientType
		}
		return out[i].RecipientID < out[j].RecipientID
	})
	raw, _ := json.Marshal(out)
	sum := sha256.Sum256(raw)
	return out, hex.EncodeToString(sum[:]), nil
}

// Register creates or replaces an audience. Re-registering identical members
// changes nothing (changed=false); a removed audience is reactivated.
func (s *Service) Register(ctx context.Context, caller, key string, in RegisterInput) (Audience, bool, error) {
	if !keyPattern.MatchString(key) {
		return Audience{}, false, validationError("audience_key", "Use lower-case letters, digits, '_', ':' or '-'.")
	}
	in.AudienceType = strings.TrimSpace(in.AudienceType)
	if !typePattern.MatchString(in.AudienceType) {
		return Audience{}, false, validationError("audience_type", "audience_type is required.")
	}
	members, hash, err := normalizeMembers(in.Members)
	if err != nil {
		return Audience{}, false, err
	}
	changed := false
	var out Audience
	err = pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		var id, status, currentHash string
		err := tx.QueryRow(ctx, `SELECT id, status, members_hash FROM notification_realtime_audiences
			WHERE source_service = $1 AND audience_key = $2 FOR UPDATE`, caller, key).Scan(&id, &status, &currentHash)
		switch {
		case errors.Is(err, pgx.ErrNoRows):
			id = uuid.NewString()
			changed = true
			if _, err := tx.Exec(ctx, `INSERT INTO notification_realtime_audiences
				(id, source_service, audience_key, audience_type, organization_id, members_hash)
				VALUES ($1, $2, $3, $4, $5, $6)`, id, caller, key, in.AudienceType, strings.TrimSpace(in.OrganizationID), hash); err != nil {
				return err
			}
		case err != nil:
			return err
		default:
			if status == statusActive && currentHash == hash {
				break
			}
			changed = true
			if _, err := tx.Exec(ctx, `UPDATE notification_realtime_audiences SET audience_type = $2, organization_id = $3,
				members_hash = $4, status = 'ACTIVE', removed_at = NULL, version = version + 1, updated_at = now()
				WHERE id = $1`, id, in.AudienceType, strings.TrimSpace(in.OrganizationID), hash); err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `DELETE FROM notification_realtime_audience_members WHERE audience_id = $1`, id); err != nil {
				return err
			}
		}
		if changed {
			for _, m := range members {
				if _, err := tx.Exec(ctx, `INSERT INTO notification_realtime_audience_members (audience_id, recipient_type, recipient_id)
					VALUES ($1, $2, $3)`, id, m.RecipientType, m.RecipientID); err != nil {
					return err
				}
			}
		}
		out, err = s.read(ctx, tx, caller, key)
		return err
	})
	return out, changed, err
}

type queryRower interface {
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

func (s *Service) read(ctx context.Context, q queryRower, caller, key string) (Audience, error) {
	var a Audience
	err := q.QueryRow(ctx, `SELECT a.audience_key, a.audience_type, a.organization_id, a.status, a.version, a.members_hash, a.updated_at,
		(SELECT count(*) FROM notification_realtime_audience_members m WHERE m.audience_id = a.id)
		FROM notification_realtime_audiences a WHERE a.source_service = $1 AND a.audience_key = $2`, caller, key).
		Scan(&a.AudienceKey, &a.AudienceType, &a.OrganizationID, &a.Status, &a.Version, &a.MembersHash, &a.UpdatedAt, &a.MemberCount)
	if errors.Is(err, pgx.ErrNoRows) {
		return Audience{}, apperrors.NotFound("Realtime audience not found.", nil)
	}
	return a, err
}

// Get returns the caller's audience.
func (s *Service) Get(ctx context.Context, caller, key string) (Audience, error) {
	return s.read(ctx, s.db, caller, key)
}

// Remove deactivates an audience and drops its members. Removing an absent
// or already removed audience succeeds (idempotent).
func (s *Service) Remove(ctx context.Context, caller, key string) error {
	return pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		var id, status string
		err := tx.QueryRow(ctx, `SELECT id, status FROM notification_realtime_audiences WHERE source_service = $1 AND audience_key = $2 FOR UPDATE`,
			caller, key).Scan(&id, &status)
		if errors.Is(err, pgx.ErrNoRows) || (err == nil && status == statusRemoved) {
			return nil
		}
		if err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM notification_realtime_audience_members WHERE audience_id = $1`, id); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `UPDATE notification_realtime_audiences SET status = 'REMOVED', members_hash = '', removed_at = now(),
			version = version + 1, updated_at = now() WHERE id = $1`, id)
		return err
	})
}

// Publish sends one message to every member of an active audience over the
// hub, once per idempotency key.
func (s *Service) Publish(ctx context.Context, caller, key string, in PublishInput) (PublishResult, error) {
	in.IdempotencyKey = strings.TrimSpace(in.IdempotencyKey)
	in.EventType = strings.TrimSpace(in.EventType)
	if in.IdempotencyKey == "" || len(in.IdempotencyKey) > 200 {
		return PublishResult{}, validationError("idempotency_key", "idempotency_key is required.")
	}
	if in.EventType == "" || len(in.EventType) > 128 {
		return PublishResult{}, validationError("event_type", "event_type is required.")
	}
	if raw, _ := json.Marshal(in.Data); len(raw) > maxDataBytes {
		return PublishResult{}, validationError("data", "data is too large.")
	}
	result := PublishResult{AudienceKey: key}
	var members []Member
	err := pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		var id, status string
		err := tx.QueryRow(ctx, `SELECT id, status FROM notification_realtime_audiences WHERE source_service = $1 AND audience_key = $2`,
			caller, key).Scan(&id, &status)
		if errors.Is(err, pgx.ErrNoRows) || (err == nil && status != statusActive) {
			return apperrors.NotFound("Realtime audience not found.", nil)
		}
		if err != nil {
			return err
		}
		var recorded int
		err = tx.QueryRow(ctx, `SELECT recipient_count FROM notification_realtime_audience_publications
			WHERE source_service = $1 AND idempotency_key = $2`, caller, in.IdempotencyKey).Scan(&recorded)
		if err == nil {
			result.Duplicate, result.RecipientCount = true, recorded
			return nil
		}
		if !errors.Is(err, pgx.ErrNoRows) {
			return err
		}
		rows, err := tx.Query(ctx, `SELECT recipient_type, recipient_id FROM notification_realtime_audience_members WHERE audience_id = $1
			ORDER BY recipient_type, recipient_id`, id)
		if err != nil {
			return err
		}
		members, err = pgx.CollectRows(rows, pgx.RowToStructByPos[Member])
		if err != nil {
			return err
		}
		result.RecipientCount = len(members)
		tag, err := tx.Exec(ctx, `INSERT INTO notification_realtime_audience_publications
			(source_service, idempotency_key, audience_id, event_type, recipient_count) VALUES ($1, $2, $3, $4, $5)
			ON CONFLICT (source_service, idempotency_key) DO NOTHING`, caller, in.IdempotencyKey, id, in.EventType, len(members))
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			// A concurrent first publish of the same key won the record.
			result.Duplicate, members = true, nil
		}
		return nil
	})
	if err != nil || result.Duplicate {
		return result, err
	}
	data := map[string]any{}
	for k, v := range in.Data {
		data[k] = v
	}
	data["audience_key"] = key
	for _, m := range members {
		if err := s.hub.SendRealtime(ctx, messageclients.RealtimeMessage{RecipientType: m.RecipientType, RecipientID: m.RecipientID,
			EventType: in.EventType, Title: in.Title, Body: in.Body, Data: data}); err != nil {
			return result, err
		}
	}
	return result, nil
}

// Register mounts the audience routes on the notification API group behind
// service HMAC authentication, open only to the allowlisted callers.
func Register(group *gin.RouterGroup, service *Service, secrets serviceauth.Secrets, callers []string) {
	allowed := map[string]bool{}
	for _, caller := range callers {
		if name := strings.TrimSpace(caller); name != "" {
			allowed[name] = true
		}
	}
	routes := group.Group("/realtime/audiences")
	routes.Use(serviceauth.Middleware(serviceauth.NewVerifier(secrets, 5*time.Minute)), func(c *gin.Context) {
		if !allowed[c.GetString("service_name")] {
			httpx.Abort(c, apperrors.Forbidden("Service is not allowed to call this endpoint.", nil))
			return
		}
		c.Next()
	})
	routes.PUT("/:audienceKey", func(c *gin.Context) {
		var in RegisterInput
		if err := c.ShouldBindJSON(&in); err != nil {
			httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
			return
		}
		audience, changed, err := service.Register(c.Request.Context(), c.GetString("service_name"), c.Param("audienceKey"), in)
		if err != nil {
			httpx.Abort(c, err)
			return
		}
		c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"audience": audience, "changed": changed}})
	})
	routes.GET("/:audienceKey", func(c *gin.Context) {
		audience, err := service.Get(c.Request.Context(), c.GetString("service_name"), c.Param("audienceKey"))
		if err != nil {
			httpx.Abort(c, err)
			return
		}
		c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"audience": audience}})
	})
	routes.DELETE("/:audienceKey", func(c *gin.Context) {
		if err := service.Remove(c.Request.Context(), c.GetString("service_name"), c.Param("audienceKey")); err != nil {
			httpx.Abort(c, err)
			return
		}
		c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"removed": true}})
	})
	routes.POST("/:audienceKey/publish", func(c *gin.Context) {
		var in PublishInput
		if err := c.ShouldBindJSON(&in); err != nil {
			httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
			return
		}
		result, err := service.Publish(c.Request.Context(), c.GetString("service_name"), c.Param("audienceKey"), in)
		if err != nil {
			httpx.Abort(c, err)
			return
		}
		c.JSON(http.StatusAccepted, gin.H{"success": true, "data": result})
	})
}
