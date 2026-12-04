package models

import "testing"

// TestExpenseCommandEvent proves expense commands produce well-formed event
// names (X3: they used to be "expense.submitd" and "expense.rejectd").
func TestExpenseCommandEvent(t *testing.T) {
	for command, want := range map[string]string{
		"submit": "expense.submitted.v1", "approve": "expense.approved.v1", "reject": "expense.rejected.v1",
	} {
		if got := ExpenseCommandEvent(command); got != want {
			t.Errorf("%s = %q, want %q", command, got, want)
		}
	}
}
