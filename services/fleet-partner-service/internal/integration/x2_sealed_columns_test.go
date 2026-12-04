package integration_test

import (
	"context"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	authmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/auth/models"
	authrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/auth/repositories"
	crmmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/models"
	crmrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/repositories"
	governancerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/repositories"
	staffmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/models"
	staffrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/repositories"
	trackingmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/tracking/models"
	trackingrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/tracking/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// TestX2SealedContactAndLocationColumns covers spec 64.4 for personal
// contact and precise location columns: values are sealed at rest, found by
// equality through their blind index (case-insensitively for email), unique
// through the index, read back in clear; legacy plaintext rows stay readable
// and searchable until the in-service backfill seals them and fills their
// index; a person's coordinates are sealed as one pair (numeric columns
// NULL), including on append-only proof records; and a privacy export opens
// sealed values.
func TestX2SealedContactAndLocationColumns(t *testing.T) {
	pool := testPool(t)
	scope, _, customer := section2223Scope(t, pool)
	ctx := context.Background()
	org := scope.OrganizationID
	envelope := w5FieldKey(t)
	fieldcrypto.SetBlindIndexKey([]byte("x2-blind-index-test-key"))
	t.Cleanup(func() { fieldcrypto.SetBlindIndexKey(nil) })
	sealed := func(v string) bool { return strings.HasPrefix(v, "fce1.") }
	raw := func(query string, args ...any) string {
		t.Helper()
		var v string
		if err := pool.QueryRow(ctx, query, args...).Scan(&v); err != nil {
			t.Fatalf("%s: %v", query, err)
		}
		return v
	}

	// Identities: sealed, indexed, searchable, unique.
	identities := authrepos.NewIdentityRepository(pool)
	ada := &authmodels.Identity{EmailNormalized: "ada.x2@example.com", EmailDisplay: "Ada.X2@Example.com", PhoneE164: "+2348011112222", PhoneDisplay: "+234 801 111 2222"}
	if err := identities.Create(ctx, pool, ada); err != nil {
		t.Fatal(err)
	}
	for _, col := range []string{"email_normalized", "email_display", "phone_e164", "phone_display"} {
		if v := raw(`SELECT `+col+` FROM fleet_partner_corporate_identities WHERE id=$1`, ada.ID); !sealed(v) || strings.Contains(v, "ada") {
			t.Fatalf("%s stored as %q", col, v)
		}
	}
	if raw(`SELECT COALESCE(email_bidx,'') FROM fleet_partner_corporate_identities WHERE id=$1`, ada.ID) == "" {
		t.Fatal("email blind index missing")
	}
	found, err := identities.FindByEmail(ctx, nil, "ADA.X2@example.com")
	if err != nil || found.ID != ada.ID || found.EmailNormalized != "ada.x2@example.com" || found.PhoneDisplay != "+234 801 111 2222" {
		t.Fatalf("find by email = %+v %v", found, err)
	}
	if found, err := identities.FindByPhone(ctx, nil, "+2348011112222"); err != nil || found.ID != ada.ID {
		t.Fatalf("find by phone = %+v %v", found, err)
	}
	if err := identities.Create(ctx, pool, &authmodels.Identity{EmailNormalized: "ada.x2@example.com", EmailDisplay: "x", PhoneE164: "+2348019999999", PhoneDisplay: "x"}); err == nil {
		t.Fatal("a second identity with the same email must be refused by the blind-index unique index")
	}

	// A legacy plaintext row (written before sealing) stays searchable.
	legacyID := ids.New("cid")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_corporate_identities(id,email_normalized,email_display,phone_e164,phone_display,status,version,created_at,updated_at)
		VALUES($1,'legacy.x2@example.com','Legacy.X2@example.com','+2348033334444','+2348033334444','ACTIVE',1,now(),now())`, legacyID); err != nil {
		t.Fatal(err)
	}
	if found, err := identities.FindByEmail(ctx, nil, "legacy.x2@example.com"); err != nil || found.ID != legacyID {
		t.Fatalf("legacy row before backfill = %+v %v", found, err)
	}

	// Staff invitation, customer contact, tracking position.
	invitations := staffrepos.NewInvitationRepository(pool)
	invitation := &staffmodels.StaffInvitation{FullName: "Bola X2", EmailNormalized: "bola.x2@example.com", PhoneE164: "+2348055556666",
		InvitationTokenHash: ids.New("tok"), ExpiresAt: time.Now().Add(time.Hour), CreatedBy: "seed"}
	if err := invitations.Create(ctx, pool, org, invitation); err != nil {
		t.Fatal(err)
	}
	if v := raw(`SELECT full_name FROM fleet_partner_organization_staff_invitations WHERE id=$1`, invitation.ID); !sealed(v) {
		t.Fatalf("invitation name stored as %q", v)
	}
	if got, err := invitations.GetByID(ctx, org, invitation.ID); err != nil || got.FullName != "Bola X2" || got.EmailNormalized != "bola.x2@example.com" {
		t.Fatalf("invitation read = %+v %v", got, err)
	}
	if err := invitations.Create(ctx, pool, org, &staffmodels.StaffInvitation{FullName: "Dup", EmailNormalized: "bola.x2@example.com", PhoneE164: "+2348055556667",
		InvitationTokenHash: ids.New("tok"), ExpiresAt: time.Now().Add(time.Hour), CreatedBy: "seed"}); err == nil {
		t.Fatal("a second pending invitation for the same email must be refused")
	}

	contacts := crmrepos.NewRepository(pool)
	contact, err := contacts.CreateContact(ctx, pool, crmmodels.Contact{ID: ids.New("cct"), OrganizationID: org, CustomerID: customer, FullName: "Chi X2",
		NormalizedEmail: "chi.x2@example.com", NormalizedPhone: "+2348077778888", PreferredChannel: "EMAIL", ContactPurpose: "GENERAL",
		ConsentStatus: "UNKNOWN", Status: "ACTIVE", CreatedBy: "seed"})
	if err != nil {
		t.Fatal(err)
	}
	if contact.FullName != "Chi X2" || contact.NormalizedEmail != "chi.x2@example.com" {
		t.Fatalf("contact read back = %+v", contact)
	}
	if v := raw(`SELECT normalized_email FROM fleet_partner_customer_contacts WHERE id=$1`, contact.ID); !sealed(v) {
		t.Fatalf("contact email stored as %q", v)
	}
	exported, err := governancerepos.NewRepository(pool).CollectSubjectData(ctx, org, "CUSTOMER", contact.ID, 10)
	if err != nil {
		t.Fatal(err)
	}
	var exportedEmail string
	for _, row := range exported {
		if row.Field == "normalized_email" {
			exportedEmail = row.Value
		}
	}
	if exportedEmail != "chi.x2@example.com" {
		t.Fatalf("privacy export email = %q", exportedEmail)
	}

	tracking := trackingrepos.NewRepository(pool)
	lat, lng := 6.524379, 3.379206
	trip := ids.New("trip")
	if err := tracking.UpsertProjection(ctx, pool, trackingmodels.TrackingEvent{OrganizationID: org, SourceService: "driver-hauling-service",
		CanonicalTripReference: trip, Latitude: &lat, Longitude: &lng, OperationalStatus: "EN_ROUTE", SourceTimestamp: time.Now(), SourceVersion: 1},
		time.Now(), "hash", "FRESH", "CURRENT", nil, time.Now().Add(24*time.Hour)); err != nil {
		t.Fatal(err)
	}
	var nullCoordinates bool
	_ = pool.QueryRow(ctx, `SELECT latitude IS NULL AND longitude IS NULL AND location_sealed LIKE 'fce1.%' FROM fleet_partner_tracking_projections WHERE canonical_trip_reference=$1`, trip).Scan(&nullCoordinates)
	if !nullCoordinates {
		t.Fatal("tracking coordinates were stored in clear")
	}
	if got, err := tracking.Get(ctx, org, trip); err != nil || got.Latitude == nil || *got.Latitude != lat || *got.Longitude != lng {
		t.Fatalf("tracking read back = %+v %v", got, err)
	}
	legacyTrip := ids.New("trip")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_tracking_projections(organization_id,source_service,canonical_trip_reference,latitude,longitude,source_timestamp,received_at,source_version,payload_hash,freshness_status,gap_status,retention_expires_at)
		VALUES($1,'driver-hauling-service',$2,9.0765,7.398574,now(),now(),1,'h','FRESH','CURRENT',now()+interval '1 day')`, org, legacyTrip); err != nil {
		t.Fatal(err)
	}

	// A legacy proof record, written before sealing (FK triggers bypassed
	// only to seed it), must be sealable despite the append-only rule.
	proofID := ids.New("prf")
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := tx.Exec(ctx, `SET LOCAL session_replication_role = replica`); err != nil {
		t.Fatal(err)
	}
	if _, err := tx.Exec(ctx, `INSERT INTO fleet_partner_proof_records(id,organization_id,policy_snapshot_reference,proof_type,actor_type,actor_reference,latitude,longitude,source_timestamp,source,idempotency_key)
		VALUES($1,$2,'pps_x2','LOCATION','PROVIDER','prv_x2',6.5,3.3,now(),'PROVIDER_APP',$1)`, proofID, org); err != nil {
		t.Fatal(err)
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_proof_records SET actor_reference='changed' WHERE id=$1`, proofID); err == nil {
		t.Fatal("proof records must stay append-only for anything but sealing")
	}

	// The backfill seals every legacy row and fills indexes; a second run
	// finds nothing to do.
	results, err := app.RunFieldEncryptionBackfill(ctx, pool, envelope, config.Config{}, 50)
	if err != nil {
		t.Fatal(err)
	}
	if results["fleet_partner_corporate_identities.email_normalized"].Sealed < 1 || results["fleet_partner_tracking_projections.location_sealed"].Sealed < 1 ||
		results["fleet_partner_proof_records.location_sealed"].Sealed < 1 {
		t.Fatalf("backfill results = %+v", results)
	}
	if v := raw(`SELECT email_normalized FROM fleet_partner_corporate_identities WHERE id=$1`, legacyID); !sealed(v) {
		t.Fatalf("legacy email after backfill = %q", v)
	}
	if raw(`SELECT COALESCE(email_bidx,'') FROM fleet_partner_corporate_identities WHERE id=$1`, legacyID) == "" {
		t.Fatal("backfill did not fill the blind index")
	}
	if found, err := identities.FindByEmail(ctx, nil, "LEGACY.x2@example.com"); err != nil || found.ID != legacyID || found.EmailDisplay != "Legacy.X2@example.com" {
		t.Fatalf("legacy row after backfill = %+v %v", found, err)
	}
	if got, err := tracking.Get(ctx, org, legacyTrip); err != nil || got.Latitude == nil || *got.Latitude != 9.0765 {
		t.Fatalf("legacy tracking after backfill = %+v %v", got, err)
	}
	var proofSealed bool
	_ = pool.QueryRow(ctx, `SELECT latitude IS NULL AND location_sealed LIKE 'fce1.%' FROM fleet_partner_proof_records WHERE id=$1`, proofID).Scan(&proofSealed)
	if !proofSealed {
		t.Fatal("legacy proof coordinates were not sealed")
	}
	again, err := app.RunFieldEncryptionBackfill(ctx, pool, envelope, config.Config{}, 50)
	if err != nil {
		t.Fatal(err)
	}
	for target, r := range again {
		if r.Sealed != 0 {
			t.Fatalf("second backfill resealed %s: %+v", target, r)
		}
	}
}
