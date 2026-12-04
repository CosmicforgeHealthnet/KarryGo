package models

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Hard-constraint reason codes (Section 66 ROUTE-003). Each names one
// constraint a plan breaks; a plan with any of them is not publishable.
const (
	ViolationCapacityExceeded   = "CAPACITY_EXCEEDED"
	ViolationTimeWindow         = "TIME_WINDOW_VIOLATED"
	ViolationCargoRestricted    = "CARGO_RESTRICTED"
	ViolationConstraintsInvalid = "CONSTRAINTS_INVALID"
)

// RouteConstraints are the hard constraints a route plan's constraint
// snapshot may declare. Capacity and load are in the vehicle's capacity
// unit; cargo categories are handling categories.
type RouteConstraints struct {
	VehicleCapacity        float64
	PlannedLoad            float64
	CargoCategories        []string
	AllowedCargoCategories []string
}

// ParseRouteConstraints reads the hard constraints of a constraint snapshot.
// "capacity" and "vehicleCapacity" both name the vehicle capacity, "load" and
// "plannedLoad" the planned load.
func ParseRouteConstraints(snapshot json.RawMessage) (RouteConstraints, error) {
	out := RouteConstraints{}
	if len(snapshot) == 0 {
		return out, nil
	}
	var raw map[string]any
	if err := json.Unmarshal(snapshot, &raw); err != nil {
		return out, err
	}
	number := func(keys ...string) (float64, error) {
		for _, k := range keys {
			if v, ok := raw[k]; ok && v != nil {
				f, ok := v.(float64)
				if !ok || f < 0 {
					return 0, fmt.Errorf("%s must be a non-negative number", k)
				}
				return f, nil
			}
		}
		return 0, nil
	}
	list := func(key string) ([]string, error) {
		v, ok := raw[key]
		if !ok || v == nil {
			return nil, nil
		}
		items, ok := v.([]any)
		if !ok {
			return nil, fmt.Errorf("%s must be a list", key)
		}
		out := make([]string, 0, len(items))
		for _, item := range items {
			s, ok := item.(string)
			if !ok {
				return nil, fmt.Errorf("%s must contain strings", key)
			}
			out = append(out, strings.ToUpper(strings.TrimSpace(s)))
		}
		return out, nil
	}
	var err error
	if out.VehicleCapacity, err = number("vehicleCapacity", "capacity"); err != nil {
		return out, err
	}
	if out.PlannedLoad, err = number("plannedLoad", "load"); err != nil {
		return out, err
	}
	if out.CargoCategories, err = list("cargoCategories"); err != nil {
		return out, err
	}
	if out.AllowedCargoCategories, err = list("allowedCargoCategories"); err != nil {
		return out, err
	}
	return out, nil
}

// HardConstraintViolations evaluates every hard constraint of a plan and
// returns one reason per broken constraint (sorted, stable). Each constraint
// is evaluated on its own: a plan that fits the vehicle can still break a
// stop's time window, and the caller learns both.
//
//   - Capacity: the planned load must not exceed the vehicle capacity.
//   - Time windows: walking the stops in sequence from now, the earliest
//     possible arrival at each stop (its planned arrival when later, waiting
//     for its window to open, plus the service time of the stops before it)
//     must not fall after the stop's window closes.
//   - Cargo: every declared cargo category must be one the vehicle may carry,
//     when the plan declares what the vehicle may carry.
func HardConstraintViolations(snapshot json.RawMessage, stops []RouteStop, now time.Time) []string {
	violations := map[string]bool{}
	c, err := ParseRouteConstraints(snapshot)
	if err != nil {
		violations[ViolationConstraintsInvalid] = true
	}
	if c.VehicleCapacity > 0 && c.PlannedLoad > c.VehicleCapacity {
		violations[ViolationCapacityExceeded] = true
	}
	if len(c.AllowedCargoCategories) > 0 {
		allowed := map[string]bool{}
		for _, a := range c.AllowedCargoCategories {
			allowed[a] = true
		}
		for _, cat := range c.CargoCategories {
			if !allowed[cat] {
				violations[ViolationCargoRestricted] = true
			}
		}
	}
	ordered := append([]RouteStop(nil), stops...)
	sort.SliceStable(ordered, func(i, j int) bool { return ordered[i].Sequence < ordered[j].Sequence })
	clock := now
	for _, stop := range ordered {
		arrival := clock
		if stop.PlannedArrivalAt != nil && stop.PlannedArrivalAt.After(arrival) {
			arrival = *stop.PlannedArrivalAt
		}
		if stop.TimeWindowStart != nil && arrival.Before(*stop.TimeWindowStart) {
			arrival = *stop.TimeWindowStart
		}
		if stop.TimeWindowEnd != nil && arrival.After(*stop.TimeWindowEnd) {
			violations[fmt.Sprintf("%s:STOP_%d", ViolationTimeWindow, stop.Sequence)] = true
		}
		clock = arrival.Add(time.Duration(stop.ServiceDurationSeconds) * time.Second)
	}
	out := make([]string, 0, len(violations))
	for v := range violations {
		out = append(out, v)
	}
	sort.Strings(out)
	return out
}
