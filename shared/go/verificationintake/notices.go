package verificationintake

import (
	"context"
	"errors"
	"time"

	"cosmicforge/logistics/shared/go/notifications"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// QueueNotice runs in the source service's decision transaction. Vehicle
// recipients are selected from the locked native row, never from HQ input.
func QueueNotice(ctx context.Context, tx pgx.Tx, e DecisionEvent, provider string) error {
	if !Ref(provider) || e.Validate() != nil {
		return ErrInvalid
	}
	_, err := tx.Exec(ctx, `INSERT INTO verification_notice_outbox(event_id,provider_id,subject_type,decision)
 VALUES($1,$2,$3,$4)`, e.EventID, provider, e.SubjectType, e.Decision)
	return err
}

type NoticeSender interface {
	Send(context.Context, notifications.Request) (notifications.SendResponse, error)
}

// Incomplete configuration leaves notices queued for a later deployment.
func NewNoticeClient(url, source string, secret []byte) NoticeSender {
	if url == "" || len(secret) == 0 {
		return nil
	}
	return notifications.Client{BaseURL: url, ServiceName: source, Secret: secret}
}

func notice(source, event, provider, kind, decision string) (notifications.Request, error) {
	const eventType = "verification.decision"
	state := map[string]string{DecisionApprove: "approved", DecisionReject: "rejected", DecisionRequestMoreInfo: "in need of more information", DecisionSuspend: "suspended"}[decision]
	if state == "" || !SourceMaySubmit(source, kind) || !Ref(provider) || !Ref(event) {
		return notifications.Request{}, ErrInvalid
	}
	subject := "Your provider verification"
	if kind == SubjectVehicle {
		subject = "Your vehicle verification"
	}
	// No case references, reasons, identity documents or staff data in messages.
	return notifications.Request{
		IDempotencyKey: notifications.IdempotencyKey(source, eventType, event),
		SourceService:  source, EventType: eventType,
		Recipient: notifications.Recipient{Type: notifications.RecipientProvider, ID: provider},
		Channels:  []string{notifications.ChannelInApp}, Title: "Verification update",
		Body: subject + " is " + state + ". Open verification to review the details.",
	}, nil
}

// DeliverNotices claims one event at a time. A crash after sending reuses the
// notification service's idempotency key. A failed send never undoes a decision.
func DeliverNotices(ctx context.Context, db *pgxpool.Pool, source string, sender NoticeSender) error {
	for i := 0; i < 25; i++ {
		var id, provider, kind, decision string
		var attempt int
		err := db.QueryRow(ctx, `WITH due AS (
 SELECT event_id FROM verification_notice_outbox
 WHERE sent_at IS NULL AND next_attempt_at<=now() ORDER BY next_attempt_at,event_id
 LIMIT 1 FOR UPDATE SKIP LOCKED)
 UPDATE verification_notice_outbox n SET attempts=attempts+1,
 next_attempt_at=now()+make_interval(secs=>least(3600,15*(1<<least(attempts,8))))
 FROM due WHERE n.event_id=due.event_id
 RETURNING n.event_id,n.provider_id,n.subject_type,n.decision,n.attempts`).Scan(&id, &provider, &kind, &decision, &attempt)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		req, err := notice(source, id, provider, kind, decision)
		if err != nil {
			return err
		}
		call, cancel := context.WithTimeout(ctx, 5*time.Second)
		ack, err := sender.Send(call, req)
		cancel()
		if err != nil || ack.MessageID == "" {
			return errors.New("verification notice not acknowledged")
		}
		if _, err = db.Exec(ctx, `UPDATE verification_notice_outbox SET sent_at=now()
 WHERE event_id=$1 AND attempts=$2 AND sent_at IS NULL`, id, attempt); err != nil {
			return err
		}
	}
	return nil
}
