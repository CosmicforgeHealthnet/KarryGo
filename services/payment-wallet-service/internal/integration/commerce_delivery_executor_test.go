package integration_test

// The executor is what opens the direct payout path for a platform Commerce
// delivery. These tests certify the contract the execution services rely on:
// recording it is idempotent, a decided executor is never rewritten, it cannot
// be set once the money has moved or been refunded, and once INDEPENDENT the
// rider's ledger ("dispatch:<riderID>") receives exactly the frozen fee.

import (
	"context"
	"testing"

	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
	walletrepositories "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/repositories"
)

func TestDeliveryExecutorIsIdempotentAndNeverRewritten(t *testing.T) {
	pool, repo := commerceRepo(t)
	ctx := context.Background()
	vendorOrderID, _ := platformDeliveryAllocation(t, pool, 5000)
	managed := walletrepositories.SetCommerceDeliveryExecutorInput{
		VendorOrderID: vendorOrderID, ExecutorMode: walletmodels.ExecutorManaged,
		OrganizationID: "org_a", MembershipID: "mem_a",
	}
	if err := repo.SetCommerceDeliveryExecutor(ctx, managed); err != nil {
		t.Fatal(err)
	}
	if err := repo.SetCommerceDeliveryExecutor(ctx, managed); err != nil {
		t.Fatalf("an identical replay was refused: %v", err)
	}
	other := managed
	other.OrganizationID = "org_b"
	if err := repo.SetCommerceDeliveryExecutor(ctx, other); err == nil {
		t.Fatal("a managed executor was moved to another organization")
	}
	if err := repo.SetCommerceDeliveryExecutor(ctx, walletrepositories.SetCommerceDeliveryExecutorInput{
		VendorOrderID: vendorOrderID, ExecutorMode: walletmodels.ExecutorIndependent,
	}); err == nil {
		t.Fatal("a managed executor was rewritten to independent")
	}
}

func TestIndependentExecutorReleasesTheFrozenFeeToTheRiderOnce(t *testing.T) {
	pool, repo := commerceRepo(t)
	ctx := context.Background()
	vendorOrderID, parentReference := platformDeliveryAllocation(t, pool, 124250)
	rider := uniqueID("rider")
	release := walletrepositories.ReleaseCommerceDeliveryInput{
		VendorOrderID: vendorOrderID, ProviderType: "dispatch", ProviderID: rider,
		CompletionReference: "booking_1", IdempotencyKey: "dispatch-commerce-delivery-release-booking_1-" + vendorOrderID,
		TrustedServiceCompletion: true,
	}
	// Closed while UNKNOWN.
	if _, err := repo.ReleaseCommerceDelivery(ctx, release); err == nil {
		t.Fatal("the direct payout path was open while the executor was unknown")
	}
	independent := walletrepositories.SetCommerceDeliveryExecutorInput{VendorOrderID: vendorOrderID, ExecutorMode: walletmodels.ExecutorIndependent}
	if err := repo.SetCommerceDeliveryExecutor(ctx, independent); err != nil {
		t.Fatal(err)
	}
	first, err := repo.ReleaseCommerceDelivery(ctx, release)
	if err != nil {
		t.Fatal(err)
	}
	replay, err := repo.ReleaseCommerceDelivery(ctx, release)
	if err != nil || replay.ID != first.ID {
		t.Fatalf("a replayed release was not the same operation: %v", err)
	}
	if got := accountBalance(t, pool, walletmodels.OwnerTypeProvider, "dispatch:"+rider, walletmodels.AccountProviderPayable); got != 124250 {
		t.Fatalf("rider credited %d, want 124250", got)
	}
	if got := accountBalance(t, pool, walletmodels.OwnerTypeJob, "commerce:"+parentReference, walletmodels.AccountCommerceEscrow); got != 0 {
		t.Fatalf("escrow left %d after release", got)
	}
	// A lost response retried after the release still succeeds...
	if err := repo.SetCommerceDeliveryExecutor(ctx, independent); err != nil {
		t.Fatalf("replay after release was refused: %v", err)
	}
	// ...but a different fact is refused once the money has moved.
	if err := repo.SetCommerceDeliveryExecutor(ctx, walletrepositories.SetCommerceDeliveryExecutorInput{
		VendorOrderID: vendorOrderID, ExecutorMode: walletmodels.ExecutorManaged, OrganizationID: "org", MembershipID: "mem",
	}); err == nil {
		t.Fatal("executor rewritten after release")
	}
}

func TestDeliveryExecutorRefusedForRefundedOrVendorOwnedAllocations(t *testing.T) {
	pool, repo := commerceRepo(t)
	ctx := context.Background()
	refunded, _ := platformDeliveryAllocation(t, pool, 5000)
	if _, err := pool.Exec(ctx, `UPDATE commerce_payment_allocations SET status='REFUNDED' WHERE vendor_order_id=$1`, refunded); err != nil {
		t.Fatal(err)
	}
	if err := repo.SetCommerceDeliveryExecutor(ctx, walletrepositories.SetCommerceDeliveryExecutorInput{
		VendorOrderID: refunded, ExecutorMode: walletmodels.ExecutorIndependent,
	}); err == nil {
		t.Fatal("executor set on a refunded allocation")
	}
	// A vendor-owned allocation, seeded alongside a platform one's intent.
	_, parentReference := platformDeliveryAllocation(t, pool, 5000)
	vendorOwned := uniqueID("vo_vendor_owned")
	if _, err := pool.Exec(ctx, `INSERT INTO commerce_payment_allocations
			(id,payment_intent_id,allocation_reference,scope,vendor_order_id,vendor_id,branch_id,delivery_responsibility,
			 effective_delivery_responsibility,effective_vendor_delivery_payable_minor,effective_provider_delivery_payable_minor,
			 currency,customer_payable_minor,max_authorized_minor,delivery_customer_minor,vendor_delivery_payable_minor,
			 provider_delivery_payable_minor,snapshot,snapshot_fingerprint,status)
		SELECT $1,payment_intent_id,$2,'VENDOR',$3,'vendor_x','branch_x','VENDOR','VENDOR',800,0,'NGN',800,800,800,800,0,'{}',$4,'HELD'
		FROM commerce_payment_intents WHERE parent_commerce_reference=$5`,
		uniqueID("allocation"), uniqueID("alloc_ref"), vendorOwned, uniqueID("snapshot"), parentReference); err != nil {
		t.Fatalf("seed vendor-owned allocation: %v", err)
	}
	if err := repo.SetCommerceDeliveryExecutor(ctx, walletrepositories.SetCommerceDeliveryExecutorInput{
		VendorOrderID: vendorOwned, ExecutorMode: walletmodels.ExecutorIndependent,
	}); err == nil {
		t.Fatal("a platform executor was recorded on a vendor-owned delivery")
	}
}
