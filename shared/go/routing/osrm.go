package routing

import (
	"context"
	"cosmicforge/logistics/shared/go/geo"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"strings"
)

// OSRM uses the configured driving road network for map geometry. It never
// changes an agreed delivery fee and does not claim motorcycle-specific access.
type OSRM struct {
	BaseURL    string
	HTTPClient *http.Client
}

func NewOSRM(origin string) *OSRM {
	return &OSRM{strings.TrimRight(strings.TrimSpace(origin), "/"), &http.Client{Timeout: DefaultTimeout}}
}
func (c *OSRM) Route(ctx context.Context, a, b geo.Point, mode TravelMode) (Route, error) {
	if c == nil || c.BaseURL == "" {
		return Route{}, ErrNotConfigured
	}
	if !a.HasFix() || !b.HasFix() {
		return Route{}, fmt.Errorf("routing: real coordinates required")
	}
	path := fmt.Sprintf("%s/route/v1/driving/%.7f,%.7f;%.7f,%.7f?overview=full&geometries=polyline&steps=false", c.BaseURL, a.Lng, a.Lat, b.Lng, b.Lat)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, path, nil)
	if err != nil {
		return Route{}, err
	}
	client := c.HTTPClient
	if client == nil {
		client = &http.Client{Timeout: DefaultTimeout}
	}
	response, err := client.Do(req)
	if err != nil {
		return Route{}, err
	}
	defer response.Body.Close()
	if response.StatusCode != 200 {
		return Route{}, fmt.Errorf("routing: road service HTTP %d", response.StatusCode)
	}
	var result struct {
		Code   string `json:"code"`
		Routes []struct {
			Geometry string  `json:"geometry"`
			Distance float64 `json:"distance"`
			Duration float64 `json:"duration"`
		} `json:"routes"`
	}
	if err = json.NewDecoder(io.LimitReader(response.Body, 2<<20)).Decode(&result); err != nil {
		return Route{}, err
	}
	if result.Code != "Ok" || len(result.Routes) == 0 {
		return Route{}, fmt.Errorf("routing: no road route")
	}
	r := result.Routes[0]
	if r.Distance < 0 || r.Duration < 0 || math.IsNaN(r.Distance) || math.IsNaN(r.Duration) {
		return Route{}, fmt.Errorf("routing: invalid road measures")
	}
	points, err := geo.DecodePolyline(r.Geometry)
	if err != nil || len(points) < 2 {
		return Route{}, fmt.Errorf("routing: invalid road geometry")
	}
	return Route{Polyline: r.Geometry, DistanceM: int64(math.Round(r.Distance)), DurationS: int64(math.Ceil(r.Duration))}, nil
}

func (c *OSRM) Enabled() bool { return c != nil && c.BaseURL != "" }
