package routing

import (
	"context"
	"cosmicforge/logistics/shared/go/geo"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestOSRMRoadGeometryAndCoordinateOrder(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/route/v1/driving/3.9000000,7.4000000;3.9100000,7.4100000" || r.URL.Query().Get("geometries") != "polyline" {
			t.Errorf("bad route request: %s", r.URL.String())
		}
		w.Write([]byte(`{"code":"Ok","routes":[{"geometry":"_p~iF~ps|U_ulLnnqC_mqNvxq` + "`" + `@","distance":1200.4,"duration":151.2}]}`))
	}))
	defer server.Close()
	route, err := NewOSRM(server.URL).Route(context.Background(), geo.Point{Lat: 7.4, Lng: 3.9}, geo.Point{Lat: 7.41, Lng: 3.91}, TravelModeTwoWheeler)
	if err != nil || route.DistanceM != 1200 || route.DurationS != 152 || !route.HasGeometry() {
		t.Fatalf("bad road route: %+v %v", route, err)
	}
}
func TestOSRMRefusesMissingRoute(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte(`{"code":"NoRoute","routes":[]}`)) }))
	defer server.Close()
	if _, err := NewOSRM(server.URL).Route(context.Background(), geo.Point{Lat: 7.4, Lng: 3.9}, geo.Point{Lat: 7.41, Lng: 3.91}, TravelModeTwoWheeler); err == nil {
		t.Fatal("invented road route")
	}
}
