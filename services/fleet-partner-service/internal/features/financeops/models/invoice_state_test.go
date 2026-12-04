package models

import "testing"

// TestInvoiceTransitionMatrix pins every Section 58.9 command against every
// invoice status.
func TestInvoiceTransitionMatrix(t *testing.T) {
	statuses := []string{"DRAFT", "PENDING_APPROVAL", "APPROVED", "REJECTED", "ISSUED", "PARTIALLY_PAID", "PAID", "OVERDUE", "CANCELLED", "VOIDED", "CREDITED", "WRITTEN_OFF"}
	allowed := map[string]map[string]string{
		"submit":  {"DRAFT": "PENDING_APPROVAL", "REJECTED": "PENDING_APPROVAL"},
		"approve": {"PENDING_APPROVAL": "APPROVED"},
		"reject":  {"PENDING_APPROVAL": "REJECTED"},
		"issue":   {"APPROVED": "ISSUED"},
		"cancel":  {"DRAFT": "CANCELLED", "PENDING_APPROVAL": "CANCELLED", "APPROVED": "CANCELLED", "REJECTED": "CANCELLED"},
		"void":    {"ISSUED": "VOIDED", "OVERDUE": "VOIDED"},
		"overdue": {"ISSUED": "OVERDUE", "PARTIALLY_PAID": "OVERDUE"},
	}
	for command, moves := range allowed {
		for _, from := range statuses {
			got, err := NextInvoiceStatus(from, command)
			want, ok := moves[from]
			if ok && (err != nil || got != want) {
				t.Errorf("%s from %s = %q, %v; want %s", command, from, got, err, want)
			}
			if !ok && err == nil {
				t.Errorf("%s from %s must be refused, got %s", command, from, got)
			}
		}
	}
	if _, err := NextInvoiceStatus("DRAFT", "approve"); err == nil {
		t.Fatal("approve from DRAFT must be refused")
	}
}
