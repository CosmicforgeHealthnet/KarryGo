// Package securityevents is Fleet's general security-event store and
// session-risk engine (spec 56). Security events record what the
// authorization and authentication layers refused or noticed: denied
// high-risk attempts, step-up failures, session revocations, rate-limit
// denials, cross-tenant attempts and detected session risk. Identity material
// is only ever stored as keyed hashes and details are redacted before insert.
//
// Session risk is deliberately simple and explainable: a small set of named
// rules, each reported by code on the risk record, combined into LOW / MEDIUM
// / HIGH. Risk can make a session prove step-up (when enabled) but never
// suspends anyone.
package securityevents

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// Event types written to the general store.
const (
	TypeAuthorizationDenied = "authorization.denied"
	TypeStepUpFailed        = "step_up.failed"
	TypeSessionRevoked      = "session.revoked"
	TypeRateLimitDenied     = "rate_limit.denied"
	TypeCrossTenantAttempt  = "tenant.cross_tenant_attempt"
	TypeRiskDetected        = "security.risk_detected"
	TypeRefreshReuse        = "session.refresh_token_reused"
)

// Severities.
const (
	SeverityInfo     = "INFO"
	SeverityWarn     = "WARN"
	SeverityCritical = "CRITICAL"
)

// Risk levels.
const (
	RiskLow    = "LOW"
	RiskMedium = "MEDIUM"
	RiskHigh   = "HIGH"
)

// Risk rule codes. Every code is a single human-explainable fact.
const (
	RuleNewNetwork       = "NEW_NETWORK_FOR_HIGH_RISK_ACTION"
	RuleNewDevice        = "NEW_DEVICE_FOR_HIGH_RISK_ACTION"
	RuleDenialBurst      = "AUTHORIZATION_DENIAL_BURST"
	RuleRefreshReuse     = "REFRESH_TOKEN_REUSE"
	denialBurstThreshold = 5
	denialBurstWindow    = 10 * time.Minute
	riskDedupeWindow     = 15 * time.Minute
)

// Event is one security event.
type Event struct {
	OrganizationID string
	ActorType      string
	ActorID        string
	SessionID      string
	EventType      string
	Severity       string
	RequestID      string
	IPHash         string
	UAHash         string
	Details        map[string]any
}

// Publisher writes a domain event in the caller's transaction (the shape of
// events.DomainPublisher.Publish).
type Publisher interface {
	Publish(ctx context.Context, tx pgx.Tx, eventType, aggregateType, aggregateID string, aggregateVersion int64, organizationID, correlationID string, payload any) error
}

// Recorder appends security events and assesses session risk.
type Recorder struct {
	pool   *pgxpool.Pool
	events Publisher
	now    func() time.Time
}

// NewRecorder builds the recorder. events may be nil (no domain events).
func NewRecorder(pool *pgxpool.Pool, events Publisher) *Recorder {
	return &Recorder{pool: pool, events: events, now: time.Now}
}

// Record appends one event using q (a transaction, or nil for the pool).
func (r *Recorder) Record(ctx context.Context, q database.Querier, e Event) error {
	if r == nil {
		return nil
	}
	if q == nil {
		q = r.pool
	}
	if e.OrganizationID == "" || e.EventType == "" {
		return errors.New("securityevents: organization and event type are required")
	}
	if e.Severity == "" {
		e.Severity = SeverityInfo
	}
	details, err := json.Marshal(redactDetails(e.Details))
	if err != nil {
		return fmt.Errorf("securityevents: marshal details: %w", err)
	}
	_, err = q.Exec(ctx, `INSERT INTO fleet_partner_security_events
		(id, organization_id, actor_type, actor_id, session_id, event_type, severity, request_id, ip_hash, ua_hash, details)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,NULLIF($9,''),NULLIF($10,''),$11)`,
		ids.New("sev"), e.OrganizationID, e.ActorType, e.ActorID, e.SessionID, e.EventType, e.Severity,
		e.RequestID, e.IPHash, e.UAHash, details)
	if err != nil {
		return fmt.Errorf("securityevents: record: %w", err)
	}
	return nil
}

// redactDetails keeps details shallow, masks sensitive keys and bounds string
// length so a request can never smuggle a large payload into the store.
func redactDetails(in map[string]any) map[string]any {
	out := audit.Redact(in)
	if out == nil {
		return map[string]any{}
	}
	for k, v := range out {
		if s, ok := v.(string); ok && len(s) > 256 {
			out[k] = s[:256]
		}
	}
	return out
}

// RiskInput describes one request to assess.
type RiskInput struct {
	OrganizationID, SessionID, ActorID, Route, RequestID, CorrelationID, IPHash, UAHash string
	// HighRiskAction is true when the route is classified HIGH_RISK.
	HighRiskAction bool
}

// Assessment is the outcome of one assessment.
type Assessment struct {
	Level   string
	Reasons []string
}

// Level combines rule codes into a risk level: one network or device change
// is MEDIUM; both together, an authorization-denial burst or refresh-token
// reuse is HIGH.
func Level(reasons []string) string {
	has := map[string]bool{}
	for _, r := range reasons {
		has[r] = true
	}
	switch {
	case has[RuleRefreshReuse], has[RuleDenialBurst], has[RuleNewNetwork] && has[RuleNewDevice]:
		return RiskHigh
	case len(reasons) > 0:
		return RiskMedium
	}
	return RiskLow
}

// Assess evaluates the rules for one request. A MEDIUM or HIGH result is
// stored as a session risk record and announced (security.risk_detected),
// unless the same session already has an identical record from the last
// fifteen minutes.
func (r *Recorder) Assess(ctx context.Context, in RiskInput) (Assessment, error) {
	if r == nil || in.SessionID == "" || in.OrganizationID == "" {
		return Assessment{Level: RiskLow}, nil
	}
	var reasons []string
	if in.HighRiskAction {
		var sessionIP, sessionUA string
		err := r.pool.QueryRow(ctx, `SELECT COALESCE(ip_hash,''), COALESCE(user_agent_hash,'')
			FROM fleet_partner_corporate_sessions WHERE id = $1`, in.SessionID).Scan(&sessionIP, &sessionUA)
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return Assessment{}, fmt.Errorf("securityevents: read session origin: %w", err)
		}
		if sessionIP != "" && in.IPHash != "" && sessionIP != in.IPHash {
			reasons = append(reasons, RuleNewNetwork)
		}
		if sessionUA != "" && in.UAHash != "" && sessionUA != in.UAHash {
			reasons = append(reasons, RuleNewDevice)
		}
	}
	var denials int
	if err := r.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_security_events
		WHERE session_id = $1 AND event_type = $2 AND occurred_at > $3`,
		in.SessionID, TypeAuthorizationDenied, r.now().Add(-denialBurstWindow)).Scan(&denials); err != nil {
		return Assessment{}, fmt.Errorf("securityevents: count denials: %w", err)
	}
	if denials >= denialBurstThreshold {
		reasons = append(reasons, RuleDenialBurst)
	}
	assessment := Assessment{Level: Level(reasons), Reasons: reasons}
	if assessment.Level == RiskLow {
		return assessment, nil
	}
	return assessment, r.storeRisk(ctx, in, assessment)
}

// RecordRefreshReuse stores the HIGH risk a replayed refresh token proves and
// the matching security events. The family is already revoked by the caller.
func (r *Recorder) RecordRefreshReuse(ctx context.Context, organizationID, sessionID, identityID, requestID, correlationID string, revoked int64) error {
	if r == nil || organizationID == "" {
		return nil
	}
	if err := r.Record(ctx, nil, Event{OrganizationID: organizationID, ActorType: "organization_user", ActorID: identityID,
		SessionID: sessionID, EventType: TypeRefreshReuse, Severity: SeverityCritical, RequestID: requestID,
		Details: map[string]any{"revokedSessions": revoked}}); err != nil {
		return err
	}
	if err := r.Record(ctx, nil, Event{OrganizationID: organizationID, ActorType: "system", ActorID: "session-authority",
		SessionID: sessionID, EventType: TypeSessionRevoked, Severity: SeverityWarn, RequestID: requestID,
		Details: map[string]any{"reason": "refresh_token_reuse", "revokedSessions": revoked}}); err != nil {
		return err
	}
	reasons := []string{RuleRefreshReuse}
	return r.storeRisk(ctx, RiskInput{OrganizationID: organizationID, SessionID: sessionID, ActorID: identityID,
		Route: "refresh", RequestID: requestID, CorrelationID: correlationID}, Assessment{Level: Level(reasons), Reasons: reasons})
}

func (r *Recorder) storeRisk(ctx context.Context, in RiskInput, a Assessment) error {
	sort.Strings(a.Reasons)
	reasons, _ := json.Marshal(a.Reasons)
	return database.WithinTx(ctx, r.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended('fleet-session-risk:' || $1, 0))`, in.SessionID); err != nil {
			return err
		}
		var duplicate bool
		if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM fleet_partner_session_risk_records
			WHERE session_id=$1 AND risk_level=$2 AND reasons=$3::jsonb AND assessed_at > $4)`,
			in.SessionID, a.Level, reasons, r.now().Add(-riskDedupeWindow)).Scan(&duplicate); err != nil {
			return err
		}
		if duplicate {
			return nil
		}
		id := ids.New("srk")
		if _, err := tx.Exec(ctx, `INSERT INTO fleet_partner_session_risk_records
			(id, organization_id, session_id, actor_id, risk_level, reasons, route, request_id, ip_hash, ua_hash)
			VALUES ($1,$2,$3,$4,$5,$6,$7,$8,NULLIF($9,''),NULLIF($10,''))`,
			id, in.OrganizationID, in.SessionID, in.ActorID, a.Level, reasons, truncate(in.Route, 200), in.RequestID, in.IPHash, in.UAHash); err != nil {
			return fmt.Errorf("securityevents: store risk: %w", err)
		}
		severity := SeverityWarn
		if a.Level == RiskHigh {
			severity = SeverityCritical
		}
		if err := r.Record(ctx, tx, Event{OrganizationID: in.OrganizationID, ActorType: "organization_user", ActorID: in.ActorID,
			SessionID: in.SessionID, EventType: TypeRiskDetected, Severity: severity, RequestID: in.RequestID,
			IPHash: in.IPHash, UAHash: in.UAHash,
			Details: map[string]any{"riskLevel": a.Level, "reasons": strings.Join(a.Reasons, ","), "riskRecordId": id}}); err != nil {
			return err
		}
		if r.events == nil {
			return nil
		}
		return r.events.Publish(ctx, tx, "security.risk_detected.v1", "session", in.SessionID, 1, in.OrganizationID, in.CorrelationID,
			map[string]any{"sessionId": in.SessionID, "riskRecordId": id, "riskLevel": a.Level, "reasons": a.Reasons})
	})
}

func truncate(s string, n int) string {
	if len(s) > n {
		return s[:n]
	}
	return s
}
