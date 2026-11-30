package orders

import (
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"cosmicforge/logistics/shared/go/commcontract"
)

// Every status, by the phase it must have. A status added to the package and
// not listed here fails TestEveryStatusHasAChatPhase, so someone decides what
// it means for chat instead of it silently counting as closed.
var chatPhases = map[VendorStatus]ChatPhase{
	VendorStatusCreated: ChatNotYet, VendorStatusPendingPayment: ChatNotYet, VendorStatusPaid: ChatNotYet, VendorStatusSentToVendor: ChatNotYet,
	VendorStatusAccepted: ChatOpen, VendorStatusPreparing: ChatOpen, VendorStatusPicking: ChatOpen, VendorStatusSubstitutionReq: ChatOpen,
	VendorStatusAwaitingCustomer: ChatOpen, VendorStatusPacking: ChatOpen, VendorStatusReady: ChatOpen, VendorStatusReadyForPickup: ChatOpen,
	VendorStatusHandedOver: ChatOpen, VendorStatusPickedUp: ChatOpen, VendorStatusDelivering: ChatOpen,
	VendorStatusDelivered: ChatClosed, VendorStatusCompleted: ChatClosed, VendorStatusCancelled: ChatClosed, VendorStatusRejected: ChatClosed,
	VendorStatusRefundPending: ChatClosed, VendorStatusRefunded: ChatClosed, VendorStatusPartiallyRefunded: ChatClosed,
}

func TestEveryStatusHasAChatPhase(t *testing.T) {
	declared := declaredVendorStatuses(t)
	if len(declared) == 0 {
		t.Fatal("found no VendorStatus constants")
	}
	for _, s := range declared {
		want, ok := chatPhases[s]
		if !ok {
			t.Errorf("status %s has no chat phase decided in communication_test.go", s)
			continue
		}
		if got := ChatPhaseOf(s); got != want {
			t.Errorf("%s: phase %d, want %d", s, got, want)
		}
	}
	if ChatPhaseOf("SOMETHING_NEW") != ChatClosed {
		t.Fatal("an unknown status must count as closed")
	}
}

// declaredVendorStatuses reads every `VendorStatus = "..."` constant from the
// package source.
func declaredVendorStatuses(t *testing.T) []VendorStatus {
	t.Helper()
	files, _ := filepath.Glob("*.go")
	var out []VendorStatus
	fset := token.NewFileSet()
	for _, f := range files {
		if strings.HasSuffix(f, "_test.go") {
			continue
		}
		src, err := os.ReadFile(f)
		if err != nil {
			t.Fatal(err)
		}
		file, err := parser.ParseFile(fset, f, src, 0)
		if err != nil {
			t.Fatal(err)
		}
		for _, decl := range file.Decls {
			gen, ok := decl.(*ast.GenDecl)
			if !ok || gen.Tok != token.CONST {
				continue
			}
			for _, spec := range gen.Specs {
				vs := spec.(*ast.ValueSpec)
				if id, ok := vs.Type.(*ast.Ident); !ok || id.Name != "VendorStatus" {
					continue
				}
				for _, v := range vs.Values {
					if lit, ok := v.(*ast.BasicLit); ok {
						out = append(out, VendorStatus(strings.Trim(lit.Value, `"`)))
					}
				}
			}
		}
	}
	return out
}

func TestCloseReasons(t *testing.T) {
	for s, want := range map[VendorStatus]string{
		VendorStatusDelivered: commcontract.CloseCompleted, VendorStatusCompleted: commcontract.CloseCompleted,
		VendorStatusCancelled: commcontract.CloseCancelled, VendorStatusRejected: commcontract.CloseCancelled, VendorStatusRefunded: commcontract.CloseCancelled,
	} {
		if got := chatCloseReason(s); got != want {
			t.Errorf("%s: %s, want %s", s, got, want)
		}
	}
}

func TestBranchChatName(t *testing.T) {
	cases := map[[2]string]string{
		{"Mama Put", "Lekki"}:            "Mama Put - Lekki",
		{"Mama Put", "Mama Put"}:         "Mama Put",
		{"", "Lekki"}:                    "Lekki",
		{"Mama Put", ""}:                 "Mama Put",
		{"", ""}:                         "Vendor",
		{"Mama Put", "Call 08031234567"}: "Mama Put",
		{"ada@shop.com", "Ikeja"}:        "Ikeja",
	}
	for in, want := range cases {
		if got := BranchChatName(in[0], in[1]); got != want {
			t.Errorf("%q + %q = %q, want %q", in[0], in[1], got, want)
		}
	}
	long := strings.Repeat("A", 100)
	if got := BranchChatName("", long); len([]rune(got)) > 64 {
		t.Fatalf("long name not shortened: %d", len(got))
	}
	for in := range cases {
		if _, err := commcontract.CleanDisplayName(BranchChatName(in[0], in[1])); err != nil {
			t.Errorf("%v produced a name the contract refuses: %v", in, err)
		}
	}
}

func TestChatTitle(t *testing.T) {
	for in, want := range map[string]string{"vo_9f2c41ab": "Order #2C41AB", "abc": "Order #ABC", "x-1": "Order #1"} {
		if got := chatTitle(in); got != want {
			t.Errorf("%s: %s, want %s", in, got, want)
		}
	}
}
