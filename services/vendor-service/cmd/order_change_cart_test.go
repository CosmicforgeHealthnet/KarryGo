package main

// Commercial changes started from a placed order, and settling the checkout a
// change was quoted from. Real PostgreSQL: what is under test is which rows
// hold stock and which carts stay locked.

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/vendor-service/internal/features/cart"
	"cosmicforge/logistics/services/vendor-service/internal/features/checkout"
	"cosmicforge/logistics/services/vendor-service/internal/features/orders"
)

// placedOrderWithCartLines is a paid order whose cart lines (one carrying a
// modifier) existed when it was cut, so the order froze them.
func placedOrderWithCartLines(t *testing.T) (section17EFixture, orders.ParentOrder) {
	t.Helper()
	ctx := context.Background()
	fixture := buildSection17EFixture(t, true, false)
	env := fixture.env
	cartID := "cart_" + env.suffix
	for _, line := range []struct{ id, business, branch string }{
		{"cart_item_a_" + env.suffix, env.businessA, env.branchA},
		{"cart_item_b_" + env.suffix, env.businessB, env.branchB},
	} {
		env.exec(ctx, `INSERT INTO commerce_cart_items(id,cart_id,domain,business_id,branch_id,item_ref,variant_ref,listing_ref,sell_unit_ref,quantity,unit_price_minor_snapshot,currency_snapshot,price_reference,catalogue_revision,display_name_snapshot)
			VALUES($1,$2,'SHOP',$3,$4,$5,$6,$7,$8,1,1000,'NGN','online-price-v1',11,'Rice')`,
			line.id, cartID, line.business, line.branch, "product_"+env.suffix, "variant_"+env.suffix, "listing_"+env.suffix, "unit_"+env.suffix)
	}
	env.exec(ctx, `INSERT INTO commerce_cart_item_options(id,cart_id,cart_item_id,group_ref,option_ref,quantity,group_name_snapshot,option_name_snapshot,price_delta_minor_snapshot,price_reference,catalogue_revision)
		VALUES($1,$2,$3,'mg_size','mo_large',2,'Size','Large',150,'option-price-v1',11)`, "copt_a_"+env.suffix, cartID, "cart_item_a_"+env.suffix)

	fixture = withPayment(fixture, newFakeAuthority())
	fixture.service.SetFulfilmentAuthorities(&fakeInventory{}, newFakeMissions())
	order, _, err := fixture.service.StartPayment(ctx, fixture.customerID, fixture.quoteID, fixture.finger)
	if err != nil {
		t.Fatalf("StartPayment: %v", err)
	}
	return fixture, order
}

func TestOrderChangeCart_RebuildsTheOrderWithItsModifiers(t *testing.T) {
	fixture, order := placedOrderWithCartLines(t)
	env := fixture.env
	ctx := context.Background()

	var snapshots int
	if err := env.pool.QueryRow(ctx, `SELECT count(*) FROM commerce_order_cart_item_snapshots WHERE parent_order_id=$1`, order.ID).Scan(&snapshots); err != nil || snapshots != 2 {
		t.Fatalf("order line snapshots=%d err=%v, want 2", snapshots, err)
	}
	// The customer keeps shopping: the original cart lines are gone, which is
	// exactly when rebuilding from the live cart would lose the order.
	env.exec(ctx, `DELETE FROM commerce_cart_items WHERE cart_id=$1`, order.CartID)

	// A paid order's cart is CONVERTED, so whether the customer has a live
	// shopping cart depends on the fixture; what must hold is that starting a
	// change does not create or consume one.
	var liveBefore int
	if err := env.pool.QueryRow(ctx, `SELECT count(*) FROM commerce_carts WHERE customer_id=$1 AND purpose='SHOPPING' AND status IN ('ACTIVE','CHECKOUT_IN_PROGRESS')`, fixture.customerID).Scan(&liveBefore); err != nil {
		t.Fatal(err)
	}
	created, err := fixture.service.StartOrderChangeCart(ctx, fixture.customerID, order.ID)
	if err != nil {
		t.Fatalf("StartOrderChangeCart: %v", err)
	}
	if !created.Created || created.CartID == "" || created.CartID == order.CartID || created.ParentOrderID != order.ID {
		t.Fatalf("change cart=%+v", created)
	}
	var purpose, source, status, address string
	if err = env.pool.QueryRow(ctx, `SELECT c.purpose,c.source_parent_order_id,c.status,a.address_snapshot
		FROM commerce_carts c JOIN commerce_cart_addresses a ON a.cart_id=c.id WHERE c.id=$1`, created.CartID).Scan(&purpose, &source, &status, &address); err != nil {
		t.Fatal(err)
	}
	if purpose != "ORDER_CHANGE" || source != order.ID || status != "ACTIVE" || address != order.Address.Address {
		t.Fatalf("purpose=%s source=%s status=%s address=%s", purpose, source, status, address)
	}
	var items, options int
	var groupRef, optionRef string
	var optionQuantity int64
	if err = env.pool.QueryRow(ctx, `SELECT (SELECT count(*) FROM commerce_cart_items WHERE cart_id=$1),
		(SELECT count(*) FROM commerce_cart_item_options WHERE cart_id=$1)`, created.CartID).Scan(&items, &options); err != nil {
		t.Fatal(err)
	}
	if err = env.pool.QueryRow(ctx, `SELECT group_ref,option_ref,quantity FROM commerce_cart_item_options WHERE cart_id=$1`, created.CartID).Scan(&groupRef, &optionRef, &optionQuantity); err != nil {
		t.Fatal(err)
	}
	if items != 2 || options != 1 || groupRef != "mg_size" || optionRef != "mo_large" || optionQuantity != 2 {
		t.Fatalf("items=%d options=%d option=%s/%s x%d", items, options, groupRef, optionRef, optionQuantity)
	}

	again, err := fixture.service.StartOrderChangeCart(ctx, fixture.customerID, order.ID)
	if err != nil || again.Created || again.CartID != created.CartID {
		t.Fatalf("second start=%+v err=%v, want the same cart", again, err)
	}
	// The customer's shopping cart rule is untouched: a change cart is not
	// their live cart in the domain.
	var live int
	if err = env.pool.QueryRow(ctx, `SELECT count(*) FROM commerce_carts WHERE customer_id=$1 AND purpose='SHOPPING' AND status IN ('ACTIVE','CHECKOUT_IN_PROGRESS')`, fixture.customerID).Scan(&live); err != nil || live != liveBefore {
		t.Fatalf("live shopping carts=%d (was %d) err=%v", live, liveBefore, err)
	}
}

func TestOrderChangeCart_IsOwnerOnly(t *testing.T) {
	fixture, order := placedOrderWithCartLines(t)
	if _, err := fixture.service.StartOrderChangeCart(context.Background(), "someone_else_"+fixture.env.suffix, order.ID); !errors.Is(err, orders.ErrOrderNotFound) {
		t.Fatalf("foreign customer err=%v, want ErrOrderNotFound", err)
	}
}

func TestOrderChangeCart_RefusedOnceTheOrderCannotBeCancelled(t *testing.T) {
	fixture, order := placedOrderWithCartLines(t)
	fixture.env.exec(context.Background(), `UPDATE commerce_vendor_orders SET status='PICKED_UP' WHERE parent_order_id=$1`, order.ID)
	if _, err := fixture.service.StartOrderChangeCart(context.Background(), fixture.customerID, order.ID); !errors.Is(err, orders.ErrOrderConflict) {
		t.Fatalf("handed-over order err=%v, want ErrOrderConflict", err)
	}
}

// changeCartSession binds a validated checkout session to a cart, the shape
// Section 17B leaves after validating it.
func changeCartSession(t *testing.T, fixture section17EFixture, cartID string) string {
	t.Helper()
	sessionID := "cs_change_" + fixture.env.suffix
	fixture.env.exec(context.Background(), `INSERT INTO commerce_checkout_sessions(id,customer_id,cart_id,cart_version,domain,status,validation_revision,currency,reservation_ttl_seconds,expires_at,validated_at)
		VALUES($1,$2,$3,1,'SHOP','VALIDATED',1,'NGN',600,now()+interval '10 minutes',now())`, sessionID, fixture.customerID, cartID)
	return sessionID
}

func TestOrderChangeCart_QuotesTheSameGoodsOnly(t *testing.T) {
	fixture, order := placedOrderWithCartLines(t)
	ctx := context.Background()
	created, err := fixture.service.StartOrderChangeCart(ctx, fixture.customerID, order.ID)
	if err != nil {
		t.Fatal(err)
	}
	quotes := newScriptedQuotes(order.CustomerApprovedTotalMinor + 300)
	quotes.quoteID, quotes.fingerprint = seedReplacementQuote(t, fixture, order, order.CustomerApprovedTotalMinor+300, order.SelectedFulfilmentMode)
	fixture.service.SetCommercialChangeAuthority(quotes)
	sessionID := changeCartSession(t, fixture, created.CartID)

	change, err := fixture.service.RequestCommercialChange(ctx, fixture.customerID, order.ID, orders.ChangeRequest{CheckoutSessionID: sessionID, FulfilmentPlanID: "vfp_change_" + fixture.env.suffix})
	if err != nil || change.State != orders.ChangeAwaitingApproval || quotes.created != 1 {
		t.Fatalf("change=%+v err=%v quotes=%d", change, err, quotes.created)
	}

	// Adding goods to a change cart would charge for items the order never gets.
	fixture.env.exec(ctx, `UPDATE commerce_cart_items SET quantity=quantity+1 WHERE cart_id=$1`, created.CartID)
	if _, err = fixture.service.RequestCommercialChange(ctx, fixture.customerID, order.ID, orders.ChangeRequest{CheckoutSessionID: sessionID, FulfilmentPlanID: "vfp_other_" + fixture.env.suffix}); !errors.Is(err, orders.ErrCommercialChangeConflict) {
		t.Fatalf("changed goods err=%v, want ErrCommercialChangeConflict", err)
	}
}

// Settling never cancels the order's own checkout session.
func TestReplacementCheckoutSettler_LeavesTheOrderSessionAlone(t *testing.T) {
	fixture, order := placedOrderWithCartLines(t)
	settler := replacementCheckoutSettler{db: fixture.env.pool, checkout: &checkout.Service{}}
	if err := settler.SettleReplacementCheckout(context.Background(), fixture.customerID, order.CheckoutSessionID); err != nil {
		t.Fatal(err)
	}
	var status string
	if err := fixture.env.pool.QueryRow(context.Background(), `SELECT status FROM commerce_checkout_sessions WHERE id=$1`, order.CheckoutSessionID).Scan(&status); err != nil || status != "VALIDATED" {
		t.Fatalf("order session status=%s err=%v", status, err)
	}
}

// cloneAsOrderChangeCart copies a validated shopping cart into an
// ORDER_CHANGE cart, as StartOrderChangeCart does from an order's lines.
func cloneAsOrderChangeCart(t *testing.T, env *s17bEnv, customer string, source cart.Cart) cart.Cart {
	t.Helper()
	ctx := env.ctx()
	cartID := "cart_change_" + env.suffix
	statements := []string{
		`INSERT INTO commerce_carts(id,customer_id,domain,status,version,expires_at,purpose,source_parent_order_id)
		 SELECT $2,customer_id,domain,'ACTIVE',1,now()+interval '1 day','ORDER_CHANGE','cpo_change_'||$3 FROM commerce_carts WHERE id=$1`,
		`INSERT INTO commerce_cart_items SELECT (jsonb_populate_record(NULL::commerce_cart_items, to_jsonb(i) || jsonb_build_object('id','citem_change_'||i.id,'cart_id',$2::text))).* FROM commerce_cart_items i WHERE i.cart_id=$1`,
		`INSERT INTO commerce_cart_addresses SELECT (jsonb_populate_record(NULL::commerce_cart_addresses, to_jsonb(a) || jsonb_build_object('cart_id',$2::text))).* FROM commerce_cart_addresses a WHERE a.cart_id=$1`,
	}
	for _, statement := range statements {
		args := []any{source.ID, cartID}
		if strings.Contains(statement, "$3") {
			args = append(args, env.suffix)
		}
		if _, err := env.pool.Exec(ctx, statement, args...); err != nil {
			t.Fatal(err)
		}
	}
	return env.reloadCart(customer, cartID)
}

func TestOrderChangeCart_ChecksOutWithoutReservingAgainAndRetiresOnSettle(t *testing.T) {
	env := newSection17BEnv(t, 10*time.Minute)
	item := env.seedShopItem(s17bStockOptions{Business: env.businessA, Staff: env.staffA, Branch: env.branchA1, Name: "Rice", Quantity: 10, PriceMinor: 250000})
	customer := env.customer("change")
	shopping := env.seedShopCart(customer, s17bCartLine{Item: item, Quantity: 3})

	// The placed order's hold.
	orderSession, err := env.checkout.StartCheckout(env.ctx(), customer, shopping.ID, shopping.Version)
	if err != nil || orderSession.Status != checkout.StatusValidated {
		t.Fatalf("order checkout: %v %s", err, describeSession(orderSession))
	}
	if got := env.availableStock(env.businessA, env.branchA1, item.InventoryItemID); got != 7 {
		t.Fatalf("available after order hold=%d want=7", got)
	}

	change := cloneAsOrderChangeCart(t, env, customer, shopping)
	changeSession, err := env.checkout.StartCheckout(env.ctx(), customer, change.ID, change.Version)
	if err != nil || changeSession.Status != checkout.StatusValidated {
		t.Fatalf("change checkout: %v %s", err, describeSession(changeSession))
	}
	for _, group := range changeSession.Groups {
		if group.RequiresStockReservation || group.ReservationStatus != checkout.ReservationNotRequired || group.InventoryReservationRef != "" {
			t.Fatalf("change checkout reserved stock: %+v", group)
		}
	}
	if got := env.availableStock(env.businessA, env.branchA1, item.InventoryItemID); got != 7 {
		t.Fatalf("available after change checkout=%d want=7 (no second hold)", got)
	}

	settler := replacementCheckoutSettler{db: env.pool, checkout: env.checkout}
	if err = settler.SettleReplacementCheckout(env.ctx(), customer, changeSession.ID); err != nil {
		t.Fatal(err)
	}
	if retired := env.reloadCart(customer, change.ID); retired.Status != cart.StatusConverted {
		t.Fatalf("change cart status=%s want CONVERTED", retired.Status)
	}
	held, err := env.checkout.GetSession(env.ctx(), customer, orderSession.ID)
	if err != nil || held.Status != checkout.StatusValidated || held.Groups[0].ReservationStatus != checkout.ReservationReserved {
		t.Fatalf("order hold changed: %v %s", err, describeSession(held))
	}
	if got := env.availableStock(env.businessA, env.branchA1, item.InventoryItemID); got != 7 {
		t.Fatalf("available after settle=%d want=7", got)
	}
}

// The legacy path quotes a change from the customer's shopping cart. Settling
// it after the change applies releases only that checkout's own duplicate hold
// and hands the cart back; another hold on the same stock is untouched.
func TestReplacementCheckoutSettler_UnlocksTheShoppingCart(t *testing.T) {
	env := newSection17BEnv(t, 10*time.Minute)
	item := env.seedShopItem(s17bStockOptions{Business: env.businessA, Staff: env.staffA, Branch: env.branchA1, Name: "Rice", Quantity: 10, PriceMinor: 250000})

	holder := env.customer("holder")
	held := env.seedShopCart(holder, s17bCartLine{Item: item, Quantity: 2})
	holdSession, err := env.checkout.StartCheckout(env.ctx(), holder, held.ID, held.Version)
	if err != nil || holdSession.Status != checkout.StatusValidated {
		t.Fatalf("holder checkout: %v", err)
	}

	customer := env.customer("legacy")
	shopping := env.seedShopCart(customer, s17bCartLine{Item: item, Quantity: 3})
	replacement, err := env.checkout.StartCheckout(env.ctx(), customer, shopping.ID, shopping.Version)
	if err != nil || replacement.Status != checkout.StatusValidated {
		t.Fatalf("replacement checkout: %v", err)
	}
	if got := env.availableStock(env.businessA, env.branchA1, item.InventoryItemID); got != 5 {
		t.Fatalf("available=%d want=5", got)
	}

	settler := replacementCheckoutSettler{db: env.pool, checkout: env.checkout}
	if err = settler.SettleReplacementCheckout(env.ctx(), customer, replacement.ID); err != nil {
		t.Fatal(err)
	}
	// Idempotent: a retried approve settles again without error.
	if err = settler.SettleReplacementCheckout(env.ctx(), customer, replacement.ID); err != nil {
		t.Fatal(err)
	}
	unlocked := env.reloadCart(customer, shopping.ID)
	if unlocked.Status != cart.StatusActive {
		t.Fatalf("cart status=%s want ACTIVE", unlocked.Status)
	}
	if got := env.availableStock(env.businessA, env.branchA1, item.InventoryItemID); got != 8 {
		t.Fatalf("available after settle=%d want=8", got)
	}
	still, err := env.checkout.GetSession(env.ctx(), holder, holdSession.ID)
	if err != nil || still.Status != checkout.StatusValidated || still.Groups[0].ReservationStatus != checkout.ReservationReserved {
		t.Fatalf("another hold changed: %v", err)
	}
	again, err := env.checkout.StartCheckout(env.ctx(), customer, unlocked.ID, unlocked.Version)
	if err != nil || again.Status != checkout.StatusValidated {
		t.Fatalf("cart not usable for a new checkout: %v", err)
	}
}
