// Package marketmodels defines markets and operating zones (addendum §29):
// country -> market -> operating_zone. Every booking resolves to one of each
// at creation, and the geo index is partitioned by market so candidate search
// is scoped before eligibility filtering runs.
package marketmodels

import "time"

type Market struct {
	ID        string
	Country   string
	Name      string
	Code      string
	Status    string
	CreatedAt time.Time
	UpdatedAt time.Time
}

// Zone's coverage is a simple circle (Center + RadiusKm), not a polygon — no
// PostGIS is installed and none is needed at this platform's scale. RadiusKm is
// "how far this zone's coverage extends", and is used to resolve which zone a
// point belongs to — for a booking's pickup, and for a driver going online.
//
// RadiusKm is NOT how far the matcher searches, despite the column being named
// match_radius_km. Matching reads TAXI_MATCH_MAX_RADIUS_KM /
// TAXI_MATCH_EXPANDED_RADIUS_KM and measures driver-to-pickup; see
// booking/usecases/matching.go findEligibleCandidates. Do not reintroduce
// RadiusKm as a search radius — provider_availability's CheckAvailability used
// to, and reported drivers the matcher then refused to offer.
type Zone struct {
	ID                string
	MarketID          string
	Name              string
	Code              string
	CenterLat         float64
	CenterLng         float64
	RadiusKm          float64
	SupportedClasses  []string
	IsAirportZone     bool
	ComplianceProfile string
	Version           int
	Status            string
	CreatedAt         time.Time
	UpdatedAt         time.Time
}

// SupportsClass reports whether vehicleClass is bookable in this zone.
func (z Zone) SupportsClass(vehicleClass string) bool {
	for _, c := range z.SupportedClasses {
		if c == vehicleClass {
			return true
		}
	}
	return false
}
