package branches

import (
	"encoding/json"
	"strconv"
	"strings"

	"cosmicforge/logistics/shared/go/apperrors"
)

const (
	DefaultLimit = 20
	MaxLimit     = 50
	MaxOffset    = 1000
)

type Query struct {
	Latitude     float64
	Longitude    float64
	Capabilities []string
	Limit        int
	Offset       int
}

type Storefront struct {
	BranchID        string          `json:"branch_id"`
	BusinessID      string          `json:"business_id"`
	Name            string          `json:"name"`
	BrandName       string          `json:"brand_name,omitempty"`
	Description     string          `json:"description,omitempty"`
	MediaRefs       json.RawMessage `json:"media_refs"`
	ImageURLs       []string        `json:"image_urls"`
	Capabilities    []string        `json:"capabilities"`
	AddressLine1    string          `json:"address_line1"`
	City            string          `json:"city"`
	Region          string          `json:"region"`
	Latitude        float64         `json:"latitude"`
	Longitude       float64         `json:"longitude"`
	DistanceMeters  int             `json:"distance_meters"`
	IsOpen          bool            `json:"is_open"`
	AcceptingOrders bool            `json:"accepting_orders"`
	PickupEnabled   bool            `json:"pickup_enabled"`
	VerifiedBrand   bool            `json:"verified_brand"`
}

type Page struct {
	Storefronts []Storefront `json:"storefronts"`
	Limit       int          `json:"limit"`
	Offset      int          `json:"offset"`
	HasMore     bool         `json:"has_more"`
}

// ParseQuery validates raw query parameters. Coordinates are mandatory: the
// directory only ever answers "who delivers to this point".
func ParseQuery(lat, lng, limit, offset string) (Query, error) {
	var q Query
	var fields []apperrors.FieldViolation

	var err error
	if q.Latitude, err = strconv.ParseFloat(strings.TrimSpace(lat), 64); err != nil || q.Latitude < -90 || q.Latitude > 90 {
		fields = append(fields, apperrors.FieldViolation{Field: "lat", Message: "Latitude must be between -90 and 90."})
	}
	if q.Longitude, err = strconv.ParseFloat(strings.TrimSpace(lng), 64); err != nil || q.Longitude < -180 || q.Longitude > 180 {
		fields = append(fields, apperrors.FieldViolation{Field: "lng", Message: "Longitude must be between -180 and 180."})
	}
	if len(fields) == 0 && q.Latitude == 0 && q.Longitude == 0 {
		fields = append(fields, apperrors.FieldViolation{Field: "lat", Message: "A real location is required."})
	}

	q.Limit = DefaultLimit
	if s := strings.TrimSpace(limit); s != "" {
		n, convErr := strconv.Atoi(s)
		if convErr != nil || n < 1 || n > MaxLimit {
			fields = append(fields, apperrors.FieldViolation{Field: "limit", Message: "Limit must be between 1 and 50."})
		}
		q.Limit = n
	}
	if s := strings.TrimSpace(offset); s != "" {
		n, convErr := strconv.Atoi(s)
		if convErr != nil || n < 0 || n > MaxOffset {
			fields = append(fields, apperrors.FieldViolation{Field: "offset", Message: "Offset must be between 0 and 1000."})
		}
		q.Offset = n
	}

	if len(fields) > 0 {
		return Query{}, apperrors.Validation("Check your search details.", fields)
	}
	return q, nil
}
