// Package admincommands implements notification-service's closed Secure Admin
// command dictionary (shared/go/admincommand.NotificationSpec) against its own
// template and delivery state, inside the transaction that also records the
// immutable owner decision.
//
// Template upserts record a new immutable content version; DISABLE and ENABLE
// switch the template the message pipeline resolves. RESEND_MESSAGE re-arms a
// message's failed deliveries for Notification's own retry worker; it never
// composes new content or bypasses recipient preferences.
package admincommands

import (
	"context"
	"encoding/json"
	"errors"
	"regexp"
	"sort"
	"strings"

	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/notifications"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// CatalogueID is the single template catalogue every template command addresses.
const CatalogueID = "karryam"

// Outcome is the owner's report on every applied command.
const Outcome = "APPLIED_BY_NOTIFICATION_OWNER"

type Executor struct{}

func Spec() admincommand.Spec { return admincommand.NotificationSpec() }

var (
	templateKey    = regexp.MustCompile(`^[a-z0-9][a-z0-9._-]{0,95}$`)
	templateLocale = regexp.MustCompile(`^(default|[a-z]{2,3}(-[A-Z]{2})?)$`)
)

// splitTemplateRef parses a case_ref of the form "key:locale".
func splitTemplateRef(ref string) (string, string, bool) {
	key, locale, ok := strings.Cut(ref, ":")
	return key, locale, ok && templateKey.MatchString(key) && templateLocale.MatchString(locale)
}

// parseChannels accepts a comma-separated subset of Notification's channels.
func parseChannels(raw string) ([]string, bool) {
	if raw == "" {
		return []string{notifications.ChannelPush, notifications.ChannelWebSocket, notifications.ChannelInApp}, true
	}
	allowed := map[string]bool{notifications.ChannelPush: true, notifications.ChannelEmail: true, notifications.ChannelWebSocket: true, notifications.ChannelInApp: true}
	seen := map[string]bool{}
	var out []string
	for _, part := range strings.Split(raw, ",") {
		if !allowed[part] || seen[part] {
			return nil, false
		}
		seen[part] = true
		out = append(out, part)
	}
	sort.Strings(out)
	return out, true
}

// TemplateDigestSQL is the template content digest over a stored row (alias
// t), the same expression the templates projection discloses, so a recorded
// content version and the live template compare byte for byte.
const TemplateDigestSQL = `encode(sha256(convert_to(t.title, 'UTF8') || '\x00'::bytea || convert_to(t.body, 'UTF8') || '\x00'::bytea || convert_to(t.default_channels::text, 'UTF8')), 'hex')`

func (e Executor) Current(ctx context.Context, tx pgx.Tx, kind, id string) (int64, string, error) {
	var version int64
	var state string
	var err error
	switch kind {
	case "template-catalogues":
		err = tx.QueryRow(ctx, `SELECT version, status FROM notification_template_catalogues WHERE id=$1`, id).Scan(&version, &state)
	case "messages":
		if _, parseErr := uuid.Parse(id); parseErr != nil {
			return 0, "", admincommand.ErrNotFound
		}
		err = tx.QueryRow(ctx, `SELECT admin_version, upper(status) FROM notification_messages WHERE id=$1`, id).Scan(&version, &state)
	default:
		return 0, "", admincommand.ErrNotFound
	}
	if errors.Is(err, pgx.ErrNoRows) {
		return 0, "", admincommand.ErrNotFound
	}
	return version, state, err
}

func (e Executor) Apply(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	var err error
	switch in.Action {
	case "UPSERT_TEMPLATE", "DISABLE_TEMPLATE", "ENABLE_TEMPLATE":
		out, err = e.applyTemplate(ctx, tx, in)
	case "RESEND_MESSAGE":
		out, err = e.resendMessage(ctx, tx, in)
	default:
		return out, admincommand.ErrInvalid
	}
	if err != nil {
		var pg *pgconn.PgError
		if errors.As(err, &pg) && (pg.Code == "23505" || pg.Code == "23514") {
			return admincommand.Transition{}, admincommand.ErrConflict
		}
		return admincommand.Transition{}, err
	}
	return out, nil
}

func templateState(active bool) string {
	if active {
		return "ACTIVE"
	}
	return "DISABLED"
}

func (e Executor) applyTemplate(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	if in.SubjectKind != "template-catalogues" || in.SubjectID != CatalogueID {
		return out, admincommand.ErrNotFound
	}
	var catalogue string
	if err := tx.QueryRow(ctx, `SELECT id FROM notification_template_catalogues WHERE id=$1 FOR SHARE`, in.SubjectID).Scan(&catalogue); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return out, admincommand.ErrNotFound
		}
		return out, err
	}
	key, locale, ok := splitTemplateRef(in.CaseRef)
	if !ok {
		return out, admincommand.ErrInvalid
	}
	var version, contentVersion int64
	var active bool
	err := tx.QueryRow(ctx, `SELECT admin_version, content_version, active FROM notification_templates WHERE key=$1 AND locale=$2 AND catalogue_id=$3 FOR UPDATE`, key, locale, CatalogueID).Scan(&version, &contentVersion, &active)
	exists := err == nil
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return out, err
	}
	if !exists {
		version = 0
	}
	if version != in.ExpectedVersion {
		return out, admincommand.ErrConflict
	}
	prior := "NONE"
	if exists {
		prior = templateState(active)
	}
	next := prior
	switch in.Action {
	case "UPSERT_TEMPLATE":
		channels, ok := parseChannels(in.Params["channels"])
		if !ok {
			return out, admincommand.ErrRejected
		}
		rawChannels, _ := json.Marshal(channels)
		title, body := in.Params["title"], in.Params["body"]
		if exists {
			contentVersion++
			_, err = tx.Exec(ctx, `UPDATE notification_templates SET title=$3,body=$4,default_channels=$5,content_version=$6,admin_version=admin_version+1,updated_by=$7,updated_at=now() WHERE key=$1 AND locale=$2 AND admin_version=$8`, key, locale, title, body, rawChannels, contentVersion, in.Staff, version)
		} else {
			contentVersion, next = 1, "ACTIVE"
			_, err = tx.Exec(ctx, `INSERT INTO notification_templates(key,locale,title,body,default_channels,active,admin_version,content_version,catalogue_id,updated_by) VALUES($1,$2,$3,$4,$5,true,1,1,$6,$7)`, key, locale, title, body, rawChannels, CatalogueID, in.Staff)
		}
		if err != nil {
			return out, err
		}
		if _, err = tx.Exec(ctx, `INSERT INTO notification_template_versions(key,locale,content_version,title,body,default_channels,content_sha256,action,staff_ref,reason_code,operation_id) SELECT t.key,t.locale,t.content_version,t.title,t.body,t.default_channels,`+TemplateDigestSQL+`,$4,$5,$6,$7 FROM notification_templates t WHERE t.key=$1 AND t.locale=$2 AND t.content_version=$3`, key, locale, contentVersion, in.Action, in.Staff, in.ReasonCode, in.OperationID); err != nil {
			return out, err
		}
	case "DISABLE_TEMPLATE", "ENABLE_TEMPLATE":
		enable := in.Action == "ENABLE_TEMPLATE"
		if !exists || active == enable {
			return out, admincommand.ErrRejected
		}
		next = templateState(enable)
		if _, err = tx.Exec(ctx, `UPDATE notification_templates SET active=$3,admin_version=admin_version+1,updated_by=$4,updated_at=now() WHERE key=$1 AND locale=$2 AND admin_version=$5`, key, locale, enable, in.Staff, version); err != nil {
			return out, err
		}
	}
	if _, err = tx.Exec(ctx, `INSERT INTO notification_admin_actions(subject_kind,subject_ref,action,prior_state,resulting_state,affected,staff_ref,reason_code,operation_id) VALUES('templates',$1,$2,$3,$4,1,$5,$6,$7)`, in.CaseRef, in.Action, prior, next, in.Staff, in.ReasonCode, in.OperationID); err != nil {
		return out, err
	}
	return admincommand.Transition{PriorVersion: version, PriorState: prior, ResultingState: next, Outcome: Outcome}, nil
}

// resendMessage re-arms every failed or dead-lettered delivery of a message
// for Notification's own retry worker, with a fresh attempt budget. Delivered,
// suppressed and skipped deliveries are never repeated.
func (e Executor) resendMessage(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	if in.SubjectKind != "messages" {
		return out, admincommand.ErrNotFound
	}
	if _, err := uuid.Parse(in.SubjectID); err != nil {
		return out, admincommand.ErrNotFound
	}
	var version int64
	var status string
	err := tx.QueryRow(ctx, `SELECT admin_version, status FROM notification_messages WHERE id=$1 FOR UPDATE`, in.SubjectID).Scan(&version, &status)
	if errors.Is(err, pgx.ErrNoRows) {
		return out, admincommand.ErrNotFound
	}
	if err != nil {
		return out, err
	}
	if version != in.ExpectedVersion {
		return out, admincommand.ErrConflict
	}
	tag, err := tx.Exec(ctx, `UPDATE notification_deliveries SET status='retrying',attempts=0,next_attempt_at=now(),last_error=NULL,updated_at=now() WHERE message_id=$1 AND status IN ('failed','dead_lettered')`, in.SubjectID)
	if err != nil {
		return out, err
	}
	affected := tag.RowsAffected()
	if affected == 0 {
		return out, admincommand.ErrRejected
	}
	if _, err = tx.Exec(ctx, `UPDATE notification_messages SET status='retrying',admin_version=admin_version+1,updated_at=now() WHERE id=$1`, in.SubjectID); err != nil {
		return out, err
	}
	next := "RETRYING"
	prior := strings.ToUpper(status)
	if _, err = tx.Exec(ctx, `INSERT INTO notification_admin_actions(subject_kind,subject_ref,action,prior_state,resulting_state,affected,staff_ref,reason_code,operation_id) VALUES('messages',$1,$2,$3,$4,$5,$6,$7,$8)`, in.SubjectID, in.Action, prior, next, affected, in.Staff, in.ReasonCode, in.OperationID); err != nil {
		return out, err
	}
	return admincommand.Transition{PriorVersion: version, PriorState: prior, ResultingState: next, Outcome: Outcome}, nil
}

var _ admincommand.Executor = Executor{}
