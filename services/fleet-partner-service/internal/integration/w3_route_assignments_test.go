package integration_test

import (
	"context"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	routemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/routes/models"
)

// TestW3RouteAssignmentsFollowPublicationAndStopDecisions covers spec 57.5
// route_assignments: publishing writes one row with the earliest stop
// deadline; it is accepted only when every stop is, declined as soon as one
// stop is, and cancelled with its route.
func TestW3RouteAssignmentsFollowPublicationAndStopDecisions(t *testing.T) {
	f := newSection16Fixture(t)
	ctx := context.Background()
	plan := f.plan(t)
	publish := func(key string, stops int) (routemodels.RoutePlan, []string) {
		route := f.route(t, plan.ID)
		for i := 0; i < stops; i++ {
			if _, e := f.s.Routes.AddStop(ctx, f.t, route.ID, routemodels.RouteStop{StopType: "DELIVERY", LocationReference: key}); e != nil {
				t.Fatal(e)
			}
		}
		route, e := f.s.Routes.ApproveRoute(ctx, f.t, route.ID, route.Version)
		if e != nil {
			t.Fatal(e)
		}
		route, ids, e := f.s.Routes.PublishRoute(ctx, f.t, route.ID, routemodels.PublishRouteInput{ExpectedVersion: route.Version, IdempotencyKey: "w3-" + key})
		if e != nil || len(ids) != stops {
			t.Fatalf("publish: %v %v", ids, e)
		}
		return route, ids
	}
	status := func(routeID string) (string, time.Time, bool) {
		var s string
		var deadline time.Time
		var accepted bool
		if e := f.pool.QueryRow(ctx, `SELECT status,response_deadline,accepted_at IS NOT NULL FROM fleet_partner_route_assignments WHERE organization_id=$1 AND route_plan_id=$2`, f.org, routeID).Scan(&s, &deadline, &accepted); e != nil {
			t.Fatalf("route assignment: %v", e)
		}
		return s, deadline, accepted
	}
	decide := func(assignmentID, outcome string) {
		var stop string
		if e := f.pool.QueryRow(ctx, `SELECT route_stop_id FROM fleet_partner_private_assignments WHERE id=$1`, assignmentID).Scan(&stop); e != nil {
			t.Fatal(e)
		}
		next := map[string]string{"ACCEPT": "ACCEPTED", "DECLINE": "DECLINED"}[outcome]
		tx, e := f.pool.Begin(ctx)
		if e != nil {
			t.Fatal(e)
		}
		defer func(tx pgx.Tx) { _ = tx.Rollback(ctx) }(tx)
		if _, e = tx.Exec(ctx, `UPDATE fleet_partner_private_assignments SET status=$2,version=version+1 WHERE id=$1`, assignmentID, next); e != nil {
			t.Fatal(e)
		}
		if e = f.s.Routes.StopAssignmentDecided(ctx, tx, f.org, stop, outcome, time.Now()); e != nil {
			t.Fatal(e)
		}
		if e = tx.Commit(ctx); e != nil {
			t.Fatal(e)
		}
	}

	accepted, ids := publish("accept", 2)
	s, deadline, _ := status(accepted.ID)
	if s != "PENDING_RESPONSE" || deadline.Before(time.Now()) {
		t.Fatalf("published route assignment = %s deadline %v", s, deadline)
	}
	decide(ids[0], "ACCEPT")
	if s, _, _ = status(accepted.ID); s != "PENDING_RESPONSE" {
		t.Fatalf("one of two stops accepted = %s, want PENDING_RESPONSE", s)
	}
	decide(ids[1], "ACCEPT")
	if s, _, ok := status(accepted.ID); s != "ACCEPTED" || !ok {
		t.Fatalf("all stops accepted = %s accepted_at=%v", s, ok)
	}

	declined, ids := publish("decline", 2)
	decide(ids[0], "DECLINE")
	if s, _, _ = status(declined.ID); s != "DECLINED" {
		t.Fatalf("declined stop = %s", s)
	}

	cancelled, _ := publish("cancel", 1)
	if _, e := f.s.Routes.CancelRoute(ctx, f.t, cancelled.ID, cancelled.Version); e != nil {
		t.Fatal(e)
	}
	if s, _, _ = status(cancelled.ID); s != "CANCELLED" {
		t.Fatalf("cancelled route = %s", s)
	}
	var events int
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1 AND event_type IN ('route_assignment.created.v1','route_assignment.status_changed.v1')`, f.org).Scan(&events)
	if events != 6 {
		t.Fatalf("route assignment events = %d, want 3 created + 3 changed", events)
	}
}
