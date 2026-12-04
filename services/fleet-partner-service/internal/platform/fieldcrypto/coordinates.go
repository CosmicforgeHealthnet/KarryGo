package fieldcrypto

import (
	"context"
	"errors"
	"fmt"
	"strconv"
	"strings"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Sealed coordinate pairs (spec 64.4/64.5, X2). A person's precise location
// is sealed as "latitude,longitude" into one text column and the numeric
// columns are left NULL; without a configured envelope the pair is stored in
// the numeric columns as before and the backfill moves it later.

// SealCoordinates returns what to store: either (sealed, nil, nil) or, when
// no envelope is configured or the pair is incomplete, (nil, lat, lng).
func SealCoordinates(ctx context.Context, location string, lat, lng *float64) (*string, *float64, *float64, error) {
	e := Default()
	if e == nil || lat == nil || lng == nil {
		return nil, lat, lng, nil
	}
	plain := strconv.FormatFloat(*lat, 'f', -1, 64) + "," + strconv.FormatFloat(*lng, 'f', -1, 64)
	sealed, err := e.Seal(ctx, location, []byte(plain))
	if err != nil {
		return nil, nil, nil, err
	}
	s := string(sealed)
	return &s, nil, nil, nil
}

// OpenCoordinates fills lat/lng from a sealed pair. An empty sealed value
// leaves the scanned numeric columns as they are (legacy row).
func OpenCoordinates(ctx context.Context, location, sealed string, lat, lng **float64) error {
	if sealed == "" {
		return nil
	}
	plain, err := OpenText(ctx, location, sealed)
	if err != nil {
		return err
	}
	parts := strings.Split(plain, ",")
	if len(parts) != 2 {
		return errors.New("fieldcrypto: malformed sealed coordinates")
	}
	la, err1 := strconv.ParseFloat(parts[0], 64)
	lo, err2 := strconv.ParseFloat(parts[1], 64)
	if err1 != nil || err2 != nil {
		return errors.New("fieldcrypto: malformed sealed coordinates")
	}
	*lat, *lng = &la, &lo
	return nil
}

// CoordinateTarget is one sealed coordinate pair for the backfill.
type CoordinateTarget struct {
	Table, SealedColumn, LatitudeColumn, LongitudeColumn string
	KeyColumns                                           []string
	Location                                             string
}

// BackfillCoordinates seals up to batch legacy numeric pairs (and reseals
// pairs sealed under a retired key). Like Backfill it is idempotent and a
// concurrent writer always wins.
func BackfillCoordinates(ctx context.Context, pool *pgxpool.Pool, e *Envelope, t CoordinateTarget, batch int) (BackfillResult, error) {
	var result BackfillResult
	if e == nil {
		return result, ErrNoKeysConfigured
	}
	for _, ident := range append([]string{t.Table, t.SealedColumn, t.LatitudeColumn, t.LongitudeColumn}, t.KeyColumns...) {
		if !identPattern.MatchString(ident) {
			return result, errors.New("fieldcrypto: invalid coordinate target")
		}
	}
	if batch <= 0 {
		batch = 200
	}
	keys := strings.Join(t.KeyColumns, ",")
	query := fmt.Sprintf(`SELECT %s, %s::float8, %s::float8, COALESCE(%s,'') FROM %s
		WHERE (%s IS NULL AND %s IS NOT NULL AND %s IS NOT NULL)
		   OR (%s IS NOT NULL AND position(('%s' || $1::text || '.') in %s) <> 1) LIMIT $2`,
		keys, t.LatitudeColumn, t.LongitudeColumn, t.SealedColumn, t.Table,
		t.SealedColumn, t.LatitudeColumn, t.LongitudeColumn, t.SealedColumn, envelopePrefix, t.SealedColumn)
	rows, err := pool.Query(ctx, query, e.CurrentKeyID(), batch)
	if err != nil {
		return result, fmt.Errorf("fieldcrypto: coordinate backfill select %s: %w", t.Table, err)
	}
	type candidate struct {
		keys     []any
		lat, lng *float64
		sealed   string
	}
	var candidates []candidate
	for rows.Next() {
		keyVals := make([]string, len(t.KeyColumns))
		dest := make([]any, 0, len(keyVals)+3)
		for i := range keyVals {
			dest = append(dest, &keyVals[i])
		}
		var c candidate
		dest = append(dest, &c.lat, &c.lng, &c.sealed)
		if err := rows.Scan(dest...); err != nil {
			rows.Close()
			return result, err
		}
		for _, v := range keyVals {
			c.keys = append(c.keys, v)
		}
		candidates = append(candidates, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return result, err
	}
	where := make([]string, len(t.KeyColumns))
	for i, k := range t.KeyColumns {
		where[i] = fmt.Sprintf("%s = $%d", k, i+2)
	}
	keyWhere := strings.Join(where, " AND ")
	for _, c := range candidates {
		result.Scanned++
		lat, lng := c.lat, c.lng
		if c.sealed != "" {
			if err := OpenCoordinates(ctx, t.Location, c.sealed, &lat, &lng); err != nil {
				result.Skipped++
				continue
			}
		}
		plain := strconv.FormatFloat(*lat, 'f', -1, 64) + "," + strconv.FormatFloat(*lng, 'f', -1, 64)
		sealed, err := e.Seal(ctx, t.Location, []byte(plain))
		if err != nil {
			return result, err
		}
		args := append([]any{string(sealed)}, c.keys...)
		var update string
		if c.sealed == "" {
			update = fmt.Sprintf(`UPDATE %s SET %s = $1, %s = NULL, %s = NULL WHERE %s AND %s IS NULL AND %s::float8 = $%d AND %s::float8 = $%d`,
				t.Table, t.SealedColumn, t.LatitudeColumn, t.LongitudeColumn, keyWhere, t.SealedColumn,
				t.LatitudeColumn, len(args)+1, t.LongitudeColumn, len(args)+2)
			args = append(args, *c.lat, *c.lng)
		} else {
			update = fmt.Sprintf(`UPDATE %s SET %s = $1 WHERE %s AND %s = $%d`, t.Table, t.SealedColumn, keyWhere, t.SealedColumn, len(args)+1)
			args = append(args, c.sealed)
		}
		tag, err := pool.Exec(ctx, update, args...)
		if err != nil {
			return result, fmt.Errorf("fieldcrypto: coordinate backfill update %s: %w", t.Table, err)
		}
		if tag.RowsAffected() == 1 {
			result.Sealed++
		} else {
			result.Skipped++
		}
	}
	return result, nil
}

// BackfillCoordinatesAll runs passes over every coordinate target until each
// reports no further work.
func BackfillCoordinatesAll(ctx context.Context, pool *pgxpool.Pool, e *Envelope, targets []CoordinateTarget, batch int) (map[string]BackfillResult, error) {
	out := map[string]BackfillResult{}
	for _, t := range targets {
		var total BackfillResult
		for {
			r, err := BackfillCoordinates(ctx, pool, e, t, batch)
			if err != nil {
				return out, err
			}
			total.Scanned += r.Scanned
			total.Sealed += r.Sealed
			total.Skipped += r.Skipped
			if r.Sealed == 0 {
				break
			}
		}
		out[t.Table+"."+t.SealedColumn] = total
	}
	return out, nil
}
