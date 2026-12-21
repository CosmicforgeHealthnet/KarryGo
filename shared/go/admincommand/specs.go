package admincommand

import "cosmicforge/logistics/shared/go/adminowner"

// Parameter kinds. Each one is a bounded, closed shape; there is no generic
// "value" or JSON parameter that could carry an arbitrary state.
const (
	ParamEnum = "ENUM"
	ParamUUID = "UUID"
	ParamRef  = "REF"
	ParamDate = "DATE"
	ParamUint = "UINT"
	ParamText = "TEXT"
	// ParamTextBlock is TEXT that may also contain line breaks and tabs, up
	// to MaxTextBlock bytes. It exists for owner-authored documents (campaign
	// terms and conditions) that a single 512-byte line cannot carry. The
	// whole command body stays within the 16 KiB envelope limit.
	ParamTextBlock = "TEXT_BLOCK"
)

// MaxTextBlock bounds a ParamTextBlock value.
const MaxTextBlock = 6000

// VersionOf names the entity whose version ExpectedVersion fences.
const (
	VersionSubject = "SUBJECT" // the subject's administrative standing
	VersionCase    = "CASE"    // the case named by case_ref (0 = create)
)

type ParamSpec struct {
	Kind     string
	Enum     []string
	Required bool
	Max      int
}
type ActionSpec struct {
	SubjectKinds     []string
	Params           map[string]ParamSpec
	RequiresCase     bool
	RequiresApproval bool
	VersionOf        string
}

// Spec is one owner's fixed command dictionary. Subject kinds are always
// existing enrolled resource kinds, so command authority is resolved from the
// same independently signed owner context as reads; the owner's own binding
// contract for that kind must match before the command contract applies.
type Spec struct {
	// Domain is the Bridge route domain; Segment, when set, is the owner's
	// own private route segment (Fleet serves /internal/fleet-partner/v1).
	Owner, Domain, Segment, Contract string
	Capability, ReadCapability       string
	ApproveCapability                string
	Actions                          map[string]ActionSpec
}

func (s Spec) Path() string {
	segment := s.Domain
	if s.Segment != "" {
		segment = s.Segment
	}
	return "/internal/" + segment + "/v1/admin/commands"
}

// SubjectContract is the owner's existing resource contract for a kind.
func (s Spec) SubjectContract(kind string) (string, bool) {
	profile, ok := adminowner.ForOwner(s.Owner)
	if !ok {
		return "", false
	}
	d, ok := profile.Definitions[kind]
	return d.SourceContract, ok
}

// SubjectKinds is every kind the dictionary can address.
func (s Spec) SubjectKinds() []string {
	seen := map[string]bool{}
	var out []string
	for _, a := range s.Actions {
		for _, k := range a.SubjectKinds {
			if !seen[k] {
				seen[k] = true
				out = append(out, k)
			}
		}
	}
	return out
}

func enum(required bool, values ...string) ParamSpec {
	return ParamSpec{Kind: ParamEnum, Enum: values, Required: required}
}
func kinds(values ...string) []string { return values }

var dateReq = ParamSpec{Kind: ParamDate, Required: true}
var dateOpt = ParamSpec{Kind: ParamDate}
var refOpt = ParamSpec{Kind: ParamRef}
var refReq = ParamSpec{Kind: ParamRef, Required: true}
var noteOpt = ParamSpec{Kind: ParamText, Max: 280}

func Specs() []Spec {
	severity := enum(true, "LOW", "MEDIUM", "HIGH", "CRITICAL")
	// HQ-approved booking cancellation: recorded in the owner's ledger, then
	// executed through the owner's own cancel path, so any held escrow is
	// refunded by payment-wallet's normal refund process.
	cancelBooking := func(subjects ...string) ActionSpec {
		return ActionSpec{SubjectKinds: subjects, Params: map[string]ParamSpec{"reason": enum(true, "CUSTOMER_REQUEST", "SAFETY_CONCERN", "FRAUD_SIGNAL", "OPERATIONS_DIRECTED", "DUPLICATE_BOOKING")}, RequiresApproval: true, VersionOf: VersionSubject}
	}
	accountReason := enum(true, "SAFETY_CONCERN", "CONDUCT", "FRAUD_SIGNAL", "DOCUMENT_LAPSE", "REGULATORY_ORDER")
	return append([]Spec{
		{
			Owner: "customer-service", Domain: "customer", Contract: "customer.admin-command.v1",
			Capability: "customer.admin.command.execute", ReadCapability: "customer.admin.command.read", ApproveCapability: "customer.admin.command.approve",
			Actions: map[string]ActionSpec{
				"RESTRICT_ACCOUNT":        {SubjectKinds: kinds("customers"), Params: map[string]ParamSpec{"restriction": enum(true, "LOGIN_BLOCKED", "BOOKING_HOLD")}, RequiresApproval: true, VersionOf: VersionSubject},
				"LIFT_RESTRICTION":        {SubjectKinds: kinds("customers"), RequiresApproval: true, VersionOf: VersionSubject},
				"REQUIRE_REMEDIATION":     {SubjectKinds: kinds("customers"), Params: map[string]ParamSpec{"remediation": enum(true, "REVERIFY_CONTACT", "RESET_SESSIONS", "PROFILE_CORRECTION")}, VersionOf: VersionSubject},
				"COMPLETE_REMEDIATION":    {SubjectKinds: kinds("customers"), Params: map[string]ParamSpec{"evidence_ref": refOpt}, VersionOf: VersionSubject},
				"OPEN_PRIVACY_REQUEST":    {SubjectKinds: kinds("customers"), RequiresCase: true, Params: map[string]ParamSpec{"request_type": enum(true, "ACCESS_EXPORT", "ERASURE", "RECTIFICATION", "CONSENT_WITHDRAWAL", "RESTRICT_PROCESSING"), "channel": enum(true, "IN_APP", "EMAIL", "SUPPORT", "REGULATOR"), "received_on": dateReq}, VersionOf: VersionCase},
				"ACCEPT_PRIVACY_REQUEST":  {SubjectKinds: kinds("customers"), RequiresCase: true, Params: map[string]ParamSpec{"due_on": dateReq}, VersionOf: VersionCase},
				"FULFIL_PRIVACY_REQUEST":  {SubjectKinds: kinds("customers"), RequiresCase: true, Params: map[string]ParamSpec{"evidence_ref": refReq}, RequiresApproval: true, VersionOf: VersionCase},
				"REJECT_PRIVACY_REQUEST":  {SubjectKinds: kinds("customers"), RequiresCase: true, Params: map[string]ParamSpec{"rejection": enum(true, "IDENTITY_UNVERIFIED", "LEGAL_HOLD", "DUPLICATE", "OUT_OF_SCOPE")}, RequiresApproval: true, VersionOf: VersionCase},
				"RECORD_SUPPORT_DECISION": {SubjectKinds: kinds("customers"), RequiresCase: true, Params: map[string]ParamSpec{"decision": enum(true, "ACCOUNT_STANDING_CONFIRMED", "GOODWILL_ACKNOWLEDGED", "ESCALATED_TO_RESTRICTION_REVIEW", "NO_ACCOUNT_ACTION"), "note": noteOpt}, VersionOf: VersionCase},
			},
		},
		{
			Owner: "driver-taxi-service", Domain: "taxi", Contract: "taxi.admin-command.v1",
			Capability: "taxi.admin.command.execute", ReadCapability: "taxi.admin.command.read", ApproveCapability: "taxi.admin.command.approve",
			Actions: map[string]ActionSpec{
				"OPEN_INCIDENT":             {SubjectKinds: kinds("providers", "vehicles", "independent-rides"), RequiresCase: true, Params: map[string]ParamSpec{"category": enum(true, "SAFETY", "CONDUCT", "VEHICLE_CONDITION", "DOCUMENT", "FRAUD_SIGNAL", "SERVICE_QUALITY"), "severity": severity, "occurred_on": dateReq}, VersionOf: VersionCase},
				"START_REMEDIATION":         {SubjectKinds: kinds("providers", "vehicles", "independent-rides"), RequiresCase: true, Params: map[string]ParamSpec{"remediation": enum(true, "RETRAINING", "DOCUMENT_RESUBMISSION", "VEHICLE_REPAIR", "WARNING_ISSUED"), "due_on": dateReq}, VersionOf: VersionCase},
				"RESOLVE_INCIDENT":          {SubjectKinds: kinds("providers", "vehicles", "independent-rides"), RequiresCase: true, Params: map[string]ParamSpec{"resolution": enum(true, "REMEDIATED", "NO_FINDING", "ESCALATED_TO_RESTRICTION")}, VersionOf: VersionCase},
				"CLOSE_INCIDENT":            {SubjectKinds: kinds("providers", "vehicles", "independent-rides"), RequiresCase: true, VersionOf: VersionCase},
				"RECORD_DOCUMENT_DECISION":  {SubjectKinds: kinds("providers", "vehicles"), Params: map[string]ParamSpec{"document": enum(true, "DRIVER_LICENSE", "VEHICLE_REGISTRATION", "INSURANCE", "ROADWORTHINESS"), "decision": enum(true, "VERIFIED", "REJECTED", "EXPIRED"), "expires_on": dateOpt, "evidence_ref": refOpt}, VersionOf: VersionSubject},
				"REQUEST_REVERIFICATION":    {SubjectKinds: kinds("providers", "vehicles"), Params: map[string]ParamSpec{"document": enum(true, "DRIVER_LICENSE", "VEHICLE_REGISTRATION", "INSURANCE", "ROADWORTHINESS")}, VersionOf: VersionSubject},
				"RESTRICT_PROVIDER":         {SubjectKinds: kinds("providers"), Params: map[string]ParamSpec{"restriction": enum(true, "SUSPEND_ONLINE", "NO_NEW_ASSIGNMENTS")}, RequiresApproval: true, VersionOf: VersionSubject},
				"LIFT_PROVIDER_RESTRICTION": {SubjectKinds: kinds("providers"), RequiresApproval: true, VersionOf: VersionSubject},
				"RESTRICT_VEHICLE":          {SubjectKinds: kinds("vehicles"), Params: map[string]ParamSpec{"restriction": enum(true, "OUT_OF_SERVICE")}, RequiresApproval: true, VersionOf: VersionSubject},
				"LIFT_VEHICLE_RESTRICTION":  {SubjectKinds: kinds("vehicles"), RequiresApproval: true, VersionOf: VersionSubject},
				"CANCEL_BOOKING":            cancelBooking("independent-rides"),
			},
		},
		{
			Owner: "driver-dispatch-delivery-service", Domain: "dispatch", Contract: "dispatch.admin-command.v1",
			Capability: "dispatch.admin.command.execute", ReadCapability: "dispatch.admin.command.read", ApproveCapability: "dispatch.admin.command.approve",
			Actions: map[string]ActionSpec{
				"RETRY_INCIDENT_RECOVERY":    {SubjectKinds: kinds("incidents"), VersionOf: VersionSubject},
				"ESCALATE_INCIDENT_RECOVERY": {SubjectKinds: kinds("incidents"), Params: map[string]ParamSpec{"escalation": enum(true, "OPERATIONS_REVIEW", "SAFETY_REVIEW")}, VersionOf: VersionSubject},
				"REQUEST_REASSIGNMENT":       {SubjectKinds: kinds("missions"), Params: map[string]ParamSpec{"reason": enum(true, "PROVIDER_UNRESPONSIVE", "PROVIDER_UNSAFE", "VEHICLE_FAILURE", "OPERATIONS_DIRECTED")}, RequiresApproval: true, VersionOf: VersionSubject},
				"RETRY_RETURN_ASSIGNMENT":    {SubjectKinds: kinds("returns"), VersionOf: VersionSubject},
				"REQUEST_DELIVERY_REPLAN":    {SubjectKinds: kinds("delivery-recoveries"), Params: map[string]ParamSpec{"replan": enum(true, "RESCHEDULE_ATTEMPT", "RETURN_TO_SENDER")}, RequiresApproval: true, VersionOf: VersionSubject},
				// Account standing of an active rider. Verification decisions
				// (approve, reject, suspend verification) stay with the HQ
				// verification inbox in verification-compliance-service.
				"SUSPEND_RIDER":   {SubjectKinds: kinds("riders"), Params: map[string]ParamSpec{"reason": accountReason}, RequiresApproval: true, VersionOf: VersionSubject},
				"REINSTATE_RIDER": {SubjectKinds: kinds("riders"), RequiresApproval: true, VersionOf: VersionSubject},
				"CANCEL_BOOKING":  cancelBooking("bookings"),
			},
		},
		{
			Owner: "driver-hauling-service", Domain: "hauling", Contract: "hauling.admin-command.v1",
			Capability: "hauling.admin.command.execute", ReadCapability: "hauling.admin.command.read", ApproveCapability: "hauling.admin.command.approve",
			Actions: map[string]ActionSpec{
				"RECORD_INSPECTION":            {SubjectKinds: kinds("trucks"), RequiresCase: true, Params: map[string]ParamSpec{"inspection_kind": enum(true, "ROADWORTHINESS", "CARGO_BAY", "REFRIGERATION", "LIFTING_EQUIPMENT", "SAFETY_EQUIPMENT"), "performed_on": dateReq, "media_object_id": ParamSpec{Kind: ParamUUID}}, VersionOf: VersionCase},
				"ATTACH_INSPECTION_EVIDENCE":   {SubjectKinds: kinds("trucks"), RequiresCase: true, Params: map[string]ParamSpec{"media_object_id": ParamSpec{Kind: ParamUUID, Required: true}}, VersionOf: VersionCase},
				"CONCLUDE_INSPECTION":          {SubjectKinds: kinds("trucks"), RequiresCase: true, Params: map[string]ParamSpec{"conclusion": enum(true, "PASS", "FAIL", "CONDITIONAL"), "valid_until": dateOpt}, RequiresApproval: true, VersionOf: VersionCase},
				"RECORD_CARGO_SUITABILITY":     {SubjectKinds: kinds("booking-cargo-inputs"), Params: map[string]ParamSpec{"decision": enum(true, "SUITABLE", "UNSUITABLE", "SUITABLE_WITH_REMEDIATION"), "truck_id": ParamSpec{Kind: ParamUUID, Required: true}}, VersionOf: VersionSubject},
				"COMPLETE_CARGO_REMEDIATION":   {SubjectKinds: kinds("booking-cargo-inputs"), Params: map[string]ParamSpec{"evidence_ref": refReq}, VersionOf: VersionSubject},
				"RESTRICT_TRUCK":               {SubjectKinds: kinds("trucks"), Params: map[string]ParamSpec{"reason": enum(true, "INSPECTION_FAILED", "SAFETY_CONCERN", "DOCUMENT_LAPSE")}, RequiresApproval: true, VersionOf: VersionSubject},
				"LIFT_TRUCK_RESTRICTION":       {SubjectKinds: kinds("trucks"), RequiresApproval: true, VersionOf: VersionSubject},
				"RESTRICT_PROVIDER":            {SubjectKinds: kinds("providers"), Params: map[string]ParamSpec{"reason": enum(true, "SAFETY_CONCERN", "DOCUMENT_LAPSE", "CONDUCT")}, RequiresApproval: true, VersionOf: VersionSubject},
				"LIFT_PROVIDER_RESTRICTION":    {SubjectKinds: kinds("providers"), RequiresApproval: true, VersionOf: VersionSubject},
				"REQUEST_RECOVERY_REPLACEMENT": {SubjectKinds: kinds("recoveries"), Params: map[string]ParamSpec{"replacement_provider_id": ParamSpec{Kind: ParamUUID, Required: true}, "replacement_truck_id": ParamSpec{Kind: ParamUUID, Required: true}}, RequiresApproval: true, VersionOf: VersionSubject},
				// case_ref names the CONCLUDED modern inspection the recorded
				// opaque legacy inspection_ref is mapped to (exact match only).
				"LINK_LEGACY_INSPECTION_REFERENCE": {SubjectKinds: kinds("product-eligibility"), RequiresCase: true, Params: map[string]ParamSpec{"legacy_inspection_ref": refReq}, VersionOf: VersionSubject},
				"CANCEL_BOOKING":                   cancelBooking("missions"),
			},
		},
		{
			// Fleet's native private route segment is /internal/fleet-partner/v1.
			Owner: "fleet-partner-service", Domain: "fleet", Segment: "fleet-partner", Contract: "fleet.admin-command.v1",
			Capability: "fleet.admin.command.execute", ReadCapability: "fleet.admin.command.read", ApproveCapability: "fleet.admin.command.approve",
			Actions: map[string]ActionSpec{
				"OPEN_INVESTIGATION":  {SubjectKinds: kinds("shipments", "private-assignments", "execution-links", "organizations", "assets", "contracts", "incidents", "route-plans", "route-optimizations", "sla-measurements"), RequiresCase: true, Params: map[string]ParamSpec{"category": enum(true, "CARGO_DAMAGE", "CARGO_LOSS", "SAFETY", "CONDUCT", "SERVICE_FAILURE", "ONBOARDING", "ASSET_COMPLIANCE", "CONTRACT_EXPIRY", "CORPORATE_INCIDENT", "ROUTE_PLANNING", "SLA_BREACH"), "severity": severity, "occurred_on": dateReq}, VersionOf: VersionCase},
				"RECORD_FINDING":      {SubjectKinds: kinds("shipments", "private-assignments", "execution-links", "organizations", "assets", "contracts", "incidents", "route-plans", "route-optimizations", "sla-measurements"), RequiresCase: true, Params: map[string]ParamSpec{"finding": enum(true, "SUBSTANTIATED", "UNSUBSTANTIATED", "INCONCLUSIVE"), "note": noteOpt}, VersionOf: VersionCase},
				"CLOSE_INVESTIGATION": {SubjectKinds: kinds("shipments", "private-assignments", "execution-links", "organizations", "assets", "contracts", "incidents", "route-plans", "route-optimizations", "sla-measurements"), RequiresCase: true, Params: map[string]ParamSpec{"closure": enum(true, "RESOLVED", "REFERRED_TO_OWNER", "NO_FURTHER_ACTION")}, RequiresApproval: true, VersionOf: VersionCase},
				// Corporate Logistics spec 60.7: platform emergency restriction of
				// a company, its lift, and an audit export, each recorded on the
				// investigation case that justifies it and approved by a second
				// person. The restriction blocks new work only; it never removes a
				// provider's response to work already presented.
				"RESTRICT_ORGANIZATION":         {SubjectKinds: kinds("organizations"), RequiresCase: true, Params: map[string]ParamSpec{"reason": enum(true, "SAFETY_CONCERN", "COMPLIANCE_LAPSE", "FRAUD_SIGNAL", "REGULATORY_ORDER")}, RequiresApproval: true, VersionOf: VersionCase},
				"LIFT_ORGANIZATION_RESTRICTION": {SubjectKinds: kinds("organizations"), RequiresCase: true, RequiresApproval: true, VersionOf: VersionCase},
				"REQUEST_AUDIT_EXPORT":          {SubjectKinds: kinds("organizations"), RequiresCase: true, Params: map[string]ParamSpec{"period_start": dateReq, "period_end": dateReq}, RequiresApproval: true, VersionOf: VersionCase},
				// Organization staff and provider membership standing, through
				// Fleet's own staff and provider-membership state machines. The
				// subject's native row version is the version fence.
				"SUSPEND_MEMBERSHIP":   {SubjectKinds: kinds("organization-staff", "provider-memberships"), Params: map[string]ParamSpec{"reason": accountReason}, RequiresApproval: true, VersionOf: VersionSubject},
				"REINSTATE_MEMBERSHIP": {SubjectKinds: kinds("organization-staff", "provider-memberships"), RequiresApproval: true, VersionOf: VersionSubject},
			},
		},
	}, VendorSpec(), WalletSpec(), ReferralSpec(), SupportSpec(), VerificationSpec(), NotificationSpec(), PartnerSpec())
}

func ForOwner(owner string) (Spec, bool) {
	for _, s := range Specs() {
		if s.Owner == owner {
			return s, true
		}
	}
	return Spec{}, false
}
func ForDomain(domain string) (Spec, bool) {
	for _, s := range Specs() {
		if s.Domain == domain {
			return s, true
		}
	}
	return Spec{}, false
}
