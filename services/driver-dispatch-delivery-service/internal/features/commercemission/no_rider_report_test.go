package commercemission

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/geo"
)

func TestBuildNoRiderReportGroupsByAreaAndLocalHour(t *testing.T) {
	lagos := time.FixedZone("WAT", 3600)
	from := time.Date(2026, 10, 19, 0, 0, 0, 0, time.UTC)
	to := from.Add(7 * 24 * time.Hour)
	ikeja := geo.Point{Lat: 6.6018, Lng: 3.3515}
	lekki := geo.Point{Lat: 6.4474, Lng: 3.4723}
	at := func(hourUTC int) time.Time { return from.Add(time.Duration(hourUTC) * time.Hour) }
	outcomes := []missionOutcome{
		{CreatedAt: at(17), State: "EXHAUSTED", ReasonCode: ReasonNoProviderFound, Pickup: ikeja},
		{CreatedAt: at(17), State: "EXHAUSTED", ReasonCode: ReasonReplacementNotFound, Pickup: ikeja},
		{CreatedAt: at(17), State: "COMPLETED", Pickup: ikeja},
		{CreatedAt: at(17), State: "COMPLETED", Pickup: ikeja},
		{CreatedAt: at(9), State: "EXHAUSTED", ReasonCode: ReasonNoProviderFound, Pickup: lekki},
		{CreatedAt: at(9), State: "COMPLETED", Pickup: lekki},
		{CreatedAt: at(12), State: "CANCELLED", ReasonCode: "CUSTOMER_CANCELLED", Pickup: lekki},
	}
	report := buildNoRiderReport(outcomes, from, to, lagos)

	if report.Missions != 7 || report.NoRider != 3 || report.RateBPS != 4285 {
		t.Fatalf("totals = %d/%d rate=%d", report.NoRider, report.Missions, report.RateBPS)
	}
	if len(report.Cells) != 2 {
		t.Fatalf("cells = %+v, want only cells with a no-rider outcome", report.Cells)
	}
	worst := report.Cells[0]
	if worst.Area != string(geo.Encode(ikeja, noRiderReportCellPrecision)) || worst.Hour != 18 ||
		worst.Missions != 4 || worst.NoRider != 2 || worst.RateBPS != 5000 {
		t.Fatalf("worst cell = %+v", worst)
	}
	if report.Cells[1].Hour != 10 || report.Cells[1].RateBPS != 5000 {
		t.Fatalf("second cell = %+v", report.Cells[1])
	}
}

func TestNoRiderReportRejectsBadPeriods(t *testing.T) {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	handler := NewNoRiderReportHandler(nil, time.UTC)
	router.GET("/report", handler.Report)
	for _, query := range []string{
		"?from=not-a-time",
		"?from=2026-10-01T00:00:00Z&to=2026-09-01T00:00:00Z",
		"?from=2026-08-01T00:00:00Z&to=2026-10-01T00:00:00Z",
	} {
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/report"+query, nil))
		if rec.Code != http.StatusUnprocessableEntity && rec.Code != http.StatusBadRequest {
			t.Fatalf("%s: status %d, want a validation error", query, rec.Code)
		}
	}
}
