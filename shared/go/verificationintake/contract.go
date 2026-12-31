// Package verificationintake is the one contract every KarryAm service uses to
// send a provider or vehicle verification request to
// verification-compliance-service, and to receive the decision back.
//
// The owner's words: every verification request goes to the HQ verification
// section, carrying where it comes from. So every request names its product
// (always "karryam"), the source service, the subject type and subject id, and
// optionally the organization the subject belongs to. Documents are references
// only (media object ids or URLs); no binary ever crosses this contract.
//
// Decisions are made in verification-compliance-service (and through it, by
// HQ staff via the admin bridge). They return to the owning service as signed
// DecisionEvents, which the owning service applies through its own state
// machine. The owning service never decides its own case.
package verificationintake

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"regexp"
	"sort"
	"strings"
	"time"
)

const (
	Product = "karryam"

	IntakeContract   = "verification.provider-intake.v1"
	DecisionContract = "verification.provider-decision.v1"

	// VerificationService is the only caller a decision callback is accepted from.
	VerificationService = "verification-compliance-service"

	// IntakePath is mounted on verification-compliance-service's API base.
	IntakePath = "/api/v1/verification-compliance/internal/provider-cases/cases"
)

// Subject types. COMPANY, VENDOR, VENDOR_BRANCH and BRAND are carried by the
// existing organization and vendor case families; the intake below accepts
// only the provider and vehicle types.
const (
	SubjectCompany       = "COMPANY"
	SubjectVendor        = "VENDOR"
	SubjectVendorBranch  = "VENDOR_BRANCH"
	SubjectBrand         = "BRAND"
	SubjectDispatchRider = "DISPATCH_RIDER"
	SubjectTaxiDriver    = "TAXI_DRIVER"
	SubjectTruckProvider = "TRUCK_PROVIDER"
	SubjectVehicle       = "VEHICLE"
)

// SubjectTypes is every origin label a case can carry.
func SubjectTypes() []string {
	return []string{SubjectCompany, SubjectVendor, SubjectVendorBranch, SubjectBrand, SubjectDispatchRider, SubjectTaxiDriver, SubjectTruckProvider, SubjectVehicle}
}

// Source services allowed to open provider/vehicle cases, and the subject
// types each may submit. A service can never submit a subject it does not own.
const (
	SourceDispatch = "driver-dispatch-delivery-service"
	SourceTaxi     = "driver-taxi-service"
	SourceHauling  = "driver-hauling-service"
)

var allowedSubjects = map[string][]string{
	SourceDispatch: {SubjectDispatchRider, SubjectVehicle},
	SourceTaxi:     {SubjectTaxiDriver, SubjectVehicle},
	SourceHauling:  {SubjectTruckProvider, SubjectVehicle},
}

// SourceMaySubmit reports whether a source service owns a subject type.
func SourceMaySubmit(source, subjectType string) bool {
	for _, s := range allowedSubjects[source] {
		if s == subjectType {
			return true
		}
	}
	return false
}

// Decisions HQ (through verification-compliance) can return.
const (
	DecisionApprove         = "APPROVE"
	DecisionReject          = "REJECT"
	DecisionRequestMoreInfo = "REQUEST_MORE_INFO"
	DecisionSuspend         = "SUSPEND"
)

// Case statuses of a provider/vehicle case.
const (
	StatusPendingReview    = "PENDING_REVIEW"
	StatusVerified         = "VERIFIED"
	StatusRejected         = "REJECTED"
	StatusMoreInfoRequired = "MORE_INFO_REQUIRED"
	StatusSuspended        = "SUSPENDED"
	StatusSuperseded       = "SUPERSEDED"
)

// Document is one reference. MediaObjectID or URL is required.
type Document struct {
	Kind          string `json:"kind"`
	MediaObjectID string `json:"media_object_id,omitempty"`
	URL           string `json:"url,omitempty"`
	ContentType   string `json:"content_type,omitempty"`
}

// IntakeRequest opens (or idempotently re-reads) one case.
type IntakeRequest struct {
	ContractVersion string     `json:"contract_version"`
	Product         string     `json:"product"`
	SourceService   string     `json:"source_service"`
	SubjectType     string     `json:"subject_type"`
	SubjectID       string     `json:"subject_id"`
	OrganizationID  string     `json:"organization_id,omitempty"`
	SubmissionRef   string     `json:"submission_ref"`
	IdempotencyKey  string     `json:"idempotency_key"`
	Documents       []Document `json:"documents"`
	SubmittedAt     time.Time  `json:"submitted_at"`
	// Applicant: who the case is about, for the reviewer. Not part of the
	// fingerprint, so a retry with refreshed details is still the same case.
	Applicant []ApplicantField `json:"applicant,omitempty"`
	// OwnerID: for a vehicle, the provider it belongs to (same source
	// service), so HQ shows it in that driver's or rider's profile. Not part
	// of the fingerprint.
	OwnerID string `json:"owner_id,omitempty"`
}

// IntakeResult is the case verification-compliance holds for the request.
type IntakeResult struct {
	CaseID        string `json:"case_id"`
	Status        string `json:"status"`
	SourceVersion int64  `json:"source_version"`
	Replayed      bool   `json:"replayed"`
}

// DecisionEvent is the signed callback body.
type DecisionEvent struct {
	ContractVersion string    `json:"contract_version"`
	EventID         string    `json:"event_id"`
	CaseID          string    `json:"case_id"`
	Product         string    `json:"product"`
	SourceService   string    `json:"source_service"`
	SubjectType     string    `json:"subject_type"`
	SubjectID       string    `json:"subject_id"`
	OrganizationID  string    `json:"organization_id,omitempty"`
	SubmissionRef   string    `json:"submission_ref"`
	Decision        string    `json:"decision"`
	Status          string    `json:"status"`
	ReasonCode      string    `json:"reason_code,omitempty"`
	SourceVersion   int64     `json:"source_version"`
	DecidedAt       time.Time `json:"decided_at"`
}

var ErrInvalid = errors.New("verificationintake: invalid request")

var refPattern = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._:@/-]{0,127}$`)
var tokenPattern = regexp.MustCompile(`^[A-Z][A-Z0-9_]{0,63}$`)

// Ref reports whether a value is a bounded opaque reference.
func Ref(value string) bool { return refPattern.MatchString(value) }

// Validate checks every field a source may set.
func (r IntakeRequest) Validate() error {
	if r.ContractVersion != IntakeContract || r.Product != Product || !SourceMaySubmit(r.SourceService, r.SubjectType) ||
		!Ref(r.SubjectID) || !Ref(r.SubmissionRef) || !Ref(r.IdempotencyKey) || r.SubmittedAt.IsZero() ||
		(r.OrganizationID != "" && !Ref(r.OrganizationID)) || (r.OwnerID != "" && !Ref(r.OwnerID)) || len(r.Documents) > 32 {
		return ErrInvalid
	}
	if r.IdempotencyKey != IdempotencyKey(r.SourceService, r.SubjectType, r.SubjectID, r.SubmissionRef) {
		return ErrInvalid
	}
	for _, d := range r.Documents {
		if !tokenPattern.MatchString(d.Kind) || (d.MediaObjectID == "" && d.URL == "") || len(d.URL) > 2048 ||
			(d.MediaObjectID != "" && !Ref(d.MediaObjectID)) || len(d.ContentType) > 128 {
			return ErrInvalid
		}
		// A reference is a media id or a storage URL/path the owning service
		// already holds. Executable and inline schemes are refused.
		lower := strings.ToLower(d.URL)
		if strings.ContainsAny(d.URL, " \t\r\n") || strings.HasPrefix(lower, "file:") || strings.HasPrefix(lower, "javascript:") || strings.HasPrefix(lower, "data:") {
			return ErrInvalid
		}
	}
	return nil
}

// Fingerprint binds the request content; the same key with different content
// is a conflict, never a silent overwrite.
func (r IntakeRequest) Fingerprint() string {
	docs := append([]Document(nil), r.Documents...)
	sort.Slice(docs, func(i, j int) bool {
		return docs[i].Kind+docs[i].MediaObjectID+docs[i].URL < docs[j].Kind+docs[j].MediaObjectID+docs[j].URL
	})
	h := sha256.New()
	for _, part := range []string{r.Product, r.SourceService, r.SubjectType, r.SubjectID, r.OrganizationID, r.SubmissionRef} {
		h.Write([]byte(part))
		h.Write([]byte{0})
	}
	for _, d := range docs {
		h.Write([]byte(d.Kind + "\x00" + d.MediaObjectID + "\x00" + d.URL + "\x00" + d.ContentType + "\x00"))
	}
	return hex.EncodeToString(h.Sum(nil))
}

// IdempotencyKey is deterministic per source + subject + submission, so a
// retried or re-swept submission can never open a second case.
func IdempotencyKey(source, subjectType, subjectID, submissionRef string) string {
	sum := sha256.Sum256([]byte(source + "\x00" + subjectType + "\x00" + subjectID + "\x00" + submissionRef))
	return "vi:" + hex.EncodeToString(sum[:16])
}

// Validate checks a decision event before it is applied.
func (e DecisionEvent) Validate() error {
	if e.ContractVersion != DecisionContract || e.Product != Product || !Ref(e.EventID) || !Ref(e.CaseID) ||
		!SourceMaySubmit(e.SourceService, e.SubjectType) || !Ref(e.SubjectID) || e.SourceVersion < 1 || e.DecidedAt.IsZero() {
		return ErrInvalid
	}
	switch e.Decision {
	case DecisionApprove:
		if e.Status != StatusVerified {
			return ErrInvalid
		}
	case DecisionReject:
		if e.Status != StatusRejected || e.ReasonCode == "" {
			return ErrInvalid
		}
	case DecisionRequestMoreInfo:
		if e.Status != StatusMoreInfoRequired || e.ReasonCode == "" {
			return ErrInvalid
		}
	case DecisionSuspend:
		if e.Status != StatusSuspended || e.ReasonCode == "" {
			return ErrInvalid
		}
	default:
		return ErrInvalid
	}
	if e.ReasonCode != "" && !tokenPattern.MatchString(e.ReasonCode) {
		return ErrInvalid
	}
	return nil
}

// NextStatus is the provider/vehicle case decision state machine. It is the
// single definition both verification-compliance (which decides) and tests
// use; an illegal transition is refused rather than coerced.
func NextStatus(current, decision string) (string, error) {
	switch decision {
	case DecisionApprove:
		if current == StatusPendingReview || current == StatusSuspended {
			return StatusVerified, nil
		}
	case DecisionReject:
		if current == StatusPendingReview || current == StatusMoreInfoRequired || current == StatusSuspended {
			return StatusRejected, nil
		}
	case DecisionRequestMoreInfo:
		if current == StatusPendingReview {
			return StatusMoreInfoRequired, nil
		}
	case DecisionSuspend:
		if current == StatusVerified {
			return StatusSuspended, nil
		}
	}
	return "", ErrIllegalTransition
}

var ErrIllegalTransition = errors.New("verificationintake: illegal decision for the case's current status")

// DecisionPaths are each source's decision ingress. They sit beside the
// existing certification ingress of each service.
func DecisionPaths() map[string]string {
	return map[string]string{
		SourceTaxi:     "/api/v1/taxi/internal/verification/decision-events",
		SourceDispatch: "/api/v1/internal/verification/decision-events",
		SourceHauling:  "/api/v1/hauling/internal/verification/decision-events",
	}
}
