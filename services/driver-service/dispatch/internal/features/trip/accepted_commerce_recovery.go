package trip

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
	"github.com/jackc/pgx/v5"
)

// ReceiverContactResolver reads identity from its owner, never from a rider.
type ReceiverContactResolver interface {
	ResolveReceiverContact(context.Context, string) (string, string, error)
}

type commerceAcceptedSource interface {
	CommerceReceiverAccount(context.Context, string) (string, error)
	AcceptedCommerceWithoutTrip(context.Context) ([]RequestAcceptedEvent, error)
}

type customerReceiverContact struct {
	origin string
	secret []byte
	client *http.Client
}

func NewCustomerReceiverContact(origin string, secret []byte, timeout time.Duration) ReceiverContactResolver {
	if strings.TrimSpace(origin) == "" || len(secret) == 0 {
		return nil
	}
	if timeout <= 0 {
		timeout = 5 * time.Second
	}
	return &customerReceiverContact{strings.TrimRight(origin, "/"), secret, &http.Client{Timeout: timeout}}
}

func (c *customerReceiverContact) ResolveReceiverContact(ctx context.Context, account string) (string, string, error) {
	path := "/api/v1/customer/internal/customers/" + url.PathEscape(account)
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, c.origin+path, nil)
	if err != nil {
		return "", "", err
	}
	if err = serviceauth.SignRequest(request, "dispatch-delivery-service", c.secret, nil, time.Now()); err != nil {
		return "", "", err
	}
	response, err := c.client.Do(request)
	if err != nil {
		return "", "", errors.New("customer receiver identity unavailable")
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return "", "", fmt.Errorf("customer receiver identity unavailable: HTTP %d", response.StatusCode)
	}
	var result struct {
		Success bool `json:"success"`
		Data    struct {
			ID    string `json:"id"`
			Name  string `json:"name"`
			Phone string `json:"phone"`
		} `json:"data"`
	}
	if err = json.NewDecoder(io.LimitReader(response.Body, 32<<10)).Decode(&result); err != nil {
		return "", "", errors.New("customer receiver identity invalid")
	}
	if !result.Success || result.Data.ID != account || strings.TrimSpace(result.Data.Name) == "" || strings.TrimSpace(result.Data.Phone) == "" {
		return "", "", errors.New("customer receiver identity incomplete")
	}
	return strings.TrimSpace(result.Data.Name), strings.TrimSpace(result.Data.Phone), nil
}

func (s *Service) WithReceiverContactResolver(resolver ReceiverContactResolver) *Service {
	s.receiverContacts = resolver
	return s
}

func resolveAcceptedCommerceReceiver(ctx context.Context, event RequestAcceptedEvent, source commerceAcceptedSource, resolver ReceiverContactResolver) (RequestAcceptedEvent, error) {
	if strings.TrimSpace(event.ReceiverName) != "" && strings.TrimSpace(event.ReceiverPhone) != "" {
		return event, nil
	}
	if source == nil || resolver == nil {
		return event, nil
	}
	// The persisted mission/booking binds the recipient. Never use an event's
	// customer_id to select the identity whose phone is disclosed.
	account, err := source.CommerceReceiverAccount(ctx, event.BookingID)
	if err != nil {
		return event, err
	}
	if account == "" {
		return event, nil
	}
	name, phone, err := resolver.ResolveReceiverContact(ctx, account)
	if err != nil {
		return event, err
	}
	event.ReceiverName = name
	event.ReceiverPhone = phone
	return event, nil
}

func (r *PostgresRepository) CommerceReceiverAccount(ctx context.Context, booking string) (string, error) {
	var account string
	err := r.db.QueryRow(ctx, `SELECT b.receiver_customer_id::text FROM dispatch_bookings b
 JOIN commerce_missions m ON m.booking_id=b.id
 WHERE b.id=$1::uuid AND m.plan_version>0 AND b.receiver_customer_id IS NOT NULL`, booking).Scan(&account)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil
	}
	return account, err
}

func (r *PostgresRepository) AcceptedCommerceWithoutTrip(ctx context.Context) ([]RequestAcceptedEvent, error) {
	rows, err := r.db.Query(ctx, `SELECT b.id::text,r.accepted_by_provider_id::text,b.customer_id::text,r.booking_payload
 FROM request_broadcasts r JOIN dispatch_bookings b ON b.id=r.booking_id
 JOIN commerce_missions m ON m.booking_id=b.id
 WHERE r.status='accepted' AND b.status='accepted' AND m.plan_version>0
 AND m.runtime_state='ASSIGNED' AND r.accepted_by_provider_id IS NOT NULL
 AND NOT EXISTS(SELECT 1 FROM trips t WHERE t.booking_id=b.id)
 ORDER BY r.updated_at LIMIT 100`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var events []RequestAcceptedEvent
	for rows.Next() {
		var booking, provider, customer string
		var raw []byte
		if err = rows.Scan(&booking, &provider, &customer, &raw); err != nil {
			return nil, err
		}
		var event RequestAcceptedEvent
		if err = json.Unmarshal(raw, &event); err != nil {
			return nil, err
		}
		event.Event = TopicRequestAccepted
		event.BookingID = booking
		event.ProviderID = provider
		event.CustomerID = customer
		events = append(events, event)
	}
	return events, rows.Err()
}

// Accepted state is durable; Redis Pub/Sub is not. Recover only committed
// Commerce acceptances missing a trip, through the normal idempotent usecase.
func (s *Service) RunAcceptedCommerceRecovery(ctx context.Context, interval time.Duration) {
	source, ok := s.repository.(commerceAcceptedSource)
	if !ok || s.receiverContacts == nil {
		return
	}
	if interval <= 0 {
		interval = 15 * time.Second
	}
	tick := time.NewTicker(interval)
	defer tick.Stop()
	for {
		pass, cancel := context.WithTimeout(ctx, 20*time.Second)
		events, err := source.AcceptedCommerceWithoutTrip(pass)
		if err == nil {
			for _, event := range events {
				if _, e := s.HandleRequestAccepted(pass, event); e != nil && pass.Err() == nil {
					log.Printf("accepted commerce trip recovery booking_id=%s: %v", event.BookingID, e)
				}
			}
		} else if pass.Err() == nil {
			log.Printf("accepted commerce trip recovery: read failed")
		}
		cancel()
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
		}
	}
}
