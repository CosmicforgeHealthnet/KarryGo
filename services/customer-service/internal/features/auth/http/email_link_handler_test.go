package authhttp

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	authmodels "cosmicforge/logistics/services/customer-service/internal/features/auth/models"
	authusecases "cosmicforge/logistics/services/customer-service/internal/features/auth/usecases"
	profilemodels "cosmicforge/logistics/services/customer-service/internal/features/profile/models"
	profilerepositories "cosmicforge/logistics/services/customer-service/internal/features/profile/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

type httpFakeEmailLinks struct {
	customers *httpFakeCustomerRepository
}

func (f *httpFakeEmailLinks) EmailOwnerID(ctx context.Context, email string) (string, bool, error) {
	for id, customer := range f.customers.byID {
		if customer.Email == email {
			return id, true, nil
		}
	}
	return "", false, nil
}

func (f *httpFakeEmailLinks) LinkEmail(ctx context.Context, customerID, email, eventType, ipAddress, userAgent string) (profilemodels.Customer, error) {
	if owner, ok, _ := f.EmailOwnerID(ctx, email); ok && owner != customerID {
		return profilemodels.Customer{}, apperrors.Conflict(profilerepositories.EmailInUseMessage, nil)
	}
	customer := f.customers.byID[customerID]
	customer.Email = email
	f.customers.byID[customerID] = customer
	return customer, nil
}

func newEmailLinkHTTPRouter() (*gin.Engine, *httpFakeCustomerRepository) {
	gin.SetMode(gin.TestMode)
	customers := &httpFakeCustomerRepository{
		byPhone: map[string]profilemodels.Customer{},
		byEmail: map[string]profilemodels.Customer{},
		byID:    map[string]profilemodels.Customer{},
	}
	service := authusecases.NewAuthService(authusecases.Options{
		Customers:          customers,
		Sessions:           &httpFakeSessionRepository{sessions: map[string]authmodels.RefreshSession{}},
		Challenges:         &httpFakeChallengeStore{challenges: map[string]authmodels.OTPChallenge{}, requests: map[string]int{}},
		EmailLinks:         &httpFakeEmailLinks{customers: customers},
		AccessTokenSecret:  []byte("access-secret"),
		RefreshTokenSecret: []byte("refresh-secret"),
		OTPSecret:          []byte("otp-secret"),
		AccessTokenTTL:     15 * time.Minute,
		RefreshTokenTTL:    24 * time.Hour,
		OTPTTL:             5 * time.Minute,
		OTPRateWindow:      10 * time.Minute,
		OTPMaxRequests:     5,
		OTPMaxAttempts:     5,
		OTPDebug:           true,
	})
	router := gin.New()
	router.Use(httpx.RequestID())
	router.Use(httpx.ErrorHandler())
	RegisterCustomerRoutes(router.Group("/api/v1/customer"), service)
	return router, customers
}

func authedPost(t *testing.T, router *gin.Engine, token, path string, body map[string]interface{}, expectedStatus int) map[string]interface{} {
	t.Helper()
	payload, _ := json.Marshal(body)
	request := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(payload))
	request.Header.Set("Content-Type", "application/json")
	if token != "" {
		request.Header.Set("Authorization", "Bearer "+token)
	}
	response := httptest.NewRecorder()
	router.ServeHTTP(response, request)
	if response.Code != expectedStatus {
		t.Fatalf("POST %s status = %d body=%s", path, response.Code, response.Body.String())
	}
	var parsed map[string]interface{}
	if err := json.Unmarshal(response.Body.Bytes(), &parsed); err != nil {
		t.Fatalf("Unmarshal() error = %v body=%s", err, response.Body.String())
	}
	return parsed
}

func TestEmailLinkHTTPFlow(t *testing.T) {
	router, _ := newEmailLinkHTTPRouter()
	tokens := signInHTTP(t, router)

	start := authedPost(t, router, tokens.AccessToken, "/api/v1/customer/profile/email/start",
		map[string]interface{}{"email": " Ada@Example.com "}, http.StatusCreated)["data"].(map[string]interface{})
	for _, key := range []string{"challenge_id", "expires_at", "debug_otp"} {
		if start[key] == nil || start[key] == "" {
			t.Fatalf("start response missing %s: %+v", key, start)
		}
	}

	wrong := "000000"
	if start["debug_otp"] == wrong {
		wrong = "111111"
	}
	failed := authedPost(t, router, tokens.AccessToken, "/api/v1/customer/profile/email/verify", map[string]interface{}{
		"email": "ada@example.com", "challenge_id": start["challenge_id"], "otp": wrong,
	}, http.StatusUnprocessableEntity)
	if failed["error"].(map[string]interface{})["code"] != "validation_failed" {
		t.Fatalf("unexpected error body %+v", failed)
	}

	customer := authedPost(t, router, tokens.AccessToken, "/api/v1/customer/profile/email/verify", map[string]interface{}{
		"email": "ada@example.com", "challenge_id": start["challenge_id"], "otp": start["debug_otp"],
	}, http.StatusOK)["data"].(map[string]interface{})
	if customer["email"] != "ada@example.com" || customer["phone"] != "+2348012345678" || customer["id"] == "" {
		t.Fatalf("expected the /me-shaped customer with the new email, got %+v", customer)
	}
}

func TestEmailLinkHTTPConflictAndAuth(t *testing.T) {
	router, customers := newEmailLinkHTTPRouter()
	tokens := signInHTTP(t, router)
	customers.byID["someone-else"] = profilemodels.Customer{ID: "someone-else", Email: "taken@example.com"}

	body := authedPost(t, router, tokens.AccessToken, "/api/v1/customer/profile/email/start",
		map[string]interface{}{"email": "taken@example.com"}, http.StatusConflict)
	if body["error"].(map[string]interface{})["message"] != profilerepositories.EmailInUseMessage {
		t.Fatalf("unexpected conflict body %+v", body)
	}

	authedPost(t, router, tokens.AccessToken, "/api/v1/customer/profile/email/start",
		map[string]interface{}{"email": "bad"}, http.StatusUnprocessableEntity)
	authedPost(t, router, "", "/api/v1/customer/profile/email/start",
		map[string]interface{}{"email": "ada@example.com"}, http.StatusUnauthorized)
	authedPost(t, router, "", "/api/v1/customer/profile/email/verify",
		map[string]interface{}{"email": "ada@example.com", "otp": "123456"}, http.StatusUnauthorized)
}
