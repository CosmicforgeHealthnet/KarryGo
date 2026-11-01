package bookingmodels

import "strings"

// AssignedDriver is the provider and vehicle a passenger is riding with, as
// read from this service's own provider and vehicle tables.
type AssignedDriver struct {
	FirstName    string
	LastName     string
	PhotoURL     string
	Rating       *float64
	Phone        string
	Make         string
	Model        string
	Colour       string
	Plate        string
	VehicleClass string
}

type PublicDriverIdentity struct {
	DisplayName string   `json:"display_name"`
	PhotoURL    string   `json:"photo_url"`
	Rating      *float64 `json:"rating"`
	// Phone is only populated while the trip is active.
	Phone string `json:"phone"`
}

type PublicDriverVehicle struct {
	Make         string `json:"make"`
	Model        string `json:"model"`
	Colour       string `json:"colour"`
	Plate        string `json:"plate"`
	VehicleClass string `json:"vehicle_class"`
}

type PublicAssignedDriver struct {
	Driver  PublicDriverIdentity `json:"driver"`
	Vehicle PublicDriverVehicle  `json:"vehicle"`
}

// driverContactStatuses are the statuses in which a passenger may call the
// driver: from acceptance until the trip ends.
var driverContactStatuses = []Status{
	StatusAccepted, StatusEnRoutePickup, StatusArrivedAtPickup,
	StatusPickupVerificationPending, StatusInProgress,
}

// DriverContactable reports whether the driver's phone may be shown.
func (b Booking) DriverContactable() bool {
	for _, s := range driverContactStatuses {
		if b.Status == s {
			return true
		}
	}
	return false
}

// HasAssignedDriver reports whether a driver is committed to this booking. An
// outstanding offer (awaiting_acceptance) is not an assignment.
func (b Booking) HasAssignedDriver() bool {
	if b.ProviderID == nil || *b.ProviderID == "" {
		return false
	}
	return b.DriverContactable() || b.Status == StatusCompleted ||
		(b.Status == StatusCancelled && b.AcceptedAt != nil)
}

// Public projects the identity, exposing the phone only when contactable.
func (d AssignedDriver) Public(contactable bool) PublicAssignedDriver {
	phone := ""
	if contactable {
		phone = d.Phone
	}
	return PublicAssignedDriver{
		Driver: PublicDriverIdentity{
			DisplayName: displayName(d.FirstName, d.LastName),
			PhotoURL:    d.PhotoURL,
			Rating:      d.Rating,
			Phone:       phone,
		},
		Vehicle: PublicDriverVehicle{
			Make: d.Make, Model: d.Model, Colour: d.Colour,
			Plate: d.Plate, VehicleClass: d.VehicleClass,
		},
	}
}

// displayName is first name plus last initial, so a passenger can recognise
// the driver without receiving their full name.
func displayName(first, last string) string {
	first, last = strings.TrimSpace(first), strings.TrimSpace(last)
	if last == "" {
		return first
	}
	initial := []rune(last)[0]
	if first == "" {
		return string(initial) + "."
	}
	return first + " " + string(initial) + "."
}
