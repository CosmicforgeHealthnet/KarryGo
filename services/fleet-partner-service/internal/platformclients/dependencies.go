package platformclients

import (
	"sort"
	"sync"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/circuitbreaker"
)

// Dependency status registry (Section 65.1,
// GET /internal/fleet-partner/v1/status/dependencies).
//
// Several Client values may front the same downstream service (each feature
// composes its own), so status is kept once per downstream service name and
// shared by every client of that service. The record holds only bounded,
// non-secret facts: whether a credential is configured, circuit state, the
// class of the last failure and the time of the last success. Base URLs,
// secrets and error text never enter it.

// maxBreakersPerDependency bounds how many client breakers one record keeps
// (tests construct clients freely; production composes a handful).
const maxBreakersPerDependency = 64

// DependencyStatus is one downstream service's status.
type DependencyStatus struct {
	Name           string     `json:"name"`
	Configured     bool       `json:"configured"`
	CircuitState   string     `json:"circuitState"`
	LastErrorClass string     `json:"lastErrorClass,omitempty"`
	LastErrorAt    *time.Time `json:"lastErrorAt,omitempty"`
	LastSuccessAt  *time.Time `json:"lastSuccessAt,omitempty"`
}

type dependencyRecord struct {
	mu             sync.Mutex
	name           string
	configured     bool
	breakers       []*circuitbreaker.Breaker
	lastErrorClass string
	lastErrorAt    time.Time
	lastSuccessAt  time.Time
}

var dependencyRegistry = struct {
	mu   sync.Mutex
	deps map[string]*dependencyRecord
}{deps: map[string]*dependencyRecord{}}

func registerDependency(c *Client) *dependencyRecord {
	dependencyRegistry.mu.Lock()
	record, ok := dependencyRegistry.deps[c.service]
	if !ok {
		record = &dependencyRecord{name: c.service}
		dependencyRegistry.deps[c.service] = record
	}
	dependencyRegistry.mu.Unlock()

	record.mu.Lock()
	defer record.mu.Unlock()
	record.configured = record.configured || c.Configured()
	record.breakers = append(record.breakers, c.breaker)
	if len(record.breakers) > maxBreakersPerDependency {
		record.breakers = record.breakers[len(record.breakers)-maxBreakersPerDependency:]
	}
	return record
}

func (r *dependencyRecord) recordSuccess() {
	if r == nil {
		return
	}
	r.mu.Lock()
	r.lastSuccessAt = time.Now().UTC()
	r.mu.Unlock()
}

func (r *dependencyRecord) recordFailure(class string) {
	if r == nil {
		return
	}
	r.mu.Lock()
	r.lastErrorClass = class
	r.lastErrorAt = time.Now().UTC()
	r.mu.Unlock()
}

func stateRank(s circuitbreaker.State) int {
	switch s {
	case circuitbreaker.Open:
		return 2
	case circuitbreaker.HalfOpen:
		return 1
	}
	return 0
}

func (r *dependencyRecord) snapshot() DependencyStatus {
	r.mu.Lock()
	breakers := append([]*circuitbreaker.Breaker(nil), r.breakers...)
	status := DependencyStatus{Name: r.name, Configured: r.configured, LastErrorClass: r.lastErrorClass}
	if !r.lastErrorAt.IsZero() {
		at := r.lastErrorAt
		status.LastErrorAt = &at
	}
	if !r.lastSuccessAt.IsZero() {
		at := r.lastSuccessAt
		status.LastSuccessAt = &at
	}
	r.mu.Unlock()
	worst := circuitbreaker.Closed
	for _, b := range breakers {
		if state := b.State(); stateRank(state) > stateRank(worst) {
			worst = state
		}
	}
	status.CircuitState = string(worst)
	return status
}

// Dependencies reports every downstream service: each name in the service's
// configured client table (so an unconfigured dependency is visible as
// such) plus any other service a client was built for. Sorted by name.
func Dependencies(clients map[string]config.ClientConfig) []DependencyStatus {
	dependencyRegistry.mu.Lock()
	records := make(map[string]*dependencyRecord, len(dependencyRegistry.deps))
	for name, record := range dependencyRegistry.deps {
		records[name] = record
	}
	dependencyRegistry.mu.Unlock()

	byName := map[string]DependencyStatus{}
	for name, record := range records {
		byName[name] = record.snapshot()
	}
	for name, client := range clients {
		status, ok := byName[name]
		if !ok {
			status = DependencyStatus{Name: name, CircuitState: string(circuitbreaker.Closed)}
		}
		status.Configured = status.Configured || client.Configured()
		byName[name] = status
	}
	out := make([]DependencyStatus, 0, len(byName))
	for _, status := range byName {
		out = append(out, status)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}

// DependencyOpen reports whether any client of the named downstream service
// currently has an OPEN circuit (for the /readyz degraded state).
func DependencyOpen(name string) bool {
	dependencyRegistry.mu.Lock()
	record, ok := dependencyRegistry.deps[name]
	dependencyRegistry.mu.Unlock()
	if !ok {
		return false
	}
	return record.snapshot().CircuitState == string(circuitbreaker.Open)
}
