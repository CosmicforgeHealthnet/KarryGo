package commercemission

import (
	"context"
	"net/http"
	"sort"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/geo"
	"cosmicforge/logistics/shared/go/httpx"
)

const (
	noRiderReportCellPrecision = 5 // about 5 km squares
	noRiderReportMaxSpan       = 31 * 24 * time.Hour
	noRiderReportMaxCells      = 100
	noRiderReportMaxMissions   = 200000
)

// noRiderReasons are the outcomes where a mission ended without a rider.
var noRiderReasons = map[string]bool{ReasonNoProviderFound: true, ReasonReplacementNotFound: true, "SLA_EXHAUSTED": true}

type NoRiderCell struct {
	Area     string `json:"area"`
	Hour     int    `json:"hour"`
	Missions int    `json:"missions"`
	NoRider  int    `json:"no_rider"`
	RateBPS  int    `json:"rate_bps"`
}

type NoRiderReport struct {
	From     time.Time     `json:"from"`
	To       time.Time     `json:"to"`
	Timezone string        `json:"timezone"`
	Missions int           `json:"missions"`
	NoRider  int           `json:"no_rider"`
	RateBPS  int           `json:"rate_bps"`
	Cells    []NoRiderCell `json:"cells"`
}

type missionOutcome struct {
	CreatedAt  time.Time
	State      string
	ReasonCode string
	Pickup     geo.Point
}

func (o missionOutcome) noRider() bool {
	return o.State == "EXHAUSTED" && noRiderReasons[o.ReasonCode]
}

func rateBasisPoints(part, whole int) int {
	if whole == 0 {
		return 0
	}
	return part * 10000 / whole
}

// buildNoRiderReport groups missions by pickup area and local hour, worst
// areas first, so operations can see where and when riders are short.
func buildNoRiderReport(outcomes []missionOutcome, from, to time.Time, location *time.Location) NoRiderReport {
	type key struct {
		area string
		hour int
	}
	cells := map[key]*NoRiderCell{}
	report := NoRiderReport{From: from, To: to, Timezone: location.String(), Cells: []NoRiderCell{}}
	for _, outcome := range outcomes {
		k := key{area: string(geo.Encode(outcome.Pickup, noRiderReportCellPrecision)), hour: outcome.CreatedAt.In(location).Hour()}
		cell, ok := cells[k]
		if !ok {
			cell = &NoRiderCell{Area: k.area, Hour: k.hour}
			cells[k] = cell
		}
		cell.Missions++
		report.Missions++
		if outcome.noRider() {
			cell.NoRider++
			report.NoRider++
		}
	}
	for _, cell := range cells {
		if cell.NoRider == 0 {
			continue
		}
		cell.RateBPS = rateBasisPoints(cell.NoRider, cell.Missions)
		report.Cells = append(report.Cells, *cell)
	}
	sort.Slice(report.Cells, func(i, j int) bool {
		a, b := report.Cells[i], report.Cells[j]
		if a.NoRider != b.NoRider {
			return a.NoRider > b.NoRider
		}
		if a.RateBPS != b.RateBPS {
			return a.RateBPS > b.RateBPS
		}
		if a.Area != b.Area {
			return a.Area < b.Area
		}
		return a.Hour < b.Hour
	})
	if len(report.Cells) > noRiderReportMaxCells {
		report.Cells = report.Cells[:noRiderReportMaxCells]
	}
	report.RateBPS = rateBasisPoints(report.NoRider, report.Missions)
	return report
}

// ListMissionOutcomes reads commerce missions created in [from, to) with the
// location of their first pickup.
func (r *Repository) ListMissionOutcomes(ctx context.Context, from, to time.Time) ([]missionOutcome, error) {
	rows, err := r.db.Query(ctx, `
		SELECT m.created_at, m.runtime_state, m.reason_code,
		       (s.location_snapshot->>'latitude')::float8, (s.location_snapshot->>'longitude')::float8
		  FROM commerce_missions m
		  JOIN commerce_mission_stops s ON s.commerce_mission_id = m.id AND s.sequence = 1
		 WHERE m.plan_version > 0 AND m.created_at >= $1 AND m.created_at < $2
		   AND s.location_snapshot ? 'latitude' AND s.location_snapshot ? 'longitude'
		 LIMIT $3`, from, to, noRiderReportMaxMissions)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var outcomes []missionOutcome
	for rows.Next() {
		var outcome missionOutcome
		if err = rows.Scan(&outcome.CreatedAt, &outcome.State, &outcome.ReasonCode, &outcome.Pickup.Lat, &outcome.Pickup.Lng); err != nil {
			return nil, err
		}
		outcomes = append(outcomes, outcome)
	}
	return outcomes, rows.Err()
}

type NoRiderReportHandler struct {
	repo     *Repository
	location *time.Location
	now      func() time.Time
}

func NewNoRiderReportHandler(repo *Repository, location *time.Location) *NoRiderReportHandler {
	if location == nil {
		location = time.UTC
	}
	return &NoRiderReportHandler{repo: repo, location: location, now: time.Now}
}

func (h *NoRiderReportHandler) Report(c *gin.Context) {
	to := h.now().UTC()
	from := to.Add(-7 * 24 * time.Hour)
	var fields []apperrors.FieldViolation
	if raw := strings.TrimSpace(c.Query("to")); raw != "" {
		parsed, err := time.Parse(time.RFC3339, raw)
		if err != nil {
			fields = append(fields, apperrors.FieldViolation{Field: "to", Message: "Use an RFC 3339 time."})
		}
		to = parsed.UTC()
		from = to.Add(-7 * 24 * time.Hour)
	}
	if raw := strings.TrimSpace(c.Query("from")); raw != "" {
		parsed, err := time.Parse(time.RFC3339, raw)
		if err != nil {
			fields = append(fields, apperrors.FieldViolation{Field: "from", Message: "Use an RFC 3339 time."})
		}
		from = parsed.UTC()
	}
	if len(fields) == 0 && (!from.Before(to) || to.Sub(from) > noRiderReportMaxSpan) {
		fields = append(fields, apperrors.FieldViolation{Field: "from", Message: "The period must be positive and at most 31 days."})
	}
	if len(fields) > 0 {
		httpx.RespondError(c, apperrors.Validation("Check the report period.", fields))
		return
	}
	outcomes, err := h.repo.ListMissionOutcomes(c.Request.Context(), from, to)
	if err != nil {
		httpx.RespondError(c, apperrors.Internal("Could not build the report.", err))
		return
	}
	c.Header("Cache-Control", "no-store")
	c.JSON(http.StatusOK, gin.H{"success": true, "data": buildNoRiderReport(outcomes, from, to, h.location)})
}

// RegisterNoRiderReport mounts the operations report behind service auth.
func RegisterNoRiderReport(group *gin.RouterGroup, handler *NoRiderReportHandler, boundary []gin.HandlerFunc) {
	if group == nil || handler == nil {
		return
	}
	chain := append(append([]gin.HandlerFunc{}, boundary...), handler.Report)
	group.GET("/dispatch/v1/commerce/no-rider-report", chain...)
}
