// Package adminresources exposes notification-service's fixed, minimized
// Secure Admin owner projections: messages, deliveries, templates, the
// template catalogue and devices.
//
// Every projection is built from explicitly listed columns. Message titles,
// bodies, data and template data, recipient email and phone, provider error
// text, template copy and device tokens are never selected. A device is
// identified by a SHA-256 token fingerprint and a template by its key,
// locale and content digest.
package adminresources

import (
	"cosmicforge/logistics/shared/go/adminowner"
)

const Owner = "notification-service"

// Specs is the compiled SQL dictionary for the NotificationProfile kinds.
func Specs() map[string]adminowner.SQLSpec {
	p := adminowner.NotificationProfile()
	return map[string]adminowner.SQLSpec{
		"messages": {Definition: p.Definitions["messages"], Table: `(SELECT m.id, upper(m.status) AS status, m.admin_version, m.created_at, m.updated_at,
 m.source_service, m.event_type, m.recipient_type, m.recipient_id, m.template_key, m.locale, upper(m.priority) AS priority,
 jsonb_array_length(m.channels) AS channel_count,
 (SELECT count(*) FROM notification_deliveries d WHERE d.message_id = m.id) AS delivery_count,
 (SELECT count(*) FROM notification_deliveries d WHERE d.message_id = m.id AND d.status IN ('failed', 'dead_lettered')) AS failed_delivery_count,
 CASE WHEN m.template_key IS NULL THEN NULL ELSE m.template_key || ':' || m.locale END AS template_ref
 FROM notification_messages m)`, StateColumn: "status", VersionColumn: "admin_version",
			BindingColumns: []string{"source_service", "recipient_type", "recipient_id"},
			Dimensions:     map[string]string{"source_service": "source_service", "event_type": "event_type", "recipient_type": "recipient_type", "template_key": "template_key", "locale": "locale", "priority": "priority"},
			Counters:       map[string]string{"channel_count": "channel_count", "delivery_count": "delivery_count", "failed_delivery_count": "failed_delivery_count"},
			References:     map[string]string{"recipient": "recipient_id", "template": "template_ref"},
			TimelineTable:  actionTimeline, TimelineParentColumn: "subject_ref", TimelineTypeColumn: "action", TimelineTimeColumn: "created_at"},
		"deliveries": {Definition: p.Definitions["deliveries"], Table: `(SELECT d.id, d.message_id, upper(d.status) AS status, d.created_at, d.updated_at, d.channel, d.provider, d.attempts,
 to_char(d.next_attempt_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS next_attempt_at_utc
 FROM notification_deliveries d)`, StateColumn: "status",
			BindingColumns: []string{"message_id", "channel"},
			Dimensions:     map[string]string{"channel": "channel", "provider": "provider", "next_attempt_at": "next_attempt_at_utc"},
			Counters:       map[string]string{"attempts": "attempts"},
			References:     map[string]string{"message": "message_id"},
			TimelineTable:  `(SELECT a.id, a.delivery_id, upper(a.status) AS status, a.created_at FROM notification_delivery_attempts a)`, TimelineRefExpression: "e.id::text", TimelineParentColumn: "delivery_id", TimelineTypeColumn: "status", TimelineTimeColumn: "created_at"},
		"template-catalogues": {Definition: p.Definitions["template-catalogues"], Table: "notification_template_catalogue_overview", StateColumn: "status", VersionColumn: "version",
			BindingColumns: []string{"id"},
			Counters:       map[string]string{"templates_total": "templates_total", "templates_active": "templates_active"}},
		"templates": {Definition: p.Definitions["templates"], Table: `(SELECT t.key, t.locale, t.catalogue_id, CASE WHEN t.active THEN 'ACTIVE' ELSE 'DISABLED' END AS status,
 t.admin_version, t.content_version, t.created_at, t.updated_at,
 (SELECT string_agg(c, '/' ORDER BY c) FROM jsonb_array_elements_text(t.default_channels) c) AS channels,
 encode(sha256(convert_to(t.title, 'UTF8') || '\x00'::bytea || convert_to(t.body, 'UTF8') || '\x00'::bytea || convert_to(t.default_channels::text, 'UTF8')), 'hex') AS content_sha256
 FROM notification_templates t)`, ReferenceExpression: "(t.key || ':' || t.locale)", StateColumn: "status", VersionColumn: "admin_version",
			BindingColumns: []string{"key", "locale", "catalogue_id"},
			Dimensions:     map[string]string{"template_key": "key", "locale": "locale", "channels": "channels", "content_sha256": "content_sha256"},
			Counters:       map[string]string{"content_version": "content_version"},
			References:     map[string]string{"template_catalogue": "catalogue_id"},
			TimelineTable:  `(SELECT v.key || ':' || v.locale || ':' || v.content_version AS id, v.key || ':' || v.locale AS template_ref, v.action, v.created_at FROM notification_template_versions v)`, TimelineRefExpression: "e.id", TimelineParentColumn: "template_ref", TimelineTypeColumn: "action", TimelineTimeColumn: "created_at"},
		"devices": {Definition: p.Definitions["devices"], Table: `(SELECT v.id, CASE WHEN v.active THEN 'ACTIVE' ELSE 'INACTIVE' END AS status, v.created_at, v.updated_at,
 v.recipient_type, v.recipient_id, v.platform, v.app, left(encode(sha256(convert_to(v.token, 'UTF8')), 'hex'), 32) AS token_fingerprint
 FROM notification_devices v)`, StateColumn: "status",
			BindingColumns: []string{"recipient_type", "recipient_id", "token_fingerprint"},
			Dimensions:     map[string]string{"recipient_type": "recipient_type", "platform": "platform", "app": "app", "token_fingerprint": "token_fingerprint"},
			References:     map[string]string{"recipient": "recipient_id"}},
	}
}

// actionTimeline exposes only the action and time of each administrative
// action on a message, never its staff or reason.
const actionTimeline = `(SELECT x.id, x.subject_ref, x.action, x.created_at FROM notification_admin_actions x)`

// Source is the SQL source for the profile kinds.
func Source() *adminowner.SQLSource {
	return adminowner.NewSQLSource(Owner, Specs())
}
