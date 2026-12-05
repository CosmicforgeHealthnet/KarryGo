package models

import "testing"

// TestWorkOrderTransitionMatrix pins the Section 58.8 manual moves and the
// named commands against every status.
func TestWorkOrderTransitionMatrix(t *testing.T) {
	statuses := []string{"DRAFT", "PENDING_APPROVAL", "APPROVED", "SCHEDULED", "IN_PROGRESS", "WAITING_PARTS", "QUALITY_CHECK", "COMPLETED", "RETURNED_TO_SERVICE", "CANCELLED"}
	manual := map[[2]string]bool{
		{"DRAFT", "PENDING_APPROVAL"}: true, {"DRAFT", "CANCELLED"}: true,
		{"PENDING_APPROVAL", "CANCELLED"}: true,
		{"APPROVED", "SCHEDULED"}:         true, {"APPROVED", "IN_PROGRESS"}: true, {"APPROVED", "CANCELLED"}: true,
		{"SCHEDULED", "IN_PROGRESS"}: true, {"SCHEDULED", "CANCELLED"}: true,
		{"IN_PROGRESS", "WAITING_PARTS"}: true, {"IN_PROGRESS", "QUALITY_CHECK"}: true, {"IN_PROGRESS", "CANCELLED"}: true,
		{"WAITING_PARTS", "IN_PROGRESS"}: true, {"WAITING_PARTS", "CANCELLED"}: true,
		{"QUALITY_CHECK", "IN_PROGRESS"}: true,
	}
	for _, from := range statuses {
		for _, to := range statuses {
			if got := ManualTransitions[from][to]; got != manual[[2]string{from, to}] {
				t.Errorf("manual %s -> %s = %v", from, to, got)
			}
		}
	}
	commands := map[string]map[string]bool{
		"APPROVE":           {"PENDING_APPROVAL": true},
		"COMPLETE":          {"APPROVED": true, "IN_PROGRESS": true, "QUALITY_CHECK": true},
		"RETURN_TO_SERVICE": {"COMPLETED": true},
	}
	for command, from := range commands {
		for _, status := range statuses {
			if got := WorkOrderCommandAllowed(command, status); got != from[status] {
				t.Errorf("%s from %s = %v", command, status, got)
			}
		}
	}
	cost := int64(100)
	if !WorkOrderNeedsThresholdApproval(&cost, 100) || WorkOrderNeedsThresholdApproval(&cost, 101) || WorkOrderNeedsThresholdApproval(nil, 0) {
		t.Fatal("threshold rule wrong")
	}
}
