package integration_test

import (
	"context"
	"encoding/json"
	"fmt"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	marketusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/usecases"
	packagesmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/packages/models"
	packagesusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/packages/usecases"
	proofmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/models"
	proofrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/repositories"
	proofusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/proof/usecases"
	shipmentsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/models"
)

// TestSection66_SHIP001_ScansAndCustodyFormOrderedImmutableHistory: a
// package received at a hub, loaded, carried and delivered leaves a scan
// history and a custody chain in the order they happened, and neither can
// be rewritten or deleted afterwards.
func TestSection66_SHIP001_ScansAndCustodyFormOrderedImmutableHistory(t *testing.T) {
	f := newPackagesMatrixFixture(t)
	ctx := context.Background()
	p := f.createPackage(t)
	// Source times follow the package's creation and precede the delivery
	// confirmation, so the history order is the order things happened.
	base := time.Now().UTC().Add(time.Millisecond)
	scans := []string{"RECEIVED", "SORTED", "LOADED", "IN_TRANSIT", "OUT_FOR_DELIVERY"}
	for i, scanType := range scans {
		scan, err := f.service.Scan(ctx, f.tenant, p.ID, packagesusecases.ScanInput{ScanType: scanType, Barcode: p.BarcodeValue,
			DeviceReference: "s66-device", ClientScanID: fmt.Sprintf("s66-scan-%s-%d", p.ID, i), OccurredAt: base.Add(time.Duration(i) * time.Millisecond)})
		if err != nil || scan.Disposition != "APPLIED" {
			t.Fatalf("scan %s = %+v err=%v", scanType, scan, err)
		}
	}
	custody := []packagesusecases.CustodyInput{
		{ToActorType: "WAREHOUSE", ToActorReference: "hub-1", Condition: "GOOD", Source: "UNLOAD"},
		{FromActorType: "WAREHOUSE", FromActorReference: "hub-1", ToActorType: "PROVIDER", ToActorReference: "rider-1", Condition: "GOOD", Source: "LOAD"},
		{FromActorType: "PROVIDER", FromActorReference: "rider-1", ToActorType: "RECIPIENT", ToActorReference: "recipient-1", Condition: "GOOD", Source: "DELIVERY"},
	}
	for i, in := range custody {
		in.OccurredAt = base.Add(time.Duration(i*2) * time.Millisecond)
		if _, err := f.service.RecordCustody(ctx, f.tenant, p.ID, in); err != nil {
			t.Fatalf("custody %d: %v", i, err)
		}
	}
	time.Sleep(20 * time.Millisecond)
	current, err := f.service.Get(ctx, f.tenant, p.ID)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.service.Transition(ctx, f.tenant, p.ID, packagesusecases.TransitionInput{NewStatus: packagesmodels.StatusDelivered,
		ReasonCode: "DELIVERED", ExpectedVersion: current.Version, AuthoritativeDeliveryConfirmed: true, Source: "EXECUTION"}); err != nil {
		t.Fatalf("delivered: %v", err)
	}

	rows, err := f.pool.Query(ctx, `SELECT id,scan_type FROM fleet_partner_package_scans WHERE organization_id=$1 AND package_id=$2 ORDER BY occurred_at,received_at`, f.tenant.OrganizationID, p.ID)
	if err != nil {
		t.Fatal(err)
	}
	var scanIDs, scanTypes []string
	for rows.Next() {
		var id, scanType string
		if err = rows.Scan(&id, &scanType); err != nil {
			t.Fatal(err)
		}
		scanIDs, scanTypes = append(scanIDs, id), append(scanTypes, scanType)
	}
	rows.Close()
	if fmt.Sprint(scanTypes) != fmt.Sprint(scans) {
		t.Fatalf("scan history = %v, want %v", scanTypes, scans)
	}
	history, err := f.service.History(ctx, f.tenant, p.ID)
	if err != nil {
		t.Fatal(err)
	}
	var statuses []string
	for _, h := range history {
		statuses = append(statuses, h.NewStatus)
	}
	want := []string{"CREATED", "RECEIVED", "SORTED", "LOADED", "IN_TRANSIT", "OUT_FOR_DELIVERY", "DELIVERED"}
	if fmt.Sprint(statuses) != fmt.Sprint(want) {
		t.Fatalf("status history = %v, want %v", statuses, want)
	}
	chain, err := f.service.Custody(ctx, f.tenant, p.ID)
	if err != nil || len(chain) != 3 {
		t.Fatalf("custody chain = %+v err=%v", chain, err)
	}
	for i, event := range chain {
		if event.Source != custody[i].Source || (i > 0 && event.OccurredAt.Before(chain[i-1].OccurredAt)) {
			t.Fatalf("custody chain out of order at %d: %+v", i, chain)
		}
	}
	for _, statement := range []struct{ name, sql, id string }{
		{"scan update", `UPDATE fleet_partner_package_scans SET scan_type='LOST' WHERE id=$1`, scanIDs[0]},
		{"scan delete", `DELETE FROM fleet_partner_package_scans WHERE id=$1`, scanIDs[0]},
		{"custody update", `UPDATE fleet_partner_custody_events SET condition='DAMAGED' WHERE id=$1`, chain[0].ID},
		{"custody delete", `DELETE FROM fleet_partner_custody_events WHERE id=$1`, chain[0].ID},
		{"history delete", `DELETE FROM fleet_partner_package_history WHERE package_id=$1`, p.ID},
	} {
		if _, err = f.pool.Exec(ctx, statement.sql, statement.id); err == nil {
			t.Fatalf("%s was allowed", statement.name)
		}
	}
}

// TestSection66_SHIP003_FailedAttemptThenRescheduleKeepsPriorEvidence: a
// failed delivery attempt is recorded with its evidence; rescheduling sends
// the shipment out for delivery again as a new attempt, and the failed
// attempt's history and evidence remain exactly as they were.
func TestSection66_SHIP003_FailedAttemptThenRescheduleKeepsPriorEvidence(t *testing.T) {
	f := newPrivateLifecycleFixture(t)
	ctx := context.Background()
	shipment, order, opID, ingestion := s58ExecutingShipment(t, f, "s66retry")
	proof := proofusecases.NewService(proofusecases.Options{Pool: f.pool, Repository: proofrepos.NewRepository(f.pool),
		Events: events.NewDomainPublisher(events.NewOutboxRepository(f.pool)), HashSecret: []byte("0123456789abcdef0123456789abcdef"),
		Flags: proofmodels.Flags{Policies: true, Records: true}})
	_, snapshot, err := proof.SavePolicy(ctx, f.tenant, "", 0, proofmodels.Policy{PolicyScope: "SHIPMENT", ScopeReference: shipment.ID,
		RequiredProofTypes: json.RawMessage(`["LOCATION"]`), MinimumCount: 1, FailurePolicy: "WARN"})
	if err != nil {
		t.Fatal(err)
	}
	step := 0
	ingest := func(status string) {
		t.Helper()
		step++
		eventType := marketusecases.EventTripStatusChanged
		if status == "DELIVERED" {
			eventType = marketusecases.EventTripCompleted
		}
		if _, err := ingestion.IngestEvent(ctx, nil, privateLifecycleEvent(opID, "trip_s66retry", fmt.Sprintf("evt_s66retry_%d", step), eventType, status, int64(step))); err != nil {
			t.Fatal(err)
		}
		if got := f.shipmentStatus(t, shipment.ID); got != status {
			t.Fatalf("after %s shipment = %s", status, got)
		}
	}
	ingest("IN_TRANSIT")
	ingest("OUT_FOR_DELIVERY")
	ingest("DELIVERY_FAILED")
	lat, lng := 6.45, 3.39
	failure, err := proof.CreateRecord(ctx, f.tenant, proofmodels.RecordInput{PolicySnapshotReference: snapshot.ID, ProofType: "LOCATION",
		OrderID: order.ID, ShipmentID: shipment.ID, ActorType: "PROVIDER", ActorReference: "prov_s66retry", Latitude: &lat, Longitude: &lng,
		SafeValueMetadata: json.RawMessage(`{"attempt":1,"outcome":"RECIPIENT_UNAVAILABLE"}`), SourceTimestamp: time.Now().UTC(), Source: "PROVIDER_APP",
		SourceVersion: 1, IdempotencyKey: "s66-attempt-1"})
	if err != nil {
		t.Fatalf("failed-attempt evidence: %v", err)
	}
	ingest("OUT_FOR_DELIVERY")
	ingest("DELIVERED")

	var statuses []string
	rows, err := f.pool.Query(ctx, `SELECT new_status FROM fleet_partner_shipment_history WHERE shipment_id=$1 AND reason_code='AUTHORITATIVE_EXECUTION_EVENT' ORDER BY occurred_at,id`, shipment.ID)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var s string
		if err = rows.Scan(&s); err != nil {
			t.Fatal(err)
		}
		statuses = append(statuses, s)
	}
	rows.Close()
	attempts := 0
	sawFailure := false
	for _, s := range statuses {
		if s == shipmentsmodels.ShipmentOutForDelivery {
			attempts++
		}
		if s == shipmentsmodels.ShipmentDeliveryFailed {
			sawFailure = true
		}
	}
	if attempts != 2 || !sawFailure || statuses[len(statuses)-1] != shipmentsmodels.ShipmentDelivered {
		t.Fatalf("shipment history = %v, want two delivery attempts around a retained failure", statuses)
	}
	retained, err := proof.GetRecord(ctx, f.tenant, failure.ID)
	if err != nil || retained.Record.ShipmentID != shipment.ID || string(retained.Record.SafeValueMetadata) != string(failure.SafeValueMetadata) ||
		retained.Record.Version != failure.Version {
		t.Fatalf("failed-attempt evidence after redelivery = %+v err=%v", retained, err)
	}
	if _, err = f.pool.Exec(ctx, `UPDATE fleet_partner_proof_records SET safe_value_metadata='{}' WHERE id=$1`, failure.ID); err == nil {
		t.Fatal("failed-attempt evidence was rewritten")
	}
	if _, err = f.pool.Exec(ctx, `DELETE FROM fleet_partner_shipment_history WHERE shipment_id=$1`, shipment.ID); err == nil {
		t.Fatal("shipment attempt history was deleted")
	}
}
