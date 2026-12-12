package checkoutquote

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
)

type quoteTestLimiter struct{ counts map[string]int }

func (l *quoteTestLimiter) Allow(_ context.Context, _, key string, max int, _ time.Duration) error {
	if l.counts == nil {
		l.counts = map[string]int{}
	}
	l.counts[key]++
	if l.counts[key] > max {
		return apperrors.RateLimited("quote limit reached", nil)
	}
	return nil
}

func (l *quoteTestLimiter) Reset() { l.counts = map[string]int{} }

type httpQuoteStore struct {
	source SourceSnapshot
	quote  Quote
}

func (s *httpQuoteStore) LoadSource(_ context.Context, customerID, sessionID, planID string, _ time.Time) (SourceSnapshot, error) {
	if customerID != s.source.CustomerID || sessionID != s.source.CheckoutSessionID || planID != s.source.FulfilmentPlanID {
		return SourceSnapshot{}, ErrSourceNotQuotable
	}
	return s.source, nil
}

func (s *httpQuoteStore) Save(_ context.Context, quote Quote, _ time.Time) (Quote, error) {
	quote.ID = "cq_http"
	quote.QuoteVersion = 1
	quote.QuoteFingerprint, _ = QuoteFingerprint(quote)
	s.quote = quote
	return quote, nil
}

func (s *httpQuoteStore) Get(_ context.Context, customerID, quoteID string, _ time.Time) (Quote, error) {
	if quoteID != s.quote.ID || customerID != s.quote.CustomerID {
		return Quote{}, ErrQuoteNotFound
	}
	return s.quote, nil
}

func (s *httpQuoteStore) ClosedAt(context.Context, string, time.Time) (bool, error) {
	return false, nil
}

func (s *httpQuoteStore) Approve(_ context.Context, customerID, quoteID, fingerprint string, _ *time.Time, now time.Time) (Quote, error) {
	if quoteID != s.quote.ID || customerID != s.quote.CustomerID {
		return Quote{}, ErrQuoteNotFound
	}
	if fingerprint != s.quote.QuoteFingerprint {
		return Quote{}, ErrFingerprintMismatch
	}
	s.quote.State = StateApproved
	s.quote.ApprovedAt = &now
	return s.quote, nil
}

func quoteHTTPFixture(t *testing.T, protections ...RequestLimitPolicy) (*gin.Engine, *httpQuoteStore, string) {
	t.Helper()
	now := time.Now().UTC()
	store := &httpQuoteStore{source: sourceFixture(now)}
	service, err := NewService(Options{Store: store, QuoteTTL: 5 * time.Minute, Now: func() time.Time { return now }})
	if err != nil {
		t.Fatal(err)
	}
	signer := sharedauth.NewTokenSigner([]byte("section17d-http-secret"))
	token, err := signer.Sign(sharedauth.Claims{
		Subject: store.source.CustomerID, Role: "customer", Service: "customer",
		SessionID: "customer-session", Type: sharedauth.TokenTypeAccess,
		IssuedAt: now.Unix(), ExpiresAt: now.Add(time.Hour).Unix(),
	})
	if err != nil {
		t.Fatal(err)
	}
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(httpx.RequestID(), httpx.Recovery(), httpx.ErrorHandler())
	RegisterCustomerRoutes(router.Group("/api/v1/commerce"), service, signer, nil, true, protections...)
	return router, store, token
}

func performQuoteRequest(router *gin.Engine, method, path, token, body string) *httptest.ResponseRecorder {
	request := httptest.NewRequest(method, path, bytes.NewBufferString(body))
	request.Header.Set("Authorization", "Bearer "+token)
	request.Header.Set("Content-Type", "application/json")
	recorder := httptest.NewRecorder()
	router.ServeHTTP(recorder, request)
	return recorder
}

func TestQuoteCreationRateLimitIsPrincipalScopedAndResets(t *testing.T) {
	limiter := &quoteTestLimiter{}
	router, store, token := quoteHTTPFixture(t, RequestLimitPolicy{Limiter: limiter, Max: 1, Window: time.Minute})
	path := "/api/v1/commerce/checkout/checkout-1/quotes"
	body := `{"fulfilment_plan_id":"plan-1"}`
	if got := performQuoteRequest(router, http.MethodPost, path, token, body); got.Code != http.StatusCreated {
		t.Fatalf("first quote status=%d body=%s", got.Code, got.Body.String())
	}
	if got := performQuoteRequest(router, http.MethodPost, path, token, body); got.Code != http.StatusTooManyRequests {
		t.Fatalf("exceeded quote status=%d body=%s", got.Code, got.Body.String())
	}

	now := time.Now().UTC()
	otherSigner := sharedauth.NewTokenSigner([]byte("section17d-http-secret"))
	otherToken, err := otherSigner.Sign(sharedauth.Claims{Subject: "customer-2", Role: "customer", Service: "customer", SessionID: "other", Type: sharedauth.TokenTypeAccess, IssuedAt: now.Unix(), ExpiresAt: now.Add(time.Hour).Unix()})
	if err != nil {
		t.Fatal(err)
	}
	if got := performQuoteRequest(router, http.MethodPost, path, otherToken, body); got.Code == http.StatusTooManyRequests {
		t.Fatalf("different principal shared quote bucket: %s", got.Body.String())
	}
	limiter.Reset()
	store.quote = Quote{}
	if got := performQuoteRequest(router, http.MethodPost, path, token, body); got.Code != http.StatusCreated {
		t.Fatalf("new window quote status=%d body=%s", got.Code, got.Body.String())
	}
}

func TestQuoteHTTPRejectsCustomerCommercialOverrides(t *testing.T) {
	router, _, token := quoteHTTPFixture(t)
	recorder := performQuoteRequest(router, http.MethodPost,
		"/api/v1/commerce/checkout/checkout-1/quotes", token,
		`{"fulfilment_plan_id":"plan-1","quoted_total_minor":1,"customer_ref":"someone-else"}`)
	if recorder.Code != http.StatusBadRequest {
		t.Fatalf("override status=%d body=%s", recorder.Code, recorder.Body.String())
	}
}

func TestQuoteHTTPCreateReadAndApproveExactFingerprint(t *testing.T) {
	router, store, token := quoteHTTPFixture(t)
	create := performQuoteRequest(router, http.MethodPost,
		"/api/v1/commerce/checkout/checkout-1/quotes", token,
		`{"fulfilment_plan_id":"plan-1"}`)
	if create.Code != http.StatusCreated {
		t.Fatalf("create status=%d body=%s", create.Code, create.Body.String())
	}
	var envelope struct {
		Data Quote `json:"data"`
	}
	if err := json.Unmarshal(create.Body.Bytes(), &envelope); err != nil {
		t.Fatal(err)
	}
	if envelope.Data.CustomerID != "customer-1" || envelope.Data.QuotedTotalMinor != 1200 || envelope.Data.QuoteFingerprint == "" {
		t.Fatalf("incomplete agreement response: %+v", envelope.Data)
	}
	bad := performQuoteRequest(router, http.MethodPost,
		"/api/v1/commerce/quotes/cq_http/approve", token,
		`{"quote_fingerprint":"wrong"}`)
	if bad.Code != http.StatusConflict {
		t.Fatalf("mismatched fingerprint status=%d body=%s", bad.Code, bad.Body.String())
	}
	approve := performQuoteRequest(router, http.MethodPost,
		"/api/v1/commerce/quotes/cq_http/approve", token,
		`{"quote_fingerprint":"`+store.quote.QuoteFingerprint+`"}`)
	if approve.Code != http.StatusOK {
		t.Fatalf("approve status=%d body=%s", approve.Code, approve.Body.String())
	}
	read := performQuoteRequest(router, http.MethodGet,
		"/api/v1/commerce/quotes/cq_http", token, "")
	if read.Code != http.StatusOK {
		t.Fatalf("read status=%d body=%s", read.Code, read.Body.String())
	}
}
