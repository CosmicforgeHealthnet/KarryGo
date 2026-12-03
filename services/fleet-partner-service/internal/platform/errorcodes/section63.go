package errorcodes

import (
	"net/http"

	"cosmicforge/logistics/shared/go/apperrors"
)

// Section 63 is the binding error catalogue (ADR-004). Every error response
// the service writes carries one of these codes in error.code; the specific
// domain code the handler raised travels alongside it as error.reason, so a
// client can still tell "approval_invalidated" from "approval_expired" while
// keying its generic behaviour on the catalogue.
//
// Appendix C codes are used only where Section 63 has no equivalent (ADR-004:
// Section 63 wins where they disagree).

// Section63 maps each catalogue code to the HTTP status the catalogue gives.
var Section63 = map[apperrors.Code]int{
	"authentication_required":                   http.StatusUnauthorized,
	"invalid_token":                             http.StatusUnauthorized,
	"mfa_required":                              http.StatusUnauthorized,
	"forbidden":                                 http.StatusForbidden,
	"organization_inactive":                     http.StatusForbidden,
	"branch_scope_forbidden":                    http.StatusForbidden,
	"resource_not_found":                        http.StatusNotFound,
	"validation_error":                          http.StatusUnprocessableEntity,
	"unsupported_service_type":                  http.StatusUnprocessableEntity,
	"idempotency_key_required":                  http.StatusBadRequest,
	"idempotency_conflict":                      http.StatusConflict,
	"version_conflict":                          http.StatusConflict,
	"state_transition_invalid":                  http.StatusConflict,
	"organization_limit_reached":                http.StatusConflict,
	"provider_identity_conflict":                http.StatusConflict,
	"provider_already_linked":                   http.StatusConflict,
	"provider_membership_inactive":              http.StatusConflict,
	"provider_not_eligible":                     http.StatusUnprocessableEntity,
	"provider_assignment_required":              http.StatusConflict,
	"assignment_response_forbidden":             http.StatusForbidden,
	"assignment_response_expired":               http.StatusConflict,
	"assignment_already_responded":              http.StatusConflict,
	"assignment_acceptance_precondition_failed": http.StatusConflict,
	"offer_expired":                             http.StatusConflict,
	"offer_already_resolved":                    http.StatusConflict,
	"source_request_unavailable":                http.StatusConflict,
	"source_operation_pending":                  http.StatusAccepted,
	"pricing_not_configured":                    http.StatusUnprocessableEntity,
	"commercial_data_hidden":                    http.StatusForbidden,
	"wallet_not_ready":                          http.StatusConflict,
	"wallet_operation_pending":                  http.StatusAccepted,
	"wallet_insufficient_funds":                 http.StatusConflict,
	"currency_mismatch":                         http.StatusUnprocessableEntity,
	"duplicate_financial_source":                http.StatusConflict,
	"asset_not_eligible":                        http.StatusUnprocessableEntity,
	"asset_unavailable":                         http.StatusConflict,
	"asset_operationally_restricted":            http.StatusConflict,
	"inspection_incomplete":                     http.StatusUnprocessableEntity,
	"return_to_service_forbidden":               http.StatusConflict,
	"document_not_ready":                        http.StatusConflict,
	"compliance_blocked":                        http.StatusConflict,
	"proof_requirement_missing":                 http.StatusUnprocessableEntity,
	"proof_immutable":                           http.StatusConflict,
	"inventory_insufficient":                    http.StatusConflict,
	"inventory_version_conflict":                http.StatusConflict,
	"dock_slot_conflict":                        http.StatusConflict,
	"credit_hold":                               http.StatusConflict,
	"approval_required":                         http.StatusConflict,
	"approval_expired":                          http.StatusConflict,
	"segregation_of_duties_violation":           http.StatusForbidden,
	"import_validation_failed":                  http.StatusUnprocessableEntity,
	"export_not_ready":                          http.StatusConflict,
	"rate_limit_exceeded":                       http.StatusTooManyRequests,
	"downstream_unavailable":                    http.StatusServiceUnavailable,
	"downstream_timeout":                        http.StatusGatewayTimeout,
	"event_version_gap":                         http.StatusConflict,
	"schema_version_unsupported":                http.StatusUnprocessableEntity,
	"internal_error":                            http.StatusInternalServerError,
}

// AppendixC holds the Appendix C codes that have no Section 63 equivalent.
var AppendixC = map[apperrors.Code]int{
	"invalid_request":           http.StatusBadRequest,
	"request_already_claimed":   http.StatusConflict,
	"decline_reason_required":   http.StatusUnprocessableEntity,
	"external_outcome_unknown":  http.StatusServiceUnavailable,
	"wallet_operation_rejected": http.StatusUnprocessableEntity,
}

// section63Alias maps a domain code the service raises onto its catalogue
// code. Codes not listed fall back to the catalogue code for their HTTP
// status (statusFallback), so every response stays inside the catalogue.
var section63Alias = map[apperrors.Code]apperrors.Code{
	// shared generic codes
	apperrors.CodeBadRequest:       "invalid_request",
	apperrors.CodeValidationFailed: "validation_error",
	apperrors.CodeUnauthorized:     "authentication_required",
	apperrors.CodeNotFound:         "resource_not_found",
	apperrors.CodeConflict:         "state_transition_invalid",
	apperrors.CodeRateLimited:      "rate_limit_exceeded",
	apperrors.CodeUnavailable:      "downstream_unavailable",

	// authentication
	SessionExpired:            "invalid_token",
	SessionRevoked:            "invalid_token",
	RefreshTokenReused:        "invalid_token",
	StepUpRequired:            "mfa_required",
	StepUpExpired:             "mfa_required",
	AuthenticationRateLimited: "rate_limit_exceeded",

	// organization and wallet readiness
	"organization_not_eligible": "organization_inactive",
	OrganizationWalletNotReady:  "wallet_not_ready",
	ProviderSubwalletNotReady:   "wallet_not_ready",

	// approvals
	ApprovalSelfDecisionForbidden:           "segregation_of_duties_violation",
	ApprovalSeparationOfDuties:              "segregation_of_duties_violation",
	"approval_quorum_not_met":               "approval_required",
	"approval_not_executable":               "approval_required",
	"provider_deduction_approval_required":  "approval_required",
	"provider_withdrawal_approval_required": "approval_required",
	"order_approval_required":               "approval_required",
	"quotation_approval_required":           "approval_required",
	"contract_approval_required":            "approval_required",
	"credit_change_approval_required":       "approval_required",

	// providers
	ProviderAlreadyManaged:          "provider_already_linked",
	ProviderMembershipNotActive:     "provider_membership_inactive",
	"provider_restriction_active":   "provider_not_eligible",
	"provider_not_available":        "provider_not_eligible",
	"provider_shift_invalid":        "provider_not_eligible",
	"provider_has_conflicting_work": "provider_not_eligible",
	ProviderServiceUnavailable:      "downstream_unavailable",

	// assignments and marketplace offers
	"assignment_not_owned_by_provider":        "assignment_response_forbidden",
	"assignment_provider_mismatch":            "assignment_response_forbidden",
	"assignment_already_resolved":             "assignment_already_responded",
	"assignment_already_acknowledged":         "assignment_already_responded",
	"provider_acceptance_mismatch":            "assignment_acceptance_precondition_failed",
	"provider_acceptance_not_confirmed":       "assignment_acceptance_precondition_failed",
	"provider_acceptance_expired":             "assignment_response_expired",
	"assignment_reassignment_required":        "provider_assignment_required",
	"marketplace_offer_expired":               "offer_expired",
	"marketplace_offer_already_resolved":      "offer_already_resolved",
	"marketplace_offer_cancelled":             "offer_already_resolved",
	"request_not_assignable":                  "source_request_unavailable",
	"marketplace_projection_gap":              "event_version_gap",
	"marketplace_projection_stale":            "event_version_gap",
	"execution_start_reconciliation_required": "external_outcome_unknown",
	"source_outcome_unknown":                  "external_outcome_unknown",
	"unsupported_source_service":              "unsupported_service_type",

	// money
	"insufficient_organization_wallet_funds": "wallet_insufficient_funds",
	"provider_allocation_duplicate":          "duplicate_financial_source",
	"wallet_operation_unknown":               "external_outcome_unknown",
	"wallet_operation_conflict":              "duplicate_financial_source",
	"wallet_unavailable":                     "downstream_unavailable",
	"wallet_version_mismatch":                "version_conflict",
	"wallet_projection_stale":                "downstream_unavailable",
	"read_back_pending":                      "external_outcome_unknown",

	// assets and vehicles
	"vehicle_not_eligible":      "asset_not_eligible",
	"vehicle_capacity_mismatch": "asset_not_eligible",
	"vehicle_conflict":          "asset_unavailable",
	"vehicle_safety_blocked":    "asset_operationally_restricted",
	"safety_block":              "asset_operationally_restricted",

	// documents, commercial, credit
	"contract_document_not_ready":  "document_not_ready",
	"quotation_document_not_ready": "document_not_ready",
	"document_projection_stale":    "document_not_ready",
	"customer_credit_hold":         "credit_hold",
	"customer_on_hold":             "credit_hold",

	// concurrency
	"expected_version_mismatch":  "version_conflict",
	"contract_version_conflict":  "version_conflict",
	"quotation_version_conflict": "version_conflict",
	"source_version_mismatch":    "version_conflict",
	ApprovalSubjectVersionStale:  "version_conflict",

	// dependencies
	"source_service_unavailable":            "downstream_unavailable",
	"fleet_service_unavailable":             "downstream_unavailable",
	"media_authority_unavailable":           "downstream_unavailable",
	"trip_projection_unavailable":           "downstream_unavailable",
	"posting_unavailable":                   "downstream_unavailable",
	"search_not_available":                  "downstream_unavailable",
	"safety_validation_unavailable":         "downstream_unavailable",
	"provider_wallet_statement_unavailable": "downstream_unavailable",
	OTPDeliveryUnavailable:                  "downstream_unavailable",
}

// statusFallback is the catalogue code for a status when the raised code has
// neither an exact catalogue entry nor an alias.
func statusFallback(status int) apperrors.Code {
	switch {
	case status == http.StatusBadRequest:
		return "invalid_request"
	case status == http.StatusUnauthorized:
		return "authentication_required"
	case status == http.StatusForbidden:
		return "forbidden"
	case status == http.StatusNotFound:
		return "resource_not_found"
	case status == http.StatusConflict:
		return "state_transition_invalid"
	case status == http.StatusTooManyRequests:
		return "rate_limit_exceeded"
	case status == http.StatusGatewayTimeout:
		return "downstream_timeout"
	case status == http.StatusServiceUnavailable || status == http.StatusBadGateway:
		return "downstream_unavailable"
	case status >= 500:
		return "internal_error"
	default:
		return "validation_error"
	}
}

// Canonical resolves a raised error code and status into the catalogue code,
// the catalogue's HTTP status and the specific reason. reason is empty when
// the raised code already is the catalogue code.
//
// The status only changes for an explicit alias or an exact catalogue code;
// a status-derived fallback keeps the original status, so a handler that
// deliberately chose 400 over 422 is not silently overridden.
func Canonical(code apperrors.Code, status int) (apperrors.Code, int, apperrors.Code) {
	if s, ok := Section63[code]; ok {
		if s < 400 {
			return code, status, ""
		}
		return code, s, ""
	}
	if s, ok := AppendixC[code]; ok {
		return code, s, ""
	}
	if alias, ok := section63Alias[code]; ok {
		s, inCatalogue := Section63[alias]
		if !inCatalogue {
			s = AppendixC[alias]
		}
		if s < 400 || isGeneric(code) {
			// Generic shared codes keep the status the handler chose; a 2xx
			// catalogue status is never forced onto an error envelope.
			s = status
		}
		return alias, s, code
	}
	return statusFallback(status), status, code
}

func isGeneric(code apperrors.Code) bool {
	switch code {
	case apperrors.CodeBadRequest, apperrors.CodeValidationFailed, apperrors.CodeUnauthorized,
		apperrors.CodeNotFound, apperrors.CodeConflict, apperrors.CodeRateLimited, apperrors.CodeUnavailable:
		return true
	}
	return false
}

// InCatalogue reports whether code is a Section 63 or Appendix C code.
func InCatalogue(code apperrors.Code) bool {
	_, a := Section63[code]
	_, b := AppendixC[code]
	return a || b
}
