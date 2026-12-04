package models

import (
	"errors"
	"fmt"
	"regexp"
	"strconv"
	"time"
)

// Tax period statuses (spec 64.5, X2). A calendar month with no stored row
// is OPEN.
const (
	TaxPeriodOpen   = "OPEN"
	TaxPeriodClosed = "CLOSED"
)

// ErrTaxPeriodAlreadyClosed means the period was closed before.
var ErrTaxPeriodAlreadyClosed = errors.New("tax period already closed")

var taxPeriodKeyPattern = regexp.MustCompile(`^([0-9]{4})-(0[1-9]|1[0-2])$`)

// TaxPeriod is one organization tax period.
type TaxPeriod struct {
	ID             string     `json:"id,omitempty"`
	OrganizationID string     `json:"organizationId"`
	PeriodKey      string     `json:"periodKey"`
	StartsAt       time.Time  `json:"startsAt"`
	EndsAt         time.Time  `json:"endsAt"`
	Status         string     `json:"status"`
	ClosedAt       *time.Time `json:"closedAt,omitempty"`
	ClosedBy       string     `json:"closedBy,omitempty"`
	CloseReason    string     `json:"closeReason,omitempty"`
	Version        int64      `json:"version"`
}

// TaxPeriodCloseInput closes one period.
type TaxPeriodCloseInput struct {
	Reason string `json:"reason"`
}

// TaxPeriodBounds returns the instants a "YYYY-MM" period starts (inclusive)
// and ends (exclusive) in the organization's timezone.
func TaxPeriodBounds(key string, loc *time.Location) (time.Time, time.Time, error) {
	m := taxPeriodKeyPattern.FindStringSubmatch(key)
	if m == nil {
		return time.Time{}, time.Time{}, fmt.Errorf("tax period key %q is not YYYY-MM", key)
	}
	if loc == nil {
		loc = time.UTC
	}
	year, _ := strconv.Atoi(m[1])
	month, _ := strconv.Atoi(m[2])
	start := time.Date(year, time.Month(month), 1, 0, 0, 0, 0, loc)
	return start.UTC(), start.AddDate(0, 1, 0).UTC(), nil
}

// TaxPeriodKeyAt is the period key containing instant at in loc.
func TaxPeriodKeyAt(at time.Time, loc *time.Location) string {
	if loc == nil {
		loc = time.UTC
	}
	return at.In(loc).Format("2006-01")
}
