package integration_test

import (
	"context"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"
)

// assertDeclineEvent checks the spec 57.2 provider_decline_events row a
// decline path must append, and that the row cannot be changed afterwards.
func assertDeclineEvent(t *testing.T, pool *pgxpool.Pool, org, membership, sourceType, assignmentID string, safety bool) {
	t.Helper()
	ctx := context.Background()
	var id, assignment string
	var safetyRelated bool
	err := pool.QueryRow(ctx, `SELECT id, COALESCE(assignment_id,''), safety_related FROM fleet_partner_provider_decline_events
		WHERE organization_id=$1 AND membership_id=$2 AND source_type=$3`, org, membership, sourceType).Scan(&id, &assignment, &safetyRelated)
	if err != nil {
		t.Fatalf("decline event (%s) missing: %v", sourceType, err)
	}
	if assignment != assignmentID || safetyRelated != safety {
		t.Fatalf("decline event = assignment %q safety %v, want %q %v", assignment, safetyRelated, assignmentID, safety)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_provider_decline_events SET reason_code='X' WHERE id=$1`, id); err == nil {
		t.Fatal("a decline event was updated; the log must be append-only")
	}
}
