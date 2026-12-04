// Package sealedcolumns is the single list of personal contact and precise
// location columns sealed at rest (spec 64.4, X2). Repositories use the
// location constants to seal and open values, the backfill derives its
// targets from Columns, and the section 28 inventory contract test checks
// the inventory against it.
package sealedcolumns

import "cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"

// Column is one sealed column. Location is its sealing context
// ("<table>.<column>"). IndexColumn/IndexKind name its blind index, if the
// column is searched by equality. Coordinates is true for a sealed
// latitude/longitude pair (Column is then the sealed text column).
type Column struct {
	Table, Column, IndexColumn, IndexKind string
	KeyColumns                            []string
	Coordinates                           bool
}

// Location is the sealing context of the column.
func (c Column) Location() string { return c.Table + "." + c.Column }

// Locations, by table.
const (
	IdentityEmail        = "fleet_partner_corporate_identities.email_normalized"
	IdentityEmailDisplay = "fleet_partner_corporate_identities.email_display"
	IdentityPhone        = "fleet_partner_corporate_identities.phone_e164"
	IdentityPhoneDisplay = "fleet_partner_corporate_identities.phone_display"

	ChallengeEmail = "fleet_partner_auth_otp_challenges.email_normalized"
	ChallengePhone = "fleet_partner_auth_otp_challenges.phone_e164"

	StaffInvitationName  = "fleet_partner_organization_staff_invitations.full_name"
	StaffInvitationEmail = "fleet_partner_organization_staff_invitations.email_normalized"
	StaffInvitationPhone = "fleet_partner_organization_staff_invitations.phone_e164"

	OrganizationUserName = "fleet_partner_organization_users.full_name"

	ProviderInvitationEmail = "fleet_partner_provider_invitations.email_normalized"
	ProviderInvitationPhone = "fleet_partner_provider_invitations.phone_e164"

	CustomerContactName  = "fleet_partner_customer_contacts.full_name"
	CustomerContactEmail = "fleet_partner_customer_contacts.normalized_email"
	CustomerContactPhone = "fleet_partner_customer_contacts.normalized_phone"

	RepresentativeName  = "fleet_partner_organization_authorized_representatives.full_name"
	RepresentativeEmail = "fleet_partner_organization_authorized_representatives.email"
	RepresentativePhone = "fleet_partner_organization_authorized_representatives.phone"

	TrackingLocation = "fleet_partner_tracking_projections.location_sealed"
	ProofLocation    = "fleet_partner_proof_records.location_sealed"
)

var id = []string{"id"}

// Columns lists every sealed column.
var Columns = []Column{
	{Table: "fleet_partner_corporate_identities", Column: "email_normalized", IndexColumn: "email_bidx", IndexKind: fieldcrypto.BlindIndexEmail, KeyColumns: id},
	{Table: "fleet_partner_corporate_identities", Column: "email_display", KeyColumns: id},
	{Table: "fleet_partner_corporate_identities", Column: "phone_e164", IndexColumn: "phone_bidx", IndexKind: fieldcrypto.BlindIndexPhone, KeyColumns: id},
	{Table: "fleet_partner_corporate_identities", Column: "phone_display", KeyColumns: id},
	{Table: "fleet_partner_auth_otp_challenges", Column: "email_normalized", KeyColumns: id},
	{Table: "fleet_partner_auth_otp_challenges", Column: "phone_e164", KeyColumns: id},
	{Table: "fleet_partner_organization_staff_invitations", Column: "full_name", KeyColumns: id},
	{Table: "fleet_partner_organization_staff_invitations", Column: "email_normalized", IndexColumn: "email_bidx", IndexKind: fieldcrypto.BlindIndexEmail, KeyColumns: id},
	{Table: "fleet_partner_organization_staff_invitations", Column: "phone_e164", KeyColumns: id},
	{Table: "fleet_partner_organization_users", Column: "full_name", KeyColumns: id},
	{Table: "fleet_partner_provider_invitations", Column: "email_normalized", KeyColumns: id},
	{Table: "fleet_partner_provider_invitations", Column: "phone_e164", KeyColumns: id},
	{Table: "fleet_partner_customer_contacts", Column: "full_name", KeyColumns: id},
	{Table: "fleet_partner_customer_contacts", Column: "normalized_email", KeyColumns: id},
	{Table: "fleet_partner_customer_contacts", Column: "normalized_phone", KeyColumns: id},
	{Table: "fleet_partner_organization_authorized_representatives", Column: "full_name", KeyColumns: id},
	{Table: "fleet_partner_organization_authorized_representatives", Column: "email", KeyColumns: id},
	{Table: "fleet_partner_organization_authorized_representatives", Column: "phone", KeyColumns: id},
	{Table: "fleet_partner_tracking_projections", Column: "location_sealed", KeyColumns: []string{"source_service", "canonical_trip_reference"}, Coordinates: true},
	{Table: "fleet_partner_proof_records", Column: "location_sealed", KeyColumns: id, Coordinates: true},
}

// Targets are the text-column backfill targets (coordinate pairs are
// backfilled by fieldcrypto.BackfillCoordinates).
func Targets() []fieldcrypto.Target {
	var out []fieldcrypto.Target
	for _, c := range Columns {
		if c.Coordinates {
			continue
		}
		out = append(out, fieldcrypto.Target{Table: c.Table, Column: c.Column, KeyColumns: c.KeyColumns, Text: true,
			Location: c.Location(), IndexColumn: c.IndexColumn, IndexKind: c.IndexKind, SkipEmpty: true})
	}
	return out
}

// CoordinateTargets are the sealed coordinate pairs.
func CoordinateTargets() []fieldcrypto.CoordinateTarget {
	var out []fieldcrypto.CoordinateTarget
	for _, c := range Columns {
		if c.Coordinates {
			out = append(out, fieldcrypto.CoordinateTarget{Table: c.Table, SealedColumn: c.Column, LatitudeColumn: "latitude",
				LongitudeColumn: "longitude", KeyColumns: c.KeyColumns, Location: c.Location()})
		}
	}
	return out
}
