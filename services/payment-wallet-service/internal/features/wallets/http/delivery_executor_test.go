package wallethttp

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"

	walletusecases "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/serviceauth"
)

func TestDeliveryExecutorRouteIsRegistered(t *testing.T) {
	router := gin.New()
	RegisterRoutes(router.Group("/api/v1/payment-wallet"), &walletusecases.WalletService{}, []byte("customer-secret"), nil, serviceauth.Secrets{"vendor-service": []byte("vendor-secret")})
	for _, route := range router.Routes() {
		if route.Method == http.MethodPut && route.Path == "/api/v1/payment-wallet/internal/commerce/allocations/:vendorOrderId/delivery-executor" {
			return
		}
	}
	t.Fatal("delivery-executor route is not registered")
}

// Only an execution authority knows whether the rider is independent or
// organization-managed. Anyone else -- Vendor Service included -- asserting
// INDEPENDENT would open the direct payout path for corporate work.
func TestDeliveryExecutorCallerAllowlist(t *testing.T) {
	gin.SetMode(gin.TestMode)
	for _, test := range []struct {
		caller  string
		allowed bool
	}{
		{"vendor-service", false},
		{"attacker-service", false},
		{"", false},
		{"dispatch-delivery-service", true},
		{"driver-dispatch-delivery-service", true},
		{"driver-hauling-service", true},
	} {
		recorder := httptest.NewRecorder()
		ctx, _ := gin.CreateTestContext(recorder)
		// Malformed body: an allowed caller gets past the allowlist and is
		// refused on the body (400), never reaching the nil repository.
		ctx.Request = httptest.NewRequest(http.MethodPut, "/x", strings.NewReader("{"))
		ctx.Request.Header.Set("Content-Type", "application/json")
		ctx.Set("service_name", test.caller)
		(&Handler{}).SetCommerceDeliveryExecutor(ctx)
		last := ctx.Errors.Last()
		if last == nil {
			t.Fatalf("caller %q: handler did not refuse a malformed body", test.caller)
		}
		forbidden := apperrors.From(last.Err).Status == http.StatusForbidden
		if forbidden == test.allowed {
			t.Fatalf("caller %q allowed=%v, forbidden=%v", test.caller, test.allowed, forbidden)
		}
	}
}
