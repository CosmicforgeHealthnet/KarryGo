// Package adminresources exposes partner-web-service's fixed, minimized owner
// projections to Centralized Admin through the admin bridge (KG4): partner
// accounts and API key metadata. It never selects business email or phone,
// addresses, logos, password or key hashes, webhook secrets or session tokens.
package adminresources

import (
	"context"
	"time"

	"cosmicforge/logistics/shared/go/admincontext"
	"cosmicforge/logistics/shared/go/adminowner"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const Owner = "partner-web-service"

// accountsTable reports account status in upper case (ACTIVE, PENDING,
// SUSPENDED, DISABLED) with live counts; the label is the business name.
const accountsTable = `(SELECT a.id,upper(a.status) AS status,a.plan,a.version,a.created_at,a.created_at AS updated_at,a.business_name AS label,
 a.pre_suspension_status,a.platform_suspension_reason,
 (SELECT count(*) FROM partner_api_keys k WHERE k.partner_id=a.id AND k.status='active') AS active_api_keys,
 (SELECT count(*) FROM partner_webhooks w WHERE w.partner_id=a.id AND w.status='active') AS active_webhooks,
 (SELECT count(*) FROM partner_sessions s WHERE s.partner_id=a.id AND s.revoked_at IS NULL AND s.expires_at>now()) AS active_sessions,
 (SELECT count(*) FROM partner_bookings b WHERE b.partner_id=a.id) AS bookings_total
 FROM partner_accounts a)`

// apiKeysTable discloses key metadata only: the public prefix, environment,
// lifecycle times and how many permission scopes it carries.
const apiKeysTable = `(SELECT k.id,k.partner_id,upper(k.status) AS status,k.environment,k.key_prefix,k.expires_at,k.last_used_at,k.revoked_at,k.revoked_by_platform,
 k.version,k.created_at,COALESCE(k.revoked_at,k.created_at) AS updated_at,cardinality(k.permissions) AS permissions
 FROM partner_api_keys k)`

type SourceReader struct{ *adminowner.SQLSource }

func Source() *SourceReader {
	return &SourceReader{adminowner.NewSQLSource(Owner, map[string]adminowner.SQLSpec{
		"accounts": {Table: accountsTable, StateColumn: "status", VersionColumn: "version", LabelColumn: "label", BindingExpression: "jsonb_build_object('partner',t.id)", Dimensions: map[string]string{"plan": "plan", "pre_suspension_status": "pre_suspension_status", "platform_suspension_reason": "platform_suspension_reason"}, Counters: map[string]string{"active_api_keys": "active_api_keys", "active_webhooks": "active_webhooks", "active_sessions": "active_sessions", "bookings_total": "bookings_total"}, References: map[string]string{}},
		"api-keys": {Table: apiKeysTable, StateColumn: "status", VersionColumn: "version", BindingExpression: "jsonb_build_object('partner',t.partner_id,'key',t.id)", Dimensions: map[string]string{"environment": "environment", "key_prefix": "key_prefix", "expires_at": "expires_at", "last_used_at": "last_used_at", "revoked_at": "revoked_at", "revoked_by_platform": "revoked_by_platform"}, Counters: map[string]string{"permissions": "permissions"}, References: map[string]string{"partner": "partner_id"}},
	})}
}

// Read normalizes timestamps to UTC RFC 3339 so every disclosed dimension is
// an opaque token, then reseals the snapshot ETag.
func (s *SourceReader) Read(ctx context.Context, tx pgx.Tx, kind, id string, detail bool) (adminowner.Resource, error) {
	item, err := s.SQLSource.Read(ctx, tx, kind, id, detail)
	if err != nil {
		return item, err
	}
	for i, d := range item.Dimensions {
		switch d.Name {
		case "expires_at", "last_used_at", "revoked_at":
			if d.Value != nil {
				at, err := time.Parse(time.RFC3339Nano, *d.Value)
				if err != nil {
					return adminowner.Resource{}, err
				}
				value := at.UTC().Format(time.RFC3339Nano)
				item.Dimensions[i].Value = &value
			}
		}
	}
	item.SnapshotETag = ""
	item.SnapshotETag = admincontext.Fingerprint(item)
	return item, nil
}

// Runtime builds the owner read handler; disabled by default
// (PARTNER_ADMIN_RESOURCE_READ_ENABLED) without touching credentials.
func Runtime(ctx context.Context, db *pgxpool.Pool) (*adminowner.Handler, error) {
	p := adminowner.PartnerProfile()
	return adminowner.FromEnvironment(ctx, db, Source(), p.Definitions, Owner, p.Prefix, p.Path)
}
