package integration_test

import (
	"context"
	"encoding/json"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	privaterepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/commcontract"
)

func seedPendingAssignment(t *testing.T, pool *pgxpool.Pool, scope tenant.Context, branch, service string) (assignment, provider string) {
	t.Helper()
	ctx := context.Background()
	membership := ids.New("mem")
	provider = ids.New("pro")
	providerService := map[string]string{"DISPATCH": "driver-dispatch-delivery-service", "TAXI": "driver-taxi-service"}[service]
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)VALUES($1,$2,$3,$4,$5,'EXISTING_PROVIDER_LINKED','ACTIVE')`,
		membership, scope.OrganizationID, providerService, service, provider); err != nil {
		t.Fatal(err)
	}
	assignment = ids.New("asn")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_private_assignments(id,organization_id,branch_id,work_origin,route_stop_id,provider_membership_id,provider_id,execution_service,status,response_deadline,created_by,updated_at)VALUES($1,$2,$3,'ROUTE_STOP',$4,$5,$6,$7,'PENDING_PROVIDER_RESPONSE',now()+interval '1 hour',$8,now())`,
		assignment, scope.OrganizationID, branch, "stop-"+assignment, membership, provider, service, scope.ActorID); err != nil {
		t.Fatal(err)
	}
	return assignment, provider
}

type chatEvent struct {
	EventType        string          `json:"eventType"`
	AggregateVersion int64           `json:"aggregateVersion"`
	Producer         string          `json:"producer"`
	Payload          json.RawMessage `json:"payload"`
}

func chatEvents(t *testing.T, pool *pgxpool.Pool, assignment string) []chatEvent {
	t.Helper()
	rows, err := pool.Query(context.Background(), `SELECT payload FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type LIKE 'communication.%' ORDER BY created_at, id`, assignment)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var out []chatEvent
	for rows.Next() {
		var raw []byte
		var e chatEvent
		if err := rows.Scan(&raw); err != nil || json.Unmarshal(raw, &e) != nil {
			t.Fatalf("event: %v", err)
		}
		out = append(out, e)
	}
	return out
}

// A fleet's dispatch assignment opens the company-driver chat on acceptance
// and closes it on completion, in the outbox of the same transaction; taxi
// work has no chat yet; the new permission reaches the right roles.
func TestFleetDriverChatFollowsTheAssignment(t *testing.T) {
	pool := testPool(t)
	scope, branch, _ := section2223Scope(t, pool)
	ctx := context.Background()
	repo := privaterepos.NewRepository(pool)

	assignment, provider := seedPendingAssignment(t, pool, scope, branch, "DISPATCH")
	accepted, err := repo.SetAssignmentStatus(ctx, nil, scope.OrganizationID, assignment, 1, "ACCEPTED", "", "", "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = repo.SetAssignmentStatus(ctx, nil, scope.OrganizationID, assignment, accepted.Version, "IN_PROGRESS", "", "", ""); err != nil {
		t.Fatal(err)
	}
	done, err := repo.SetAssignmentStatus(ctx, nil, scope.OrganizationID, assignment, accepted.Version+1, "COMPLETED", "", "", "")
	if err != nil {
		t.Fatal(err)
	}
	got := chatEvents(t, pool, assignment)
	if len(got) != 2 || got[0].EventType != commcontract.EventThreadOpened || got[1].EventType != commcontract.EventThreadClosed {
		t.Fatalf("events: %+v", got)
	}
	if got[0].Producer != "fleet-partner-service" || got[0].AggregateVersion != accepted.Version || got[1].AggregateVersion != done.Version {
		t.Fatalf("envelope: %+v", got)
	}
	var opened commcontract.ThreadOpened
	if err := json.Unmarshal(got[0].Payload, &opened); err != nil {
		t.Fatal(err)
	}
	if _, err := opened.Validate(); err != nil {
		t.Fatalf("communication-service would refuse the opening: %v", err)
	}
	if opened.Kind != commcontract.KindFleetDriver || opened.SourceRef != assignment || len(opened.Participants) != 2 ||
		opened.Participants[0].ActorID != scope.OrganizationID || opened.Participants[1].ActorID != provider {
		t.Fatalf("opening: %+v", opened)
	}
	var closed commcontract.ThreadClosed
	if err := json.Unmarshal(got[1].Payload, &closed); err != nil || closed.Reason != commcontract.CloseCompleted {
		t.Fatalf("closing: %+v %v", closed, err)
	}

	// A taxi job's driver chats as a taxi driver.
	taxi, taxiDriver := seedPendingAssignment(t, pool, scope, branch, "TAXI")
	if _, err := repo.SetAssignmentStatus(ctx, nil, scope.OrganizationID, taxi, 1, "ACCEPTED", "", "", ""); err != nil {
		t.Fatal(err)
	}
	taxiEvents := chatEvents(t, pool, taxi)
	var taxiOpened commcontract.ThreadOpened
	if len(taxiEvents) != 1 || json.Unmarshal(taxiEvents[0].Payload, &taxiOpened) != nil ||
		taxiOpened.Participants[1].ActorType != commcontract.ActorTaxi || taxiOpened.Participants[1].ActorID != taxiDriver {
		t.Fatalf("taxi job chat: %+v", taxiEvents)
	}
	if _, err := taxiOpened.Validate(); err != nil {
		t.Fatalf("communication-service would refuse the taxi opening: %v", err)
	}

	var granted int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_role_permissions WHERE permission_code='driver_chat.use' AND role_id IN ('rol_system_owner','rol_system_operations')`).Scan(&granted); err != nil || granted != 2 {
		t.Fatalf("driver_chat.use granted to %d of owner and operations: %v", granted, err)
	}
}
