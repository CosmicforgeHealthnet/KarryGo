package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/vendor-service/internal/features/orders"
	"cosmicforge/logistics/shared/go/dispatchcommerce"
	"cosmicforge/logistics/shared/go/serviceauth"
)

func dispatchAdapterRequest(now time.Time) orders.MissionRequest {
	return orders.MissionRequest{
		MissionRef: "vfm-operation-1", ParentOrderID: "parent-1",
		VendorOrderIDs: []string{"vendor-order-1"}, CustomerID: "11111111-1111-1111-1111-111111111111",
		Service: orders.LogisticsDispatch, Currency: "NGN", AgreedFeeMinor: 12_000,
		FundingReference: "approved-quote-1", PlanMissionRef: "slot-1",
		DeliveryAddress: orders.AddressSnapshot{SourceAddressRef: "address-1", Address: "Receiver", Latitude: 6.5, Longitude: 3.5},
		Receiver:        orders.ReceiverSnapshot{ReceiverName: "Ada", ReceiverPhone: "+2348011111111"},
		Execution: &orders.MissionExecution{
			PlanRef: "plan-1", PlanVersion: 2, PlanFingerprint: "plan-fingerprint",
			Mode: "BALANCED", ServiceClass: "FOOD", PromisedBy: now.Add(3 * time.Hour),
			Stops:   []orders.MissionStop{{StopRef: "stop-1", PhysicalStopRef: "market-1", UnitRef: "unit-1", BusinessID: "vendor-1", BranchID: "branch-1", Address: "Kitchen", Latitude: 6.4, Longitude: 3.4, ReadyFrom: now, ReadyTo: now.Add(time.Hour)}},
			Parcels: []orders.MissionParcel{{ParcelRef: "PKG-1", UnitRef: "unit-1", VendorOrderID: "vendor-order-1", BusinessID: "vendor-1", BranchID: "branch-1", Manifest: json.RawMessage(`{"lines":[]}`), ManifestVersion: 1, WeightGrams: 1000, PackageCount: 1}},
		},
	}
}

func TestDispatchAdapterRecoversUnknownCreateByStableOperation(t *testing.T) {
	now := time.Now().UTC()
	secret := "adapter-secret"
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{dispatchcommerce.SignatureCaller: []byte(secret)}, time.Minute)
	var quote dispatchcommerce.Quote
	createAttempts, readbacks := 0, 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if caller, err := verifier.VerifyRequest(r); err != nil || caller != dispatchcommerce.SignatureCaller {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.Method == http.MethodGet && r.URL.Path == dispatchcommerce.APIBase+dispatchcommerce.CapabilityPath:
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.MotorcycleCapability]{Success: true, Data: dispatchcommerce.MotorcycleCapability{Class: "MOTORCYCLE", Version: 1, MaxWeightGrams: 25_000, MaxPackageCount: 40}})
		case r.Method == http.MethodPost && r.URL.Path == dispatchcommerce.APIBase+dispatchcommerce.QuotePath:
			var request dispatchcommerce.QuoteRequest
			_ = json.NewDecoder(r.Body).Decode(&request)
			fingerprint, _ := dispatchcommerce.Fingerprint(request)
			quote = dispatchcommerce.Quote{QuoteID: "quote-1", QuoteReference: request.QuoteReference, Revision: 1, RequestFingerprint: fingerprint, Serviceable: true, ReasonCode: "SERVICEABLE", FeeMinor: 12_000, Currency: "NGN", ExpiresAt: now.Add(time.Hour)}
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.Quote]{Success: true, Data: quote})
		case r.Method == http.MethodPost && r.URL.Path == dispatchcommerce.APIBase+dispatchcommerce.MissionPath:
			createAttempts++
			connection, _, _ := w.(http.Hijacker).Hijack()
			_ = connection.Close() // Dispatch committed, response was lost.
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "/operations/"):
			readbacks++
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.Mission]{Success: true, Data: dispatchcommerce.Mission{MissionRef: "dcm-canonical-1", OperationRef: "vfm-operation-1", State: "SEARCHING", Version: 1}})
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	authority := newSection17FMissionAuthority(true, server.URL, secret, false, "", "", time.Second)
	result, err := authority.CreateMission(t.Context(), dispatchAdapterRequest(now))
	if err != nil {
		t.Fatal(err)
	}
	if result.ExternalRef != "dcm-canonical-1" || result.Status != orders.MissionAccepted || createAttempts != 1 || readbacks != 1 {
		t.Fatalf("unknown outcome was not recovered: result=%+v creates=%d reads=%d", result, createAttempts, readbacks)
	}
}

func TestDispatchAdapterRefusesRoutePriceChangeBeforeMissionCreation(t *testing.T) {
	now := time.Now().UTC()
	secret := "adapter-secret"
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{dispatchcommerce.SignatureCaller: []byte(secret)}, time.Minute)
	createAttempts := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, err := verifier.VerifyRequest(r); err != nil {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		if r.Method == http.MethodGet {
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.MotorcycleCapability]{Success: true, Data: dispatchcommerce.MotorcycleCapability{Class: "MOTORCYCLE", Version: 1}})
			return
		}
		if r.URL.Path == dispatchcommerce.APIBase+dispatchcommerce.QuotePath {
			var request dispatchcommerce.QuoteRequest
			_ = json.NewDecoder(r.Body).Decode(&request)
			fingerprint, _ := dispatchcommerce.Fingerprint(request)
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.Quote]{Success: true, Data: dispatchcommerce.Quote{QuoteID: "quote-2", QuoteReference: request.QuoteReference, Revision: 1, RequestFingerprint: fingerprint, Serviceable: true, FeeMinor: 13_000, Currency: "NGN", ExpiresAt: now.Add(time.Hour)}})
			return
		}
		createAttempts++
	}))
	defer server.Close()

	authority := newSection17FMissionAuthority(true, server.URL, secret, false, "", "", time.Second)
	if _, err := authority.CreateMission(t.Context(), dispatchAdapterRequest(now)); err == nil {
		t.Fatal("route price change was accepted")
	}
	if createAttempts != 0 {
		t.Fatal("mission was created after the route quote changed customer terms")
	}
}

func TestDispatchAdapterRecoversUnknownCancelByCanonicalMission(t *testing.T) {
	secret := "adapter-secret"
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{dispatchcommerce.SignatureCaller: []byte(secret)}, time.Minute)
	cancelAttempts, missionReadbacks := 0, 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, err := verifier.VerifyRequest(r); err != nil {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "/operations/"):
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.Mission]{Success: true, Data: dispatchcommerce.Mission{MissionRef: "dcm-canonical-1", OperationRef: "vfm-operation-1", State: "ASSIGNED", Version: 7}})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/dcm-canonical-1/cancel"):
			cancelAttempts++
			connection, _, _ := w.(http.Hijacker).Hijack()
			_ = connection.Close() // Dispatch committed cancellation; response was lost.
		case r.Method == http.MethodGet && strings.HasSuffix(r.URL.Path, "/dcm-canonical-1"):
			missionReadbacks++
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.Mission]{Success: true, Data: dispatchcommerce.Mission{MissionRef: "dcm-canonical-1", OperationRef: "vfm-operation-1", State: "CANCELLED", Version: 8}})
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	authority := newSection17FMissionAuthority(true, server.URL, secret, false, "", "", time.Second)
	if err := authority.CancelMission(t.Context(), "vfm-operation-1", "CUSTOMER_CANCELLED"); err != nil {
		t.Fatal(err)
	}
	if cancelAttempts != 1 || missionReadbacks != 1 {
		t.Fatalf("unknown cancellation was not reconciled once: cancels=%d mission reads=%d", cancelAttempts, missionReadbacks)
	}
}

// A paid order's mission carries the checkout quote the customer approved, on
// both the route quote and the mission create, and Dispatch's honoured fee is
// accepted. The route is never re-priced into a stuck order.
func TestDispatchAdapterPresentsTheApprovedCheckoutQuote(t *testing.T) {
	now := time.Now().UTC()
	secret := "adapter-secret"
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{dispatchcommerce.SignatureCaller: []byte(secret)}, time.Minute)
	var quoted dispatchcommerce.QuoteRequest
	var created dispatchcommerce.MissionCreateRequest
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, err := verifier.VerifyRequest(r); err != nil {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.Method == http.MethodGet:
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.MotorcycleCapability]{Success: true, Data: dispatchcommerce.MotorcycleCapability{Class: "MOTORCYCLE", Version: 1}})
		case r.URL.Path == dispatchcommerce.APIBase+dispatchcommerce.QuotePath:
			_ = json.NewDecoder(r.Body).Decode(&quoted)
			fingerprint, _ := dispatchcommerce.Fingerprint(quoted)
			// Dispatch honours the bound fee instead of its own route price.
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.Quote]{Success: true, Data: dispatchcommerce.Quote{QuoteID: "dcq-1", QuoteReference: quoted.QuoteReference, Revision: 1, RequestFingerprint: fingerprint, Serviceable: true, FeeMinor: quoted.ApprovedQuote.FeeMinor, Currency: "NGN", ExpiresAt: now.Add(time.Hour)}})
		case r.URL.Path == dispatchcommerce.APIBase+dispatchcommerce.MissionPath:
			_ = json.NewDecoder(r.Body).Decode(&created)
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.Mission]{Success: true, Data: dispatchcommerce.Mission{MissionRef: "dcm-1", OperationRef: created.OperationRef, State: "SEARCHING", Version: 1}})
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	request := dispatchAdapterRequest(now)
	request.Execution.AuthorityQuoteID = "dq_checkout"
	request.Execution.AuthorityQuoteReference = "vfq_checkout"
	request.Execution.AuthorityQuoteRevision = 3
	authority := newSection17FMissionAuthority(true, server.URL, secret, false, "", "", time.Second)
	result, err := authority.CreateMission(t.Context(), request)
	if err != nil {
		t.Fatal(err)
	}
	want := dispatchcommerce.ApprovedQuote{QuoteID: "dq_checkout", QuoteReference: "vfq_checkout", QuoteRevision: 3, FeeMinor: 12_000, Currency: "NGN"}
	if quoted.ApprovedQuote == nil || *quoted.ApprovedQuote != want {
		t.Fatalf("route quote did not carry the approved quote: %+v", quoted.ApprovedQuote)
	}
	if created.ApprovedQuote == nil || *created.ApprovedQuote != want {
		t.Fatalf("mission did not carry the approved quote: %+v", created.ApprovedQuote)
	}
	if result.Status != orders.MissionAccepted || result.AcceptedFeeMinor != 12_000 {
		t.Fatalf("honoured mission not accepted at the paid fee: %+v", result)
	}
}

// An approved quote Dispatch cannot honour (expired, unknown) is a refusal
// with Dispatch's reason, so the paid order takes the refused-mission path
// instead of sitting PENDING on an error forever.
func TestDispatchAdapterTurnsAnUnhonourableApprovedQuoteIntoARefusal(t *testing.T) {
	now := time.Now().UTC()
	secret := "adapter-secret"
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{dispatchcommerce.SignatureCaller: []byte(secret)}, time.Minute)
	creates := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, err := verifier.VerifyRequest(r); err != nil {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.Method == http.MethodGet:
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.MotorcycleCapability]{Success: true, Data: dispatchcommerce.MotorcycleCapability{Class: "MOTORCYCLE", Version: 1}})
		case r.URL.Path == dispatchcommerce.APIBase+dispatchcommerce.QuotePath:
			var request dispatchcommerce.QuoteRequest
			_ = json.NewDecoder(r.Body).Decode(&request)
			_ = json.NewEncoder(w).Encode(dispatchcommerce.Envelope[dispatchcommerce.Quote]{Success: true, Data: dispatchcommerce.Quote{QuoteID: "dcq-2", QuoteReference: request.QuoteReference, Revision: 1, Serviceable: false, ReasonCode: "APPROVED_QUOTE_EXPIRED", ExpiresAt: now.Add(time.Hour)}})
		default:
			creates++
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	request := dispatchAdapterRequest(now)
	request.Execution.AuthorityQuoteID, request.Execution.AuthorityQuoteReference, request.Execution.AuthorityQuoteRevision = "dq_old", "vfq_old", 1
	authority := newSection17FMissionAuthority(true, server.URL, secret, false, "", "", time.Second)
	result, err := authority.CreateMission(t.Context(), request)
	if err != nil {
		t.Fatal(err)
	}
	if result.Status != orders.MissionRefused || result.RefusalCode != "APPROVED_QUOTE_EXPIRED" || creates != 0 {
		t.Fatalf("unhonourable quote not refused cleanly: %+v creates=%d", result, creates)
	}
}

func TestApprovedQuoteBindingOnlyForTheFrozenCheckoutQuote(t *testing.T) {
	now := time.Now().UTC()
	request := dispatchAdapterRequest(now)
	if approvedQuoteBinding(request) != nil {
		t.Fatal("an execution with no checkout quote has nothing to honour")
	}
	request.Execution.AuthorityQuoteID, request.Execution.AuthorityQuoteReference = "dq_escalated", "esc_ref"
	if approvedQuoteBinding(request) != nil {
		t.Fatal("an escalation (no recorded revision) must not be presented as the approved quote")
	}
}

// Unmeasured parcels carry the load the checkout quote was priced on, so the
// mission describes the same delivery the customer was quoted for.
func TestApplyQuotedWeightFillsOnlyUnmeasuredParcels(t *testing.T) {
	parcels := []orders.MissionParcel{{ParcelRef: "a"}, {ParcelRef: "b"}, {ParcelRef: "c"}}
	applyQuotedWeight(parcels, 1001)
	if parcels[0].WeightGrams+parcels[1].WeightGrams+parcels[2].WeightGrams != 1001 || parcels[0].WeightGrams != 334 {
		t.Fatalf("quoted weight not apportioned: %+v", parcels)
	}
	measured := []orders.MissionParcel{{ParcelRef: "a", WeightGrams: 900}, {ParcelRef: "b"}}
	applyQuotedWeight(measured, 5000)
	if measured[0].WeightGrams != 900 || measured[1].WeightGrams != 0 {
		t.Fatalf("a measured parcel set must be left as measured: %+v", measured)
	}
}
