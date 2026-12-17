package main

import (
	"go/ast"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func TestRegisterFollowsTheActualHTTPReceiver(t *testing.T) {
	dir := t.TempDir()
	src := `package fixture
type Handler struct { service *Service }
type Service struct {}
type Context struct {}
func NewHandler() *Handler { return nil }
func (h *Handler) Options(c *Context) {
	h.parse(c)
	h.service.Check(c)
}
func (h *Handler) parse(c *Context) { c.Query("parcel") }
func (h *Handler) Check(c *Context) { c.Query("lat") }
func (s *Service) Check(c *Context) {}
func Register(group *Router) {
	handler := NewHandler()
	group.POST("/bookings", func(c *Context) { handler.Options(c) })
}
`
	if err := os.WriteFile(filepath.Join(dir, "routes.go"), []byte(src), 0o600); err != nil {
		t.Fatal(err)
	}
	p := index(dir)
	register := p.funcs["Register"]
	lit := routeClosure(register, "POST", "/bookings")
	if lit == nil {
		t.Fatal("route closure was not found")
	}
	closure := &ast.FuncDecl{Name: ast.NewIdent("closure"), Type: lit.Type, Body: lit.Body}
	var op operation
	analyse(p, closure, &op, map[*ast.FuncDecl]bool{}, closureReceiverTypes(p, register))
	if !reflect.DeepEqual(op.Query, []string{"parcel"}) {
		t.Fatalf("unexpected request parameters: %v", op.Query)
	}
}
