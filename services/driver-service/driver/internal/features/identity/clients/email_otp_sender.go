// Package clients holds the driver account's adapters to other services.
package clients

import (
	"context"
	"fmt"
	"time"

	"cosmicforge/logistics/shared/go/notifications"
)

// EmailOTPSender delivers a sign-in code by email through notification-service.
// Phone codes are not sent: the platform has no SMS channel, so a phone
// sign-in works with debug codes and staging test numbers only (the same as
// every driver mode today).
type EmailOTPSender struct {
	client notifications.Client
	now    func() time.Time
}

func NewEmailOTPSender(client notifications.Client) *EmailOTPSender {
	return &EmailOTPSender{client: client, now: time.Now}
}

func (s *EmailOTPSender) SendLoginCode(ctx context.Context, identifierType, identifier, code string) error {
	if identifierType != "email" {
		return nil
	}
	_, err := s.client.Send(ctx, notifications.Request{
		IDempotencyKey: fmt.Sprintf("driver-service:auth-otp:%s:%d", identifier, s.now().UnixNano()),
		SourceService:  "driver-service",
		EventType:      "provider.auth.otp",
		Recipient: notifications.Recipient{
			Type:  notifications.RecipientProvider,
			ID:    identifier,
			Email: identifier,
		},
		Channels: []string{notifications.ChannelEmail},
		Title:    "Your Karryam Driver sign-in code",
		Body:     fmt.Sprintf("Your sign-in code is %s. It expires in a few minutes. If you did not ask for it, ignore this email.", code),
		Priority: notifications.PriorityHigh,
	})
	return err
}
