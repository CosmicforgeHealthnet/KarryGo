package branches

import (
	"context"
	"encoding/json"
	"math"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/vendor-service/internal/platform/customermedia"
)

type Queryer interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
}

type Repository struct {
	db Queryer
}

func NewRepository(db Queryer) *Repository {
	return &Repository{db: db}
}

// A branch is listed only when the customer's point lies inside its delivery
// radius and the branch, its business, the business capability and the
// branch capability are all ACTIVE. Opening hours are evaluated in the
// branch's own timezone; weekday follows ISO numbering (1 = Monday).
const storefrontSQL = `
WITH candidates AS (
	SELECT br.id, br.business_id, br.display_name, br.address_line1, br.city, br.region,
		br.latitude::float8 AS lat, br.longitude::float8 AS lng, br.timezone,
		COALESCE(NULLIF(b.trading_name, ''), b.legal_name) AS business_name,
		COALESCE(vb.display_name, '') AS brand_name,
		COALESCE(vb.description, '') AS brand_description,
		-- The branch's own brand pictures, else its business's brand that has
		-- some (a branch created before any brand was linked); cover first.
		COALESCE((
			SELECT jsonb_agg(m ORDER BY (m->>'kind') = 'COVER' DESC, ord)
			  FROM jsonb_array_elements(COALESCE(
			       NULLIF(vb.media_refs, '[]'::jsonb),
			       (SELECT x.media_refs FROM vendor_brands x
			         WHERE x.business_id = br.business_id
			           AND jsonb_array_length(COALESCE(x.media_refs, '[]'::jsonb)) > 0
			         ORDER BY x.created_at LIMIT 1),
			       '[]'::jsonb)) WITH ORDINALITY AS e(m, ord)
		), '[]'::jsonb) AS media_refs,
		COALESCE(vb.verification_state = 'VERIFIED', false) AS verified_brand,
		COALESCE(s.accepting_new_orders, false) AS accepting_orders,
		COALESCE(s.pickup_enabled, false) AS pickup_enabled,
		sa.radius_meters,
		2 * 6371000 * asin(sqrt(
			power(sin(radians(sa.center_latitude::float8 - $1) / 2), 2) +
			cos(radians($1)) * cos(radians(sa.center_latitude::float8)) *
			power(sin(radians(sa.center_longitude::float8 - $2) / 2), 2)
		)) AS area_distance,
		2 * 6371000 * asin(sqrt(
			power(sin(radians(br.latitude::float8 - $1) / 2), 2) +
			cos(radians($1)) * cos(radians(br.latitude::float8)) *
			power(sin(radians(br.longitude::float8 - $2) / 2), 2)
		)) AS distance
	FROM vendor_branches br
	JOIN vendor_businesses b ON b.id = br.business_id AND b.status = 'ACTIVE'
	JOIN vendor_branch_service_areas sa ON sa.branch_id = br.id AND sa.business_id = br.business_id
	LEFT JOIN vendor_brands vb ON vb.id = br.brand_id AND vb.business_id = br.business_id
	LEFT JOIN vendor_branch_settings s ON s.branch_id = br.id AND s.business_id = br.business_id
	WHERE br.status = 'ACTIVE'
),
eligible AS (
	SELECT c.*,
		ARRAY(
			SELECT bc.capability_type FROM vendor_branch_capabilities bc
			JOIN vendor_capabilities vc ON vc.id = bc.vendor_capability_id
				AND vc.business_id = bc.business_id AND vc.status = 'ACTIVE'
			WHERE bc.branch_id = c.id AND bc.business_id = c.business_id
				AND bc.status = 'ACTIVE' AND bc.capability_type = ANY($3)
			ORDER BY bc.capability_type
		) AS capabilities,
		EXISTS (
			SELECT 1 FROM vendor_branch_hours h
			WHERE h.branch_id = c.id AND h.business_id = c.business_id AND NOT h.is_closed
				AND h.weekday = EXTRACT(ISODOW FROM now() AT TIME ZONE c.timezone)
				AND (now() AT TIME ZONE c.timezone)::time >= h.opens_at
				AND (now() AT TIME ZONE c.timezone)::time < h.closes_at
		) AS is_open
	FROM candidates c
	WHERE c.area_distance <= c.radius_meters
)
SELECT id, business_id, display_name, business_name, brand_name, brand_description, media_refs,
	capabilities, address_line1, city, region, lat, lng, distance, is_open, accepting_orders,
	pickup_enabled, verified_brand
FROM eligible
WHERE cardinality(capabilities) > 0
ORDER BY (is_open AND accepting_orders) DESC, distance ASC, id ASC
LIMIT $4 OFFSET $5`

// List fetches one row beyond the page to report HasMore without a count query.
func (r *Repository) List(ctx context.Context, q Query) (Page, error) {
	rows, err := r.db.Query(ctx, storefrontSQL, q.Latitude, q.Longitude, q.Capabilities, q.Limit+1, q.Offset)
	if err != nil {
		return Page{}, err
	}
	defer rows.Close()

	page := Page{Storefronts: make([]Storefront, 0, q.Limit), Limit: q.Limit, Offset: q.Offset}
	for rows.Next() {
		var (
			s            Storefront
			businessName string
			mediaRefs    []byte
			distance     float64
		)
		if err := rows.Scan(&s.BranchID, &s.BusinessID, &s.Name, &businessName, &s.BrandName, &s.Description,
			&mediaRefs, &s.Capabilities, &s.AddressLine1, &s.City, &s.Region, &s.Latitude, &s.Longitude,
			&distance, &s.IsOpen, &s.AcceptingOrders, &s.PickupEnabled, &s.VerifiedBrand); err != nil {
			return Page{}, err
		}
		if s.BrandName == "" {
			s.BrandName = businessName
		}
		s.MediaRefs = json.RawMessage(mediaRefs)
		s.ImageURLs = customermedia.URLsFromJSON(s.MediaRefs)
		s.DistanceMeters = int(math.Round(distance))
		page.Storefronts = append(page.Storefronts, s)
	}
	if err := rows.Err(); err != nil {
		return Page{}, err
	}
	if len(page.Storefronts) > q.Limit {
		page.Storefronts = page.Storefronts[:q.Limit]
		page.HasMore = true
	}
	return page, nil
}
