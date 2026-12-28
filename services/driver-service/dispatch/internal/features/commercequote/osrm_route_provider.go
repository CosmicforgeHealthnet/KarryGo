package commercequote

import (
	"context"
	"encoding/json"
	"math"
	"net/http"
	"net/url"
	"strconv"
	"strings"

	"cosmicforge/logistics/shared/go/dispatchcommerce"
)

// planOSRM obtains road distance and duration for the supplied stop order.
// It never substitutes straight-line distance when the routing authority fails.
func (p *HTTPRoutePlanner) planOSRM(ctx context.Context, points []RoutePoint, mode dispatchcommerce.Mode) (RoutePlan, error) {
	if !mode.Valid() || len(points) < 2 || len(points) > dispatchcommerce.MaxPickupStops+1 {
		return RoutePlan{}, ErrRouteServiceUnavailable
	}
	refs := make([]string, 0, len(points))
	coords := make([]string, 0, len(points))
	radiuses := make([]string, 0, len(points))
	seen := map[string]bool{}
	for _, point := range points {
		if strings.TrimSpace(point.Ref) == "" || seen[point.Ref] || math.IsNaN(point.Latitude) || math.IsNaN(point.Longitude) || math.IsInf(point.Latitude, 0) || math.IsInf(point.Longitude, 0) || math.Abs(point.Latitude) > 90 || math.Abs(point.Longitude) > 180 {
			return RoutePlan{}, ErrRouteServiceUnavailable
		}
		seen[point.Ref] = true
		refs = append(refs, point.Ref)
		coords = append(coords, strconv.FormatFloat(point.Longitude, 'f', -1, 64)+","+strconv.FormatFloat(point.Latitude, 'f', -1, 64))
		radiuses = append(radiuses, "250")
	}
	endpoint, err := url.Parse(p.baseURL)
	if err != nil || (endpoint.Scheme != "http" && endpoint.Scheme != "https") || endpoint.Host == "" || endpoint.User != nil || endpoint.RawQuery != "" || endpoint.Fragment != "" {
		return RoutePlan{}, ErrRouteServiceUnavailable
	}
	endpoint.Path = strings.TrimRight(endpoint.Path, "/") + "/route/v1/driving/" + strings.Join(coords, ";")
	query := endpoint.Query()
	query.Set("overview", "false")
	query.Set("steps", "false")
	query.Set("alternatives", "false")
	query.Set("radiuses", strings.Join(radiuses, ";"))
	endpoint.RawQuery = query.Encode()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint.String(), nil)
	if err != nil {
		return RoutePlan{}, ErrRouteServiceUnavailable
	}
	response, err := p.http.Do(request)
	if err != nil {
		return RoutePlan{}, ErrRouteServiceUnavailable
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return RoutePlan{}, ErrRouteServiceUnavailable
	}
	var result struct {
		Code        string            `json:"code"`
		DataVersion string            `json:"data_version"`
		Waypoints   []json.RawMessage `json:"waypoints"`
		Routes      []struct {
			Distance float64           `json:"distance"`
			Duration float64           `json:"duration"`
			Legs     []json.RawMessage `json:"legs"`
		} `json:"routes"`
	}
	if err = json.NewDecoder(http.MaxBytesReader(nil, response.Body, 128<<10)).Decode(&result); err != nil || result.Code != "Ok" || len(result.Routes) == 0 || len(result.Waypoints) != len(points) {
		return RoutePlan{}, ErrRouteServiceUnavailable
	}
	route := result.Routes[0]
	if len(route.Legs) != len(points)-1 || math.IsNaN(route.Distance) || math.IsInf(route.Distance, 0) || math.IsNaN(route.Duration) || math.IsInf(route.Duration, 0) || route.Distance <= 0 || route.Duration <= 0 || route.Distance > 100000000 || route.Duration > 31536000 {
		return RoutePlan{}, ErrRouteServiceUnavailable
	}
	evidence := "osrm-driving-v1"
	if result.DataVersion != "" {
		evidence += ":" + result.DataVersion
	}
	return RoutePlan{Provider: "OSRM", EvidenceVersion: evidence, DistanceMeters: int64(math.Ceil(route.Distance)), DurationSeconds: int64(math.Ceil(route.Duration)), OrderedRefs: refs}, nil
}
