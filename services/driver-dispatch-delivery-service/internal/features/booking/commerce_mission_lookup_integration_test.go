package booking

import (
	"context"
	"os"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestCommerceMissionBookingLookupIsCustomerScoped(t *testing.T) {
	dsn := strings.TrimSpace(os.Getenv("DISPATCH_TEST_DATABASE_URL"))
	if dsn == "" {
		t.Skip("DISPATCH_TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	db, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()

	customerID, otherCustomerID, bookingID := uuid.NewString(), uuid.NewString(), uuid.NewString()
	missionRef := "dcm_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	operationRef := "test-" + uuid.NewString()
	if _, err = db.Exec(ctx, `INSERT INTO dispatch_bookings
		(id,customer_id,status,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,fare_amount,receiver_name,receiver_phone,payment_method,payment_status)
		VALUES($1,$2,'searching','pickup',6,3,'dropoff',7,4,0,'receiver','+2348000000000','wallet','unpaid')`,
		bookingID, customerID); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if _, cleanupErr := db.Exec(context.Background(), `DELETE FROM commerce_missions WHERE canonical_ref=$1`, missionRef); cleanupErr != nil {
			t.Errorf("delete test commerce mission: %v", cleanupErr)
		}
		if _, cleanupErr := db.Exec(context.Background(), `DELETE FROM dispatch_bookings WHERE id=$1`, bookingID); cleanupErr != nil {
			t.Errorf("delete test dispatch booking: %v", cleanupErr)
		}
	})
	if _, err = db.Exec(ctx, `INSERT INTO commerce_missions
		(mission_ref,parent_order_ref,vendor_order_refs,customer_id,booking_id,agreed_fee_minor,status,operation_ref,canonical_ref)
		VALUES($1,'parent',$2,$3,$4,0,'accepted',$5,$6)`,
		missionRef, []string{"vendor-order"}, customerID, bookingID, operationRef, missionRef); err != nil {
		t.Fatal(err)
	}

	repo := NewPostgresRepository(db)
	got, found, err := repo.CommerceMissionBookingForCustomer(ctx, customerID, missionRef)
	if err != nil || !found || got != bookingID {
		t.Fatalf("owned lookup = (%q, %v, %v)", got, found, err)
	}
	got, found, err = repo.CommerceMissionBookingForCustomer(ctx, otherCustomerID, missionRef)
	if err != nil || found || got != "" {
		t.Fatalf("foreign lookup = (%q, %v, %v)", got, found, err)
	}
}
