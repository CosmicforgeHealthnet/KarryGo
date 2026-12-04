package models

import (
	"encoding/json"
	"reflect"
	"testing"
	"time"
)

// TestSection66_ROUTE003_HardConstraintsEvaluatedSeparately: capacity, time
// windows and cargo are each evaluated on their own, so one plan reports
// every hard constraint it breaks, and a plan within all of them reports
// none.
func TestSection66_ROUTE003_HardConstraintsEvaluatedSeparately(t *testing.T) {
	now := time.Date(2026, 7, 30, 10, 0, 0, 0, time.UTC)
	at := func(h float64) *time.Time { v := now.Add(time.Duration(h * float64(time.Hour))); return &v }
	ok := []RouteStop{
		{Sequence: 1, TimeWindowStart: at(0), TimeWindowEnd: at(1), ServiceDurationSeconds: 600},
		{Sequence: 2, TimeWindowStart: at(1), TimeWindowEnd: at(2), ServiceDurationSeconds: 600},
	}
	late := []RouteStop{
		{Sequence: 1, TimeWindowStart: at(2), TimeWindowEnd: at(3), ServiceDurationSeconds: 600},
		{Sequence: 2, TimeWindowStart: at(0), TimeWindowEnd: at(0.5)},
	}
	planned := []RouteStop{{Sequence: 1, PlannedArrivalAt: at(4), TimeWindowStart: at(0), TimeWindowEnd: at(1)}}
	for _, tc := range []struct {
		name     string
		snapshot string
		stops    []RouteStop
		want     []string
	}{
		{"within every constraint", `{"capacity":100,"load":60}`, ok, []string{}},
		{"load equal to capacity", `{"vehicleCapacity":100,"plannedLoad":100}`, ok, []string{}},
		{"over capacity", `{"capacity":100,"load":101}`, ok, []string{ViolationCapacityExceeded}},
		{"window closes before arrival", `{}`, late, []string{ViolationTimeWindow + ":STOP_2"}},
		{"planned arrival after window", `{}`, planned, []string{ViolationTimeWindow + ":STOP_1"}},
		{"restricted cargo", `{"cargoCategories":["DANGEROUS_GOODS"],"allowedCargoCategories":["GENERAL"]}`, ok, []string{ViolationCargoRestricted}},
		{"every constraint broken", `{"capacity":10,"load":11,"cargoCategories":["RESTRICTED"],"allowedCargoCategories":["GENERAL"]}`, late,
			[]string{ViolationCapacityExceeded, ViolationCargoRestricted, ViolationTimeWindow + ":STOP_2"}},
		{"malformed constraints", `{"capacity":"lots"}`, ok, []string{ViolationConstraintsInvalid}},
	} {
		got := HardConstraintViolations(json.RawMessage(tc.snapshot), tc.stops, now)
		if !reflect.DeepEqual(got, tc.want) {
			t.Errorf("%s: violations = %v, want %v", tc.name, got, tc.want)
		}
	}
}
