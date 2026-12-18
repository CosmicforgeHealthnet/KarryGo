package verificationintake

import (
	"context"
	"errors"
	"os"
	"testing"

	"cosmicforge/logistics/shared/go/notifications"
	"github.com/jackc/pgx/v5/pgxpool"
)

type noticeSink struct{ sent []notifications.Request }

func (s *noticeSink) Send(_ context.Context, req notifications.Request) (notifications.SendResponse, error) {
	s.sent = append(s.sent, req)
	if len(s.sent) == 1 {
		return notifications.SendResponse{}, errors.New("offline")
	}
	return notifications.SendResponse{MessageID: "accepted"}, nil
}

func TestNoticeScopeAndDecisionVocabulary(t *testing.T) {
	for source, kind := range map[string]string{SourceTaxi: SubjectTaxiDriver, SourceDispatch: SubjectDispatchRider, SourceHauling: SubjectTruckProvider} {
		for _, subject := range []string{kind, SubjectVehicle} {
			for _, action := range []string{DecisionApprove, DecisionReject, DecisionSuspend, DecisionRequestMoreInfo} {
				r, err := notice(source, "event-1", "provider-1", subject, action)
				if err != nil || r.Validate() != nil || r.Data != nil || r.Recipient.ID != "provider-1" || len(r.Channels) != 1 || r.Channels[0] != notifications.ChannelInApp {
					t.Fatalf("%s %s %s", source, subject, action)
				}
			}
		}
	}
	if _, err := notice(SourceTaxi, "event", "recipient", SubjectTruckProvider, DecisionApprove); err == nil {
		t.Fatal("cross-service subject accepted")
	}
}

func TestNoticeRetryAfterFailure(t *testing.T) {
	dsn := os.Getenv("VERIFICATION_NOTICE_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("requires disposable notice database")
	}
	ctx := context.Background()
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil || (cfg.ConnConfig.Database != "notice_test" && cfg.ConnConfig.Database != "v4cert_test_gate_shared_go_verificationintake_0") {
		t.Fatal("expected disposable notice or verificationintake gate database")
	}
	cfg.MaxConns = 1
	cfg.ConnConfig.RuntimeParams["search_path"] = "pg_temp"
	db, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	_, err = db.Exec(ctx, `CREATE TEMP TABLE verification_notice_outbox(event_id text PRIMARY KEY,provider_id text,subject_type text,decision text,attempts int default 0,next_attempt_at timestamptz default now(),sent_at timestamptz);
 INSERT INTO verification_notice_outbox(event_id,provider_id,subject_type,decision) VALUES('evt','driver','VEHICLE','REJECT')`)
	if err != nil {
		t.Fatal(err)
	}
	sink := &noticeSink{}
	if DeliverNotices(ctx, db, SourceTaxi, sink) == nil {
		t.Fatal("failed send acknowledged")
	}
	if _, err = db.Exec(ctx, "UPDATE verification_notice_outbox SET next_attempt_at=now()"); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 2; i++ {
		if err = DeliverNotices(ctx, db, SourceTaxi, sink); err != nil {
			t.Fatal(err)
		}
	}
	if len(sink.sent) != 2 || sink.sent[0].IDempotencyKey != sink.sent[1].IDempotencyKey {
		t.Fatal("retry not idempotent")
	}
}
