// Package models holds the driver account's records and their pure rules.
package models

import (
	"errors"
	"net/mail"
	"strings"
	"time"

	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/phonenumber"
)

// Driver statuses.
const (
	StatusActive    = "active"
	StatusSuspended = "suspended"
	StatusDeleted   = "deleted"
)

// How a link was made.
const (
	LinkedBySignIn     = "sign_in"
	LinkedByBackfill   = "backfill"
	LinkedByEnrollment = "enrollment"
)

// Why a link could not be made.
const (
	ConflictAccountLinkedToOtherDriver = "account_linked_to_other_driver"
	ConflictDriverHasOtherAccount      = "driver_has_other_account_in_mode"
)

// ErrNotFound is returned by repository reads that find nothing.
var ErrNotFound = errors.New("not found")

type Driver struct {
	ID        string
	Phone     *string
	Email     *string
	FirstName string
	LastName  string
	PhotoURL  string
	Status    string
	CreatedAt time.Time
	UpdatedAt time.Time
}

// CanSignIn reports whether the driver may open a session.
func (d Driver) CanSignIn() bool { return d.Status == StatusActive }

// PublicDriver is the driver as the app sees it.
type PublicDriver struct {
	ID        string    `json:"id"`
	Phone     *string   `json:"phone"`
	Email     *string   `json:"email"`
	FirstName string    `json:"first_name"`
	LastName  string    `json:"last_name"`
	PhotoURL  string    `json:"photo_url"`
	Status    string    `json:"status"`
	CreatedAt time.Time `json:"created_at"`
}

func (d Driver) Public() PublicDriver {
	return PublicDriver{ID: d.ID, Phone: d.Phone, Email: d.Email, FirstName: d.FirstName, LastName: d.LastName, PhotoURL: d.PhotoURL, Status: d.Status, CreatedAt: d.CreatedAt}
}

type Enrollment struct {
	DriverID       string
	ServiceLine    driverlink.Line
	ModeProviderID string
	LinkedBy       string
	LinkedAt       time.Time
}

type OTPChallenge struct {
	ID             string
	IdentifierType string
	Identifier     string
	OTPHash        string
	Attempts       int
	ExpiresAt      time.Time
	ConsumedAt     *time.Time
}

type Session struct {
	ID               string
	DriverID         string
	RefreshTokenHash string
	DeviceID         *string
	UserAgent        string
	IPAddress        string
	ExpiresAt        time.Time
	RevokedAt        *time.Time
}

// IsActive reports whether the session can still be used.
func (s Session) IsActive(now time.Time) bool {
	return s.RevokedAt == nil && now.Before(s.ExpiresAt)
}

// Identifier is what a driver signs in with: a normalized Nigerian phone
// number, or a trimmed lowercase email address.
type Identifier struct {
	Type  string // "phone" or "email"
	Value string
}

// Key binds an OTP hash to one identifier.
func (i Identifier) Key() string { return i.Type + ":" + i.Value }

// NormalizeIdentifier accepts exactly one of phone and email.
func NormalizeIdentifier(phone, email string) (Identifier, error) {
	phone = strings.TrimSpace(phone)
	email = strings.ToLower(strings.TrimSpace(email))
	switch {
	case phone != "" && email != "":
		return Identifier{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "phone", Message: "Send a phone number or an email address, not both."},
		})
	case phone != "":
		normalized, err := phonenumber.NormalizeNigerianPhoneNumber(phone)
		if err != nil {
			return Identifier{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
				{Field: "phone", Message: "Enter a valid Nigerian phone number."},
			})
		}
		return Identifier{Type: "phone", Value: normalized}, nil
	case email != "":
		addr, err := mail.ParseAddress(email)
		if err != nil || addr.Address != email || !strings.Contains(email, "@") {
			return Identifier{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
				{Field: "email", Message: "Enter a valid email address."},
			})
		}
		return Identifier{Type: "email", Value: email}, nil
	default:
		return Identifier{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "phone", Message: "Enter your phone number."},
		})
	}
}
