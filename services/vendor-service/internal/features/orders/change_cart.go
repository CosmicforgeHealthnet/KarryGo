package orders

// Commercial changes started from a placed order.
//
// A change used to require the customer to rebuild the order in their own
// shopping cart and check it out again, which reserved the stock a second time
// and locked that cart. Instead, the order is rebuilt into its own
// ORDER_CHANGE cart from the cart lines frozen when the order was cut
// (including Food options). The customer may change the address or
// receiver and then use the ordinary checkout, plan and change routes on it;
// checkout validates that cart without reserving stock, because the order
// already holds it.

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/httpx"
)

const (
	cartPurposeOrderChange = "ORDER_CHANGE"
	orderChangeCartTTL     = 24 * time.Hour
)

// OrderChangeCart is the response of the order-change cart route.
type OrderChangeCart struct {
	CartID        string `json:"cart_id"`
	CartVersion   int64  `json:"cart_version"`
	Domain        string `json:"domain"`
	ParentOrderID string `json:"parent_order_id"`
	Created       bool   `json:"created"`
}

// snapshotOrderLineCartItem freezes the cart line (and its options) an order
// line was cut from. A line whose cart item is already gone is left without a
// snapshot: an order can still be placed, it just cannot be rebuilt later.
func snapshotOrderLineCartItem(ctx context.Context, tx pgx.Tx, parentID, lineID, cartItemID string, now time.Time) error {
	_, err := tx.Exec(ctx, `
		INSERT INTO commerce_order_cart_item_snapshots(order_line_id,parent_order_id,cart_item_id,item,options,created_at)
		SELECT $1,$2,i.id,to_jsonb(i),
		       COALESCE((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.id) FROM commerce_cart_item_options o WHERE o.cart_item_id=i.id),'[]'::jsonb),$4
		  FROM commerce_cart_items i
		 WHERE i.id=$3
		ON CONFLICT (order_line_id) DO NOTHING`, lineID, parentID, cartItemID, now)
	return err
}

// orderChangeEligible reports whether an order may still be re-quoted: it has
// at least one live allocation and every live allocation is still inside the
// customer's withdrawal window.
func orderChangeEligible(parent ParentOrder) bool {
	live := 0
	for _, vendor := range parent.VendorOrders {
		if vendor.Status.Terminal() {
			continue
		}
		if !CancellableByCustomer(vendor.Status) {
			return false
		}
		live++
	}
	return live > 0
}

// StartOrderChangeCart returns the order's live change cart, creating it from
// the order's frozen lines when there is none.
func (s *Service) StartOrderChangeCart(ctx context.Context, customerID, orderID string) (OrderChangeCart, error) {
	if !s.enabled {
		return OrderChangeCart{}, ErrDisabled
	}
	return s.store.StartOrderChangeCart(ctx, customerID, orderID, s.now().UTC())
}

func (s *Store) StartOrderChangeCart(ctx context.Context, customerID, orderID string, now time.Time) (OrderChangeCart, error) {
	if s == nil || s.db == nil {
		return OrderChangeCart{}, ErrDependencyMissing
	}
	tx, err := s.db.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.ReadCommitted})
	if err != nil {
		return OrderChangeCart{}, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	// One change cart per order: serialize concurrent starts on the order row.
	var locked string
	if err = tx.QueryRow(ctx, `SELECT id FROM commerce_parent_orders WHERE id=$1 AND customer_id=$2 FOR UPDATE`, orderID, customerID).Scan(&locked); errors.Is(err, pgx.ErrNoRows) {
		return OrderChangeCart{}, ErrOrderNotFound
	} else if err != nil {
		return OrderChangeCart{}, err
	}
	parent, err := loadParent(ctx, tx, customerID, orderID)
	if err != nil {
		return OrderChangeCart{}, err
	}
	if !orderChangeEligible(parent) {
		return OrderChangeCart{}, ErrOrderConflict
	}

	result := OrderChangeCart{ParentOrderID: parent.ID, Domain: parent.Domain}
	err = tx.QueryRow(ctx, `SELECT id,version FROM commerce_carts
		WHERE customer_id=$1 AND source_parent_order_id=$2 AND purpose='ORDER_CHANGE'
		  AND status IN ('ACTIVE','CHECKOUT_IN_PROGRESS')`, customerID, parent.ID).Scan(&result.CartID, &result.CartVersion)
	if err == nil {
		return result, tx.Commit(ctx)
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return OrderChangeCart{}, err
	}

	type frozenLine struct {
		item     json.RawMessage
		options  json.RawMessage
		quantity int64
	}
	var lines []frozenLine
	for _, vendor := range parent.VendorOrders {
		if vendor.Status.Terminal() {
			continue
		}
		for _, line := range vendor.Lines {
			frozen := frozenLine{quantity: line.Quantity}
			// Orders cut before snapshots existed fall back to the original
			// cart line while it still exists.
			err = tx.QueryRow(ctx, `
				SELECT item,options FROM commerce_order_cart_item_snapshots WHERE order_line_id=$1
				UNION ALL
				SELECT to_jsonb(i),COALESCE((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.id) FROM commerce_cart_item_options o WHERE o.cart_item_id=i.id),'[]'::jsonb)
				  FROM commerce_cart_items i
				 WHERE i.id=$2 AND i.cart_id=$3
				   AND NOT EXISTS (SELECT 1 FROM commerce_order_cart_item_snapshots WHERE order_line_id=$1)
				LIMIT 1`, line.ID, line.CartItemID, parent.CartID).Scan(&frozen.item, &frozen.options)
			if errors.Is(err, pgx.ErrNoRows) {
				return OrderChangeCart{}, ErrOrderConflict
			}
			if err != nil {
				return OrderChangeCart{}, err
			}
			lines = append(lines, frozen)
		}
	}
	if len(lines) == 0 {
		return OrderChangeCart{}, ErrOrderConflict
	}

	result.CartID, result.CartVersion, result.Created = "cart_"+uuid.NewString(), 1, true
	if _, err = tx.Exec(ctx, `
		INSERT INTO commerce_carts(id,customer_id,domain,status,food_business_id,food_branch_id,version,expires_at,created_at,updated_at,purpose,source_parent_order_id)
		SELECT $1,customer_id,domain,'ACTIVE',food_business_id,food_branch_id,1,$4,$3,$3,'ORDER_CHANGE',$5
		  FROM commerce_carts WHERE id=$2`, result.CartID, parent.CartID, now, now.Add(orderChangeCartTTL), parent.ID); err != nil {
		return OrderChangeCart{}, err
	}
	for _, line := range lines {
		itemID := "citem_" + uuid.NewString()
		if _, err = tx.Exec(ctx, `
			INSERT INTO commerce_cart_items
			SELECT (jsonb_populate_record(NULL::commerce_cart_items,
			        $1::jsonb || jsonb_build_object('id',$2::text,'cart_id',$3::text,'quantity',$4::bigint,
			                                        'version',1,'created_at',$5::timestamptz,'updated_at',$5::timestamptz))).*`,
			line.item, itemID, result.CartID, line.quantity, now); err != nil {
			return OrderChangeCart{}, err
		}
		if _, err = tx.Exec(ctx, `
			INSERT INTO commerce_cart_item_options
			SELECT (jsonb_populate_record(NULL::commerce_cart_item_options,
			        o || jsonb_build_object('id','copt_'||gen_random_uuid()::text,'cart_id',$2::text,'cart_item_id',$3::text,'created_at',$4::timestamptz))).*
			  FROM jsonb_array_elements($1::jsonb) o`, line.options, result.CartID, itemID, now); err != nil {
			return OrderChangeCart{}, err
		}
	}
	address := parent.Address
	if _, err = tx.Exec(ctx, `
		INSERT INTO commerce_cart_addresses(cart_id,source_address_ref,title_snapshot,address_snapshot,latitude_snapshot,longitude_snapshot,description_snapshot,snapshotted_at,updated_at)
		VALUES($1,$2,$3,$4,$5,$6,$7,$8,$8)`, result.CartID, address.SourceAddressRef, address.Title, address.Address,
		address.Latitude, address.Longitude, address.Description, now); err != nil {
		return OrderChangeCart{}, err
	}
	if parent.HasReceiver {
		var receiverCustomer any
		if parent.Receiver.ReceiverCustomerID != "" {
			receiverCustomer = parent.Receiver.ReceiverCustomerID
		}
		if _, err = tx.Exec(ctx, `INSERT INTO commerce_cart_receivers(cart_id,receiver_name,receiver_phone,receiver_customer_id,created_at,updated_at) VALUES($1,$2,$3,$4,$5,$5)`,
			result.CartID, parent.Receiver.ReceiverName, parent.Receiver.ReceiverPhone, receiverCustomer, now); err != nil {
			return OrderChangeCart{}, err
		}
	}
	return result, tx.Commit(ctx)
}

// verifyOrderChangeCart refuses a change quote built from an order-change
// cart that belongs to another order, or whose lines no longer match the
// order: a change re-quotes delivery for the same goods, it never adds,
// removes or swaps items.
func (s *Store) verifyOrderChangeCart(ctx context.Context, customerID, parentOrderID, sessionID string) error {
	var purpose, source string
	err := s.db.QueryRow(ctx, `SELECT c.purpose,COALESCE(c.source_parent_order_id,'')
		  FROM commerce_checkout_sessions s JOIN commerce_carts c ON c.id=s.cart_id
		 WHERE s.id=$1 AND s.customer_id=$2`, sessionID, customerID).Scan(&purpose, &source)
	if errors.Is(err, pgx.ErrNoRows) {
		// Not an order-change cart; the quote authority owns the refusal.
		return nil
	}
	if err != nil {
		return err
	}
	if purpose != cartPurposeOrderChange {
		return nil
	}
	if source != parentOrderID {
		return ErrCommercialChangeConflict
	}
	var differs bool
	if err = s.db.QueryRow(ctx, `
		WITH ordered AS (
			SELECT l.item_ref,COALESCE(l.variant_ref,'') AS variant_ref,COALESCE(l.listing_ref,'') AS listing_ref,
			       COALESCE(l.sell_unit_ref,'') AS sell_unit_ref,l.quantity,
			       COALESCE((SELECT string_agg((o->>'group_ref')||'/'||(o->>'option_ref')||'x'||(o->>'quantity'),',' ORDER BY o->>'group_ref',o->>'option_ref')
			                   FROM commerce_order_cart_item_snapshots sn, jsonb_array_elements(sn.options) o WHERE sn.order_line_id=l.id),'') AS options
			  FROM commerce_vendor_order_lines l JOIN commerce_vendor_orders v ON v.id=l.vendor_order_id
			 WHERE l.parent_order_id=$1 AND v.status NOT IN ('COMPLETED','CANCELLED','REJECTED','REFUNDED','PARTIALLY_REFUNDED')),
		requested AS (
			SELECT i.item_ref,COALESCE(i.variant_ref,'') AS variant_ref,COALESCE(i.listing_ref,'') AS listing_ref,
			       COALESCE(i.sell_unit_ref,'') AS sell_unit_ref,i.quantity,
			       COALESCE((SELECT string_agg(o.group_ref||'/'||o.option_ref||'x'||o.quantity,',' ORDER BY o.group_ref,o.option_ref)
			                   FROM commerce_cart_item_options o WHERE o.cart_item_id=i.id),'') AS options
			  FROM commerce_checkout_sessions s JOIN commerce_cart_items i ON i.cart_id=s.cart_id
			 WHERE s.id=$2)
		SELECT EXISTS((SELECT * FROM ordered EXCEPT ALL SELECT * FROM requested)
		              UNION ALL (SELECT * FROM requested EXCEPT ALL SELECT * FROM ordered))`, parentOrderID, sessionID).Scan(&differs); err != nil {
		return err
	}
	if differs {
		return ErrCommercialChangeConflict
	}
	return nil
}

func (h *Handler) startOrderChangeCart(c *gin.Context) {
	customerID, ok := customerSubject(c)
	if !ok {
		return
	}
	if err := strictJSON(c, &struct{}{}); err != nil {
		httpx.RespondError(c, err)
		return
	}
	cart, err := h.service.StartOrderChangeCart(c.Request.Context(), customerID, c.Param("orderId"))
	if err != nil {
		httpx.RespondError(c, orderHTTPError(err))
		return
	}
	status := http.StatusOK
	if cart.Created {
		status = http.StatusCreated
	}
	c.JSON(status, gin.H{"success": true, "data": cart})
}

// ReplacementCheckoutSettler closes the checkout a commercial change was
// quoted from once that change is applied, so the customer's cart is not left
// locked in checkout. It never touches the order's own checkout session.
type ReplacementCheckoutSettler interface {
	SettleReplacementCheckout(ctx context.Context, customerID, sessionID string) error
}

func (s *Service) SetReplacementCheckoutSettler(settler ReplacementCheckoutSettler) {
	s.changeCheckout = settler
}

// settleReplacementCheckout is best effort: the change is already applied
// and paid for, and a session it fails to close is still released by the
// checkout TTL sweep. It is retried on every later approve of the same change.
func (s *Service) settleReplacementCheckout(ctx context.Context, change CommercialChange) {
	if s.changeCheckout == nil || change.State != ChangeApplied || change.RequestedSessionID == "" {
		return
	}
	_ = s.changeCheckout.SettleReplacementCheckout(ctx, change.CustomerID, change.RequestedSessionID)
}
