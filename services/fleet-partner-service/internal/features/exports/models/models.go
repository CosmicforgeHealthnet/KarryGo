// Package models defines the Section 25D generic asynchronous export
// framework: a typed job that a registered dataset adapter fills in, with its
// output stored at Media exactly like every other file this service points
// at rather than owns.
package models

import "time"

// Job statuses. PENDING is the only status a caller may create; every other
// transition is worker- or download-driven.
const (
	StatusPending    = "PENDING"
	StatusRunning    = "RUNNING"
	StatusReady      = "READY"
	StatusFailed     = "FAILED"
	StatusExpired    = "EXPIRED"
	StatusCancelled  = "CANCELLED"
	StatusDeadLetter = "DEAD_LETTER"
)

// ExportType is the registered dataset an export job draws from. The set
// recognized by the database CHECK constraint is widened by a new migration
// each time an adapter is registered — the same pattern document categories
// and owner types already use in this service.
const (
	TypeOrders              = "ORDERS"
	TypeShipments           = "SHIPMENTS"
	TypeProvidersWorkforce  = "PROVIDERS_WORKFORCE"
	TypeAssetsMaintenance   = "ASSETS_MAINTENANCE"
	TypeWarehouseInventory  = "WAREHOUSE_INVENTORY"
	TypeComplianceIncidents = "COMPLIANCE_INCIDENTS"
	TypeInvoicesReceivables = "INVOICES_RECEIVABLES"
	TypeFulfilmentOrders    = "FULFILMENT_ORDERS"
	TypeSupportCases        = "SUPPORT_CASE_PROJECTIONS"
	// TypePrivacySubject is one privacy subject's organization-held personal
	// data, generated only by an approved privacy EXPORT request (W5).
	TypePrivacySubject = "PRIVACY_SUBJECT"
	// TypeAuditEvents is the organization's audit log (spec 64.3).
	TypeAuditEvents = "AUDIT_EVENTS"
)

// validExportTypes is the Go-side mirror of the migration's CHECK constraint.
var validExportTypes = map[string]bool{
	TypeOrders: true, TypeShipments: true, TypeProvidersWorkforce: true,
	TypeAssetsMaintenance: true, TypeWarehouseInventory: true,
	TypeComplianceIncidents: true, TypeInvoicesReceivables: true,
	TypeFulfilmentOrders: true, TypeSupportCases: true,
	TypePrivacySubject: true, TypeAuditEvents: true,
}

// systemOnlyExportTypes cannot be requested through POST /exports: they are
// produced by a workflow that already carries its own approval (a privacy
// EXPORT request is reviewed by a second person before it runs).
var systemOnlyExportTypes = map[string]bool{TypePrivacySubject: true}

// SystemOnlyExportType reports whether only a workflow may create the type.
func SystemOnlyExportType(exportType string) bool { return systemOnlyExportTypes[exportType] }

// ShortLivedExportTypes are downloadable for at most ShortLivedTTLHours,
// whatever the deployment's general export retention.
var shortLivedExportTypes = map[string]bool{TypePrivacySubject: true, TypeAuditEvents: true}

// ShortLivedTTLHours bounds the life of a short-lived export.
const ShortLivedTTLHours = 24

// ShortLivedExportType reports whether the type's file is short-lived.
func ShortLivedExportType(exportType string) bool { return shortLivedExportTypes[exportType] }

// ValidExportType reports whether the type is one this service recognizes.
// A registered Exporter is a separate, additional requirement — recognizing
// the type does not by itself mean an adapter is wired to serve it.
func ValidExportType(exportType string) bool { return validExportTypes[exportType] }

// sensitiveExportTypes are the categories spec 55.2/56.2/64.1 call "sensitive
// exports": creating, replaying or downloading one requires a fresh step-up.
// The spec does not enumerate them, so the rule applied is the data each
// dataset carries: personal data about the organization's own people
// (PROVIDERS_WORKFORCE), financial records (INVOICES_RECEIVABLES), safety and
// compliance case records (COMPLIANCE_INCIDENTS) and customer support cases
// (SUPPORT_CASE_PROJECTIONS). Operational datasets (orders, shipments,
// assets, inventory, fulfilment orders) are not sensitive categories; they
// still require the export permission.
var sensitiveExportTypes = map[string]bool{
	TypeProvidersWorkforce:  true,
	TypeInvoicesReceivables: true,
	TypeComplianceIncidents: true,
	TypeSupportCases:        true,
	TypePrivacySubject:      true,
	TypeAuditEvents:         true,
}

// SensitiveExportType reports whether exporting the type requires step-up.
func SensitiveExportType(exportType string) bool { return sensitiveExportTypes[exportType] }

// Formats. CSV is the only one implemented; the column is future-proofed for
// a second format without a schema change.
const FormatCSV = "CSV"

func ValidFormat(format string) bool { return format == FormatCSV }

// nonTerminalStatuses is what the worker's claim query looks for.
var nonTerminalStatuses = map[string]bool{StatusPending: true, StatusRunning: true}

// Terminal reports whether the job has reached a state no further worker
// action can move it out of.
func (j Job) Terminal() bool { return !nonTerminalStatuses[j.Status] }

// Job is one export request and its outcome.
type Job struct {
	ID                 string
	OrganizationID     string
	BranchID           string
	ExportType         string
	Format             string
	FilterSnapshot     JSONMap
	RequestedColumns   []string
	Status             string
	RequestFingerprint string
	IdempotencyKey     string
	SourceCutoffAt     *time.Time
	MediaFileID        string
	RowCount           int
	ExpiresAt          *time.Time
	CreatedBy          string
	Version            int64
	CreatedAt          time.Time
	UpdatedAt          time.Time
	CompletedAt        *time.Time
	CancelledAt        *time.Time
	LeaseOwner         string
	LeaseExpiresAt     *time.Time
	Attempts           int
	LastErrorCode      string
}

// Downloadable reports whether a caller may currently obtain the file: ready,
// not expired, and no download is issued for a stale reference to a media
// object that expiry has already superseded.
func (j Job) Downloadable(now time.Time) bool {
	if j.Status != StatusReady {
		return false
	}
	if j.ExpiresAt != nil && !now.Before(*j.ExpiresAt) {
		return false
	}
	return j.MediaFileID != ""
}

// Attempt is one immutable worker outcome, mirroring bulk imports' attempt
// history.
type Attempt struct {
	ID             string
	OrganizationID string
	ExportID       string
	Attempt        int
	Outcome        string
	SafeErrorCode  string
	OccurredAt     time.Time
}

// JSONMap is a shallow string-keyed filter/metadata bag. It is cloned on
// read and write so a caller mutating the map it passed in cannot reach back
// into a stored job, and a stored job cannot be mutated through a view handed
// to a caller.
type JSONMap map[string]any

func (m JSONMap) Clone() JSONMap {
	if m == nil {
		return JSONMap{}
	}
	clone := make(JSONMap, len(m))
	for k, v := range m {
		clone[k] = v
	}
	return clone
}

// DatasetPermissions are the owning domain's read permissions an export of
// this type additionally needs, so the broad exports.manage capability is
// never a side door around them.
func DatasetPermissions(exportType string) []string {
	switch exportType {
	case TypeComplianceIncidents:
		return []string{"compliance.read", "incidents.read"}
	case TypeInvoicesReceivables:
		return []string{"invoices.read", "receivables.read"}
	case TypeFulfilmentOrders:
		return []string{"fulfilment.read"}
	case TypeSupportCases:
		return []string{"support.read"}
	case TypeAuditEvents:
		return []string{"audit.read"}
	default:
		return nil
	}
}

// RequiredPermissions is every permission a person must hold, at the job's
// branch, for an export of this type to be generated for them: the export
// capability itself plus the dataset's own read permissions.
func RequiredPermissions(exportType string) []string {
	return append([]string{"exports.manage"}, DatasetPermissions(exportType)...)
}
