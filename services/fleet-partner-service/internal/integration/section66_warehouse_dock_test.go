package integration_test

import (
	"context"
	"sync"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	warehousemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/models"
	warehouserepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/repositories"
	warehouseusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// TestSection66_WH004_OverlappingDockAppointmentConflicts: a dock window
// overlapping an active appointment is refused at booking and at
// confirmation (re-activating a cancelled appointment whose window another
// appointment has since taken). Concurrent overlapping bookings and
// concurrent overlapping confirmations each produce exactly one winner.
func TestSection66_WH004_OverlappingDockAppointmentConflicts(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "S66 Dock Co", "S66-WH4-"+ids.New("reg"))
	branch := ids.New("brn")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_branches(id,organization_id,code,name,timezone)VALUES($1,$2,$3,'Dock DC','Africa/Lagos')`, branch, org.ID, "S66D"+branch[len(branch)-5:]); err != nil {
		t.Fatal(err)
	}
	actor := ids.New("usr")
	scope := tenant.Context{OrganizationID: org.ID, OrganizationUserID: actor, ActorType: tenant.ActorTypeOrganizationUser, ActorID: actor, CorrelationID: "s66-wh4", PermittedBranchIDs: []string{branch}}
	svc := warehouseusecases.NewService(warehouseusecases.Options{Pool: pool, Repository: warehouserepos.NewRepository(pool), Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Restrictions: unrestrictedWarehouseGate{}, Flags: warehousemodels.Flags{Warehouses: true, Inventory: true, Dock: true}})
	w, err := svc.CreateWarehouse(ctx, scope, warehousemodels.Warehouse{BranchID: branch, Code: "S66WH4", Name: "Dock DC", AddressReference: "addr", Timezone: "Africa/Lagos"})
	if err != nil {
		t.Fatal(err)
	}
	if w, err = svc.UpdateWarehouse(ctx, scope, w.ID, w.Version, warehousemodels.Warehouse{Status: "ACTIVE"}, false); err != nil {
		t.Fatal(err)
	}
	dock := func(code string) string {
		t.Helper()
		l, err := svc.CreateLocation(ctx, scope, w.ID, warehousemodels.Location{Code: code, Name: "Dock " + code, LocationType: "DOCK"})
		if err != nil {
			t.Fatal(err)
		}
		return l.ID
	}
	base := time.Now().UTC().Truncate(time.Hour).Add(48 * time.Hour)
	book := func(dockID string, from, to time.Duration, truck string) (warehousemodels.DockAppointment, error) {
		return svc.CreateDock(ctx, scope, warehousemodels.DockAppointment{WarehouseID: w.ID, DockLocationID: dockID, VehicleOrTruckReference: truck, AppointmentType: "UNLOAD", WindowStart: base.Add(from), WindowEnd: base.Add(to)})
	}
	conflict := func(err error) bool { return appCode(err) == string(apperrors.CodeConflict) }
	setStatus := func(a warehousemodels.DockAppointment, status string) (warehousemodels.DockAppointment, error) {
		current, err := svc.GetDock(ctx, scope, a.ID)
		if err != nil {
			t.Fatal(err)
		}
		return svc.DockCommand(ctx, scope, a.ID, "UPDATE", current.Version, warehousemodels.DockAppointment{Status: status})
	}

	d1 := dock("D1")
	a, err := book(d1, 0, time.Hour, "TRK-A")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = book(d1, 30*time.Minute, 90*time.Minute, "TRK-B"); !conflict(err) {
		t.Fatalf("overlapping booking = %v, want conflict", err)
	}
	// Touching windows do not overlap.
	if _, err = book(d1, time.Hour, 2*time.Hour, "TRK-ADJ"); err != nil {
		t.Fatalf("adjacent booking refused: %v", err)
	}
	// Confirming the appointment itself is not a conflict with itself.
	if a, err = setStatus(a, "CONFIRMED"); err != nil || a.Status != "CONFIRMED" {
		t.Fatalf("confirm a non-overlapping appointment = %+v %v", a, err)
	}

	// A cancelled appointment releases its window; once another appointment
	// takes it, confirming the cancelled one again is a conflict.
	if a, err = setStatus(a, "CANCELLED"); err != nil {
		t.Fatal(err)
	}
	c, err := book(d1, 15*time.Minute, 45*time.Minute, "TRK-C")
	if err != nil {
		t.Fatalf("booking a released window: %v", err)
	}
	if _, err = setStatus(a, "CONFIRMED"); !conflict(err) {
		t.Fatalf("confirming an overlapping appointment = %v, want conflict", err)
	}
	if again, _ := svc.GetDock(ctx, scope, a.ID); again.Status != "CANCELLED" {
		t.Fatalf("refused confirmation changed the appointment: %s", again.Status)
	}
	if _, err = setStatus(c, "CONFIRMED"); err != nil {
		t.Fatalf("confirming the appointment that holds the window: %v", err)
	}

	// Concurrent overlapping bookings: exactly one wins.
	d2 := dock("D2")
	const racers = 6
	var wg sync.WaitGroup
	results := make(chan error, racers)
	for i := 0; i < racers; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			offset := time.Duration(i) * 5 * time.Minute
			_, err := book(d2, offset, offset+time.Hour, "TRK-R")
			results <- err
		}(i)
	}
	wg.Wait()
	close(results)
	wins := 0
	for err := range results {
		switch {
		case err == nil:
			wins++
		case !conflict(err):
			t.Fatalf("concurrent booking failed unexpectedly: %v", err)
		}
	}
	if wins != 1 {
		t.Fatalf("concurrent overlapping bookings won = %d, want 1", wins)
	}

	// Concurrent overlapping confirmations: two cancelled appointments whose
	// windows overlap each other are confirmed at once; exactly one wins.
	d3 := dock("D3")
	x, err := book(d3, 0, time.Hour, "TRK-X")
	if err != nil {
		t.Fatal(err)
	}
	if x, err = setStatus(x, "CANCELLED"); err != nil {
		t.Fatal(err)
	}
	y, err := book(d3, 30*time.Minute, 90*time.Minute, "TRK-Y")
	if err != nil {
		t.Fatal(err)
	}
	if y, err = setStatus(y, "CANCELLED"); err != nil {
		t.Fatal(err)
	}
	confirmations := make(chan error, 2)
	for _, appt := range []warehousemodels.DockAppointment{x, y} {
		wg.Add(1)
		go func(appt warehousemodels.DockAppointment) {
			defer wg.Done()
			_, err := svc.DockCommand(ctx, scope, appt.ID, "UPDATE", appt.Version, warehousemodels.DockAppointment{Status: "CONFIRMED"})
			confirmations <- err
		}(appt)
	}
	wg.Wait()
	close(confirmations)
	wins = 0
	for err := range confirmations {
		switch {
		case err == nil:
			wins++
		case !conflict(err):
			t.Fatalf("concurrent confirmation failed unexpectedly: %v", err)
		}
	}
	if wins != 1 {
		t.Fatalf("concurrent overlapping confirmations won = %d, want 1", wins)
	}
	if n := countRows(t, pool, `SELECT count(*) FROM fleet_partner_dock_appointments WHERE organization_id=$1 AND dock_location_id=$2 AND status NOT IN('COMPLETED','NO_SHOW','CANCELLED')`, org.ID, d3); n != 1 {
		t.Fatalf("active appointments on the contested dock = %d, want 1", n)
	}
}
