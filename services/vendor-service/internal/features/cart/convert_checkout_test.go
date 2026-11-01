package cart

import (
	"context"
	"os"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// convertFakeTx records the statements ConvertCheckoutTx issues. Only the two
// methods the transition uses are implemented; anything else panics through
// the nil embedded interface, which is the point.
type convertFakeTx struct {
	pgx.Tx

	converted bool
	updateSQL string
	args      []any
	execs     []string
	execArgs  [][]any
}

type convertFakeRow struct {
	ok bool
}

func (r convertFakeRow) Scan(dest ...any) error {
	if !r.ok {
		return pgx.ErrNoRows
	}
	*(dest[0].(*int64)) = 8
	return nil
}

func (tx *convertFakeTx) QueryRow(_ context.Context, sql string, args ...any) pgx.Row {
	tx.updateSQL = sql
	tx.args = args
	return convertFakeRow{ok: tx.converted}
}

func (tx *convertFakeTx) Exec(_ context.Context, sql string, args ...any) (pgconn.CommandTag, error) {
	tx.execs = append(tx.execs, sql)
	tx.execArgs = append(tx.execArgs, args)
	return pgconn.NewCommandTag("INSERT 0 1"), nil
}

func TestConvertCheckoutTxConvertsCartOfPaidSession(t *testing.T) {
	tx := &convertFakeTx{converted: true}

	converted, err := ConvertCheckoutTx(context.Background(), tx, "customer-1", "cart_1", "chks_1")
	if err != nil || !converted {
		t.Fatalf("converted=%v err=%v, want true,nil", converted, err)
	}

	for _, want := range []string{
		"SET status='CONVERTED'",
		"c.status='CHECKOUT_IN_PROGRESS'",
		"s.id=$3",
		"s.status IN ('VALIDATING','VALIDATED')",
	} {
		if !strings.Contains(tx.updateSQL, want) {
			t.Fatalf("update is missing guard %q:\n%s", want, tx.updateSQL)
		}
	}
	if len(tx.args) != 3 || tx.args[0] != "cart_1" || tx.args[1] != "customer-1" || tx.args[2] != "chks_1" {
		t.Fatalf("update args = %v", tx.args)
	}

	if len(tx.execs) != 1 || !strings.Contains(tx.execs[0], "commerce_cart_history") {
		t.Fatalf("want exactly one history insert, got %v", tx.execs)
	}
	if got := tx.execArgs[0][3]; got != HistoryConverted {
		t.Fatalf("history action = %v, want %q", got, HistoryConverted)
	}
	if got := tx.execArgs[0][6]; got != int64(8) {
		t.Fatalf("history version = %v, want the converted cart version 8", got)
	}
}

func TestConvertCheckoutTxIsANoOpWhenCartMovedOn(t *testing.T) {
	tx := &convertFakeTx{converted: false}

	converted, err := ConvertCheckoutTx(context.Background(), tx, "customer-1", "cart_1", "chks_old")
	if err != nil || converted {
		t.Fatalf("converted=%v err=%v, want false,nil", converted, err)
	}
	if len(tx.execs) != 0 {
		t.Fatalf("a refused conversion must not write history, got %v", tx.execs)
	}
}

// The history action CHECK must admit the action the transition writes, or
// the conversion (and with it the payment transaction) fails at runtime.
func TestConvertedHistoryActionIsAllowedByMigration(t *testing.T) {
	up, err := os.ReadFile("../../../migrations/000138_commerce_cart_converted.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(up), "'"+HistoryConverted+"'") {
		t.Fatalf("migration 000138 does not allow %q", HistoryConverted)
	}
	for _, kept := range []string{HistoryCheckoutStarted, HistoryCheckoutReleased} {
		if !strings.Contains(string(up), "'"+kept+"'") {
			t.Fatalf("migration 000138 drops existing action %q", kept)
		}
	}
}
