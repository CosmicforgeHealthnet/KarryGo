package adminresources

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"cosmicforge/logistics/shared/go/adminowner"
	fixture "cosmicforge/logistics/shared/go/adminowner/testfixture"
)

// Rider verification steps, document metadata and availability are read
// straight from Dispatch's own tables, bound to the rider, and never disclose
// the document file location or a rejection note.
func TestDispatchRiderOnboardingReadsNeverDiscloseFileLocation(t *testing.T) {
	db := fixture.Database(t, "../../../migrations", true)
	ctx := context.Background()
	const rider = "22222222-2222-4222-8222-222222222222"
	var step, document, availability string
	if _, err := db.Exec(ctx, `INSERT INTO providers(id,phone,full_name) VALUES($1,'PRIVATE_PHONE','PRIVATE_NAME')`, rider); err != nil {
		t.Fatal(err)
	}
	if err := db.QueryRow(ctx, `INSERT INTO verification_steps(provider_id,step,status,rejection_reason,submitted_at) VALUES($1,'identity','rejected','PRIVATE_NOTE',now()) RETURNING id::text`, rider).Scan(&step); err != nil {
		t.Fatal(err)
	}
	if err := db.QueryRow(ctx, `INSERT INTO verification_documents(step_id,provider_id,document_type,file_url,file_size,mime_type) VALUES($1,$2,'govt_id','https://private.example/SECRET_FILE',2048,'image/jpeg') RETURNING id::text`, step, rider).Scan(&document); err != nil {
		t.Fatal(err)
	}
	if err := db.QueryRow(ctx, `INSERT INTO provider_availability(provider_id,status,verified_to_go_online) VALUES($1,'online',true) RETURNING id::text`, rider).Scan(&availability); err != nil {
		t.Fatal(err)
	}
	tx, err := db.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	source := Source()
	for kind, id := range map[string]string{"rider-verification-steps": step, "rider-documents": document, "rider-availability": availability} {
		resource, err := source.Read(ctx, tx, kind, id, false)
		if err != nil {
			t.Fatal(kind, err)
		}
		if err := adminowner.ValidateResource(resource, source.Specs[kind].Definition); err != nil {
			t.Fatal(kind, err)
		}
		raw, _ := json.Marshal(resource)
		for _, forbidden := range []string{"SECRET_FILE", "PRIVATE_NOTE", "PRIVATE_PHONE", "PRIVATE_NAME"} {
			if strings.Contains(string(raw), forbidden) {
				t.Fatalf("%s disclosed %s: %s", kind, forbidden, raw)
			}
		}
		if !strings.Contains(string(raw), rider) {
			t.Fatalf("%s lost its rider reference: %s", kind, raw)
		}
		binding, err := source.Binding(ctx, tx, kind, id)
		if err != nil || binding.Fingerprint == "" || binding.Canonical.Organization != "" {
			t.Fatal(kind, "binding", err, binding)
		}
	}
}
