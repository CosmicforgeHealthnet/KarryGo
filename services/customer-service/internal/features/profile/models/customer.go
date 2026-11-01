package profilemodels

import "time"

const (
	StatusActive            = "active"
	StatusDeleted           = "deleted"
	OnboardingProfileNeeded = "profile_required"
	OnboardingComplete      = "complete"
)

// Signup is what a sign-up carried besides the identifier itself. It is used
// only to announce a brand-new account to the referral programme.
type Signup struct {
	// LinkCode is a referral code that arrived through a shared link; it wins
	// over TypedCode when both are present.
	LinkCode  string
	TypedCode string
	DeviceID  string
}

type EmergencyContact struct {
	ID           string
	CustomerID   string
	Name         string
	Phone        string
	Relationship string
	CreatedAt    time.Time
}

type PublicEmergencyContact struct {
	ID           string    `json:"id"`
	Name         string    `json:"name"`
	Phone        string    `json:"phone"`
	Relationship string    `json:"relationship"`
	CreatedAt    time.Time `json:"created_at"`
}

func (e EmergencyContact) Public() PublicEmergencyContact {
	return PublicEmergencyContact{
		ID:           e.ID,
		Name:         e.Name,
		Phone:        e.Phone,
		Relationship: e.Relationship,
		CreatedAt:    e.CreatedAt,
	}
}

type Customer struct {
	ID                  string
	Phone               string
	Email               string
	FirstName           *string
	LastName            *string
	OnboardingStatus    string
	Status              string
	ProfilePhotoURL     *string
	ProfilePhotoAssetID *string
	CreatedAt           time.Time
	UpdatedAt           time.Time
}

type PublicCustomer struct {
	ID                  string  `json:"id"`
	Phone               string  `json:"phone,omitempty"`
	Email               string  `json:"email,omitempty"`
	FirstName           *string `json:"first_name"`
	LastName            *string `json:"last_name"`
	OnboardingStatus    string  `json:"onboarding_status"`
	Status              string  `json:"status,omitempty"`
	ProfilePhotoURL     *string `json:"profile_photo_url,omitempty"`
	ProfilePhotoAssetID *string `json:"profile_photo_asset_id,omitempty"`
}

func (c Customer) Public() PublicCustomer {
	return PublicCustomer{
		ID:                  c.ID,
		Phone:               c.Phone,
		Email:               c.Email,
		FirstName:           c.FirstName,
		LastName:            c.LastName,
		OnboardingStatus:    c.OnboardingStatus,
		Status:              c.Status,
		ProfilePhotoURL:     c.ProfilePhotoURL,
		ProfilePhotoAssetID: c.ProfilePhotoAssetID,
	}
}
