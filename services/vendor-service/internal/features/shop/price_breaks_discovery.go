package shop

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// attachPriceBreaks reads the retail price breaks of the given listings and
// hands each sell unit the bands that apply to it: its own bands, or the
// listing's bands when it has none of its own.
func (s *Service) attachPriceBreaks(
	ctx context.Context,
	tx pgx.Tx,
	businessID string,
	listingIDs []string,
	each func(visit func(listing, sellUnit string, add func(DiscoveryPriceBreak))),
) error {
	rows, err := tx.Query(ctx, `SELECT listing_id,sell_unit_key,min_quantity,max_quantity,unit_price_minor
		FROM shop_quantity_breaks
		WHERE business_id=$1 AND listing_id=ANY($2) AND status='ACTIVE' AND NOT wholesale_only
		ORDER BY listing_id,sell_unit_key,min_quantity`, businessID, listingIDs)
	if err != nil {
		return err
	}
	defer rows.Close()
	bands := map[[2]string][]DiscoveryPriceBreak{}
	for rows.Next() {
		var listing, key string
		var band DiscoveryPriceBreak
		if err = rows.Scan(&listing, &key, &band.MinQuantity, &band.MaxQuantity, &band.UnitPriceMinor); err != nil {
			return err
		}
		k := [2]string{listing, key}
		bands[k] = append(bands[k], band)
	}
	if err = rows.Err(); err != nil {
		return err
	}
	each(func(listing, sellUnit string, add func(DiscoveryPriceBreak)) {
		own := bands[[2]string{listing, sellUnit}]
		if len(own) == 0 {
			own = bands[[2]string{listing, ""}]
		}
		for _, b := range own {
			add(b)
		}
	})
	return nil
}
