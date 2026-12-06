package production

import (
	"bytes"
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/vendor-service/internal/platform/authctx"
	"cosmicforge/logistics/services/vendor-service/internal/platform/idempotency"
	"cosmicforge/logistics/shared/go/apperrors"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

func seedProductionCommerceOrder(t *testing.T, pool *pgxpool.Pool) (vendorOrderID, parentOrderID string) {
	t.Helper()
	ctx := context.Background()
	suffix := uuid.NewString()
	customerID := "cust_" + suffix
	cartID := "cart_" + suffix
	checkoutID := "checkout_" + suffix
	planID := "plan_" + suffix
	quoteID := "quote_" + suffix
	parentOrderID = "po_" + suffix
	vendorOrderID = "vo_" + suffix
	fingerprint := strings.Repeat(strings.ReplaceAll(uuid.NewString(), "-", ""), 2)
	now := time.Now().UTC()
	expires := now.Add(time.Hour)

	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) //nolint:errcheck

	statements := []struct {
		query string
		args  []any
	}{
		{`INSERT INTO commerce_carts(id,customer_id,domain,status,version,expires_at,created_at,updated_at)
		  VALUES($1,$2,'FOOD','CONVERTED',1,$3,$4,$4)`, []any{cartID, customerID, expires, now}},
		{`INSERT INTO commerce_checkout_sessions(
			id,customer_id,cart_id,cart_version,domain,status,validation_revision,address_ref,
			address_snapshotted_at,currency,quoted_items_total_minor,max_authorized_items_total_minor,
			reservation_ttl_seconds,expires_at,validated_at,created_at,updated_at)
		  VALUES($1,$2,$3,1,'FOOD','VALIDATED',1,'readiness-fixture',$4,'NGN',0,0,900,$5,$4,$4,$4)`,
			[]any{checkoutID, customerID, cartID, now, expires}},
		{`INSERT INTO commerce_fulfilment_plans(
			id,checkout_session_id,customer_id,checkout_validation_revision,status,mode,plan_revision,
			currency,delivery_gross_minor,delivery_customer_minor,delivery_vendor_funded_minor,
			delivery_platform_funded_minor,expires_at,version,planned_at,created_at,updated_at)
		  VALUES($1,$2,$3,1,'PLANNED','SINGLE',1,'NGN',0,0,0,0,$4,1,$5,$5,$5)`,
			[]any{planID, checkoutID, customerID, expires, now}},
		{`INSERT INTO commerce_quotes(
			id,customer_id,checkout_session_id,checkout_validation_revision,cart_id,cart_version,
			fulfilment_plan_id,fulfilment_plan_revision,fulfilment_plan_version,quote_version,
			material_fingerprint,quote_fingerprint,currency,selected_fulfilment_mode,address_snapshot,
			expires_at,product_subtotal_minor,max_product_subtotal_minor,delivery_subtotal_minor,
			fee_subtotal_minor,tax_subtotal_minor,discount_total_minor,subsidy_total_minor,
			final_payable_minor,quoted_total_minor,max_authorized_total_minor,funding_breakdown,
			price_disclosure_snapshot,created_at)
		  VALUES($1,$2,$3,1,$4,1,$5,1,1,1,$6,$6,'NGN','SINGLE','{}'::jsonb,$7,
			0,0,0,0,0,0,0,0,0,0,'{}'::jsonb,'{}'::jsonb,$8)`,
			[]any{quoteID, customerID, checkoutID, cartID, planID, fingerprint, expires, now}},
		{`INSERT INTO commerce_parent_orders(
			id,customer_id,quote_id,quote_version,quote_fingerprint,checkout_session_id,
			checkout_validation_revision,cart_id,cart_version,fulfilment_plan_id,fulfilment_plan_revision,
			fulfilment_plan_version,domain,currency,selected_fulfilment_mode,address_snapshot,
			customer_approved_total_minor,max_authorized_total_minor,product_subtotal_minor,
			delivery_subtotal_minor,fee_subtotal_minor,tax_subtotal_minor,discount_total_minor,
			subsidy_total_minor,funding_breakdown,price_disclosure_snapshot,state,vendor_order_count,
			created_at,updated_at)
		  VALUES($1,$2,$3,1,$4,$5,1,$6,1,$7,1,1,'FOOD','NGN','SINGLE','{}'::jsonb,
			0,0,0,0,0,0,0,0,'{}'::jsonb,'{}'::jsonb,'CREATED',1,$8,$8)`,
			[]any{parentOrderID, customerID, quoteID, fingerprint, checkoutID, cartID, planID, now}},
		{`INSERT INTO commerce_vendor_orders(
			id,parent_order_id,customer_id,business_id,branch_id,domain,currency,quote_group_ref,
			product_subtotal_minor,max_product_subtotal_minor,delivery_responsibility,
			delivery_fee_beneficiary,customer_payable_minor,vendor_payable_minor,fulfilment_mode,
			effective_delivery_responsibility,effective_delivery_fee_beneficiary,
			effective_logistics_mission_ref,reservation_required,inventory_state)
		  VALUES($1,$2,$3,'vendor_prod_a','brn_prod_a1','FOOD','NGN',$4,0,0,'PLATFORM_LOGISTICS','PLATFORM_PROVIDER',
			0,0,'SINGLE','PLATFORM_LOGISTICS','PLATFORM_PROVIDER','',false,'NOT_REQUIRED')`,
			[]any{vendorOrderID, parentOrderID, customerID, "qg_" + suffix}},
	}
	for _, statement := range statements {
		if _, err = tx.Exec(ctx, statement.query, statement.args...); err != nil {
			t.Fatalf("seed order graph: %v", err)
		}
	}
	if err = tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	return vendorOrderID, parentOrderID
}

func seedOrderJob(t *testing.T, e *testEnv, business, branch, order, state string) string {
	t.Helper()
	id := newID("job_")
	_, err := e.pool.Exec(context.Background(), `INSERT INTO production_jobs(id,business_id,branch_id,capability,source_type,source_ref,title,status,planned_quantity,produced_quantity) VALUES($1,$2,$3,'CLOUD_KITCHEN','EXTERNAL_ORDER',$4,'Regression kitchen job',$5,2,1)`, id, business, branch, order, state)
	if err != nil {
		t.Fatal(err)
	}
	return id
}

func terminalProductionOrder(t *testing.T, e *testEnv, order, state string) {
	t.Helper()
	_, err := e.pool.Exec(context.Background(), `UPDATE commerce_vendor_orders SET status=$2,cancelled_by=CASE WHEN $2='CANCELLED' THEN 'CUSTOMER' ELSE '' END,rejection_reason=CASE WHEN $2='REJECTED' THEN 'ITEM_UNAVAILABLE' ELSE '' END,terminal_at=now() WHERE id=$1`, order, state)
	if err != nil {
		t.Fatal(err)
	}
}

func TestCancelledCommerceOrderStopsKitchenWorkAndRecoversIdempotently(t *testing.T) {
	e := newTestEnv(t, allFlagsOn(), nil)
	ctx := context.Background()
	cancelled, _ := seedProductionCommerceOrder(t, e.pool)
	job := seedOrderJob(t, e, businessA, branchA1, cancelled, "QUEUED")
	sibling, _ := seedProductionCommerceOrder(t, e.pool)
	siblingJob := seedOrderJob(t, e, businessA, branchA1, sibling, "QUEUED")
	foreignJob := seedOrderJob(t, e, businessB, branchB1, cancelled, "QUEUED")
	completed, _ := seedProductionCommerceOrder(t, e.pool)
	completedJob := seedOrderJob(t, e, businessA, branchA1, completed, "COMPLETED")
	terminalProductionOrder(t, e, completed, "CANCELLED")
	if err := e.service.CancelVendorOrderSystem(ctx, cancelled); err != nil {
		t.Fatal(err)
	}
	var status string
	if err := e.pool.QueryRow(ctx, `SELECT status FROM production_jobs WHERE id=$1`, job).Scan(&status); err != nil || status != "QUEUED" {
		t.Fatalf("active order changed: %s %v", status, err)
	}
	terminalProductionOrder(t, e, cancelled, "CANCELLED")
	n, err := e.service.RecoverCancelledVendorOrders(ctx, 100)
	if err != nil || n != 1 {
		t.Fatalf("recover = %d, %v", n, err)
	}
	for id, want := range map[string]string{job: "CANCELLED", siblingJob: "QUEUED", foreignJob: "QUEUED", completedJob: "COMPLETED"} {
		if err = e.pool.QueryRow(ctx, `SELECT status FROM production_jobs WHERE id=$1`, id).Scan(&status); err != nil || status != want {
			t.Fatalf("job %s = %s, want %s; %v", id, status, want, err)
		}
	}
	var quantity int
	var version int64
	if err = e.pool.QueryRow(ctx, `SELECT produced_quantity,version FROM production_jobs WHERE id=$1`, job).Scan(&quantity, &version); err != nil || quantity != 1 || version != 2 {
		t.Fatalf("quantities/version changed incorrectly: %d %d %v", quantity, version, err)
	}
	if err = e.service.CancelVendorOrderSystem(ctx, cancelled); err != nil {
		t.Fatal(err)
	}
	n, err = e.service.RecoverCancelledVendorOrders(ctx, 100)
	if err != nil || n != 0 {
		t.Fatalf("repeat = %d %v", n, err)
	}
	for _, query := range []string{
		`SELECT count(*) FROM production_job_events WHERE job_id=$1 AND event_type='CANCELLED'`,
		`SELECT count(*) FROM vendor_audit_log WHERE aggregate_id=$1 AND action='production.job.cancelled'`,
		`SELECT count(*) FROM vendor_outbox WHERE aggregate_id=$1 AND event_type='production.job.cancelled'`,
	} {
		var count int
		if err = e.pool.QueryRow(ctx, query, job).Scan(&count); err != nil || count != 1 {
			t.Fatalf("audit/event count %d: %v", count, err)
		}
	}
}

func TestCancelledOrderCannotStartProductionStepBeforeRecovery(t *testing.T) {
	e := newTestEnv(t, allFlagsOn(), nil)
	ctx := context.Background()
	order, _ := seedProductionCommerceOrder(t, e.pool)
	job := seedOrderJob(t, e, businessA, branchA1, order, "QUEUED")
	step := newID("step_")
	if _, err := e.pool.Exec(ctx, `INSERT INTO production_job_steps(id,business_id,job_id,sequence_no,phase,name,status) VALUES($1,$2,$3,1,1,'Cook','READY')`, step, businessA, job); err != nil {
		t.Fatal(err)
	}
	terminalProductionOrder(t, e, order, "REJECTED")
	gin.SetMode(gin.TestMode)
	router := gin.New()
	group := router.Group("/api/v1/vendor")
	group.Use(func(c *gin.Context) {
		authctx.Set(c, authctx.StaffContext{StaffID: staffA, VendorID: businessA, SessionID: "production-cancel-regression"})
		c.Next()
	})
	RegisterRoutes(group, NewHandler(e.service).UseIdempotency(idempotency.NewStore(e.pool, time.Hour)), allFlagsOn())
	request := httptest.NewRequest(http.MethodPost, "/api/v1/vendor/production/jobs/"+job+"/start", bytes.NewBufferString("{}"))
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("Idempotency-Key", "cancelled-job-start")
	request.Header.Set("If-Match", "1")
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	if response.Code != http.StatusConflict {
		t.Fatalf("cancelled source started job: HTTP %d %s", response.Code, response.Body.String())
	}
	err := e.service.ChangeStep(ctx, actorFor(businessA, staffA), job, step, StepChange{ExpectedVersion: 1, Status: "IN_PROGRESS"})
	if err == nil || apperrors.From(err).Status != 409 {
		t.Fatalf("cancelled source started step: %v", err)
	}
	tx, err := e.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	_, _, _, err = e.service.AdministrativeInterruptionTx(ctx, tx, actorFor(businessA, staffA), globalScope(), job, false, "test interruption", 1)
	_ = tx.Rollback(ctx)
	if err == nil || apperrors.From(err).Status != 409 {
		t.Fatalf("cancelled source accepted interruption: %v", err)
	}
	var status string
	if err = e.pool.QueryRow(ctx, `SELECT status FROM production_job_steps WHERE id=$1`, step).Scan(&status); err != nil || status != "READY" {
		t.Fatalf("step changed: %s %v", status, err)
	}
	if err = e.service.CancelVendorOrderSystem(ctx, order); err != nil {
		t.Fatal(err)
	}
	if err = e.pool.QueryRow(ctx, `SELECT status FROM production_jobs WHERE id=$1`, job).Scan(&status); err != nil || status != "CANCELLED" {
		t.Fatalf("rejected order not cancelled: %s %v", status, err)
	}
}

func TestManualExternalReferenceRemainsRunnable(t *testing.T) {
	e := newTestEnv(t, allFlagsOn(), nil)
	ctx := context.Background()
	job := seedOrderJob(t, e, businessA, branchA1, "external-system-reference", "QUEUED")
	tx, err := e.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	if err = e.service.requireJobRunnableTx(ctx, tx, businessA, job); err != nil {
		t.Fatalf("manual external reference blocked: %v", err)
	}
}
