package usecases

import (
	"strings"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
)

// Section 65.3 assignment response latency and outcomes.
//
// fleet_partner_assignment_response_latency_seconds{service_type,outcome}
// measures how long an offered assignment waited for the provider's answer
// (assignment creation to accept/decline/expiry), and
// fleet_partner_assignment_responses_total counts the outcomes. service_type
// is the execution authority (dispatch, hauling, taxi), never an identifier.

// assignmentServiceType maps the owning execution service to a bounded label.
func assignmentServiceType(sourceService string) string {
	switch {
	case strings.Contains(sourceService, "dispatch"):
		return "dispatch"
	case strings.Contains(sourceService, "hauling"):
		return "hauling"
	case strings.Contains(sourceService, "taxi"):
		return "taxi"
	}
	return "other"
}

// observeAssignmentResponse records one resolved assignment.
func (s *Service) observeAssignmentResponse(assignment *models.Assignment, outcome string) {
	if s.opts.Metrics == nil || assignment == nil {
		return
	}
	labels := map[string]string{"service_type": assignmentServiceType(assignment.SourceService), "outcome": outcome}
	s.opts.Metrics.IncCounter("fleet_partner_assignment_responses_total", labels, 1)
	if !assignment.CreatedAt.IsZero() {
		if waited := s.opts.Now().Sub(assignment.CreatedAt); waited >= 0 {
			s.opts.Metrics.ObserveDuration("fleet_partner_assignment_response_latency", labels, waited)
		}
	}
}
