package repositories

import (
	"context"
	"encoding/json"
	"fmt"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
)

// AnomalyFlag is one newly recorded fuel anomaly review flag.
type AnomalyFlag struct {
	ID                  string
	OrganizationID      string
	FuelRecordID        string
	AssetID             string
	Rule                string
	RelatedFuelRecordID string
	Details             map[string]any
}

// fuelUnits normalizes the volume/energy units an asset capacity may be
// recorded in; capacity in any other unit (tonnes, pallets) is cargo
// capacity and is never compared with a fuel quantity.
const fuelUnitExpr = `CASE lower(btrim(%s)) WHEN 'l' THEN 'l' WHEN 'litre' THEN 'l' WHEN 'litres' THEN 'l' WHEN 'liter' THEN 'l' WHEN 'liters' THEN 'l'
	WHEN 'kwh' THEN 'kwh' WHEN 'gal' THEN 'gal' WHEN 'gallon' THEN 'gal' WHEN 'gallons' THEN 'gal' ELSE NULL END`

// DetectAnomalies records review flags for fuel records recorded within the
// lookback window that break a rule, and returns only the flags this call
// created (ON CONFLICT keeps detection idempotent across sweeps).
//   - DUPLICATE: same asset, type and quantity recorded within 10 minutes
//     of an earlier record (the later record is flagged);
//   - QUANTITY_EXCEEDS_CAPACITY: quantity above the asset capacity when
//     that capacity is recorded in the same fuel unit;
//   - ODOMETER_REGRESSION: odometer below the asset's previous record.
func (r *Repository) DetectAnomalies(ctx context.Context, q database.Querier, lookbackDays, limit int) ([]AnomalyFlag, error) {
	rows, err := r.q(q).Query(ctx, `
		WITH recent AS (
			SELECT f.* FROM fleet_partner_fuel_records f
			WHERE f.recorded_at >= now() - make_interval(days => $1)
		), candidates AS (
			SELECT f.organization_id, f.id, f.asset_id, 'DUPLICATE' AS rule, d.id AS related,
				jsonb_build_object('quantity', f.quantity, 'unit', f.unit, 'recordedAt', f.recorded_at, 'earlierRecordedAt', d.recorded_at) AS details
			FROM recent f
			JOIN LATERAL (
				SELECT e.id, e.recorded_at FROM fleet_partner_fuel_records e
				WHERE e.organization_id = f.organization_id AND e.asset_id = f.asset_id AND e.id <> f.id
				  AND e.fuel_or_energy_type = f.fuel_or_energy_type AND e.quantity = f.quantity
				  AND (e.recorded_at, e.id) < (f.recorded_at, f.id)
				  AND e.recorded_at >= f.recorded_at - interval '10 minutes'
				ORDER BY e.recorded_at DESC LIMIT 1) d ON true
			UNION ALL
			SELECT f.organization_id, f.id, f.asset_id, 'QUANTITY_EXCEEDS_CAPACITY', '',
				jsonb_build_object('quantity', f.quantity, 'unit', f.unit, 'capacity', a.capacity, 'capacityUnit', a.capacity_unit)
			FROM recent f JOIN fleet_partner_assets a ON a.organization_id = f.organization_id AND a.id = f.asset_id
			WHERE a.capacity > 0 AND `+sprintfUnit("a.capacity_unit")+` IS NOT NULL
			  AND `+sprintfUnit("a.capacity_unit")+` = `+sprintfUnit("f.unit")+` AND f.quantity > a.capacity
			UNION ALL
			SELECT f.organization_id, f.id, f.asset_id, 'ODOMETER_REGRESSION', p.id,
				jsonb_build_object('odometer', f.odometer, 'previousOdometer', p.odometer, 'previousRecordedAt', p.recorded_at)
			FROM recent f
			JOIN LATERAL (
				SELECT e.id, e.odometer, e.recorded_at FROM fleet_partner_fuel_records e
				WHERE e.organization_id = f.organization_id AND e.asset_id = f.asset_id AND e.odometer IS NOT NULL
				  AND (e.recorded_at, e.id) < (f.recorded_at, f.id)
				ORDER BY e.recorded_at DESC, e.id DESC LIMIT 1) p ON true
			WHERE f.odometer IS NOT NULL AND f.odometer < p.odometer
		)
		INSERT INTO fleet_partner_fuel_anomaly_flags (id, organization_id, fuel_record_id, asset_id, rule, related_fuel_record_id, details)
		SELECT 'fan_' || replace(gen_random_uuid()::text, '-', ''), c.organization_id, c.id, c.asset_id, c.rule, c.related, c.details
		FROM candidates c
		LIMIT $2
		ON CONFLICT (fuel_record_id, rule) DO NOTHING
		RETURNING id, organization_id, fuel_record_id, asset_id, rule, related_fuel_record_id, details`, lookbackDays, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []AnomalyFlag
	for rows.Next() {
		var flag AnomalyFlag
		var raw []byte
		if err := rows.Scan(&flag.ID, &flag.OrganizationID, &flag.FuelRecordID, &flag.AssetID, &flag.Rule,
			&flag.RelatedFuelRecordID, &raw); err != nil {
			return nil, err
		}
		_ = json.Unmarshal(raw, &flag.Details)
		out = append(out, flag)
	}
	return out, rows.Err()
}

func sprintfUnit(column string) string { return fmt.Sprintf(fuelUnitExpr, column) }
