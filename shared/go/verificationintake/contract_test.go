package verificationintake

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

func request() IntakeRequest {
	r := IntakeRequest{ContractVersion: IntakeContract, Product: Product, SourceService: SourceDispatch, SubjectType: SubjectDispatchRider,
		SubjectID: "rider-1", SubmissionRef: "sub-1", Documents: []Document{{Kind: "GOVT_ID", URL: "https://media/x"}}, SubmittedAt: time.Now()}
	r.IdempotencyKey = IdempotencyKey(r.SourceService, r.SubjectType, r.SubjectID, r.SubmissionRef)
	return r
}

func TestIntakeRequestCarriesOriginAndRefusesForeignSubjects(t *testing.T) {
	if err := request().Validate(); err != nil {
		t.Fatalf("valid request refused: %v", err)
	}
	for name, mutate := range map[string]func(*IntakeRequest){
		"product":        func(r *IntakeRequest) { r.Product = "healthnet" },
		"foreign":        func(r *IntakeRequest) { r.SubjectType = SubjectTaxiDriver },
		"vendor via api": func(r *IntakeRequest) { r.SubjectType = SubjectVendor },
		"key mismatch":   func(r *IntakeRequest) { r.IdempotencyKey = "vi:other" },
		"binary doc":     func(r *IntakeRequest) { r.Documents = []Document{{Kind: "GOVT_ID"}} },
		"bad url":        func(r *IntakeRequest) { r.Documents = []Document{{Kind: "GOVT_ID", URL: "file:///etc/passwd"}} },
		"no subject":     func(r *IntakeRequest) { r.SubjectID = "" },
	} {
		r := request()
		mutate(&r)
		if r.Validate() == nil {
			t.Fatalf("%s accepted", name)
		}
	}
}

func TestIdempotencyKeyIsPerSubjectAndSubmission(t *testing.T) {
	a := IdempotencyKey(SourceTaxi, SubjectTaxiDriver, "d1", "s1")
	if a != IdempotencyKey(SourceTaxi, SubjectTaxiDriver, "d1", "s1") {
		t.Fatal("key not deterministic")
	}
	for _, other := range []string{IdempotencyKey(SourceTaxi, SubjectTaxiDriver, "d1", "s2"), IdempotencyKey(SourceTaxi, SubjectVehicle, "d1", "s1"), IdempotencyKey(SourceHauling, SubjectTaxiDriver, "d1", "s1")} {
		if other == a {
			t.Fatal("key collides across subjects or submissions")
		}
	}
	r1, r2 := request(), request()
	r2.Documents = []Document{{Kind: "GOVT_ID", URL: "https://media/y"}}
	if r1.Fingerprint() == r2.Fingerprint() {
		t.Fatal("fingerprint ignores documents")
	}
}

func TestDecisionStateMachine(t *testing.T) {
	legal := map[[2]string]string{
		{StatusPendingReview, DecisionApprove}:         StatusVerified,
		{StatusSuspended, DecisionApprove}:             StatusVerified,
		{StatusPendingReview, DecisionReject}:          StatusRejected,
		{StatusMoreInfoRequired, DecisionReject}:       StatusRejected,
		{StatusSuspended, DecisionReject}:              StatusRejected,
		{StatusPendingReview, DecisionRequestMoreInfo}: StatusMoreInfoRequired,
		{StatusVerified, DecisionSuspend}:              StatusSuspended,
	}
	statuses := []string{StatusPendingReview, StatusVerified, StatusRejected, StatusMoreInfoRequired, StatusSuspended, StatusSuperseded}
	decisions := []string{DecisionApprove, DecisionReject, DecisionRequestMoreInfo, DecisionSuspend, "SET_STATUS"}
	for _, s := range statuses {
		for _, d := range decisions {
			got, err := NextStatus(s, d)
			want, ok := legal[[2]string{s, d}]
			if !ok {
				want = ""
			}
			if (err == nil) != ok || got != want {
				t.Fatalf("%s + %s = %q, %v; want %q", s, d, got, err, want)
			}
		}
	}
}

func TestDecisionEventRequiresReasonForAdverseDecisions(t *testing.T) {
	e := DecisionEvent{ContractVersion: DecisionContract, EventID: "e1", CaseID: "c1", Product: Product, SourceService: SourceHauling, SubjectType: SubjectTruckProvider,
		SubjectID: "p1", Decision: DecisionReject, Status: StatusRejected, SourceVersion: 2, DecidedAt: time.Now()}
	if e.Validate() == nil {
		t.Fatal("reject without reason accepted")
	}
	e.ReasonCode = "DOCUMENT_EXPIRED"
	if err := e.Validate(); err != nil {
		t.Fatal(err)
	}
	e.Status = StatusVerified
	if e.Validate() == nil {
		t.Fatal("decision/status mismatch accepted")
	}
}

func TestClientSignsAndClassifiesRefusals(t *testing.T) {
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{SourceDispatch: []byte("s3cret")}, time.Minute)
	status := http.StatusCreated
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != IntakePath {
			t.Errorf("path %s", r.URL.Path)
		}
		if name, err := verifier.VerifyRequest(r); err != nil || name != SourceDispatch {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(map[string]any{"success": true, "data": IntakeResult{CaseID: "case-1", Status: StatusPendingReview, SourceVersion: 1}})
	}))
	defer server.Close()
	client := &Client{BaseURL: server.URL, Caller: SourceDispatch, Secret: []byte("s3cret")}
	got, err := client.Submit(context.Background(), request())
	if err != nil || got.CaseID != "case-1" {
		t.Fatalf("submit: %+v %v", got, err)
	}
	status = http.StatusConflict
	if _, err = client.Submit(context.Background(), request()); !errors.Is(err, ErrPermanent) {
		t.Fatalf("409 not permanent: %v", err)
	}
	status = http.StatusBadGateway
	if _, err = client.Submit(context.Background(), request()); err == nil || errors.Is(err, ErrPermanent) {
		t.Fatalf("502 must be retryable: %v", err)
	}
}
