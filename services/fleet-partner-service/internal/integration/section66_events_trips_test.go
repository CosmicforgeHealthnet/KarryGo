package integration_test

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	financerepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/repositories"
	financeusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/finance/usecases"
	integrationsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/integrations/models"
	integrationsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/integrations/usecases"
	mktmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	mktrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/repositories"
	mktusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/synchronization"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/eventctx"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// ---------------------------------------------------------------------------
// Section 66 TRIP-001..004: trip projection ingestion.
// ---------------------------------------------------------------------------

// TestSection66_TRIP001_DuplicateTripEventDoesNotDuplicateHistory delivers the
// same trip event twice (same event id) and then once more under a new event
// id at the same version: the projection and its state history change once.
func TestSection66_TRIP001_DuplicateTripEventDoesNotDuplicateHistory(t *testing.T) {
	fixture := newTripFixture(t, "S66 Trip Duplicate Logistics")
	fixture.createTrip(t, nil)

	raw, event := tripEvent(t, "evt_"+ids.New("e"), mktusecases.EventTripStatusChanged, fixture.tripID, 2,
		map[string]any{"status": "in_progress", "fromStatus": "assigned"})
	first, err := fixture.service.IngestEvent(context.Background(), raw, event)
	if err != nil || first.Status != mktusecases.IngestAccepted {
		t.Fatalf("first delivery = %+v, %v", first, err)
	}
	afterFirst := fixture.trip(t)
	historyAfterFirst := fixture.historyCount(t)
	if historyAfterFirst != 2 {
		t.Fatalf("history rows = %d, want 2 (created + in_progress)", historyAfterFirst)
	}

	second, err := fixture.service.IngestEvent(context.Background(), raw, event)
	if err != nil || second.Status != mktusecases.IngestDuplicate {
		t.Fatalf("redelivery = %+v, %v; want DUPLICATE", second, err)
	}
	// A redelivery under a fresh event id the inbox cannot dedupe.
	third := fixture.ingest(t, mktusecases.EventTripStatusChanged, 2,
		map[string]any{"status": "in_progress", "fromStatus": "assigned"})
	if third.Status != mktusecases.IngestIgnored {
		t.Fatalf("same-version redelivery = %+v; want IGNORED", third)
	}

	after := fixture.trip(t)
	if after.Version != afterFirst.Version || after.SourceVersion != 2 || after.TripStatus != "in_progress" {
		t.Fatalf("projection moved on a duplicate: v%d->v%d source=%d status=%s",
			afterFirst.Version, after.Version, after.SourceVersion, after.TripStatus)
	}
	if got := fixture.historyCount(t); got != historyAfterFirst {
		t.Fatalf("history rows = %d after duplicates, want %d", got, historyAfterFirst)
	}
	if got := fixture.openCases(t); got != 0 {
		t.Fatalf("duplicates opened %d reconciliation cases, want 0", got)
	}
}

// TestSection66_TRIP002_VersionFiveBeforeFourWithholdsUnsafeUpdateAndReconciles
// delivers source version 5 (a cancellation) before version 4: the gap is
// detected, the unsafe effect (releasing capacity by cancelling the request)
// is withheld, a reconciliation case is opened, and the late version 4 does
// not regress the projection or clear the gap.
func TestSection66_TRIP002_VersionFiveBeforeFourWithholdsUnsafeUpdateAndReconciles(t *testing.T) {
	fixture := newTripFixture(t, "S66 Trip Gap Logistics")
	fixture.createTrip(t, nil)
	fixture.ingest(t, mktusecases.EventTripStatusChanged, 2, map[string]any{"status": "en_route_pickup"})
	fixture.ingest(t, mktusecases.EventTripStatusChanged, 3, map[string]any{"status": "in_progress"})
	requestBefore := fixture.request(t).ProjectionStatus

	fixture.ingest(t, mktusecases.EventTripCancelled, 5, map[string]any{"status": "cancelled"})
	gapped := fixture.trip(t)
	if gapped.FreshnessState != mktmodels.FreshnessGapDetected {
		t.Fatalf("freshness after v5-before-v4 = %q, want GAP_DETECTED", gapped.FreshnessState)
	}
	if !mktmodels.BlocksStateChangingCommands(gapped.FreshnessState) {
		t.Fatal("a gapped trip must block state-changing commands")
	}
	if status := fixture.request(t).ProjectionStatus; status == mktmodels.ProjectionCancelled || status != requestBefore {
		t.Fatalf("request projection = %q (was %q): the cancellation on a gapped trip must be withheld",
			status, requestBefore)
	}
	if got := fixture.openCases(t); got != 1 {
		t.Fatalf("open reconciliation cases = %d, want 1", got)
	}

	late := fixture.ingest(t, mktusecases.EventTripStatusChanged, 4, map[string]any{"status": "arrived_dropoff"})
	if late.Status != mktusecases.IngestIgnored {
		t.Fatalf("late v4 = %+v, want IGNORED", late)
	}
	after := fixture.trip(t)
	if after.SourceVersion != 5 || after.FreshnessState != mktmodels.FreshnessGapDetected {
		t.Fatalf("late v4 changed the projection: v%d %s", after.SourceVersion, after.FreshnessState)
	}
	if status := fixture.request(t).ProjectionStatus; status != requestBefore {
		t.Fatalf("request projection = %q after late v4, want %q", status, requestBefore)
	}
	if got := fixture.openCases(t); got != 1 {
		t.Fatalf("open reconciliation cases = %d after late v4, want still 1", got)
	}
}

// TestSection66_TRIP004_OrganizationJobSeparatesExecutorFromSettlement
// completes an organization job: the projection and the organization-facing
// DTO carry the executing provider and name the company as the settlement
// organization, even when the producer omitted it or named another tenant.
func TestSection66_TRIP004_OrganizationJobSeparatesExecutorFromSettlement(t *testing.T) {
	ctx := context.Background()
	for name, claimed := range map[string]any{"omitted": nil, "foreign": "org_some_other_company"} {
		t.Run(name, func(t *testing.T) {
			fixture := newTripFixture(t, "S66 Settlement "+name)
			provider := ids.New("prv")
			extra := map[string]any{"executingProviderId": provider}
			if claimed != nil {
				extra["settlementOrganizationId"] = claimed
			}
			fixture.createTrip(t, extra)
			fixture.ingest(t, mktusecases.EventTripStatusChanged, 2, map[string]any{"status": "in_progress"})
			fixture.ingest(t, mktusecases.EventTripCompleted, 3, map[string]any{"status": "completed"})

			trip := fixture.trip(t)
			if trip.TripStatus != "completed" || trip.CompletedAt == nil {
				t.Fatalf("trip not completed: %s", trip.TripStatus)
			}
			if trip.ExecutingProviderID != provider {
				t.Fatalf("executingProviderId = %q, want %q", trip.ExecutingProviderID, provider)
			}
			if trip.SettlementOrganizationID == nil || *trip.SettlementOrganizationID != fixture.orgID {
				t.Fatalf("settlementOrganizationId = %v, want the company %s", trip.SettlementOrganizationID, fixture.orgID)
			}
			if trip.ExecutingProviderID == fixture.orgID {
				t.Fatal("the executor must not be the settlement organization")
			}

			detail, err := fixture.service.GetCorporateTrip(ctx, tenant.Context{OrganizationID: fixture.orgID,
				ActorType: tenant.ActorTypeOrganizationUser, ActorID: "ou_s66_trip"}, trip.ID)
			if err != nil {
				t.Fatalf("corporate trip read: %v", err)
			}
			body, _ := json.Marshal(detail.Trip)
			var dto map[string]any
			_ = json.Unmarshal(body, &dto)
			if dto["executingProviderId"] != provider || dto["settlementOrganizationId"] != fixture.orgID {
				t.Fatalf("DTO executor/settlement = %v / %v", dto["executingProviderId"], dto["settlementOrganizationId"])
			}
		})
	}
}

// ---------------------------------------------------------------------------
// Section 66 EVT-001..004: outbox, inbox, schema quarantine, backfill.
// ---------------------------------------------------------------------------

// TestSection66_EVT001_RolledBackDomainWriteLeavesNoRowAndNoEvent writes a
// domain row (a trip projection) and its outbox event in one transaction and
// forces a rollback: neither the row nor the event survives.
func TestSection66_EVT001_RolledBackDomainWriteLeavesNoRowAndNoEvent(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "S66 Outbox Atomic Co", "RC-S66-EVT1")
	trips := mktrepos.NewTripRepository(pool)
	publisher := events.NewDomainPublisher(events.NewOutboxRepository(pool))
	tripID := ids.New("trip")
	correlation := "cor_" + ids.New("c")
	forced := errors.New("force rollback")

	err := database.WithinTx(ctx, pool, func(tx pgx.Tx) error {
		eventID := "evt_" + ids.New("e")
		if _, err := trips.UpsertFromSource(ctx, tx, &mktmodels.TripProjection{
			OrganizationID: org.ID, SourceService: mktmodels.SourceDispatch, PlatformTripID: tripID,
			ExecutingProviderID: "prv_s66", TripStatus: "assigned", SourceVersion: 1, LastEventID: &eventID,
		}); err != nil {
			return err
		}
		if err := publisher.Publish(ctx, tx, "organization.assignment.started.v1", "assignment", tripID, 1,
			org.ID, correlation, map[string]any{"platformTripId": tripID}); err != nil {
			return err
		}
		var inTx int
		if err := tx.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE headers->>'correlationId'=$1`,
			correlation).Scan(&inTx); err != nil || inTx != 1 {
			t.Errorf("outbox row not visible inside the transaction: %d %v", inTx, err)
		}
		return forced
	})
	if !errors.Is(err, forced) {
		t.Fatalf("expected forced rollback, got %v", err)
	}
	if got := countRows(t, pool, `SELECT count(*) FROM fleet_partner_trip_projections WHERE platform_trip_id=$1`, tripID); got != 0 {
		t.Fatalf("domain rows after rollback = %d, want 0", got)
	}
	if got := countRows(t, pool, `SELECT count(*) FROM fleet_partner_outbox WHERE headers->>'correlationId'=$1`, correlation); got != 0 {
		t.Fatalf("outbox rows after rollback = %d, want 0", got)
	}
	if got := countRows(t, pool, `SELECT count(*) FROM fleet_partner_event_deliveries WHERE aggregate_id=$1`, tripID); got != 0 {
		t.Fatalf("delivery rows after rollback = %d, want 0", got)
	}
}

// TestSection66_EVT002_InboxDuplicateHasOneEffectAndOnlyADuplicateMetric
// delivers the same marketplace event twice: one projection change, one inbox
// row, no extra outbox event, and the only trace of the second delivery is
// the duplicate counter.
func TestSection66_EVT002_InboxDuplicateHasOneEffectAndOnlyADuplicateMetric(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	metrics := observability.NewMetrics()
	events.SetInboxMetrics(metrics)
	t.Cleanup(func() { events.SetInboxMetrics(nil) })
	service := newIngestionService(pool)
	org := createOrganization(t, pool, "S66 Inbox Dup Org", "RC-S66-EVT2")
	requestID := ids.New("req")
	projection := seedProjection(t, pool, org.ID, requestID, mktmodels.ProjectionOffered)
	eventID := "evt_" + ids.New("e")
	raw, event := inboundEvent(t, eventID, mktusecases.EventRequestReserved, requestID, 2,
		map[string]any{"status": "reserved"})

	first, err := service.IngestEvent(ctx, raw, event)
	if err != nil || first.Status != mktusecases.IngestAccepted {
		t.Fatalf("first = %+v, %v", first, err)
	}
	repo := mktrepos.NewProjectionRepository(pool)
	afterFirst, err := repo.GetByID(ctx, org.ID, projection.ID)
	if err != nil {
		t.Fatal(err)
	}
	outboxAfterFirst := countRows(t, pool, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1`, org.ID)

	second, err := service.IngestEvent(ctx, raw, event)
	if err != nil || second.Status != mktusecases.IngestDuplicate {
		t.Fatalf("second = %+v, %v; want DUPLICATE", second, err)
	}
	afterSecond, err := repo.GetByID(ctx, org.ID, projection.ID)
	if err != nil {
		t.Fatal(err)
	}
	if afterSecond.Version != afterFirst.Version || afterSecond.SourceVersion != 2 ||
		afterSecond.ProjectionStatus != mktmodels.ProjectionReservationPending {
		t.Fatalf("duplicate changed the projection: v%d->v%d %s", afterFirst.Version, afterSecond.Version,
			afterSecond.ProjectionStatus)
	}
	if got := countRows(t, pool, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1`, org.ID); got != outboxAfterFirst {
		t.Fatalf("duplicate published %d extra events", got-outboxAfterFirst)
	}
	if got := countRows(t, pool, `SELECT count(*) FROM fleet_partner_inbox WHERE event_id=$1`, eventID); got != 1 {
		t.Fatalf("inbox rows = %d, want 1", got)
	}
	consumer := "marketplace-events:" + mktmodels.SourceDispatch
	if got := metrics.CounterValue("fleet_partner_inbox_deliveries_total", map[string]string{"consumer": consumer, "result": "accepted"}); got != 1 {
		t.Fatalf("accepted = %v, want 1", got)
	}
	if got := metrics.CounterValue("fleet_partner_inbox_deliveries_total", map[string]string{"consumer": consumer, "result": "duplicate"}); got != 1 {
		t.Fatalf("duplicate = %v, want 1", got)
	}
}

// quarantineState reads the inbox entry and the open dead-letter register
// entry a quarantined event must leave behind.
func quarantineState(t *testing.T, ctx context.Context, pool *pgxpool.Pool, consumer, eventID string) (inboxStatus, inboxCode, dlqCode string, dlqPayload map[string]any) {
	t.Helper()
	if err := pool.QueryRow(ctx, `SELECT status, COALESCE(error_code,'') FROM fleet_partner_inbox
		WHERE consumer_name=$1 AND event_id=$2`, consumer, eventID).Scan(&inboxStatus, &inboxCode); err != nil {
		t.Fatalf("quarantined inbox entry for %s/%s: %v", consumer, eventID, err)
	}
	if err := pool.QueryRow(ctx, `SELECT error_code, payload_redacted FROM fleet_partner_dead_letter_messages
		WHERE source_type='INBOX' AND source_id=$1 AND resolved_at IS NULL`, consumer+":"+eventID).Scan(&dlqCode, &dlqPayload); err != nil {
		t.Fatalf("dead-letter register entry for %s/%s: %v", consumer, eventID, err)
	}
	return
}

// assertRedactedQuarantine checks the stored error is the stable code and the
// register entry holds identifiers only, never the payload.
func assertRedactedQuarantine(t *testing.T, ctx context.Context, pool *pgxpool.Pool, consumer, eventID, secret string) {
	t.Helper()
	status, code, dlqCode, payload := quarantineState(t, ctx, pool, consumer, eventID)
	if status != events.InboxStatusFailed || code != events.InboxErrorUnsupportedSchema || dlqCode != events.InboxErrorUnsupportedSchema {
		t.Fatalf("quarantine = inbox %s/%s, register %s", status, code, dlqCode)
	}
	encoded, _ := json.Marshal(payload)
	if strings.Contains(string(encoded), secret) {
		t.Fatalf("dead-letter register leaked the payload: %s", encoded)
	}
	for key := range payload {
		switch key {
		case "consumerName", "eventId", "eventType", "payloadHash":
		default:
			t.Fatalf("dead-letter register carries unexpected field %q", key)
		}
	}
}

// Section 66 EVT-003: an event declaring a future required schema version is
// rejected permanently on every envelope-carrying inbound ingest path
// (marketplace trip events, finance events, platform events, media events),
// quarantined as a FAILED inbox entry with a redacted code (which opens a
// dead-letter register entry, the operator alert surface), counted on the
// quarantined inbox counter, and changes no domain state.

// TestSection66_EVT003_MarketplaceFutureSchemaQuarantinedWithAlertAndNoChange covers trip events.
func TestSection66_EVT003_MarketplaceFutureSchemaQuarantinedWithAlertAndNoChange(t *testing.T) {
	ctx := context.Background()
	metrics := observability.NewMetrics()
	events.SetInboxMetrics(metrics)
	t.Cleanup(func() { events.SetInboxMetrics(nil) })
	const secret = "s66-customer-phone-+2348000000000"
	fixture := newTripFixture(t, "S66 Schema Trip Logistics")
	fixture.createTrip(t, nil)
	before := fixture.trip(t)
	historyBefore := fixture.historyCount(t)
	consumer := "marketplace-events:" + mktmodels.SourceDispatch

	// schemaVersion 2 on a v1 event type.
	eventID := "evt_" + ids.New("e")
	raw, event := tripEvent(t, eventID, mktusecases.EventTripCompleted, fixture.tripID, 2,
		map[string]any{"status": "completed", "note": secret})
	event.SchemaVersion = 2
	_, err := fixture.service.IngestEvent(ctx, raw, event)
	var ingestErr *mktusecases.IngestError
	if !errors.As(err, &ingestErr) || ingestErr.Code != events.InboxErrorUnsupportedSchema {
		t.Fatalf("future schemaVersion err = %v, want %s", err, events.InboxErrorUnsupportedSchema)
	}
	if strings.Contains(ingestErr.Message, secret) {
		t.Fatal("rejection message echoes the payload")
	}
	assertRedactedQuarantine(t, ctx, fixture.pool, consumer, eventID, secret)

	// A ".v2" revision of a known family.
	v2ID := "evt_" + ids.New("e")
	raw, event = tripEvent(t, v2ID, "trip.completed.v2", fixture.tripID, 2, map[string]any{"status": "completed"})
	if _, err := fixture.service.IngestEvent(ctx, raw, event); !errors.As(err, &ingestErr) ||
		ingestErr.Code != events.InboxErrorUnsupportedSchema {
		t.Fatalf(".v2 event err = %v, want %s", err, events.InboxErrorUnsupportedSchema)
	}
	assertRedactedQuarantine(t, ctx, fixture.pool, consumer, v2ID, secret)

	after := fixture.trip(t)
	if after.Version != before.Version || after.TripStatus != before.TripStatus || after.CompletedAt != nil {
		t.Fatalf("future-schema event changed the trip: v%d->v%d %s", before.Version, after.Version, after.TripStatus)
	}
	if got := fixture.historyCount(t); got != historyBefore {
		t.Fatalf("history rows = %d, want %d", got, historyBefore)
	}
	if got := metrics.CounterValue("fleet_partner_inbox_deliveries_total", map[string]string{"consumer": consumer, "result": "quarantined"}); got != 2 {
		t.Fatalf("quarantined counter = %v, want 2", got)
	}
}

// TestSection66_EVT003_FinanceFutureSchemaQuarantinedWithAlertAndNoChange covers wallet events.
func TestSection66_EVT003_FinanceFutureSchemaQuarantinedWithAlertAndNoChange(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	metrics := observability.NewMetrics()
	events.SetInboxMetrics(metrics)
	t.Cleanup(func() { events.SetInboxMetrics(nil) })
	const secret = "s66-customer-phone-+2348000000000"
	org := createOrganization(t, pool, "S66 Schema Finance Ltd", "RC-S66-EVT3F")
	service := financeusecases.NewService(financerepos.NewRepository(pool), nil,
		events.NewDomainPublisher(events.NewOutboxRepository(pool)))
	eventID := "wallet-" + ids.New("e")
	invoice := "inv-" + ids.New("i")
	raw, _ := json.Marshal(events.Envelope{EventID: eventID, EventType: "wallet.invoice.created.v1", SchemaVersion: 2,
		AggregateType: "INVOICE", AggregateID: invoice, AggregateVersion: 1, OrganizationID: org.ID,
		CorrelationID: "corr", OccurredAt: time.Now(), Producer: "payment-wallet-service",
		Payload: json.RawMessage(`{"invoiceId":"` + invoice + `","status":"OPEN","memo":"` + secret + `"}`)})
	if _, err := service.IngestWalletEvent(ctx, raw); !errors.Is(err, events.ErrUnsupportedSchemaVersion) {
		t.Fatalf("finance future schema err = %v", err)
	}
	assertRedactedQuarantine(t, ctx, pool, "fleet-finance", eventID, secret)
	if got := countRows(t, pool, `SELECT count(*) FROM fleet_partner_finance_projections WHERE organization_id=$1`, org.ID); got != 0 {
		t.Fatalf("finance projections = %d, want 0", got)
	}
	if got := metrics.CounterValue("fleet_partner_inbox_deliveries_total", map[string]string{"consumer": "fleet-finance", "result": "quarantined"}); got != 1 {
		t.Fatalf("quarantined counter = %v, want 1", got)
	}
}

// TestSection66_EVT003_PlatformFutureSchemaQuarantinedWithAlertAndNoChange covers platform events.
func TestSection66_EVT003_PlatformFutureSchemaQuarantinedWithAlertAndNoChange(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	metrics := observability.NewMetrics()
	events.SetInboxMetrics(metrics)
	t.Cleanup(func() { events.SetInboxMetrics(nil) })
	const secret = "s66-customer-phone-+2348000000000"
	org := createOrganization(t, pool, "S66 Schema Platform", "RC-S66-EVT3P")
	sync := synchronization.New(pool, synchronization.Flags{Enabled: true})
	eventID := ids.New("evt")
	subject := ids.New("prv")
	body, _ := json.Marshal(events.WireEnvelope{EventID: eventID, EventType: "provider.availability.changed", SchemaVersion: 2,
		OccurredAt: time.Now().UTC(), Producer: "driver-hauling-service",
		Aggregate:      events.WireAggregate{Type: "provider", ID: subject, Version: 1},
		OrganizationID: org.ID, CorrelationID: "cor",
		Data: mustJSON(t, map[string]any{"subjectReference": subject, "sourceVersion": 1, "availabilityState": "ONLINE", "note": secret})})
	if _, err := sync.IngestPlatformEvent(ctx, "driver-hauling-service", body); !errors.Is(err, synchronization.ErrPlatformEventRejected) {
		t.Fatalf("platform future schema err = %v", err)
	}
	assertRedactedQuarantine(t, ctx, pool, "fleet-platform-events", eventID, secret)
	if got := countRows(t, pool, `SELECT count(*) FROM fleet_partner_synchronization_projections WHERE organization_id=$1`, org.ID); got != 0 {
		t.Fatalf("synchronization projections = %d, want 0", got)
	}
	if got := metrics.CounterValue("fleet_partner_inbox_deliveries_total", map[string]string{"consumer": "fleet-platform-events", "result": "quarantined"}); got != 1 {
		t.Fatalf("quarantined counter = %v, want 1", got)
	}
}

// TestSection66_EVT003_MediaFutureSchemaQuarantinedWithAlertAndNoChange covers media events.
func TestSection66_EVT003_MediaFutureSchemaQuarantinedWithAlertAndNoChange(t *testing.T) {
	ctx := context.Background()
	metrics := observability.NewMetrics()
	events.SetInboxMetrics(metrics)
	t.Cleanup(func() { events.SetInboxMetrics(nil) })
	const secret = "s66-customer-phone-+2348000000000"
	f := newDocumentFixture(t, "S66 Schema Media Co", "RC-S66-EVT3M")
	eventID := "mevt_" + ids.New("e")
	mediaObject := ids.New("med")
	payload := mustJSON(t, map[string]any{"mediaObjectId": mediaObject, "organizationId": f.orgID,
		"uploadStatus": "COMPLETED", "sourceVersion": 1, "note": secret})
	raw, _ := json.Marshal(events.Envelope{EventID: eventID, EventType: "media.upload_completed.v1", SchemaVersion: 2,
		AggregateType: "MEDIA_OBJECT", AggregateID: mediaObject, AggregateVersion: 1, OrganizationID: f.orgID,
		CorrelationID: "cor", OccurredAt: time.Now().UTC(), Producer: "media-file-service", Payload: payload})
	if _, err := f.service.IngestMediaEvent(ctx, raw); err == nil || !strings.Contains(err.Error(), events.InboxErrorUnsupportedSchema) {
		t.Fatalf("media future schema err = %v", err)
	}
	assertRedactedQuarantine(t, ctx, f.pool, "fleet-documents", eventID, secret)
	if got := countRows(t, f.pool, `SELECT count(*) FROM fleet_partner_documents WHERE organization_id=$1 AND media_object_id=$2`, f.orgID, mediaObject); got != 0 {
		t.Fatalf("documents for the media object = %d, want 0", got)
	}
}

// TestSection66_EVT004_BackfilledEventUpdatesProjectionWithoutLiveAlert covers
// both directions of a backfill: (1) an operator range replay re-delivers a
// historical Fleet event exactly once per consumer, flagged backfill, without
// fanning it out to organization webhooks again; (2) an inbound event flagged
// backfill updates the projection once (a replay of it is a duplicate), and
// any event Fleet derives while applying it is itself marked backfill, which
// suppresses the organization webhook (the live alert) for it.
func TestSection66_EVT004_BackfilledEventUpdatesProjectionWithoutLiveAlert(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "S66 Backfill Co", "RC-S66-EVT4")
	svc := newSection55Service(t, pool)
	publicEvent := "organization.status_changed.v1"
	sub := createS66Webhook(t, svc, org.ID, publicEvent)
	publisher := events.NewDomainPublisher(events.NewOutboxRepository(pool))
	deliveries := events.NewDeliveryRepository(pool)
	if err := deliveries.SyncConsumers(ctx, []events.Subscription{{Name: "s66-backfill-consumer",
		BaseURL: "http://127.0.0.1:1", Patterns: []string{"*"}, Secret: []byte("s66")}}); err != nil {
		t.Fatal(err)
	}

	// The original, live event: one webhook delivery (the live alert).
	if err := database.WithinTx(ctx, pool, func(tx pgx.Tx) error {
		return publisher.Publish(ctx, tx, publicEvent, "organization", org.ID, 2, org.ID, "cor_s66_live",
			events.ContractPayload{SubjectReference: org.ID, SourceVersion: 2, Status: "ACTIVE"})
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.FanoutOnce(ctx, 500); err != nil {
		t.Fatal(err)
	}
	live, err := svc.ListDeliveries(ctx, org.ID, sub)
	if err != nil || len(live) != 1 {
		t.Fatalf("live webhook deliveries = %d, %v; want 1", len(live), err)
	}

	// (1) Operator replays the historical range for the consumer.
	action := events.OperatorAction{OperatorService: "admin-backoffice-service", ActorReference: "op_s66", Reason: "s66 backfill"}
	if _, err := deliveries.ReplayRange(ctx, events.RangeReplay{Consumer: "s66-backfill-consumer",
		From: time.Now().Add(-time.Hour), To: time.Now().Add(time.Minute), OrganizationID: org.ID}, action); err != nil {
		t.Fatal(err)
	}
	// Exactly one backfilled delivery per replayed event (the webhook-created
	// event of this organization is in the range too), including the live one.
	var rows, events_, backfilled, liveRows int
	if err := pool.QueryRow(ctx, `SELECT count(*), count(DISTINCT d.event_id), count(*) FILTER (WHERE d.backfill),
			count(*) FILTER (WHERE o.event_type=$2)
		FROM fleet_partner_event_deliveries d JOIN fleet_partner_outbox o ON o.id=d.event_id
		WHERE d.consumer='s66-backfill-consumer' AND d.organization_id=$1`, org.ID, publicEvent).Scan(&rows, &events_, &backfilled, &liveRows); err != nil {
		t.Fatal(err)
	}
	if rows == 0 || rows != events_ || backfilled != rows || liveRows != 1 {
		t.Fatalf("replayed deliveries = %d for %d events (backfill %d, live event rows %d), want one backfilled delivery per event",
			rows, events_, backfilled, liveRows)
	}
	if _, err := svc.FanoutOnce(ctx, 500); err != nil {
		t.Fatal(err)
	}
	if again, _ := svc.ListDeliveries(ctx, org.ID, sub); len(again) != 1 {
		t.Fatalf("webhook deliveries after replay = %d, want still 1 (no duplicate live alert)", len(again))
	}

	// (2) An inbound backfilled platform event: applied once, replay duplicate.
	sync := synchronization.New(pool, synchronization.Flags{Enabled: true})
	subject := ids.New("prv")
	// The subject must be a provider Fleet manages; unknown subjects are
	// accepted and IGNORED (X4).
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)VALUES($1,$2,'driver-hauling-service','HAULING',$3,'EXISTING_PROVIDER_LINKED','ACTIVE')`, "mem_"+subject, org.ID, subject); err != nil {
		t.Fatal(err)
	}
	inbound := events.WireEnvelope{EventID: ids.New("evt"), EventType: "provider.availability.changed", SchemaVersion: 1,
		OccurredAt: time.Now().Add(-48 * time.Hour).UTC(), Producer: "driver-hauling-service",
		Aggregate:      events.WireAggregate{Type: "provider", ID: subject, Version: 1},
		OrganizationID: org.ID, CorrelationID: "cor_s66_backfill",
		Data:     mustJSON(t, map[string]any{"subjectReference": subject, "sourceVersion": 1, "availabilityState": "ONLINE"}),
		Metadata: events.EnvelopeMetadata{Backfill: true}}
	body, _ := json.Marshal(inbound)
	if outcome, err := sync.IngestPlatformEvent(ctx, "driver-hauling-service", body); err != nil || outcome != "PROCESSED" {
		t.Fatalf("backfilled inbound = %s, %v", outcome, err)
	}
	if outcome, err := sync.IngestPlatformEvent(ctx, "driver-hauling-service", body); err != nil || outcome != "DUPLICATE" {
		t.Fatalf("replayed backfilled inbound = %s, %v; want DUPLICATE", outcome, err)
	}
	if got := countRows(t, pool, `SELECT count(*) FROM fleet_partner_synchronization_projections WHERE organization_id=$1`, org.ID); got != 1 {
		t.Fatalf("synchronization projections = %d, want exactly 1", got)
	}

	// Work done for the backfilled inbound event is marked backfill and
	// produces no organization webhook.
	var decoded events.Envelope
	if err := json.Unmarshal(body, &decoded); err != nil {
		t.Fatal(err)
	}
	derivedCtx := events.ContextForInbound(ctx, decoded)
	if cause := eventctx.Resolve(derivedCtx); !cause.Backfill || cause.CausationID != decoded.EventID {
		t.Fatalf("derived cause = %+v, want backfill caused by %s", cause, decoded.EventID)
	}
	if err := database.WithinTx(derivedCtx, pool, func(tx pgx.Tx) error {
		return publisher.Publish(derivedCtx, tx, publicEvent, "organization", org.ID, 3, org.ID, "",
			events.ContractPayload{SubjectReference: org.ID, SourceVersion: 3, Status: "ACTIVE"})
	}); err != nil {
		t.Fatal(err)
	}
	var storedBackfill bool
	if err := pool.QueryRow(ctx, `SELECT (payload->'metadata'->>'backfill')::boolean FROM fleet_partner_outbox
		WHERE organization_id=$1 AND event_type=$2 AND (payload->>'aggregateVersion')::bigint=3`, org.ID, publicEvent).Scan(&storedBackfill); err != nil || !storedBackfill {
		t.Fatalf("derived event metadata.backfill = %v, %v; want true", storedBackfill, err)
	}
	if _, err := svc.FanoutOnce(ctx, 500); err != nil {
		t.Fatal(err)
	}
	if final, _ := svc.ListDeliveries(ctx, org.ID, sub); len(final) != 1 {
		t.Fatalf("webhook deliveries = %d after a backfilled derived event, want still 1", len(final))
	}
}

// createS66Webhook subscribes an organization webhook to one public event and
// returns the subscription id.
func createS66Webhook(t *testing.T, svc *integrationsusecases.Service, organizationID, eventType string) string {
	t.Helper()
	actor := integrationsmodels.Actor{Tenant: tenant.Context{OrganizationID: organizationID, OrganizationUserID: "ou_s66",
		ActorType: tenant.ActorTypeOrganizationUser, ActorID: "ou_s66", CorrelationID: "cor_s66"},
		IdentityID: "idn_s66", SessionID: "ses_s66", StepUpReference: "step_ok"}
	sub, _, _, err := svc.CreateWebhook(context.Background(), actor, integrationsmodels.CreateWebhookInput{
		EndpointURL: "http://public.example/s66-webhook", EventTypes: []string{eventType}, IdempotencyKey: "idem-s66-" + ids.New("k"),
	})
	if err != nil {
		t.Fatalf("create webhook: %v", err)
	}
	return sub.ID
}
