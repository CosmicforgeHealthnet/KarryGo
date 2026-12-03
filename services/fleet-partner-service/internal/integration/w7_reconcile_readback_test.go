package integration_test

import (
	"context"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	mktmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	mktrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/repositories"
	mktusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

// TestW7ReconciliationReadsBackFromOwningService proves Section 62 rows 3-4:
// a Hauling (or Taxi) aggregate is repaired by reading back from Hauling (or
// Taxi), never from Dispatch.
func TestW7ReconciliationReadsBackFromOwningService(t *testing.T) {
	for _, source := range []string{mktmodels.SourceHauling, mktmodels.SourceTaxi} {
		t.Run(source, func(t *testing.T) {
			pool := testPool(t)
			ctx := context.Background()
			organization := createOrganization(t, pool, "W7 Readback "+source, "RC-"+ids.New("w7r"))
			requestID := ids.New("req")
			projection := gapProjection(t, pool, organization.ID, requestID)
			if _, err := pool.Exec(ctx, `UPDATE fleet_partner_marketplace_request_projections SET source_service=$2 WHERE id=$1`, projection.ID, source); err != nil {
				t.Fatal(err)
			}
			if err := database.WithinTx(ctx, pool, func(tx pgx.Tx) error {
				return mktrepos.NewTripRepository(pool).OpenReconciliation(ctx, tx, organization.ID, source,
					mktmodels.ReconciliationAggregateRequest, requestID, "gap_detected", time.Now().UTC().Add(-time.Minute))
			}); err != nil {
				t.Fatal(err)
			}
			dispatch := &stubExecution{configured: true}
			owner := &stubExecution{configured: true, requestView: platformclients.SourceRequestView{
				RequestID: requestID, Status: "cancelled", SourceVersion: 7}}
			service := mktusecases.NewService(mktusecases.Options{
				Pool: pool, Projections: mktrepos.NewProjectionRepository(pool), Offers: mktrepos.NewOfferRepository(pool),
				Assignments: mktrepos.NewAssignmentRepository(pool), Trips: mktrepos.NewTripRepository(pool),
				Commands:   mktrepos.NewCommandRepository(pool),
				Executions: platformclients.ExecutionSet{platformclients.CategoryDispatch: dispatch, source: owner},
			})
			result, err := service.RunReconciliation(ctx, mktusecases.ReconciliationConfig{})
			if err != nil {
				t.Fatal(err)
			}
			if result.Resolved != 1 || owner.requestementCalls != 1 || dispatch.requestementCalls != 0 {
				t.Fatalf("resolved=%d owner reads=%d dispatch reads=%d; want 1/1/0", result.Resolved, owner.requestementCalls, dispatch.requestementCalls)
			}
			repaired, err := mktrepos.NewProjectionRepository(pool).GetByID(ctx, organization.ID, projection.ID)
			if err != nil || repaired.SourceVersion != 7 || repaired.FreshnessState != mktmodels.FreshnessCurrent {
				t.Fatalf("projection not repaired from %s: %+v %v", source, repaired, err)
			}
		})
	}
}
