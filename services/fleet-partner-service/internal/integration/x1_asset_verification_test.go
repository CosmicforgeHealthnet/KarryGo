package integration_test

import (
	"context"
	"sync"
	"testing"
	"time"

	assetsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
)

// TestX1_AssetDraftVerificationLifecycle (Section 58.7): an asset created
// as a draft is not usable; it is submitted for verification once identity,
// ownership and a document are recorded, cannot be verified by its
// submitter, is sent back to DRAFT with a reason, and finally verified into
// AVAILABLE. Each step writes history and a catalogued outbox event. A plain
// POST /assets still creates an AVAILABLE asset.
func TestX1_AssetDraftVerificationLifecycle(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	router := section18Router(t, f.pool, f.svc)
	submitter := seedApprovalMember(t, f.pool, f.org, "rol_system_owner", "x1-asset-submitter")
	verifier := seedApprovalMember(t, f.pool, f.org, "rol_system_owner", "x1-asset-verifier")

	// Released behaviour unchanged: no draft flag -> AVAILABLE.
	code, plain := section18Call(t, router, "POST", "/assets", f.org, submitter, map[string]any{"branchId": f.branch, "assetCode": "X1-PLAIN", "assetType": "TRUCK", "ownershipType": "OWNED", "operationalStatus": "DRAFT"}, 0)
	if code != 201 || plain["operationalStatus"] != assetsmodels.OpAvailable {
		t.Fatalf("plain create = %d %v", code, plain)
	}

	code, draft := section18Call(t, router, "POST", "/assets", f.org, submitter, map[string]any{"branchId": f.branch, "assetCode": "X1-DRAFT", "assetType": "TRUCK", "draft": true}, 0)
	if code != 201 || draft["operationalStatus"] != assetsmodels.OpDraft || draft["state"] != "draft" {
		t.Fatalf("draft create = %d %v", code, draft)
	}
	id := draft["id"].(string)
	version := func() int64 {
		a, err := f.svc.GetAsset(ctx, f.t, id)
		if err != nil {
			t.Fatal(err)
		}
		return a.Version
	}

	// A draft is not usable: no reservation, not eligible.
	if _, err := f.svc.Reserve(ctx, f.t, id, assetsmodels.ReserveInput{From: time.Now().UTC(), To: time.Now().UTC().Add(time.Hour), Purpose: "x"}); err == nil {
		t.Fatal("a draft asset must not be reservable")
	}
	if el, _ := f.svc.Evaluate(ctx, f.org, id, "", "", 0, "", time.Now()); el.Eligible {
		t.Fatal("a draft asset must not be eligible")
	}

	// Submission needs identity, ownership and a document.
	if code, _ := section18Call(t, router, "POST", "/assets/"+id+"/submit-verification", f.org, submitter, map[string]any{}, version()); code != 422 && code != 400 {
		t.Fatalf("submit without identity = %d", code)
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_assets SET registration_reference='LAG-X1-001', ownership_type='OWNED' WHERE id=$1`, id); err != nil {
		t.Fatal(err)
	}
	if code, _ := section18Call(t, router, "POST", "/assets/"+id+"/submit-verification", f.org, submitter, map[string]any{}, version()); code != 422 && code != 400 {
		t.Fatalf("submit without a document = %d", code)
	}
	if _, err := f.svc.AddDocument(ctx, f.t, id, assetsmodels.Document{MediaFileID: "org-evidence", DocumentType: "REGISTRATION"}); err != nil {
		t.Fatal(err)
	}
	code, pending := section18Call(t, router, "POST", "/assets/"+id+"/submit-verification", f.org, submitter, map[string]any{}, version())
	if code != 200 || pending["operationalStatus"] != assetsmodels.OpPendingVerification || pending["state"] != "pending_verification" {
		t.Fatalf("submit = %d %v", code, pending)
	}

	// Four eyes: the submitter cannot verify or reject.
	if code, _ := section18Call(t, router, "POST", "/assets/"+id+"/verify", f.org, submitter, map[string]any{}, version()); code != 403 {
		t.Fatalf("self verification = %d, want 403", code)
	}
	if code, _ := section18Call(t, router, "POST", "/assets/"+id+"/reject-verification", f.org, verifier, map[string]any{}, version()); code != 422 && code != 400 {
		t.Fatalf("reject without reason = %d", code)
	}
	code, back := section18Call(t, router, "POST", "/assets/"+id+"/reject-verification", f.org, verifier, map[string]any{"reason": "registration photo unreadable"}, version())
	if code != 200 || back["operationalStatus"] != assetsmodels.OpDraft || back["verificationRejectionReason"] != "registration photo unreadable" {
		t.Fatalf("reject = %d %v", code, back)
	}
	if code, _ := section18Call(t, router, "POST", "/assets/"+id+"/verify", f.org, verifier, map[string]any{}, version()); code != 409 {
		t.Fatalf("verify a draft = %d, want 409", code)
	}
	if code, _ := section18Call(t, router, "POST", "/assets/"+id+"/submit-verification", f.org, submitter, map[string]any{}, version()); code != 200 {
		t.Fatalf("resubmit = %d", code)
	}
	// Stale version is refused.
	if code, _ := section18Call(t, router, "POST", "/assets/"+id+"/verify", f.org, verifier, map[string]any{}, version()-1); code != 409 {
		t.Fatalf("stale verify = %d, want 409", code)
	}
	code, done := section18Call(t, router, "POST", "/assets/"+id+"/verify", f.org, verifier, map[string]any{}, version())
	if code != 200 || done["operationalStatus"] != assetsmodels.OpAvailable || done["verifiedBy"] != verifier {
		t.Fatalf("verify = %d %v", code, done)
	}
	if _, err := f.svc.Reserve(ctx, f.t, id, assetsmodels.ReserveInput{From: time.Now().UTC(), To: time.Now().UTC().Add(time.Hour), Purpose: "first job"}); err != nil {
		t.Fatalf("a verified asset is reservable: %v", err)
	}

	var history int
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_asset_history WHERE asset_id=$1 AND reason IN('VERIFICATION_SUBMITTED','VERIFICATION_REJECTED','VERIFIED')`, id).Scan(&history)
	if history != 4 {
		t.Fatalf("verification history rows = %d, want 4", history)
	}
	for _, event := range []string{"asset.pending_verification.v1", "asset.verification_rejected.v1", "asset.available.v1"} {
		var n int
		_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type=$2`, id, event).Scan(&n)
		if n == 0 {
			t.Errorf("no %s event", event)
		}
	}
}

// TestX1_UnverifiedAssetSafetyBlock: a critical defect on a draft asset
// records the safety block without moving it into operation, and the block
// stops verification until its repair is done.
func TestX1_UnverifiedAssetSafetyBlock(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	a, err := f.svc.CreateDraftAsset(ctx, f.t, assetsmodels.Asset{BranchID: f.branch, AssetCode: "X1-BLOCKED", AssetType: "TRUCK", OwnershipType: "OWNED", RegistrationReference: "LAG-X1-002"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.svc.AddDocument(ctx, f.t, a.ID, assetsmodels.Document{MediaFileID: "org-evidence", DocumentType: "REGISTRATION"}); err != nil {
		t.Fatal(err)
	}
	tx, err := f.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.svc.BlockAssetTx(ctx, tx, f.org, a.ID, "DEFECT", "dfx-x1", "brake failure", "tester"); err != nil {
		t.Fatalf("block a draft: %v", err)
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	got, _ := f.svc.GetAsset(ctx, f.t, a.ID)
	if got.OperationalStatus != assetsmodels.OpDraft {
		t.Fatalf("draft after block = %s", got.OperationalStatus)
	}
	got, err = f.svc.SubmitAssetVerification(ctx, f.t, a.ID, assetsmodels.VerificationInput{ExpectedVersion: got.Version})
	if err != nil {
		t.Fatal(err)
	}
	other := f.t
	other.ActorID, other.OrganizationUserID = "x1-verifier", "x1-verifier"
	if _, err := f.svc.VerifyAsset(ctx, other, a.ID, assetsmodels.VerificationInput{ExpectedVersion: got.Version}); err == nil {
		t.Fatal("an asset with a safety block in force must not be verified")
	}
}

// Section 66: ASSET-001
// TestX1_ASSET001_AssetReservationRace: two concurrent reservations of the
// same asset for the same window -> exactly one succeeds; the loser gets a
// conflict and the asset holds one live reservation.
func TestX1_ASSET001_AssetReservationRace(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	a := f.asset(t, "X1-RACE")
	from := time.Now().UTC().Add(time.Hour)
	in := assetsmodels.ReserveInput{From: from, To: from.Add(2 * time.Hour), Purpose: "contested slot"}
	const racers = 6
	var wg sync.WaitGroup
	errs := make([]error, racers)
	start := make(chan struct{})
	for i := 0; i < racers; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			<-start
			_, errs[i] = f.svc.Reserve(ctx, f.t, a.ID, in)
		}(i)
	}
	close(start)
	wg.Wait()
	ok := 0
	for _, err := range errs {
		if err == nil {
			ok++
		}
	}
	if ok != 1 {
		t.Fatalf("successful reservations = %d, want exactly 1 (%v)", ok, errs)
	}
	var live int
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_asset_reservations WHERE asset_id=$1 AND status IN('SCHEDULED','ACTIVE')`, a.ID).Scan(&live)
	if live != 1 {
		t.Fatalf("live reservations = %d, want 1", live)
	}
}
