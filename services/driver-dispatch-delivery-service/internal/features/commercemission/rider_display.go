package commercemission

import (
	"context"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"
)

// riderDisplayStates are the mission states in which a rider holds (or is
// heading to) the customer's goods. Only then does a mission event carry the
// rider's display; before assignment there is nobody to show, and after the
// mission ends the customer no longer needs a way to reach them.
var riderDisplayStates = map[string]bool{
	"ASSIGNED": true, "PICKING_UP": true, "IN_TRANSIT": true,
	"RECEIVER_UNAVAILABLE": true, "TRANSFER_PENDING": true,
}

// riderDisplayTx is the customer-safe view of a rider: first name only, a
// masked contact number and the vehicle they ride. It is the most Dispatch
// shares about a rider with Vendor, and Vendor shows it only while the
// delivery is active.
// RiderPhotoLink is set at startup to the chat photo signer, so mission
// events can carry the rider's signed photo link (the same one chat uses).
// Nil, or an empty result, leaves the rider on initials.
var RiderPhotoLink func(ctx context.Context, riderID string) string

func riderDisplayTx(ctx context.Context, tx pgx.Tx, providerID string) (map[string]any, error) {
	var fullName, phone string
	err := tx.QueryRow(ctx, `SELECT COALESCE(full_name,''),COALESCE(phone,'') FROM providers WHERE id=$1::uuid`, providerID).Scan(&fullName, &phone)
	if errors.Is(err, pgx.ErrNoRows) {
		return map[string]any{}, nil
	}
	if err != nil {
		return nil, err
	}
	var brand, model, color, plate string
	err = tx.QueryRow(ctx, `SELECT COALESCE(brand,''),COALESCE(model,''),COALESCE(color,''),COALESCE(plate_number,'')
		  FROM bikes WHERE provider_id=$1::uuid AND is_active
		 ORDER BY is_primary DESC,updated_at DESC LIMIT 1`, providerID).Scan(&brand, &model, &color, &plate)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return nil, err
	}
	display := map[string]any{}
	if name := riderFirstName(fullName); name != "" {
		display["providerFirstName"] = name
	}
	if masked := maskContact(phone); masked != "" {
		display["providerContactMasked"] = masked
	}
	if vehicle := vehicleLabel(color, brand, model, plate); vehicle != "" {
		display["vehicleLabel"] = vehicle
	}
	if RiderPhotoLink != nil {
		if link := RiderPhotoLink(ctx, providerID); link != "" {
			display["providerPhotoUrl"] = link
		}
	}
	return display, nil
}

func riderFirstName(fullName string) string {
	fields := strings.Fields(fullName)
	if len(fields) == 0 {
		return ""
	}
	return fields[0]
}

// maskContact keeps the country prefix and the last four digits, which is
// enough to recognise a call or message as the rider's without publishing the
// number.
func maskContact(phone string) string {
	phone = strings.TrimSpace(phone)
	digits := 0
	for _, r := range phone {
		if r >= '0' && r <= '9' {
			digits++
		}
	}
	if digits < 8 {
		return ""
	}
	prefix := ""
	if strings.HasPrefix(phone, "+") && len(phone) > 4 {
		prefix = phone[:4]
	}
	return prefix + "******" + phone[len(phone)-4:]
}

func vehicleLabel(color, brand, model, plate string) string {
	label := strings.Join(strings.Fields(strings.Join([]string{color, brand, model}, " ")), " ")
	plate = strings.TrimSpace(plate)
	switch {
	case label != "" && plate != "":
		return label + " (" + plate + ")"
	case plate != "":
		return plate
	default:
		return label
	}
}
