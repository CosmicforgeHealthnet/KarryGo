package integration_test

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	app "cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	dispatchmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/dispatch/models"
	routemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/routes/models"
	routesrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/routes/repositories"
	trackingmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/tracking/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

func section66Fact() dispatchmodels.CandidateFact {
	return dispatchmodels.CandidateFact{ProviderID: "provider-16", ProviderMembershipID: "membership-16", VehicleReference: "vehicle-16", ExecutionService: "DISPATCH",
		MembershipActive: true, ProviderActive: true, CapabilityMatch: true, Available: true, VehicleEligible: true, CapacityOK: true, BranchAllowed: true,
		CargoAllowed: true, SafetyAllowed: true, ReservationFree: true, ActiveWorkFree: true, TrackingFreshness: trackingmodels.Fresh,
		SourceVersions: map[string]int64{"provider": 1, "vehicle": 1}}
}

// section66Routes builds a Section 16 composition with planning,
// optimization and publication all on, an optimizer stub and the given
// candidate facts.
func section66Routes(f *section16Fixture, optimizer *optimizationStub, fact dispatchmodels.CandidateFact) *app.Section16 {
	return app.NewSection16(app.Section16Options{Pool: f.pool, PrivateAssignments: assignmentTxStub{}, Candidates: candidateFactsStub{facts: []dispatchmodels.CandidateFact{fact}},
		Optimizer: optimizer, Events: events.NewDomainPublisher(events.NewOutboxRepository(f.pool)),
		Flags: dispatchmodels.Flags{DispatchPlanning: true, RoutePlanning: true, RouteOptimization: true, RoutePublication: true, Workers: true,
			OptimizationProviderConfigured: true, TrackingSourceConfigured: true}, Now: func() time.Time { return f.now }})
}

func section66Route(t *testing.T, f *section16Fixture, svc *app.Section16, snapshot string, windows ...[2]time.Time) routemodels.RoutePlan {
	t.Helper()
	ctx := context.Background()
	route, err := svc.Routes.CreateRoute(ctx, f.t, routemodels.CreateRouteInput{BranchID: f.branch, RouteReference: "R-" + ids.New("ref"), RouteType: "DELIVERY",
		ProviderMembershipID: "membership-16", ProviderID: "provider-16", VehicleOrTruckReference: "vehicle-16", ExecutionService: "DISPATCH",
		ConstraintSnapshot: json.RawMessage(snapshot), IdempotencyKey: "route-" + ids.New("key")})
	if err != nil {
		t.Fatal(err)
	}
	if len(windows) == 0 {
		windows = [][2]time.Time{{f.now, f.now.Add(time.Hour)}, {f.now.Add(time.Hour), f.now.Add(2 * time.Hour)}}
	}
	for i, w := range windows {
		start, end := w[0], w[1]
		kind := "PICKUP"
		if i > 0 {
			kind = "DELIVERY"
		}
		if _, err = svc.Routes.AddStop(ctx, f.t, route.ID, routemodels.RouteStop{StopType: kind, LocationReference: "loc-" + ids.New("l"),
			TimeWindowStart: &start, TimeWindowEnd: &end, ServiceDurationSeconds: 600}); err != nil {
			t.Fatal(err)
		}
	}
	route, err = svc.Routes.GetRoute(ctx, f.t, route.ID)
	if err != nil {
		t.Fatal(err)
	}
	return route
}

// section66RunOptimization drives the optimization jobs of svc until the
// request succeeds.
func section66RunOptimization(t *testing.T, f *section16Fixture, svc *app.Section16, requestID string) {
	t.Helper()
	ctx := context.Background()
	worker := &jobs.Worker{Queue: jobs.NewQueue(f.pool), Metrics: observability.NewMetrics(), Owner: "section66-route-worker-" + ids.New("w"),
		PollInterval: 5 * time.Millisecond, LeaseDuration: time.Second, HeartbeatInterval: 100 * time.Millisecond, BatchSize: 5}
	svc.RegisterWorkers(worker)
	workerCtx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() { worker.Run(workerCtx); close(done) }()
	defer func() { cancel(); <-done }()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		current, err := routesrepos.NewRepository(f.pool).GetOptimization(ctx, nil, f.org, requestID)
		if err == nil && current.Status == "SUCCEEDED" {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("optimization did not succeed")
}

// TestSection66_ROUTE001_SameInputsOptimizeOnce: asking twice to optimize
// the same route version with the same stops and constraints -- including a
// retry after the first request already moved the route on -- returns the
// same request and enqueues one optimization job.
func TestSection66_ROUTE001_SameInputsOptimizeOnce(t *testing.T) {
	f := newSection16Fixture(t)
	ctx := context.Background()
	svc := section66Routes(f, &optimizationStub{}, section66Fact())
	route := section66Route(t, f, svc, `{"capacity":100}`)
	first, err := svc.Routes.Optimize(ctx, f.t, route.ID, route.Version, "optimize-a")
	if err != nil {
		t.Fatal(err)
	}
	replay, err := svc.Routes.Optimize(ctx, f.t, route.ID, route.Version, "optimize-b")
	if err != nil || replay.ID != first.ID || replay.InputFingerprint != first.InputFingerprint {
		t.Fatalf("replay = %+v err=%v, want request %s", replay, err, first.ID)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_route_optimization_requests WHERE organization_id=$1 AND route_plan_id=$2`, f.org, route.ID); n != 1 {
		t.Fatalf("optimization requests = %d", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_jobs WHERE organization_id=$1 AND job_type=$2`, f.org, routemodels.JobOptimizationSubmit); n != 1 {
		t.Fatalf("optimization jobs = %d", n)
	}
}

// TestSection66_ROUTE002_PublishingAStalePlanConflicts: once a route is
// optimized its stops are frozen, and a plan whose constraints or stops
// changed after optimization cannot be published -- the optimization input
// fingerprint no longer matches.
func TestSection66_ROUTE002_PublishingAStalePlanConflicts(t *testing.T) {
	f := newSection16Fixture(t)
	ctx := context.Background()
	svc := section66Routes(f, &optimizationStub{}, section66Fact())

	publishAfter := func(t *testing.T, mutate func(routemodels.RoutePlan) routemodels.RoutePlan) error {
		t.Helper()
		route := section66Route(t, f, svc, `{"capacity":100}`)
		request, err := svc.Routes.Optimize(ctx, f.t, route.ID, route.Version, "optimize-"+route.ID)
		if err != nil {
			t.Fatal(err)
		}
		section66RunOptimization(t, f, svc, request.ID)
		route, err = svc.Routes.GetRoute(ctx, f.t, route.ID)
		if err != nil || route.Status != routemodels.RouteOptimized {
			t.Fatalf("optimized route = %+v err=%v", route, err)
		}
		if _, err = svc.Routes.AddStop(ctx, f.t, route.ID, routemodels.RouteStop{StopType: "DELIVERY", LocationReference: "late"}); codeString(err) != "route_immutable" {
			t.Fatalf("adding a stop to an optimized route = %v", err)
		}
		route = mutate(route)
		approved, err := svc.Routes.ApproveRoute(ctx, f.t, route.ID, route.Version)
		if err != nil {
			t.Fatal(err)
		}
		_, _, err = svc.Routes.PublishRoute(ctx, f.t, route.ID, routemodels.PublishRouteInput{ExpectedVersion: approved.Version, IdempotencyKey: "publish-" + route.ID})
		return err
	}

	if err := publishAfter(t, func(r routemodels.RoutePlan) routemodels.RoutePlan { return r }); err != nil {
		t.Fatalf("publishing an unchanged optimized plan: %v", err)
	}
	err := publishAfter(t, func(r routemodels.RoutePlan) routemodels.RoutePlan {
		edited, err := svc.Routes.EditRoute(ctx, f.t, r.ID, routemodels.EditRouteInput{ExpectedVersion: r.Version, ConstraintSnapshot: json.RawMessage(`{"capacity":40}`)})
		if err != nil {
			t.Fatal(err)
		}
		return edited
	})
	if codeString(err) != "route_optimization_stale" {
		t.Fatalf("publishing after a constraint change = %v, want route_optimization_stale", err)
	}
	var staleRoute string
	err = publishAfter(t, func(r routemodels.RoutePlan) routemodels.RoutePlan {
		staleRoute = r.ID
		if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_route_stops SET location_reference='moved' WHERE route_plan_id=$1 AND sequence=2`, r.ID); err != nil {
			t.Fatal(err)
		}
		return r
	})
	if codeString(err) != "route_optimization_stale" {
		t.Fatalf("publishing after a stop change = %v, want route_optimization_stale", err)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_route_publication_snapshots WHERE route_plan_id=$1`, staleRoute); n != 0 {
		t.Fatalf("a stale plan was published (%d snapshots)", n)
	}
}

// TestSection66_ROUTE003_HardConstraintRejectsPlan: a plan that overloads
// its vehicle, misses a stop's time window or carries restricted cargo is
// refused at publication with the broken constraint named, and nothing is
// published or assigned.
func TestSection66_ROUTE003_HardConstraintRejectsPlan(t *testing.T) {
	f := newSection16Fixture(t)
	ctx := context.Background()
	publish := func(t *testing.T, svc *app.Section16, route routemodels.RoutePlan) error {
		t.Helper()
		approved, err := svc.Routes.ApproveRoute(ctx, f.t, route.ID, route.Version)
		if err != nil {
			t.Fatal(err)
		}
		_, _, err = svc.Routes.PublishRoute(ctx, f.t, route.ID, routemodels.PublishRouteInput{ExpectedVersion: approved.Version, IdempotencyKey: "publish-" + route.ID})
		published := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_route_publication_snapshots WHERE route_plan_id=$1`, route.ID)
		assigned := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_private_assignments WHERE route_stop_id IN(SELECT id FROM fleet_partner_route_stops WHERE route_plan_id=$1)`, route.ID)
		if err != nil && (published != 0 || assigned != 0) {
			t.Fatalf("a rejected plan was published=%d assigned=%d", published, assigned)
		}
		return err
	}
	svc := section66Routes(f, &optimizationStub{}, section66Fact())

	err := publish(t, svc, section66Route(t, f, svc, `{"capacity":100,"load":150}`))
	if codeString(err) != "route_hard_constraint_violated" || !strings.Contains(err.Error(), routemodels.ViolationCapacityExceeded) {
		t.Fatalf("over-capacity plan = %v", err)
	}
	// The second stop's window closes before the first stop can be served.
	err = publish(t, svc, section66Route(t, f, svc, `{"capacity":100,"load":50}`,
		[2]time.Time{f.now.Add(2 * time.Hour), f.now.Add(3 * time.Hour)}, [2]time.Time{f.now, f.now.Add(30 * time.Minute)}))
	if codeString(err) != "route_hard_constraint_violated" || !strings.Contains(err.Error(), routemodels.ViolationTimeWindow+":STOP_2") {
		t.Fatalf("time-window violating plan = %v", err)
	}
	err = publish(t, svc, section66Route(t, f, svc, `{"cargoCategories":["DANGEROUS_GOODS"],"allowedCargoCategories":["GENERAL"]}`))
	if codeString(err) != "route_hard_constraint_violated" || !strings.Contains(err.Error(), routemodels.ViolationCargoRestricted) {
		t.Fatalf("cargo-restricted plan = %v", err)
	}
	// A candidate whose own cargo or capacity verdict fails is a hard block,
	// named in the refusal, even when every other gate passes.
	for _, tc := range []struct {
		block string
		fact  func(*dispatchmodels.CandidateFact)
	}{
		{"CARGO_RESTRICTED", func(c *dispatchmodels.CandidateFact) { c.CargoAllowed = false }},
		{"CAPACITY_EXCEEDED", func(c *dispatchmodels.CandidateFact) { c.CapacityOK = false }},
	} {
		fact := section66Fact()
		tc.fact(&fact)
		blocked := section66Routes(f, &optimizationStub{}, fact)
		err = publish(t, blocked, section66Route(t, f, blocked, `{"capacity":100,"load":50}`))
		if codeString(err) != "route_hard_block" || !strings.Contains(err.Error(), tc.block) {
			t.Fatalf("candidate with %s = %v", tc.block, err)
		}
	}
	if err = publish(t, svc, section66Route(t, f, svc, `{"capacity":100,"load":50}`)); err != nil {
		t.Fatalf("a plan within every hard constraint: %v", err)
	}
}
