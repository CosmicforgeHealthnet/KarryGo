package usecases

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/models"
	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/repositories"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/outbox"
)

// EventDriverLinked is announced, in the same transaction, whenever a mode
// account is linked to a driver. payment-wallet uses it to pay every mode
// into one driver balance; it is safe to deliver more than once.
const EventDriverLinked = "identity.driver.linked.v1"

// Producer is this service's name on events.
const Producer = "driver-service"

// LinkedEvent is the payload of identity.driver.linked.v1.
type LinkedEvent struct {
	DriverID    string `json:"driver_id"`
	ServiceLine string `json:"service_line"`
	// ProviderType and ProviderID are how other services already address
	// the mode account (for example the wallet's taxi:<id>).
	ProviderType string    `json:"provider_type"`
	ProviderID   string    `json:"provider_id"`
	LinkedBy     string    `json:"linked_by"`
	LinkedAt     time.Time `json:"linked_at"`
}

// WalletProviderType is how payment-wallet addresses a mode account
// ("<type>:<id>"): the provider_type each mode settles earnings under.
// Haulage settles as "truck_provider", not "hauling".
func WalletProviderType(line driverlink.Line) string {
	if line == driverlink.Hauling {
		return "truck_provider"
	}
	return string(line)
}

// LinkOutcome says what Link did.
type LinkOutcome string

const (
	LinkCreated  LinkOutcome = "linked"
	LinkExisting LinkOutcome = "already_linked"
	LinkConflict LinkOutcome = "conflict"
)

// Link joins a mode account to a driver. A driver has at most one account per
// mode and an account belongs to at most one driver; anything else is not
// linked but recorded in driver_link_conflicts for an operator. Linking also
// fills the driver's name and photo from the account when the driver has
// none.
func (s *Service) Link(ctx context.Context, driverID string, line driverlink.Line, account driverlink.Account, source string) (LinkOutcome, error) {
	for attempt := 0; attempt < 2; attempt++ {
		outcome, conflictReason, heldBy, retry, err := s.tryLink(ctx, driverID, line, account, source)
		if err != nil {
			return "", err
		}
		if retry {
			continue
		}
		if outcome == LinkConflict {
			if err := s.repo.RecordConflict(ctx, driverID, line, account.ProviderID, heldBy, conflictReason, source); err != nil {
				s.log.Printf("record link conflict: %v", err)
			}
			s.log.Printf("driver %s: %s account %s not linked (%s)", driverID, line, account.ProviderID, conflictReason)
		}
		return outcome, nil
	}
	return "", fmt.Errorf("link %s account %s: kept losing a race", line, account.ProviderID)
}

func (s *Service) tryLink(ctx context.Context, driverID string, line driverlink.Line, account driverlink.Account, source string) (outcome LinkOutcome, reason, heldBy string, retry bool, err error) {
	tx, err := s.repo.DB().BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return "", "", "", false, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck

	existing, err := s.repo.EnrollmentFor(ctx, tx, driverID, line)
	switch {
	case err == nil && existing.ModeProviderID == account.ProviderID:
		return LinkExisting, "", "", false, nil
	case err == nil:
		return LinkConflict, models.ConflictDriverHasOtherAccount, "", false, nil
	case !errors.Is(err, models.ErrNotFound):
		return "", "", "", false, err
	}
	holder, err := s.repo.DriverForAccount(ctx, tx, line, account.ProviderID)
	switch {
	case err == nil && holder != driverID:
		return LinkConflict, models.ConflictAccountLinkedToOtherDriver, holder, false, nil
	case err != nil && !errors.Is(err, models.ErrNotFound):
		return "", "", "", false, err
	}

	enrollment, err := s.repo.InsertEnrollment(ctx, tx, models.Enrollment{
		DriverID: driverID, ServiceLine: line, ModeProviderID: account.ProviderID, LinkedBy: source,
	})
	if _, unique := repositories.IsUniqueViolation(err); unique {
		// Another sign-in linked one of the two at the same moment; look again.
		return "", "", "", true, nil
	}
	if err != nil {
		return "", "", "", false, err
	}
	envelope, err := outbox.NewEnvelope(Producer, EventDriverLinked, "driver", driverID, 1, LinkedEvent{
		DriverID:     driverID,
		ServiceLine:  string(line),
		ProviderType: WalletProviderType(line),
		ProviderID:   account.ProviderID,
		LinkedBy:     source,
		LinkedAt:     enrollment.LinkedAt.UTC(),
	})
	if err != nil {
		return "", "", "", false, err
	}
	if err := s.outbox.Append(ctx, tx, envelope); err != nil {
		return "", "", "", false, err
	}
	if err := s.repo.FillProfile(ctx, tx, driverID, account.FirstName, account.LastName, account.PhotoURL); err != nil {
		return "", "", "", false, err
	}
	if err := tx.Commit(ctx); err != nil {
		return "", "", "", false, err
	}
	return LinkCreated, "", "", false, nil
}

// linkByIdentifier links every mode account holding the identifier the driver
// just proved they own. A mode that cannot answer is skipped, not fatal.
func (s *Service) linkByIdentifier(ctx context.Context, driver models.Driver, id models.Identifier, source string) {
	for _, line := range s.registry.Lines() {
		mode, _ := s.registry.Mode(line)
		var (
			account driverlink.Account
			found   bool
			err     error
		)
		if id.Type == "email" {
			account, found, err = mode.FindByEmail(ctx, id.Value)
		} else {
			account, found, err = mode.FindByPhone(ctx, id.Value)
		}
		if err != nil {
			s.log.Printf("driver %s: look up %s account: %v", driver.ID, line, err)
			continue
		}
		if !found {
			continue
		}
		if _, err := s.Link(ctx, driver.ID, line, account, source); err != nil {
			s.log.Printf("driver %s: link %s account: %v", driver.ID, line, err)
		}
	}
}

// LinkAccount finds or creates the driver for a mode account's phone number
// (or email, when it has no phone) and links them. The backfill uses it for
// accounts that existed before driver accounts did.
func (s *Service) LinkAccount(ctx context.Context, line driverlink.Line, account driverlink.Account, source string) (string, LinkOutcome, error) {
	var id models.Identifier
	err := errors.New("no phone number or email")
	if account.Phone != "" {
		id, err = models.NormalizeIdentifier(account.Phone, "")
	}
	if err != nil && account.Email != "" {
		id, err = models.NormalizeIdentifier("", account.Email)
	}
	if err != nil {
		return "", "", fmt.Errorf("account has no usable phone or email: %w", err)
	}
	driver, err := s.repo.DriverByIdentifier(ctx, s.repo.DB(), id)
	if errors.Is(err, models.ErrNotFound) {
		driver, err = s.repo.CreateDriver(ctx, s.repo.DB(), id)
	}
	if err != nil {
		return "", "", err
	}
	outcome, err := s.Link(ctx, driver.ID, line, account, source)
	return driver.ID, outcome, err
}

// ─── What the app sees ──────────────────────────────────────────────────────

// EnrollmentView is one joined mode, as the app sees it.
type EnrollmentView struct {
	ServiceLine string    `json:"service_line"`
	Label       string    `json:"label"`
	ProviderID  string    `json:"provider_id"`
	LinkedBy    string    `json:"linked_by"`
	LinkedAt    time.Time `json:"linked_at"`
	// Online and ActiveJob come from the mode's live state; absent when it
	// could not be read.
	Online    *bool `json:"online,omitempty"`
	ActiveJob *bool `json:"active_job,omitempty"`
}

// EnrollmentViews lists a driver's joined modes, with each mode's live state
// when withPresence is set.
func (s *Service) EnrollmentViews(ctx context.Context, driverID string, withPresence bool) ([]EnrollmentView, error) {
	enrollments, err := s.repo.Enrollments(ctx, driverID)
	if err != nil {
		return nil, err
	}
	views := make([]EnrollmentView, 0, len(enrollments))
	for _, e := range enrollments {
		view := EnrollmentView{
			ServiceLine: string(e.ServiceLine), Label: e.ServiceLine.Label(),
			ProviderID: e.ModeProviderID, LinkedBy: e.LinkedBy, LinkedAt: e.LinkedAt,
		}
		if withPresence {
			if mode, ok := s.registry.Mode(e.ServiceLine); ok {
				if p, err := mode.Presence(ctx, e.ModeProviderID); err == nil {
					online, busy := p.Online, p.ActiveJob
					view.Online, view.ActiveJob = &online, &busy
				}
			}
		}
		views = append(views, view)
	}
	return views, nil
}

// MeResult is the signed-in driver, their modes, and the modes they can join.
type MeResult struct {
	Driver      models.PublicDriver `json:"driver"`
	Enrollments []EnrollmentView    `json:"enrollments"`
	CanJoin     []ModeOption        `json:"can_join"`
}

type ModeOption struct {
	ServiceLine string `json:"service_line"`
	Label       string `json:"label"`
}

func (s *Service) Me(ctx context.Context, driverID string) (MeResult, error) {
	driver, err := s.repo.DriverByID(ctx, s.repo.DB(), driverID)
	if err != nil {
		return MeResult{}, err
	}
	views, err := s.EnrollmentViews(ctx, driverID, true)
	if err != nil {
		return MeResult{}, err
	}
	joined := map[string]bool{}
	for _, v := range views {
		joined[v.ServiceLine] = true
	}
	canJoin := []ModeOption{}
	for _, line := range s.registry.Lines() {
		if !joined[string(line)] {
			canJoin = append(canJoin, ModeOption{ServiceLine: string(line), Label: line.Label()})
		}
	}
	return MeResult{Driver: driver.Public(), Enrollments: views, CanJoin: canJoin}, nil
}

func parseLine(raw string) (driverlink.Line, error) {
	line := driverlink.Line(raw)
	if !line.Valid() {
		return "", apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "service_line", Message: "Choose taxi, dispatch or hauling."},
		})
	}
	return line, nil
}

// Enroll joins the driver to a mode: the mode creates (or finds) its account
// for the driver's own phone number, exactly as its own sign-in would, and
// the account is linked. The mode's onboarding then takes over.
func (s *Service) Enroll(ctx context.Context, driverID, rawLine string) (EnrollmentView, bool, error) {
	line, err := parseLine(rawLine)
	if err != nil {
		return EnrollmentView{}, false, err
	}
	mode, ok := s.registry.Mode(line)
	if !ok {
		return EnrollmentView{}, false, apperrors.Unavailable(fmt.Sprintf("%s is not available right now.", line.Label()), nil)
	}
	view := func() (EnrollmentView, error) {
		views, err := s.EnrollmentViews(ctx, driverID, false)
		if err != nil {
			return EnrollmentView{}, err
		}
		for _, v := range views {
			if v.ServiceLine == string(line) {
				return v, nil
			}
		}
		return EnrollmentView{}, apperrors.Internal("The new mode could not be read back.", nil)
	}
	if _, err := s.repo.EnrollmentFor(ctx, s.repo.DB(), driverID, line); err == nil {
		v, err := view()
		return v, false, err
	} else if !errors.Is(err, models.ErrNotFound) {
		return EnrollmentView{}, false, err
	}

	driver, err := s.repo.DriverByID(ctx, s.repo.DB(), driverID)
	if err != nil {
		return EnrollmentView{}, false, err
	}
	phone, email := "", ""
	if driver.Phone != nil {
		phone = *driver.Phone
	}
	if driver.Email != nil {
		email = *driver.Email
	}
	account, err := mode.Enroll(ctx, phone, email)
	if err != nil {
		return EnrollmentView{}, false, err
	}
	outcome, err := s.Link(ctx, driverID, line, account, models.LinkedByEnrollment)
	if err != nil {
		return EnrollmentView{}, false, err
	}
	if outcome == LinkConflict {
		return EnrollmentView{}, false, apperrors.Conflict(fmt.Sprintf("Your %s account is already linked to another driver account. Contact support.", line.Label()), nil)
	}
	v, err := view()
	return v, outcome == LinkCreated, err
}

// ModeSessionResult is a mode token for use with other services that accept
// that mode's tokens (wallet, support, notifications).
type ModeSessionResult struct {
	ServiceLine string         `json:"service_line"`
	ProviderID  string         `json:"provider_id"`
	AccessToken string         `json:"access_token"`
	TokenType   string         `json:"token_type"`
	ExpiresIn   int64          `json:"expires_in"`
	Mode        map[string]any `json:"mode,omitempty"`
}

// ModeSession issues the mode's own token for the signed-in driver's account
// in a mode, after the checks that mode's sign-in runs.
func (s *Service) ModeSession(ctx context.Context, session driverlink.Session, rawLine string) (ModeSessionResult, error) {
	line, err := parseLine(rawLine)
	if err != nil {
		return ModeSessionResult{}, err
	}
	access, err := s.registry.ModeAccess(ctx, session, line)
	if err != nil {
		return ModeSessionResult{}, err
	}
	providerID, _, err := s.ModeAccount(ctx, session.DriverID, line)
	if err != nil {
		return ModeSessionResult{}, err
	}
	expiresIn := int64(access.ExpiresAt.Sub(s.now()).Seconds())
	if expiresIn < 0 {
		expiresIn = 0
	}
	return ModeSessionResult{
		ServiceLine: string(line), ProviderID: providerID,
		AccessToken: access.Token, TokenType: "Bearer", ExpiresIn: expiresIn, Mode: access.Extras,
	}, nil
}
