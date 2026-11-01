package main

import (
	"context"
	"os"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/vendor-service/internal/database"
	"cosmicforge/logistics/services/vendor-service/internal/features/orders"
)

func TestFrozenReceiverAccountBinding(t *testing.T) {
	dsn := os.Getenv("VENDOR_SERVICE_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("VENDOR_SERVICE_TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if err := database.ApplyMigrations(ctx, pool, "../migrations"); err != nil {
		t.Fatal(err)
	}
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	cartID, senderID, receiverID := "receiver16-"+uuid.NewString(), uuid.NewString(), uuid.NewString()
	if _, err = tx.Exec(ctx, `INSERT INTO commerce_carts(id,customer_id,domain,expires_at) VALUES($1,$2,'SHOP',$3)`, cartID, senderID, time.Now().Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	phoneOnly := orders.QuoteSource{CartID: cartID, CustomerID: senderID, CartVersion: 1}
	if _, err = tx.Exec(ctx, `INSERT INTO commerce_cart_receivers(cart_id,receiver_name,receiver_phone) VALUES($1,'Third party','+390001234567')`, cartID); err != nil {
		t.Fatal(err)
	}
	if err = loadSection17EReceiver(ctx, tx, &phoneOnly); err != nil {
		t.Fatal(err)
	}
	if !phoneOnly.HasReceiver || phoneOnly.Receiver.ReceiverCustomerID != "" {
		t.Fatalf("phone-only receiver was given account binding: %+v", phoneOnly.Receiver)
	}
	if _, err = tx.Exec(ctx, `UPDATE commerce_cart_receivers SET receiver_customer_id=$2 WHERE cart_id=$1`, cartID, receiverID); err != nil {
		t.Fatal(err)
	}
	accountBound := orders.QuoteSource{CartID: cartID, CustomerID: senderID, CartVersion: 1}
	if err = loadSection17EReceiver(ctx, tx, &accountBound); err != nil {
		t.Fatal(err)
	}
	if !accountBound.HasReceiver || accountBound.Receiver.ReceiverCustomerID != receiverID || accountBound.Receiver.ReceiverCustomerID == senderID {
		t.Fatalf("receiver account binding lost: %+v", accountBound.Receiver)
	}
}

// An order is cut while its cart is locked in (or converted from) checkout,
// and entering checkout bumps the cart version past the one the quote froze.
// The receiver must still be snapshotted, or the order goes out with no
// delivery contact and platform delivery cannot create the rider trip.
func TestFrozenReceiverSurvivesCheckoutLock(t *testing.T) {
	dsn := os.Getenv("VENDOR_SERVICE_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("VENDOR_SERVICE_TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if err := database.ApplyMigrations(ctx, pool, "../migrations"); err != nil {
		t.Fatal(err)
	}
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)

	cartID, customerID, sessionID := "receiverlock-"+uuid.NewString(), uuid.NewString(), "chks_"+uuid.NewString()
	if _, err = tx.Exec(ctx, `INSERT INTO commerce_carts(id,customer_id,domain,expires_at) VALUES($1,$2,'FOOD',$3)`, cartID, customerID, time.Now().Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	if _, err = tx.Exec(ctx, `INSERT INTO commerce_cart_receivers(cart_id,receiver_name,receiver_phone,created_at,updated_at)
		VALUES($1,'Ada Receiver','+2348031234567',now()-interval '1 minute',now()-interval '1 minute')`, cartID); err != nil {
		t.Fatal(err)
	}
	// The quote froze cart version 1; checkout then locked the cart (version 2).
	if _, err = tx.Exec(ctx, `INSERT INTO commerce_checkout_sessions(id,customer_id,cart_id,cart_version,domain,validation_revision,reservation_ttl_seconds,expires_at)
		VALUES($1,$2,$3,1,'FOOD',1,600,$4)`, sessionID, customerID, cartID, time.Now().Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	if _, err = tx.Exec(ctx, `UPDATE commerce_carts SET status='CHECKOUT_IN_PROGRESS',version=version+1 WHERE id=$1`, cartID); err != nil {
		t.Fatal(err)
	}

	locked := orders.QuoteSource{CartID: cartID, CustomerID: customerID, CartVersion: 1, CheckoutSessionID: sessionID}
	if err = loadSection17EReceiver(ctx, tx, &locked); err != nil {
		t.Fatal(err)
	}
	if !locked.HasReceiver || locked.Receiver.ReceiverName != "Ada Receiver" || locked.Receiver.ReceiverPhone != "+2348031234567" {
		t.Fatalf("receiver lost once the cart entered checkout: %+v", locked)
	}

	// A receiver written after the checkout began is not the one the quote froze.
	if _, err = tx.Exec(ctx, `UPDATE commerce_cart_receivers SET receiver_name='Someone else',updated_at=now()+interval '1 minute' WHERE cart_id=$1`, cartID); err != nil {
		t.Fatal(err)
	}
	later := orders.QuoteSource{CartID: cartID, CustomerID: customerID, CartVersion: 1, CheckoutSessionID: sessionID}
	if err = loadSection17EReceiver(ctx, tx, &later); err != nil {
		t.Fatal(err)
	}
	if later.HasReceiver {
		t.Fatalf("a receiver edited after checkout began was snapshotted: %+v", later.Receiver)
	}
}
