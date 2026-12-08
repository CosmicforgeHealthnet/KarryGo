package commercemission

import (
	"context"
	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/marketplace"
	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/securehandover"
	"cosmicforge/logistics/shared/go/custodyops"
	"cosmicforge/logistics/shared/go/dispatchcommerce"
	"cosmicforge/logistics/shared/go/handover"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"
)

func operationalTestPool(t *testing.T) (*pgxpool.Pool, func()) {
	t.Helper()
	return operationalTestPoolThrough(t, "")
}

// Rollback tests must construct the schema at the migration under test, not
// drop its objects underneath subsequently applied migrations.
func operationalTestPoolThrough(t *testing.T, lastMigration string) (*pgxpool.Pool, func()) {
	t.Helper()
	dsn := os.Getenv("DISPATCH_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("DISPATCH_TEST_DATABASE_URL not set; operational PostgreSQL certification is infrastructure-gated")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	admin, err := pgxpool.New(ctx, dsn)
	if err != nil {
		cancel()
		t.Fatal(err)
	}
	schema := "commerce_operational_test_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	if _, err = admin.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		admin.Close()
		cancel()
		t.Fatal(err)
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		t.Fatal(err)
	}
	cfg.ConnConfig.RuntimeParams["search_path"] = schema + ",public"
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	entries, err := filepath.Glob("../../../migrations/*.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(entries)
	for _, path := range entries {
		if lastMigration != "" && path > lastMigration {
			break
		}
		raw, readErr := os.ReadFile(path)
		if readErr != nil {
			t.Fatal(readErr)
		}
		if _, execErr := pool.Exec(ctx, string(raw)); execErr != nil {
			t.Fatalf("apply %s: %v", filepath.Base(path), execErr)
		}
	}
	cleanup := func() {
		pool.Close()
		_, _ = admin.Exec(context.Background(), "DROP SCHEMA IF EXISTS "+schema+" CASCADE")
		admin.Close()
		cancel()
	}
	return pool, cleanup
}

type operationalFixture struct {
	missionID, missionRef, stopID, parcelRef, providerA, providerB, tripA, tripB string
}

func seedOperationalFixture(t *testing.T, pool *pgxpool.Pool) operationalFixture {
	t.Helper()
	ctx := context.Background()
	f := operationalFixture{
		missionID: uuid.NewString(), missionRef: "dcm_" + strings.ReplaceAll(uuid.NewString(), "-", ""),
		stopID: uuid.NewString(), parcelRef: "parcel_" + uuid.NewString(),
		providerA: uuid.NewString(), providerB: uuid.NewString(), tripA: uuid.NewString(), tripB: uuid.NewString(),
	}
	bookingA, bookingB, customer := uuid.NewString(), uuid.NewString(), uuid.NewString()
	if _, err := pool.Exec(ctx, `INSERT INTO providers(id,phone,verification_status,is_active,onboarding_complete)
		VALUES($1,$2,'verified',true,true),($3,$4,'verified',true,true)`, f.providerA, "+23480"+f.providerA[:8], f.providerB, "+23481"+f.providerB[:8]); err != nil {
		t.Fatal(err)
	}
	for _, booking := range []string{bookingA, bookingB} {
		if _, err := pool.Exec(ctx, `INSERT INTO dispatch_bookings(id,customer_id,status,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,fare_amount,receiver_name,receiver_phone)
			VALUES($1,$2,'accepted','pickup',6.5,3.4,'dropoff',6.6,3.5,1000,'receiver','+2348000000000')`, booking, customer); err != nil {
			t.Fatal(err)
		}
	}
	for _, trip := range []struct{ id, booking, provider string }{{f.tripA, bookingA, f.providerA}, {f.tripB, bookingB, f.providerB}} {
		if _, err := pool.Exec(ctx, `INSERT INTO trips(id,booking_id,provider_id,customer_id,status,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,fare_amount,receiver_name,receiver_phone)
			VALUES($1,$2,$3,$4,'in_progress','pickup',6.5,3.4,'dropoff',6.6,3.5,1000,'receiver','+2348000000000')`, trip.id, trip.booking, trip.provider, customer); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := pool.Exec(ctx, `INSERT INTO commerce_missions(id,mission_ref,parent_order_ref,vendor_order_refs,customer_id,booking_id,agreed_fee_minor,status,
		caller_service,operation_ref,request_fingerprint,canonical_ref,runtime_state,queue_state,source_version,plan_ref,plan_version,plan_fingerprint,mission_slot_ref,
		quote_revision,quote_fingerprint,mode,service_class,capability_version,funding_reference,trip_id,current_provider_id,replacement_state)
		VALUES($1,$2,'parent-1',ARRAY['vendor-order-1'],$3,$4,1000,'accepted','vendor-service',$7,'fingerprint',$2,'IN_TRANSIT','ASSIGNED',1,
		'plan-1',1,'plan-fingerprint','slot-1',1,'quote-fingerprint','FASTEST','COMMERCE',1,'funding-1',$5,$6,'NONE')`, f.missionID, f.missionRef, customer, bookingA, f.tripA, f.providerA, "operation-"+f.missionID); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO commerce_mission_stops(id,commerce_mission_id,stop_ref,physical_stop_ref,sequence,vendor_ref,branch_ref,manifest_ref,manifest_version,location_snapshot,ready_from,ready_to,status,handover_status)
		VALUES($1,$2,'stop-1','physical-1',1,'vendor-1','branch-1','manifest-1',3,'{}',now()-interval '1 hour',now()+interval '1 hour','PICKED_UP','CONSUMED')`, f.stopID, f.missionID); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO commerce_mission_parcels(commerce_mission_id,stop_id,parcel_ref,vendor_ref,branch_ref,fulfilment_unit_ref,vendor_order_ref,manifest_ref,manifest_version,manifest_created_at,manifest_snapshot,weight_grams,package_count,status,custodian_type,custodian_ref,picked_up_at)
		VALUES($1,$2,$3,'vendor-1','branch-1','unit-1','vendor-order-1','manifest-1',3,now(),'{}',1000,1,'IN_TRANSIT','PROVIDER',$4,now())`, f.missionID, f.stopID, f.parcelRef, f.providerA); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO commerce_mission_carrier_history(commerce_mission_id,provider_id,trip_id,custody_started_at,source_version) VALUES($1,$2,$3,now(),1)`, f.missionID, f.providerA, f.tripA); err != nil {
		t.Fatal(err)
	}
	return f
}

func TestCompletePickupWithoutOptionalMediaPersistsAndReplays(t *testing.T) {
	pool, cleanup := operationalTestPool(t)
	defer cleanup()
	f := seedOperationalFixture(t, pool)
	ctx := context.Background()
	for _, sql := range []string{
		`UPDATE commerce_missions SET runtime_state='PICKING_UP'`,
		`UPDATE commerce_mission_stops SET status='READY_FOR_HANDOVER',handover_status='VERIFIED'`,
		`UPDATE commerce_mission_parcels SET status='AWAITING_PICKUP',custodian_type='VENDOR',custodian_ref=''`,
		`UPDATE trips SET status='arrived_pickup'`,
	} {
		if _, err := pool.Exec(ctx, sql); err != nil {
			t.Fatal(err)
		}
	}
	custody := custodyops.NewRepository(pool, "DISPATCH")
	registration := custodyRegistration(f.missionRef, "parent-1", "register-fixture", "fixture-correlation", []dispatchcommerce.PickupStop{{StopRef: "stop-1", ManifestRef: "manifest-1", ManifestVersion: 3, VendorRef: "vendor-1", BranchRef: "branch-1"}}, []dispatchcommerce.Parcel{{ParcelRef: f.parcelRef, PickupStopRef: "stop-1", PackageCount: 1, WeightGrams: 1000}})
	if _, err := custody.RegisterMission(ctx, registration); err != nil {
		t.Fatal(err)
	}
	repo := NewRepository(pool).WithCustody(custody, nil).WithTargetEventEmitter(marketplace.NewLegacyEventEmitter(marketplace.NewRepository(pool), true))
	command := EvidenceCommand{OperationRef: "pickup-evidence", Type: EvidencePickup, ParcelRefs: []string{f.parcelRef}, ManifestRef: "manifest-1", ManifestVersion: 3, PackageCount: 1, CapturedAt: time.Now().UTC()}
	delivery, err := securehandover.NewCompatibilityCodeRecord([]byte("isolated-pickup-test-secret"), handover.BuildChallengeID("dispatch", handover.StepDelivery, f.tripA), time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	result, err := repo.CompletePickup(ctx, f.providerA, f.missionRef, "stop-1", "collect-test", "fingerprint", 1, command, delivery, time.Now().UTC())
	if err != nil {
		t.Fatalf("pickup without optional media failed: %v", err)
	}
	if result.State != "IN_TRANSIT" || result.Stops[0].Status != "PICKED_UP" {
		t.Fatalf("incorrect collection state %+v", result)
	}
	var mediaNull bool
	var count int
	if err = pool.QueryRow(ctx, `SELECT media_refs IS NULL,cardinality(media_refs) FROM commerce_mission_evidence WHERE operation_ref='pickup-evidence'`).Scan(&mediaNull, &count); err != nil || mediaNull || count != 0 {
		t.Fatalf("empty media not persisted: %v", err)
	}
	replay, err := repo.CompletePickup(ctx, f.providerA, f.missionRef, "stop-1", "collect-test", "fingerprint", 1, command, delivery, time.Now().UTC())
	if err != nil || !replay.Replayed || replay.Version != result.Version {
		t.Fatalf("pickup retry duplicated custody: %v", err)
	}
}
