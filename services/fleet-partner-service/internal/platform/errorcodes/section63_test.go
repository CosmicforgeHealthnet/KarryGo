package errorcodes

import (
	"net/http"
	"testing"

	"cosmicforge/logistics/shared/go/apperrors"
)

// Every Section 63 code is in the catalogue with the HTTP status the spec
// gives; ADR-004 makes this table binding.
func TestSection63CatalogueIsComplete(t *testing.T) {
	if got := len(Section63); got != 58 {
		t.Fatalf("Section 63 lists 58 codes; catalogue has %d", got)
	}
	for code, status := range map[apperrors.Code]int{
		"source_operation_pending":        http.StatusAccepted,
		"wallet_operation_pending":        http.StatusAccepted,
		"validation_error":                http.StatusUnprocessableEntity,
		"downstream_timeout":              http.StatusGatewayTimeout,
		"idempotency_key_required":        http.StatusBadRequest,
		"rate_limit_exceeded":             http.StatusTooManyRequests,
		"segregation_of_duties_violation": http.StatusForbidden,
	} {
		if Section63[code] != status {
			t.Errorf("%s: status %d, want %d", code, Section63[code], status)
		}
	}
}

// Every alias target is itself a catalogue code, so no response can leave
// the catalogue through an alias.
func TestAliasTargetsAreInCatalogue(t *testing.T) {
	for from, to := range section63Alias {
		if !InCatalogue(to) {
			t.Errorf("alias %s -> %s points outside the catalogue", from, to)
		}
	}
}

func TestCanonicalMapping(t *testing.T) {
	cases := []struct {
		code       apperrors.Code
		status     int
		wantCode   apperrors.Code
		wantStatus int
		wantReason apperrors.Code
	}{
		// generic shared codes keep the handler's status
		{apperrors.CodeNotFound, 404, "resource_not_found", 404, apperrors.CodeNotFound},
		{apperrors.CodeValidationFailed, 422, "validation_error", 422, apperrors.CodeValidationFailed},
		{apperrors.CodeBadRequest, 400, "invalid_request", 400, apperrors.CodeBadRequest},
		{apperrors.CodeUnauthorized, 401, "authentication_required", 401, apperrors.CodeUnauthorized},
		{apperrors.CodeRateLimited, 429, "rate_limit_exceeded", 429, apperrors.CodeRateLimited},
		// explicit aliases take the catalogue status
		{SessionExpired, 401, "invalid_token", 401, SessionExpired},
		{StepUpRequired, 403, "mfa_required", 401, StepUpRequired},
		{ProviderAlreadyManaged, 409, "provider_already_linked", 409, ProviderAlreadyManaged},
		{"vehicle_not_eligible", 409, "asset_not_eligible", 422, "vehicle_not_eligible"},
		{"marketplace_offer_expired", 410, "offer_expired", 409, "marketplace_offer_expired"},
		{ApprovalSelfDecisionForbidden, 403, "segregation_of_duties_violation", 403, ApprovalSelfDecisionForbidden},
		// an exact catalogue code passes through with no reason
		{"idempotency_conflict", 409, "idempotency_conflict", 409, ""},
		// a 2xx catalogue status is never forced onto an error
		{"wallet_operation_unknown", 503, "external_outcome_unknown", 503, "wallet_operation_unknown"},
		// unknown domain code: catalogue code from the status, status kept
		{"customer_archived", 409, "state_transition_invalid", 409, "customer_archived"},
		{"order_stop_invalid", 422, "validation_error", 422, "order_stop_invalid"},
		{"something_broke", 500, "internal_error", 500, "something_broke"},
	}
	for _, tc := range cases {
		code, status, reason := Canonical(tc.code, tc.status)
		if code != tc.wantCode || status != tc.wantStatus || reason != tc.wantReason {
			t.Errorf("Canonical(%s,%d) = (%s,%d,%s), want (%s,%d,%s)", tc.code, tc.status,
				code, status, reason, tc.wantCode, tc.wantStatus, tc.wantReason)
		}
		if !InCatalogue(code) {
			t.Errorf("Canonical(%s) returned %s, outside the catalogue", tc.code, code)
		}
	}
}
