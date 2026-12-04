package models

// Privacy execution (spec 56, W5). The registry below is the complete list of
// organization-held personal data Fleet keeps about each privacy subject, and
// what an erasure does to each field. Anything not listed is either not
// personal data held by the organization (the provider's platform identity
// belongs to the provider service; money belongs to payment-wallet) or is a
// record that must be retained (financial, payroll, safety, incident, trip
// execution and audit records), which an erasure never touches.

// ErasureProtectedClasses are retention classes a privacy erasure must never alter. Erasing them
// would destroy records the organization is legally or contractually bound
// to keep; the completion report lists them as retained.
var ErasureProtectedClasses = map[string]bool{
	"FINANCIAL": true, "PAYROLL": true, "SAFETY_EVIDENCE": true, "INCIDENT_EVIDENCE": true,
	"COMPLIANCE": true, "TRIP_EXECUTION": true, "AUDIT": true, "LEGAL_HOLD": true,
}

// RetainedRecordCategories is reported on every erasure: the categories that
// stay intact by policy, with the reason.
var RetainedRecordCategories = map[string]string{
	"audit_records":        "AUDIT: append-only evidence of who did what",
	"financial_records":    "FINANCIAL/PAYROLL: invoices, settlements, payroll and wallet records",
	"safety_records":       "SAFETY_EVIDENCE/INCIDENT_EVIDENCE: incidents, claims and safety notes",
	"trip_execution":       "TRIP_EXECUTION: assignments, trips and proof records",
	"platform_identity":    "owned by the provider/identity service, not by the organization",
	"security_event_store": "AUDIT: hashed security evidence only",
}

// ErasureField is one field an erasure rewrites. Expression is a constant
// SQL expression (it may reference the row's own id), never user input.
type ErasureField struct {
	Field      string
	Expression string
}

// PrivacyTarget is one table holding a subject's organization-held data.
type PrivacyTarget struct {
	SubjectType    string
	Table          string
	Category       string
	SubjectColumn  string
	ExportColumns  []string
	Erase          []ErasureField
	RetentionClass string
}

// PrivacyTargets lists every target by subject type.
var PrivacyTargets = []PrivacyTarget{
	{SubjectType: "PROVIDER", Table: "fleet_partner_organization_provider_memberships", Category: "membership", SubjectColumn: "id",
		ExportColumns: []string{"employee_number", "relationship_type", "employment_type", "status", "joined_at", "removed_at"},
		Erase:         []ErasureField{{"employee_number", "NULL"}}, RetentionClass: "PROVIDER_RECORD"},
	{SubjectType: "PROVIDER", Table: "fleet_partner_workforce_profiles", Category: "workforce_profile", SubjectColumn: "membership_id",
		ExportColumns: []string{"employee_number", "role", "start_date", "end_date", "status"},
		Erase:         []ErasureField{{"employee_number", "'erased-' || id"}}, RetentionClass: "PROVIDER_RECORD"},
	{SubjectType: "PROVIDER", Table: "fleet_partner_provider_invitations", Category: "invitation", SubjectColumn: "membership_id",
		ExportColumns: []string{"legal_name", "email_normalized", "phone_e164", "status", "created_at"},
		Erase: []ErasureField{{"legal_name", "'Erased provider'"}, {"email_normalized", "'erased-' || id || '@erased.invalid'"},
			{"phone_e164", "''"}}, RetentionClass: "PROVIDER_RECORD"},
	{SubjectType: "PROVIDER", Table: "fleet_partner_leave_records", Category: "leave", SubjectColumn: "membership_id",
		ExportColumns: []string{"leave_type", "start_at", "end_at", "reason", "status"},
		Erase:         []ErasureField{{"reason", "''"}}, RetentionClass: "PROVIDER_RECORD"},
	{SubjectType: "CUSTOMER", Table: "fleet_partner_customer_contacts", Category: "customer_contact", SubjectColumn: "id",
		ExportColumns: []string{"full_name", "role_title", "normalized_email", "normalized_phone", "preferred_channel", "consent_status", "status"},
		Erase: []ErasureField{{"full_name", "'Erased contact'"}, {"role_title", "''"}, {"normalized_email", "NULL"},
			{"normalized_phone", "NULL"}, {"status", "'ARCHIVED'"}}, RetentionClass: "CUSTOMER_RECORD"},
	{SubjectType: "ORGANIZATION_USER", Table: "fleet_partner_organization_users", Category: "organization_user", SubjectColumn: "id",
		ExportColumns: []string{"full_name", "job_title", "status", "activated_at", "ended_at"},
		Erase:         []ErasureField{{"full_name", "'Erased user'"}, {"job_title", "NULL"}}, RetentionClass: "OPERATIONAL"},
	{SubjectType: "ORGANIZATION_USER", Table: "fleet_partner_organization_staff_invitations", Category: "staff_invitation", SubjectColumn: "organization_user_id",
		ExportColumns: []string{"full_name", "email_normalized", "phone_e164", "status", "created_at"},
		Erase: []ErasureField{{"full_name", "'Erased user'"}, {"email_normalized", "'erased-' || id || '@erased.invalid'"},
			{"phone_e164", "''"}, {"email_bidx", "NULL"}}, RetentionClass: "OPERATIONAL"},
}

// TargetsFor returns the targets of one subject type.
func TargetsFor(subjectType string) []PrivacyTarget {
	var out []PrivacyTarget
	for _, t := range PrivacyTargets {
		if t.SubjectType == subjectType {
			out = append(out, t)
		}
	}
	return out
}

// Execution statuses of a privacy request.
const (
	ExecutionNotRequired = "NOT_REQUIRED"
	ExecutionQueued      = "QUEUED"
	ExecutionRunning     = "RUNNING"
	ExecutionSucceeded   = "SUCCEEDED"
	ExecutionFailed      = "FAILED"
)

// ExecutableRequestTypes are executed by the privacy worker once approved;
// RECTIFICATION and RESTRICTION stay operator-completed.
var ExecutableRequestTypes = map[string]bool{"EXPORT": true, "ERASURE": true}

// SubjectDataRow is one exported field of a subject.
type SubjectDataRow struct {
	Category, RecordID, Field, Value string
}

// ClaimedPrivacyRequest is a request the worker leased.
type ClaimedPrivacyRequest struct {
	ID, OrganizationID, RequestType, SubjectType, SubjectReference string
	Attempts                                                       int
	Version                                                        int64
}

// ErasureAction is one recorded field outcome.
type ErasureAction struct {
	Table, Field, RecordID, RetentionClass, Action, Reason string
}
