package integration_test

import (
	"context"
	"testing"
	"time"

	fuelusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/fuel/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

func TestW7FuelAnomalySweepFlagsReviewOnlyAndEmitsOnce(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "W7 Fuel Co", "RC-W7-FUEL")
	branch := ids.New("brn")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_branches(id,organization_id,code,name,timezone)VALUES($1,$2,'W7FUEL','Fuel','Africa/Lagos')`, branch, org.ID); err != nil {
		t.Fatal(err)
	}
	tanker, plain := ids.New("ast"), ids.New("ast")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_assets(id,organization_id,branch_id,asset_code,asset_type,ownership_type,capacity,capacity_unit)
		VALUES($1,$3,$4,'W7-TANK','TRUCK','COMPANY_OWNED',60,'litres'),($2,$3,$4,'W7-PLAIN','TRUCK','COMPANY_OWNED',10,'tonnes')`, tanker, plain, org.ID, branch); err != nil {
		t.Fatal(err)
	}
	base := time.Now().Add(-2 * time.Hour).UTC()
	insert := func(asset string, qty float64, odo *float64, at time.Time, ref string) string {
		id := ids.New("ful")
		if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_fuel_records(id,organization_id,asset_id,provider_membership_id,fuel_or_energy_type,quantity,unit,odometer,recorded_at,supplier_reference)
			VALUES($1,$2,$3,'mem-w7','DIESEL',$4,'L',$5,$6,$7)`, id, org.ID, asset, qty, odo, at, ref); err != nil {
			t.Fatal(err)
		}
		return id
	}
	o := func(v float64) *float64 { return &v }
	insert(tanker, 40, o(1000), base, "a")
	duplicate := insert(tanker, 40, o(1010), base.Add(5*time.Minute), "b")
	overfill := insert(tanker, 75, o(1100), base.Add(time.Hour), "c")
	regression := insert(tanker, 30, o(900), base.Add(90*time.Minute), "d")
	insert(plain, 300, nil, base, "e") // tonnes capacity is never compared with litres

	var before string
	_ = pool.QueryRow(ctx, `SELECT string_agg(id||approval_status, ',' ORDER BY id) FROM fleet_partner_fuel_records WHERE organization_id=$1`, org.ID).Scan(&before)
	sweeper := fuelusecases.NewAnomalySweeper(pool)
	created, err := sweeper.Sweep(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if created != 3 {
		t.Fatalf("flags created = %d, want 3", created)
	}
	want := map[string]string{duplicate: "DUPLICATE", overfill: "QUANTITY_EXCEEDS_CAPACITY", regression: "ODOMETER_REGRESSION"}
	for record, rule := range want {
		var n int
		_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_fuel_anomaly_flags WHERE fuel_record_id=$1 AND rule=$2 AND review_status='OPEN'`, record, rule).Scan(&n)
		if n != 1 {
			t.Errorf("record %s missing flag %s", record, rule)
		}
	}
	var eventsCount int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1 AND event_type='fuel_record.anomaly_detected.v1' AND section61_event_type='fuel_transaction.anomaly_detected'`, org.ID).Scan(&eventsCount)
	if eventsCount != 3 {
		t.Fatalf("anomaly events = %d, want 3", eventsCount)
	}
	if again, _ := sweeper.Sweep(ctx); again != 0 {
		t.Fatalf("second sweep created %d flags; detection must be idempotent", again)
	}
	var after string
	_ = pool.QueryRow(ctx, `SELECT string_agg(id||approval_status, ',' ORDER BY id) FROM fleet_partner_fuel_records WHERE organization_id=$1`, org.ID).Scan(&after)
	if before != after {
		t.Fatal("the anomaly sweep must never change a fuel record")
	}
}
