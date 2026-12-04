package fieldcrypto

import (
	"context"
	"errors"
	"fmt"
	"regexp"
	"strings"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Target is one column the backfill seals. Rows are addressed by their key
// columns; a row is rewritten only if its stored value is still the one the
// backfill read, so a concurrent writer always wins.
type Target struct {
	Table      string
	Column     string
	KeyColumns []string
	// Text is true for text columns, false for bytea.
	Text bool
	// Location is the AAD the column's values are sealed with.
	Location string
	// Legacy turns a stored value that is not in envelope format into
	// plaintext: nil means the stored value already is the plaintext.
	Legacy func([]byte) ([]byte, error)
	// IndexColumn, when set, is the column holding the value's blind index
	// (X2): the backfill also fills it, and selects rows whose index is
	// missing even when the value is already sealed. IndexKind is the
	// BlindIndex kind.
	IndexColumn string
	IndexKind   string
	// SkipEmpty leaves empty strings alone (Text targets): an empty contact
	// field carries no personal data and several features test for it.
	SkipEmpty bool
}

var identPattern = regexp.MustCompile(`^[a-z_][a-z0-9_]*$`)

func (t Target) validate() error {
	if !identPattern.MatchString(t.Table) || !identPattern.MatchString(t.Column) || len(t.KeyColumns) == 0 || t.Location == "" ||
		(t.IndexColumn != "" && (!identPattern.MatchString(t.IndexColumn) || t.IndexKind == "")) {
		return errors.New("fieldcrypto: invalid backfill target")
	}
	for _, k := range t.KeyColumns {
		if !identPattern.MatchString(k) {
			return errors.New("fieldcrypto: invalid backfill key column")
		}
	}
	return nil
}

// BackfillResult reports one pass.
type BackfillResult struct {
	Scanned, Sealed, Skipped int
}

// Backfill seals up to batch values in target that are legacy plaintext or
// sealed under a retired key. It is idempotent and resumable: values already
// sealed under the current key are never selected again.
func Backfill(ctx context.Context, pool *pgxpool.Pool, e *Envelope, target Target, batch int) (BackfillResult, error) {
	var result BackfillResult
	if e == nil {
		return result, ErrNoKeysConfigured
	}
	if err := target.validate(); err != nil {
		return result, err
	}
	if batch <= 0 {
		batch = 200
	}
	marker := "('" + envelopePrefix + "' || $1::text || '.')"
	if !target.Text {
		marker = "convert_to(" + marker + ", 'UTF8')"
	}
	keys := strings.Join(target.KeyColumns, ",")
	pending := fmt.Sprintf("position(%s in %s) <> 1", marker, target.Column)
	if target.IndexColumn != "" && blindIndexKey.Load() != nil {
		pending = "(" + pending + " OR " + target.IndexColumn + " IS NULL)"
	}
	if target.SkipEmpty {
		pending += " AND " + target.Column + " <> ''"
	}
	query := fmt.Sprintf(`SELECT %s, %s FROM %s WHERE %s IS NOT NULL AND %s LIMIT $2`,
		keys, target.Column, target.Table, target.Column, pending)
	rows, err := pool.Query(ctx, query, e.CurrentKeyID(), batch)
	if err != nil {
		return result, fmt.Errorf("fieldcrypto: backfill select %s.%s: %w", target.Table, target.Column, err)
	}
	type candidate struct {
		keys  []any
		value []byte
	}
	var candidates []candidate
	for rows.Next() {
		dest := make([]any, len(target.KeyColumns)+1)
		keyVals := make([]string, len(target.KeyColumns))
		for i := range keyVals {
			dest[i] = &keyVals[i]
		}
		var value []byte
		var text string
		if target.Text {
			dest[len(keyVals)] = &text
		} else {
			dest[len(keyVals)] = &value
		}
		if err := rows.Scan(dest...); err != nil {
			rows.Close()
			return result, err
		}
		if target.Text {
			value = []byte(text)
		}
		k := make([]any, len(keyVals))
		for i, v := range keyVals {
			k[i] = v
		}
		candidates = append(candidates, candidate{keys: k, value: value})
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return result, err
	}

	where := make([]string, len(target.KeyColumns))
	for i, k := range target.KeyColumns {
		where[i] = fmt.Sprintf("%s = $%d", k, i+3)
	}
	set := fmt.Sprintf("%s = $1", target.Column)
	if target.IndexColumn != "" {
		set += fmt.Sprintf(", %s = $%d", target.IndexColumn, len(target.KeyColumns)+3)
	}
	update := fmt.Sprintf(`UPDATE %s SET %s WHERE %s = $2 AND %s`, target.Table, set, target.Column, strings.Join(where, " AND "))
	for _, c := range candidates {
		result.Scanned++
		plaintext, err := e.plaintextOf(ctx, target, c.value)
		if err != nil {
			result.Skipped++
			continue
		}
		sealed, err := e.Seal(ctx, target.Location, plaintext)
		if err != nil {
			return result, err
		}
		args := []any{storeValue(target, sealed), storeValue(target, c.value)}
		args = append(args, c.keys...)
		if target.IndexColumn != "" {
			args = append(args, BlindIndex(target.IndexKind, string(plaintext)))
		}
		tag, err := pool.Exec(ctx, update, args...)
		if err != nil {
			return result, fmt.Errorf("fieldcrypto: backfill update %s.%s: %w", target.Table, target.Column, err)
		}
		if tag.RowsAffected() == 1 {
			result.Sealed++
		} else {
			result.Skipped++
		}
	}
	return result, nil
}

func storeValue(t Target, v []byte) any {
	if t.Text {
		return string(v)
	}
	return v
}

func (e *Envelope) plaintextOf(ctx context.Context, t Target, stored []byte) ([]byte, error) {
	if IsSealed(stored) {
		plaintext, _, err := e.Open(ctx, t.Location, stored)
		return plaintext, err
	}
	if t.Legacy != nil {
		return t.Legacy(stored)
	}
	return stored, nil
}

// BackfillAll runs passes over every target until each reports no further
// work (or an error).
func BackfillAll(ctx context.Context, pool *pgxpool.Pool, e *Envelope, targets []Target, batch int) (map[string]BackfillResult, error) {
	out := map[string]BackfillResult{}
	for _, t := range targets {
		var total BackfillResult
		for {
			r, err := Backfill(ctx, pool, e, t, batch)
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
		out[t.Table+"."+t.Column] = total
	}
	return out, nil
}
