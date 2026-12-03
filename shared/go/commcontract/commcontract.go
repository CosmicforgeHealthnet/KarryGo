// Package commcontract is the contract between Karryam's domain services and
// communication-service, which runs every in-app chat and voice call on CF
// Meet.
//
// Domain services own the facts (an order was accepted, a rider was
// reassigned, a trip ended); communication-service owns what those facts mean
// for chat. Producers append these events to their transactional outbox and
// relay them to POST /internal/communication/v1/events, so a chat opens or
// closes exactly when the business change commits and never on a rolled-back
// one.
//
// Ordering: the outbox envelope's AggregateVersion must increase with every
// change to the source (order, booking, assignment). communication-service
// ignores an event whose version is not newer than the last one it applied to
// that thread, so a delayed "rider assigned" can never undo a later
// reassignment, and nothing reopens a closed thread.
package commcontract

import (
	"fmt"
	"regexp"
	"strings"
	"unicode"
)

// Event types.
const (
	// EventThreadOpened opens (or re-asserts) a thread with its full
	// participant list.
	EventThreadOpened = "communication.thread.opened.v1"
	// EventParticipantSet puts an actor into a slot, replacing whoever held
	// it. The previous holder loses access at once.
	EventParticipantSet = "communication.thread.participant_set.v1"
	// EventParticipantRemoved empties a slot: its holder loses access at
	// once and the thread stays open for the next holder (a rider who dropped
	// out before a replacement was found).
	EventParticipantRemoved = "communication.thread.participant_removed.v1"
	// EventThreadClosed closes a thread for good: read-only history, no new
	// messages or calls, ongoing calls ended.
	EventThreadClosed = "communication.thread.closed.v1"
)

// EventTypes lists every event communication-service accepts.
func EventTypes() []string {
	return []string{EventThreadOpened, EventParticipantSet, EventParticipantRemoved, EventThreadClosed}
}

// Actor types: the kinds of Karryam account that can take part in a chat.
// The pair (actor type, actor id) is the account's identity; ids are only
// unique within their own type.
const (
	ActorCustomer     = "customer"
	ActorVendorBranch = "vendor_branch" // the branch, not an individual staff member
	ActorVendorRider  = "vendor_rider"  // a vendor's own delivery staff
	ActorDispatch     = "dispatch_rider"
	ActorTaxi         = "taxi_driver"
	ActorTruck        = "truck_driver"
	ActorFleetManager = "fleet_manager"
	// ActorSupport is a Karryam support agent. Never a thread participant:
	// support reads chats and joins them for a while through the support
	// routes only, and shows as "Karryam Support".
	ActorSupport = "support_agent"
)

// Thread kinds. Each kind is its own conversation: a customer's chat with a
// vendor and with that order's rider are separate, and neither participant of
// one can see the other.
const (
	KindCustomerVendor = "CUSTOMER_VENDOR"
	KindCustomerRider  = "CUSTOMER_RIDER"
	KindVendorRider    = "VENDOR_RIDER"
	KindCustomerDriver = "CUSTOMER_DRIVER"
	KindFleetDriver    = "FLEET_DRIVER"
)

// Slots name a participant's place in a thread.
const (
	SlotCustomer = "customer"
	SlotVendor   = "vendor"
	SlotRider    = "rider"
	SlotDriver   = "driver"
	SlotManager  = "manager"
)

// Close reasons.
const (
	CloseCompleted = "COMPLETED"
	CloseCancelled = "CANCELLED"
	// CloseEnded ends a thread that has no completion, such as a fleet
	// manager's conversation with a driver who left the fleet.
	CloseEnded = "ENDED"
)

// KindSpec describes a thread kind: its slots, which actor types each slot
// accepts, and which producers may drive it.
type KindSpec struct {
	Kind      string
	Slots     map[string][]string
	Producers []string
}

var kinds = map[string]KindSpec{
	KindCustomerVendor: {
		Kind:      KindCustomerVendor,
		Slots:     map[string][]string{SlotCustomer: {ActorCustomer}, SlotVendor: {ActorVendorBranch}},
		Producers: []string{"vendor-service"},
	},
	KindCustomerRider: {
		Kind:  KindCustomerRider,
		Slots: map[string][]string{SlotCustomer: {ActorCustomer}, SlotRider: {ActorDispatch, ActorVendorRider}},
		// A platform rider is assigned by dispatch; a vendor's own rider by
		// the vendor.
		Producers: []string{"driver-dispatch-delivery-service", "vendor-service"},
	},
	KindVendorRider: {
		Kind:      KindVendorRider,
		Slots:     map[string][]string{SlotVendor: {ActorVendorBranch}, SlotRider: {ActorDispatch, ActorVendorRider}},
		Producers: []string{"driver-dispatch-delivery-service", "vendor-service"},
	},
	KindCustomerDriver: {
		Kind:      KindCustomerDriver,
		Slots:     map[string][]string{SlotCustomer: {ActorCustomer}, SlotDriver: {ActorTaxi, ActorTruck, ActorDispatch}},
		Producers: []string{"driver-taxi-service", "driver-hauling-service", "driver-dispatch-delivery-service"},
	},
	KindFleetDriver: {
		Kind:      KindFleetDriver,
		Slots:     map[string][]string{SlotManager: {ActorFleetManager}, SlotDriver: {ActorTruck, ActorDispatch, ActorTaxi}},
		Producers: []string{"fleet-partner-service"},
	},
}

// Kinds lists every thread kind.
func Kinds() []string {
	return []string{KindCustomerVendor, KindCustomerRider, KindVendorRider, KindCustomerDriver, KindFleetDriver}
}

// Spec returns the spec of a thread kind.
func Spec(kind string) (KindSpec, bool) {
	spec, ok := kinds[kind]
	return spec, ok
}

// MayProduce reports whether producer may open, change or close threads of
// kind.
func (s KindSpec) MayProduce(producer string) bool {
	for _, p := range s.Producers {
		if p == producer {
			return true
		}
	}
	return false
}

// Accepts reports whether actorType may hold slot.
func (s KindSpec) Accepts(slot, actorType string) bool {
	for _, t := range s.Slots[slot] {
		if t == actorType {
			return true
		}
	}
	return false
}

// Participant is one actor in one slot.
type Participant struct {
	Slot      string `json:"slot"`
	ActorType string `json:"actorType"`
	ActorID   string `json:"actorId"`
	// DisplayName is what the other side sees ("Mama Put - Lekki", "Tunde").
	// Never a phone number or email address.
	DisplayName string `json:"displayName"`
}

// ThreadOpened is the payload of EventThreadOpened.
type ThreadOpened struct {
	Kind string `json:"kind"`
	// SourceRef is the producer's own id for what the thread is about (an
	// order, a delivery, a booking). Together with Kind and the producer it
	// identifies the thread.
	SourceRef    string        `json:"sourceRef"`
	Title        string        `json:"title"`
	Participants []Participant `json:"participants"`
}

// ParticipantSet is the payload of EventParticipantSet.
type ParticipantSet struct {
	Kind        string      `json:"kind"`
	SourceRef   string      `json:"sourceRef"`
	Participant Participant `json:"participant"`
}

// ParticipantRemoved is the payload of EventParticipantRemoved.
type ParticipantRemoved struct {
	Kind      string `json:"kind"`
	SourceRef string `json:"sourceRef"`
	Slot      string `json:"slot"`
}

// ThreadClosed is the payload of EventThreadClosed.
type ThreadClosed struct {
	Kind      string `json:"kind"`
	SourceRef string `json:"sourceRef"`
	Reason    string `json:"reason"`
}

var (
	refPattern = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$`)
	// Seven or more digits, allowing common separators, is treated as a
	// phone number: display names travel to the other party.
	phoneLike = regexp.MustCompile(`\d[\d\s().+-]{5,}\d`)
)

// ValidRef reports whether s is an acceptable id (actor id or source ref).
func ValidRef(s string) bool { return refPattern.MatchString(s) }

// CleanDisplayName trims a display name and refuses one that would leak
// contact details or break the other side's screen.
func CleanDisplayName(name string) (string, error) {
	name = strings.TrimSpace(name)
	if name == "" {
		return "", fmt.Errorf("display name is required")
	}
	if len([]rune(name)) > 64 {
		return "", fmt.Errorf("display name is longer than 64 characters")
	}
	for _, r := range name {
		if unicode.IsControl(r) {
			return "", fmt.Errorf("display name contains a control character")
		}
	}
	if strings.Contains(name, "@") || phoneLike.MatchString(name) {
		return "", fmt.Errorf("display name must not contain a phone number or email address")
	}
	return name, nil
}

// Validate checks one participant against a kind.
func (p Participant) Validate(spec KindSpec) error {
	if _, ok := spec.Slots[p.Slot]; !ok {
		return fmt.Errorf("slot %q is not part of %s", p.Slot, spec.Kind)
	}
	if !spec.Accepts(p.Slot, p.ActorType) {
		return fmt.Errorf("%s cannot be the %s of %s", p.ActorType, p.Slot, spec.Kind)
	}
	if !ValidRef(p.ActorID) {
		return fmt.Errorf("actorId is not a valid id")
	}
	if _, err := CleanDisplayName(p.DisplayName); err != nil {
		return err
	}
	return nil
}

// Validate checks an opened thread: every slot of its kind filled exactly
// once, and no account in two slots.
func (t ThreadOpened) Validate() (KindSpec, error) {
	spec, ok := Spec(t.Kind)
	if !ok {
		return KindSpec{}, fmt.Errorf("unknown thread kind %q", t.Kind)
	}
	if !ValidRef(t.SourceRef) {
		return KindSpec{}, fmt.Errorf("sourceRef is not a valid id")
	}
	if len([]rune(t.Title)) > 80 {
		return KindSpec{}, fmt.Errorf("title is longer than 80 characters")
	}
	if len(t.Participants) != len(spec.Slots) {
		return KindSpec{}, fmt.Errorf("%s needs exactly %d participants", t.Kind, len(spec.Slots))
	}
	seenSlot := map[string]bool{}
	seenActor := map[string]bool{}
	for _, p := range t.Participants {
		if err := p.Validate(spec); err != nil {
			return KindSpec{}, err
		}
		if seenSlot[p.Slot] {
			return KindSpec{}, fmt.Errorf("slot %q is given twice", p.Slot)
		}
		key := p.ActorType + ":" + p.ActorID
		if seenActor[key] {
			return KindSpec{}, fmt.Errorf("the same account cannot hold two slots")
		}
		seenSlot[p.Slot], seenActor[key] = true, true
	}
	return spec, nil
}

// Validate checks a participant change.
func (s ParticipantSet) Validate() (KindSpec, error) {
	spec, ok := Spec(s.Kind)
	if !ok {
		return KindSpec{}, fmt.Errorf("unknown thread kind %q", s.Kind)
	}
	if !ValidRef(s.SourceRef) {
		return KindSpec{}, fmt.Errorf("sourceRef is not a valid id")
	}
	return spec, s.Participant.Validate(spec)
}

// Validate checks a removal.
func (r ParticipantRemoved) Validate() (KindSpec, error) {
	spec, ok := Spec(r.Kind)
	if !ok {
		return KindSpec{}, fmt.Errorf("unknown thread kind %q", r.Kind)
	}
	if !ValidRef(r.SourceRef) {
		return KindSpec{}, fmt.Errorf("sourceRef is not a valid id")
	}
	if _, ok := spec.Slots[r.Slot]; !ok {
		return KindSpec{}, fmt.Errorf("slot %q is not part of %s", r.Slot, spec.Kind)
	}
	return spec, nil
}

// Validate checks a close.
func (c ThreadClosed) Validate() (KindSpec, error) {
	spec, ok := Spec(c.Kind)
	if !ok {
		return KindSpec{}, fmt.Errorf("unknown thread kind %q", c.Kind)
	}
	if !ValidRef(c.SourceRef) {
		return KindSpec{}, fmt.Errorf("sourceRef is not a valid id")
	}
	switch c.Reason {
	case CloseCompleted, CloseCancelled, CloseEnded:
		return spec, nil
	}
	return KindSpec{}, fmt.Errorf("unknown close reason %q", c.Reason)
}

// ExternalID is the CF Meet external id of an account. The type prefix keeps
// ids of different account types from ever colliding.
func ExternalID(actorType, actorID string) string { return actorType + ":" + actorID }
