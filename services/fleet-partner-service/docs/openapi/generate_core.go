//go:build ignore

// Command generate_core writes the OpenAPI 3.1 documents that close spec
// 71.3.1 ("every enabled route appears in OpenAPI with request/response/error
// examples and permission"):
//
//   - fleet-core-tenant.openapi.json and fleet-core-internal.openapi.json
//     document every live route that no other OpenAPI document in the
//     repository describes (mostly the Sections 8-13 core: organization
//     structure, access, approvals, providers, wallet, marketplace, finance,
//     and the internal provider-facing and ingest routes).
//   - fleet-route-catalogue.openapi.json documents EVERY live route once,
//     with its permission, route class, risk class, step-up, Idempotency-Key
//     and If-Match requirements and Section 63 error examples, and names the
//     detailed per-section contract(s) that carry its full schemas.
//
// Nothing here is hand-typed per route. The route set is
// internal/platform/riskregistry (which section28contract ties to the live
// manifests); route metadata comes from internal/routecatalogue (feature
// manifests, read by reflection); for directly registered routes the
// permission check, request DTO, success status and Idempotency-Key/If-Match
// handling are read from the handler's own source with go/ast; step-up from
// internal/platform/stepup; error codes are validated against
// internal/platform/errorcodes.Section63.
//
//	go run ./docs/openapi/generate_core.go   (from the service directory)
package main

import (
	"encoding/json"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/objectauth"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/riskregistry"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/stepup"
	"cosmicforge/logistics/services/fleet-partner-service/internal/routecatalogue"
)

type M = map[string]any

const (
	modulePath = "cosmicforge/logistics/services/fleet-partner-service"
	sharedPath = "cosmicforge/logistics/shared/go"

	tenantDoc    = "fleet-core-tenant.openapi.json"
	internalDoc  = "fleet-core-internal.openapi.json"
	catalogueDoc = "fleet-route-catalogue.openapi.json"
)

// Outputs lists the documents this generator owns; they are excluded when
// working out which routes other documents already describe.
var outputs = map[string]bool{tenantDoc: true, internalDoc: true, catalogueDoc: true}

// Route classes. The permission sentinels follow internal/platform/objectauth:
// a route not gated by an organization permission names the mechanism that
// does gate it, never an empty string.
const (
	classTenant          = "corporate_bearer"
	classIdentity        = "identity_session"
	classPublicAuth      = "public_pre_session"
	classPublicHealth    = "public_health"
	classMetrics         = "metrics_token"
	classPublicToken     = "public_customer_token"
	classInternal        = "internal_service_hmac"
	classProviderSelf    = "provider_self_service_hmac"
	classOrganizationAPI = "organization_api_client"
)

var classPermission = map[string]string{
	classIdentity:        "(verified session, self-ownership; not an organization permission)",
	classPublicAuth:      "(none: public pre-session authentication route, protected by rate limits and the browser boundary)",
	classPublicHealth:    "(none: public health/readiness probe)",
	classMetrics:         "(metrics bearer token, not a permission)",
	classPublicToken:     "(hashed single-resource token, not a permission)",
	classInternal:        "(HMAC caller allowlist, not a permission)",
	classProviderSelf:    "(HMAC caller allowlist plus provider membership resolution from the verified caller and :providerId, not a permission)",
	classOrganizationAPI: "(organization API client credential scope, not a staff permission)",
}

var classDescription = map[string]string{
	classTenant:          "Corporate bearer access token. Organization scope is resolved from the session, never from the request, and the permission below is checked before any repository access.",
	classIdentity:        "Bearer access token of a verified identity. No organization permission: the route acts only on the caller's own identity or sessions.",
	classPublicAuth:      "Public authentication route. No bearer token; rate limited and protected by the browser cookie boundary.",
	classPublicHealth:    "Public health or readiness probe. No authentication.",
	classMetrics:         "Prometheus metrics, guarded by the metrics bearer token when one is configured.",
	classPublicToken:     "Unauthenticated customer secure link. The hashed single-resource token in the request is the whole authorization decision.",
	classInternal:        "Internal service route. HMAC v2 service authentication (X-Service-* headers), single-use nonce, and a per-caller route allowlist.",
	classProviderSelf:    "Provider self-service route on the internal surface. The provider's owning service signs the call (HMAC v2) and vouches for :providerId; Fleet resolves the provider's own membership from the verified caller, so a provider can only reach their own records.",
	classOrganizationAPI: "Organization API client route. Authenticated with an organization API client credential.",
}

var publicAuthPaths = map[string]bool{
	"/auth/start": true, "/auth/sign-up/start": true, "/auth/sign-in/start": true, "/auth/verify": true,
	"/auth/resend": true, "/auth/refresh": true, "/auth/logout": true,
}

var identityPaths = map[string]bool{
	"/auth/phone/change": true, "/auth/select-organization": true, "/auth/step-up/start": true,
	"/auth/step-up/verify": true, "/identity/profile": true, "/sessions": true, "/sessions/:sessionId": true,
	"/sessions/:sessionId/revoke": true, "/meta": true, "/organizations": true,
}

func routeClass(path string, manifest *routecatalogue.Route) string {
	if manifest != nil {
		switch manifest.Security {
		case "customerToken":
			return classPublicToken
		case "internalHmac":
			return classInternal
		}
	}
	switch {
	case strings.HasPrefix(path, routecatalogue.InternalPrefix+"/providers/:providerId"):
		return classProviderSelf
	case strings.HasPrefix(path, routecatalogue.InternalPrefix):
		return classInternal
	case strings.HasPrefix(path, routecatalogue.OrganizationAPIPrefix):
		return classOrganizationAPI
	case path == "/metrics":
		return classMetrics
	case !strings.HasPrefix(path, "/fleet-partner/"):
		return classPublicHealth
	}
	rel := strings.TrimPrefix(path, routecatalogue.TenantPrefix)
	if publicAuthPaths[rel] {
		return classPublicAuth
	}
	if identityPaths[rel] {
		return classIdentity
	}
	return classTenant
}

// ---------------------------------------------------------------------------
// Route metadata

type routeMeta struct {
	Method, Path string
	Class        string
	RiskClass    string
	Manifest     *routecatalogue.Route
	Registered   *routecatalogue.Registered
	Permission   string
	PermSource   string
	StepUp       string
	Idempotency  string // "required", "accepted" or ""
	IfMatch      string // "required", "required_or_body_version", "optional" or ""
	Request      M      // JSON schema, nil when no DTO is known
	RequestType  string
	Success      string // "200" or "201"
	List         bool
	Detailed     []string // other documents that describe the route
}

func collect(serviceRoot string) []*routeMeta {
	// Several live routes can share one riskregistry key: CRM's customer-token
	// accept/reject are keyed under the corporate prefix like the staff
	// routes of the same name, but served under /fleet-partner/public/v1.
	// Each live route gets its own operation at the path it is served at.
	manifested := map[string][]routecatalogue.Route{}
	for _, r := range routecatalogue.Manifested() {
		manifested[r.Method+" "+r.Path] = append(manifested[r.Method+" "+r.Path], r)
	}
	registered := map[string]routecatalogue.Registered{}
	for _, list := range [][]routecatalogue.Registered{routecatalogue.Manifestless(), routecatalogue.StaticPlatform(), routecatalogue.PendingObjectDeclaration()} {
		for _, r := range list {
			registered[r.Method+" "+r.Path] = r
		}
	}
	src := newSourceIndex(serviceRoot)
	var out []*routeMeta
	var unresolved []string
	for _, e := range riskregistry.All() {
		key := e.Method + " " + e.Path
		var metas []*routeMeta
		for _, r := range manifested[key] {
			r := r
			m := &routeMeta{Method: e.Method, Path: r.ServedPath(), RiskClass: e.RiskClass, Success: "200", Manifest: &r}
			m.Class = routeClass(m.Path, &r)
			m.Permission, m.PermSource = r.Permission, "manifest"
			if r.IdempotencyRequired {
				m.Idempotency = "required"
			}
			if r.ExpectedVersionRequired {
				m.IfMatch = "required_or_body_version"
			}
			if strings.HasPrefix(r.OperationID, "create") {
				m.Success = "201"
			}
			m.List = strings.HasPrefix(r.OperationID, "list")
			metas = append(metas, m)
		}
		if r, ok := registered[key]; ok {
			r := r
			m := &routeMeta{Method: e.Method, Path: e.Path, RiskClass: e.RiskClass, Success: "200", Registered: &r}
			m.Class = routeClass(e.Path, nil)
			if r.Package != "" {
				facts := src.analyze(r.Package, r.Handler)
				if facts.permission != "" {
					m.Permission, m.PermSource = facts.permission, "handler source "+r.Package+"."+r.Handler
				}
				m.Idempotency, m.IfMatch = facts.idempotency, facts.ifMatch
				m.Request, m.RequestType = facts.request, facts.requestType
				if facts.created {
					m.Success = "201"
				}
				m.List = facts.list
			}
			metas = append(metas, m)
		}
		if len(metas) == 0 {
			unresolved = append(unresolved, key+" (in riskregistry but in no routecatalogue list)")
			continue
		}
		for _, m := range metas {
			if m.Permission == "" && m.Class == classTenant {
				if decl := objectauth.Classify(e.Method, e.Path, ""); decl.RequiredPermission != "" && !strings.HasPrefix(decl.RequiredPermission, "(") {
					m.Permission, m.PermSource = decl.RequiredPermission, "internal/platform/objectauth"
				}
			}
			if m.Permission == "" && m.Class != classTenant {
				m.Permission, m.PermSource = classPermission[m.Class], "route class"
			}
			if m.Permission == "" {
				unresolved = append(unresolved, m.Method+" "+m.Path+" (corporate route with no resolvable permission)")
			}
			if action, ok := stepup.RouteActionClass(e.Method, e.Path); ok && m.Class == classTenant {
				m.StepUp = action
			}
			out = append(out, m)
		}
	}
	if len(unresolved) > 0 {
		sort.Strings(unresolved)
		fmt.Fprintln(os.Stderr, "unresolved routes:\n  "+strings.Join(unresolved, "\n  "))
		os.Exit(1)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Path != out[j].Path {
			return out[i].Path < out[j].Path
		}
		return out[i].Method < out[j].Method
	})
	return out
}

// ---------------------------------------------------------------------------
// Source analysis (go/ast)

type pkgSource struct {
	dir     string
	funcs   map[string][]*ast.FuncDecl
	types   map[string]*ast.TypeSpec
	consts  map[string]string
	imports map[*ast.File]map[string]string
	fileOf  map[ast.Node]*ast.File
}

type sourceIndex struct {
	serviceRoot, repoRoot string
	fset                  *token.FileSet
	pkgs                  map[string]*pkgSource
}

func newSourceIndex(serviceRoot string) *sourceIndex {
	return &sourceIndex{serviceRoot: serviceRoot, repoRoot: filepath.Join(serviceRoot, "..", ".."), fset: token.NewFileSet(), pkgs: map[string]*pkgSource{}}
}

// load parses one package directory, given relative to the service root or as
// an import path inside this repository.
func (s *sourceIndex) load(rel string) *pkgSource {
	if p, ok := s.pkgs[rel]; ok {
		return p
	}
	dir := filepath.Join(s.serviceRoot, rel)
	switch {
	case strings.HasPrefix(rel, modulePath+"/"):
		dir = filepath.Join(s.serviceRoot, strings.TrimPrefix(rel, modulePath+"/"))
	case strings.HasPrefix(rel, sharedPath+"/"):
		dir = filepath.Join(s.repoRoot, "shared", "go", strings.TrimPrefix(rel, sharedPath+"/"))
	}
	p := &pkgSource{dir: dir, funcs: map[string][]*ast.FuncDecl{}, types: map[string]*ast.TypeSpec{}, consts: map[string]string{},
		imports: map[*ast.File]map[string]string{}, fileOf: map[ast.Node]*ast.File{}}
	s.pkgs[rel] = p
	entries, err := os.ReadDir(dir)
	if err != nil {
		return p
	}
	for _, entry := range entries {
		name := entry.Name()
		if entry.IsDir() || !strings.HasSuffix(name, ".go") || strings.HasSuffix(name, "_test.go") {
			continue
		}
		file, err := parser.ParseFile(s.fset, filepath.Join(dir, name), nil, parser.SkipObjectResolution)
		if err != nil {
			panic(err)
		}
		imports := map[string]string{}
		for _, spec := range file.Imports {
			path, _ := strconv.Unquote(spec.Path.Value)
			alias := path[strings.LastIndex(path, "/")+1:]
			if spec.Name != nil {
				alias = spec.Name.Name
			}
			imports[alias] = path
		}
		p.imports[file] = imports
		for _, decl := range file.Decls {
			switch d := decl.(type) {
			case *ast.FuncDecl:
				p.funcs[d.Name.Name] = append(p.funcs[d.Name.Name], d)
				p.fileOf[d] = file
			case *ast.GenDecl:
				for _, spec := range d.Specs {
					switch sp := spec.(type) {
					case *ast.TypeSpec:
						p.types[sp.Name.Name] = sp
						p.fileOf[sp] = file
					case *ast.ValueSpec:
						if d.Tok != token.CONST {
							continue
						}
						for i, name := range sp.Names {
							if i < len(sp.Values) {
								if lit, ok := sp.Values[i].(*ast.BasicLit); ok && lit.Kind == token.STRING {
									p.consts[name.Name], _ = strconv.Unquote(lit.Value)
								}
							}
						}
					}
				}
			}
		}
	}
	return p
}

var permissionPattern = regexp.MustCompile(`^[a-z][a-z0-9_]*(\.[a-z0-9_]+)+$`)

type handlerFacts struct {
	permission  string
	idempotency string
	ifMatch     string
	request     M
	requestType string
	created     bool
	list        bool
}

func calleeName(call *ast.CallExpr) (string, string) {
	switch fn := call.Fun.(type) {
	case *ast.Ident:
		return "", fn.Name
	case *ast.SelectorExpr:
		if x, ok := fn.X.(*ast.Ident); ok {
			return x.Name, fn.Sel.Name
		}
		// A call through a field (h.service.X) is never a package-local
		// helper; "." marks it so reach does not follow it.
		return ".", fn.Sel.Name
	}
	return "", ""
}

func receiverTypeName(fn *ast.FuncDecl) string {
	if fn.Recv == nil || len(fn.Recv.List) == 0 {
		return ""
	}
	t := fn.Recv.List[0].Type
	if star, ok := t.(*ast.StarExpr); ok {
		t = star.X
	}
	if id, ok := t.(*ast.Ident); ok {
		return id.Name
	}
	return ""
}

func receiverName(fn *ast.FuncDecl) string {
	if fn.Recv == nil || len(fn.Recv.List) == 0 || len(fn.Recv.List[0].Names) == 0 {
		return ""
	}
	return fn.Recv.List[0].Names[0].Name
}

func stringValue(p *pkgSource, expr ast.Expr) string {
	switch e := expr.(type) {
	case *ast.BasicLit:
		if e.Kind == token.STRING {
			v, _ := strconv.Unquote(e.Value)
			return v
		}
	case *ast.Ident:
		return p.consts[e.Name]
	}
	return ""
}

// reach returns the handler's declarations followed by every package-local
// function they (transitively, up to depth 3) call, in breadth-first order.
func (s *sourceIndex) reach(p *pkgSource, root *ast.FuncDecl) []*ast.FuncDecl {
	var order []*ast.FuncDecl
	seen := map[*ast.FuncDecl]bool{}
	frontier := []*ast.FuncDecl{root}
	for depth := 0; depth <= 3 && len(frontier) > 0; depth++ {
		var next []*ast.FuncDecl
		for _, fn := range frontier {
			if seen[fn] || fn.Body == nil {
				continue
			}
			seen[fn] = true
			order = append(order, fn)
			imports := p.imports[p.fileOf[fn]]
			ast.Inspect(fn.Body, func(n ast.Node) bool {
				call, ok := n.(*ast.CallExpr)
				if !ok {
					return true
				}
				recv, name := calleeName(call)
				_ = imports
				// Follow only plain package functions and methods on the
				// handler's own receiver; anything else (an import, a field's
				// method) could collide by name with an unrelated local
				// function.
				switch recv {
				case "":
					for _, candidate := range p.funcs[name] {
						if candidate.Recv == nil {
							next = append(next, candidate)
						}
					}
				case receiverName(fn):
					for _, candidate := range p.funcs[name] {
						if recv != "" && receiverTypeName(candidate) == receiverTypeName(fn) {
							next = append(next, candidate)
						}
					}
				}
				return true
			})
		}
		frontier = next
	}
	return order
}

func (s *sourceIndex) analyze(rel, handler string) handlerFacts {
	p := s.load(rel)
	receiverType, name := "", handler
	if i := strings.Index(handler, "."); i >= 0 {
		receiverType, name = handler[:i], handler[i+1:]
	}
	var roots []*ast.FuncDecl
	for _, fn := range p.funcs[name] {
		if receiverType == "" || receiverTypeName(fn) == receiverType {
			roots = append(roots, fn)
		}
	}
	if len(roots) != 1 {
		panic(fmt.Sprintf("handler %s matches %d functions in %s; qualify it as Type.method", handler, len(roots), rel))
	}
	var facts handlerFacts
	reached := s.reach(p, roots[0])
	for _, fn := range reached {
		imports := p.imports[p.fileOf[fn]]
		idemVars := map[string]bool{}
		ast.Inspect(fn.Body, func(n ast.Node) bool {
			switch node := n.(type) {
			case *ast.CallExpr:
				recv, name := calleeName(node)
				lower := strings.ToLower(name)
				if facts.permission == "" && (strings.Contains(lower, "authoriz") || strings.Contains(lower, "permission") ||
					strings.Contains(lower, "gate") || strings.HasPrefix(lower, "require") || strings.HasPrefix(lower, "tenantwith")) {
					if _, isImport := imports[recv]; !isImport || recv == "" {
						for _, arg := range node.Args {
							if v := stringValue(p, arg); permissionPattern.MatchString(v) {
								facts.permission = v
								break
							}
						}
					}
				}
				if imports[recv] == modulePath+"/internal/platform/respond" && fn == reached[0] {
					switch name {
					case "Created":
						facts.created = true
					case "List":
						facts.list = true
					case "JSON":
						if len(node.Args) > 1 && exprString(node.Args[1]) == "http.StatusCreated" {
							facts.created = true
						}
					}
				}
				if imports[recv] == modulePath+"/internal/platform/concurrency" {
					switch name {
					case "ParseIfMatch":
						if facts.ifMatch == "" {
							facts.ifMatch = "required"
						}
					case "ExpectedVersion":
						facts.ifMatch = "required_or_body_version"
					}
				}
				if facts.request == nil {
					if strings.Contains(lower, "bind") || strings.Contains(lower, "decode") || strings.Contains(lower, "unmarshal") {
						for _, arg := range node.Args {
							if u, ok := arg.(*ast.UnaryExpr); ok && u.Op == token.AND {
								if id, ok := u.X.(*ast.Ident); ok {
									if typ := localVarType(fn, id.Name); typ != nil {
										facts.request = s.schemaFor(p, p.fileOf[fn], typ, 0, map[string]bool{})
										facts.requestType = exprString(typ)
									}
								}
							}
						}
					}
				}
			case *ast.AssignStmt:
				for i, rhs := range node.Rhs {
					if containsLiteral(rhs, "Idempotency-Key") && i < len(node.Lhs) {
						if id, ok := node.Lhs[i].(*ast.Ident); ok {
							idemVars[id.Name] = true
						}
					}
				}
			case *ast.IfStmt:
				if cond, ok := node.Cond.(*ast.BinaryExpr); ok && cond.Op == token.EQL && isEmptyString(cond.Y) {
					if containsLiteral(cond.X, "Idempotency-Key") {
						facts.idempotency = "required"
					}
					if id, ok := cond.X.(*ast.Ident); ok && idemVars[id.Name] {
						facts.idempotency = "required"
					}
				}
				if node.Init != nil && containsLiteral(node.Init, "If-Match") {
					facts.ifMatch = "optional"
				}
			case *ast.BasicLit:
				if node.Kind == token.STRING && node.Value == `"Idempotency-Key"` && facts.idempotency == "" {
					facts.idempotency = "accepted"
				}
			}
			return true
		})
	}
	return facts
}

func containsLiteral(n ast.Node, literal string) bool {
	found := false
	ast.Inspect(n, func(x ast.Node) bool {
		if lit, ok := x.(*ast.BasicLit); ok && lit.Kind == token.STRING && lit.Value == strconv.Quote(literal) {
			found = true
		}
		return !found
	})
	return found
}

func isEmptyString(e ast.Expr) bool {
	lit, ok := e.(*ast.BasicLit)
	return ok && lit.Kind == token.STRING && lit.Value == `""`
}

// localVarType finds the declared type of a local variable: `var x T`,
// `x := T{}` or `x := &T{}`.
func localVarType(fn *ast.FuncDecl, name string) ast.Expr {
	var typ ast.Expr
	ast.Inspect(fn.Body, func(n ast.Node) bool {
		if typ != nil {
			return false
		}
		switch node := n.(type) {
		case *ast.ValueSpec:
			for _, id := range node.Names {
				if id.Name == name && node.Type != nil {
					typ = node.Type
				}
			}
		case *ast.AssignStmt:
			for i, lhs := range node.Lhs {
				id, ok := lhs.(*ast.Ident)
				if !ok || id.Name != name || i >= len(node.Rhs) {
					continue
				}
				rhs := node.Rhs[i]
				if u, ok := rhs.(*ast.UnaryExpr); ok && u.Op == token.AND {
					rhs = u.X
				}
				if lit, ok := rhs.(*ast.CompositeLit); ok && lit.Type != nil {
					typ = lit.Type
				}
			}
		}
		return true
	})
	return typ
}

func exprString(e ast.Expr) string {
	switch t := e.(type) {
	case *ast.Ident:
		return t.Name
	case *ast.SelectorExpr:
		return exprString(t.X) + "." + t.Sel.Name
	case *ast.StarExpr:
		return "*" + exprString(t.X)
	case *ast.StructType:
		return "struct{...}"
	case *ast.ArrayType:
		return "[]" + exprString(t.Elt)
	}
	return "?"
}

func (s *sourceIndex) schemaFor(p *pkgSource, file *ast.File, e ast.Expr, depth int, seen map[string]bool) M {
	if depth > 5 {
		return M{"type": "object"}
	}
	switch t := e.(type) {
	case *ast.StarExpr:
		return s.schemaFor(p, file, t.X, depth, seen)
	case *ast.ArrayType:
		if id, ok := t.Elt.(*ast.Ident); ok && id.Name == "byte" {
			return M{"type": "string", "contentEncoding": "base64"}
		}
		return M{"type": "array", "items": s.schemaFor(p, file, t.Elt, depth+1, seen)}
	case *ast.MapType:
		return M{"type": "object", "additionalProperties": s.schemaFor(p, file, t.Value, depth+1, seen)}
	case *ast.InterfaceType:
		return M{}
	case *ast.StructType:
		return s.structSchema(p, file, t, depth, seen)
	case *ast.Ident:
		switch t.Name {
		case "string":
			return M{"type": "string"}
		case "bool":
			return M{"type": "boolean"}
		case "int", "int8", "int16", "int32", "uint", "uint8", "uint16", "uint32":
			return M{"type": "integer"}
		case "int64", "uint64":
			return M{"type": "integer", "format": "int64"}
		case "float32", "float64":
			return M{"type": "number"}
		case "any":
			return M{}
		}
		key := p.dir + "." + t.Name
		if spec, ok := p.types[t.Name]; ok && !seen[key] {
			seen[key] = true
			defer delete(seen, key)
			return s.schemaFor(p, p.fileOf[spec], spec.Type, depth+1, seen)
		}
		return M{"type": "object"}
	case *ast.SelectorExpr:
		x, ok := t.X.(*ast.Ident)
		if !ok {
			return M{"type": "object"}
		}
		path := p.imports[file][x.Name]
		switch path + "." + t.Sel.Name {
		case "time.Time":
			return M{"type": "string", "format": "date-time"}
		case "time.Duration":
			return M{"type": "integer", "format": "int64"}
		case "encoding/json.RawMessage":
			return M{}
		}
		if strings.HasPrefix(path, modulePath+"/") || strings.HasPrefix(path, sharedPath+"/") {
			other := s.load(path)
			key := other.dir + "." + t.Sel.Name
			if spec, ok := other.types[t.Sel.Name]; ok && !seen[key] {
				seen[key] = true
				defer delete(seen, key)
				return s.schemaFor(other, other.fileOf[spec], spec.Type, depth+1, seen)
			}
		}
		return M{"type": "object"}
	}
	return M{"type": "object"}
}

func (s *sourceIndex) structSchema(p *pkgSource, file *ast.File, st *ast.StructType, depth int, seen map[string]bool) M {
	props := M{}
	var required []any
	for _, field := range st.Fields.List {
		tag := ""
		if field.Tag != nil {
			tag, _ = strconv.Unquote(field.Tag.Value)
		}
		jsonTag := lookupTag(tag, "json")
		if jsonTag == "-" {
			continue
		}
		parts := strings.Split(jsonTag, ",")
		if len(field.Names) == 0 {
			embedded := s.schemaFor(p, file, field.Type, depth+1, seen)
			if inner, ok := embedded["properties"].(M); ok && parts[0] == "" {
				for k, v := range inner {
					props[k] = v
				}
				if req, ok := embedded["required"].([]any); ok {
					required = append(required, req...)
				}
				continue
			}
		}
		for _, name := range field.Names {
			if !name.IsExported() {
				continue
			}
			jsonName := parts[0]
			if jsonName == "" {
				jsonName = name.Name
			}
			props[jsonName] = s.schemaFor(p, file, field.Type, depth+1, seen)
			binding := lookupTag(tag, "binding") + "," + lookupTag(tag, "validate")
			if strings.Contains(binding, "required") {
				required = append(required, jsonName)
			}
		}
	}
	out := M{"type": "object", "properties": props}
	if len(required) > 0 {
		out["required"] = required
	}
	return out
}

func lookupTag(tag, key string) string {
	for _, part := range strings.Fields(tag) {
		if strings.HasPrefix(part, key+":") {
			v, _ := strconv.Unquote(strings.TrimPrefix(part, key+":"))
			return v
		}
	}
	return ""
}

// example builds a deterministic example value from a schema.
func example(schema M, name string, depth int) any {
	if depth > 6 {
		return M{}
	}
	switch schema["type"] {
	case "string":
		switch {
		case schema["format"] == "date-time":
			return "2026-01-15T09:30:00Z"
		case schema["contentEncoding"] == "base64":
			return "ZXhhbXBsZQ=="
		case strings.HasSuffix(name, "Id") || strings.HasSuffix(name, "ID") || name == "id":
			return "0190f2a4-7c1e-7b3a-9d2e-5f6a7b8c9d0e"
		case strings.Contains(strings.ToLower(name), "currency"):
			return "NGN"
		case strings.Contains(strings.ToLower(name), "reason"):
			return "Operator correction"
		}
		return "example"
	case "integer":
		if strings.Contains(strings.ToLower(name), "version") {
			return 3
		}
		return 1
	case "number":
		return 6.5244
	case "boolean":
		return true
	case "array":
		items, _ := schema["items"].(M)
		if items == nil {
			return []any{}
		}
		return []any{example(items, strings.TrimSuffix(name, "s"), depth+1)}
	case "object":
		props, _ := schema["properties"].(M)
		out := M{}
		for k, v := range props {
			if sub, ok := v.(M); ok {
				out[k] = example(sub, k, depth+1)
			}
		}
		return out
	}
	return M{}
}

// ---------------------------------------------------------------------------
// Errors (Section 63)

type errorCase struct {
	status, code, message string
}

// errorMessages carries the Section 63 "Meaning" column for the codes used.
var errorMessages = map[string]string{
	"authentication_required":  "No valid access token.",
	"invalid_token":            "Malformed, expired, wrong audience or revoked token.",
	"mfa_required":             "Step-up authentication required.",
	"forbidden":                "Permission denied.",
	"branch_scope_forbidden":   "User lacks branch/resource scope.",
	"resource_not_found":       "Missing or hidden resource.",
	"validation_error":         "Field or semantic validation failed.",
	"idempotency_key_required": "Required command key absent.",
	"idempotency_conflict":     "Same key used with different request hash.",
	"version_conflict":         "If-Match/version stale.",
	"state_transition_invalid": "Requested transition not permitted.",
	"rate_limit_exceeded":      "Too many requests.",
	"downstream_unavailable":   "A dependency is unavailable.",
	"internal_error":           "Unexpected server error.",
}

func errorCases(m *routeMeta) []errorCase {
	var cases []errorCase
	add := func(status, code string) { cases = append(cases, errorCase{status, code, errorMessages[code]}) }
	switch m.Class {
	case classPublicHealth:
		add("503", "downstream_unavailable")
		add("429", "rate_limit_exceeded")
		return cases
	case classMetrics:
		add("401", "authentication_required")
		add("429", "rate_limit_exceeded")
		return cases
	}
	if m.Class == classPublicAuth || m.Class == classPublicToken {
		add("401", "invalid_token")
	} else {
		add("401", "authentication_required")
	}
	if m.StepUp != "" {
		add("401", "mfa_required")
	}
	add("403", "forbidden")
	if m.Class == classTenant {
		add("403", "branch_scope_forbidden")
	}
	// 404 covers a missing or hidden path resource, a referenced resource
	// outside the caller's scope, and a capability whose flag is off (those
	// answer not-found rather than vanishing).
	add("404", "resource_not_found")
	if m.Idempotency == "required" {
		add("400", "idempotency_key_required")
	}
	if m.Idempotency != "" {
		add("409", "idempotency_conflict")
	}
	if m.IfMatch != "" {
		add("409", "version_conflict")
	}
	if m.Method != "GET" {
		add("409", "state_transition_invalid")
	}
	// Reads validate their query filters and cursor too.
	add("422", "validation_error")
	add("429", "rate_limit_exceeded")
	add("500", "internal_error")
	return cases
}

func errorResponses(m *routeMeta) M {
	byStatus := map[string][]errorCase{}
	for _, c := range errorCases(m) {
		if _, ok := errorcodes.Section63[apperrors.Code(c.code)]; !ok {
			panic("error code not in the Section 63 catalogue: " + c.code)
		}
		if want := errorcodes.Section63[apperrors.Code(c.code)]; strconv.Itoa(want) != c.status {
			panic(fmt.Sprintf("%s is %d in Section 63, not %s", c.code, want, c.status))
		}
		byStatus[c.status] = append(byStatus[c.status], c)
	}
	out := M{}
	for status, cs := range byStatus {
		examples := M{}
		var codes []string
		for _, c := range cs {
			codes = append(codes, c.code)
			details := []any{}
			if c.code == "validation_error" {
				details = []any{M{"field": "name", "message": "must not be empty"}}
			}
			examples[c.code] = M{"summary": c.message, "value": M{"error": M{
				"code": c.code, "message": c.message, "retryable": c.code == "rate_limit_exceeded" || c.code == "downstream_unavailable",
				"details": details, "requestId": "req_01J2X4ZK7Q9W8E6R5T4Y3U2I1O",
			}}}
		}
		out[status] = M{
			"description": "Section 63 error: " + strings.Join(codes, ", ") + ".",
			"content":     M{"application/json": M{"schema": M{"$ref": "#/components/schemas/ErrorEnvelope"}, "examples": examples}},
		}
	}
	return out
}

// ---------------------------------------------------------------------------
// Operations

var paramPattern = regexp.MustCompile(`:([A-Za-z0-9_]+)`)

func openAPIPath(path string) string { return paramPattern.ReplaceAllString(path, "{$1}") }

func operationID(m *routeMeta) string {
	if m.Manifest != nil && m.Manifest.OperationID != "" {
		id := m.Manifest.OperationID
		if strings.HasPrefix(m.Path, routecatalogue.InternalPrefix) && !strings.HasPrefix(id, "internal") {
			id = "internal" + strings.ToUpper(id[:1]) + id[1:]
		}
		return id
	}
	path := m.Path
	prefix := ""
	switch {
	case strings.HasPrefix(path, routecatalogue.InternalPrefix):
		path, prefix = strings.TrimPrefix(path, routecatalogue.InternalPrefix), "internal"
	case strings.HasPrefix(path, routecatalogue.OrganizationAPIPrefix):
		path, prefix = strings.TrimPrefix(path, routecatalogue.OrganizationAPIPrefix), "integrationApi"
	case strings.HasPrefix(path, routecatalogue.TenantPrefix):
		path = strings.TrimPrefix(path, routecatalogue.TenantPrefix)
	}
	words := []string{strings.ToLower(m.Method)}
	if prefix != "" {
		words = append(words, prefix)
	}
	for _, seg := range strings.Split(path, "/") {
		if seg == "" {
			continue
		}
		if strings.HasPrefix(seg, ":") {
			seg = "by-" + strings.TrimPrefix(seg, ":")
		}
		for _, w := range regexp.MustCompile(`[-_]`).Split(seg, -1) {
			if w != "" {
				words = append(words, w)
			}
		}
	}
	out := words[0]
	for _, w := range words[1:] {
		out += strings.ToUpper(w[:1]) + w[1:]
	}
	return out
}

func tagFor(path string) string {
	rel := path
	for _, prefix := range []string{routecatalogue.InternalPrefix, routecatalogue.OrganizationAPIPrefix, routecatalogue.TenantPrefix} {
		if strings.HasPrefix(rel, prefix) {
			rel = strings.TrimPrefix(rel, prefix)
			break
		}
	}
	seg := strings.Split(strings.TrimPrefix(rel, "/"), "/")[0]
	if seg == "" {
		seg = "platform"
	}
	switch {
	case strings.HasPrefix(path, routecatalogue.InternalPrefix):
		return "internal " + seg
	case !strings.HasPrefix(path, "/fleet-partner"):
		return "platform"
	}
	return seg
}

func security(class string) []any {
	switch class {
	case classTenant, classIdentity:
		return []any{M{"CorporateBearer": []any{}}}
	case classInternal, classProviderSelf:
		return []any{M{"ServiceHMACv2": []any{}}}
	case classOrganizationAPI:
		return []any{M{"OrganizationAPIClient": []any{}}}
	case classMetrics:
		return []any{M{"MetricsBearer": []any{}}}
	case classPublicToken:
		return []any{M{"QuotationToken": []any{}}}
	}
	return []any{}
}

func describe(m *routeMeta) string {
	var b strings.Builder
	fmt.Fprintf(&b, "%s\n\nPermission: `%s`.", classDescription[m.Class], m.Permission)
	fmt.Fprintf(&b, " Risk class: %s.", m.RiskClass)
	if m.StepUp != "" {
		fmt.Fprintf(&b, " Requires a step-up grant for action class `%s`, sent as X-Step-Up-Reference; without it the request is refused with 401 mfa_required.", m.StepUp)
	}
	switch m.Idempotency {
	case "required":
		b.WriteString(" Idempotency-Key is required; a reused key with a different request body is refused with 409 idempotency_conflict.")
	case "accepted":
		b.WriteString(" Idempotency-Key is accepted and recorded with the command.")
	}
	switch m.IfMatch {
	case "required":
		b.WriteString(" If-Match (the expected version) is required; a stale version is refused with 409 version_conflict (Section 59.10/63).")
	case "required_or_body_version":
		b.WriteString(" The expected version is required, as If-Match or expectedVersion in the body; a stale version is refused with 409 version_conflict.")
	case "optional":
		b.WriteString(" If-Match is optional; when sent, a stale version is refused with 409 version_conflict.")
	}
	return b.String()
}

func parameters(m *routeMeta) []any {
	var params []any
	for _, match := range paramPattern.FindAllStringSubmatch(m.Path, -1) {
		params = append(params, M{"name": match[1], "in": "path", "required": true,
			"schema": M{"type": "string", "minLength": 1, "maxLength": 128}, "description": "Opaque resource identifier.", "example": "0190f2a4-7c1e-7b3a-9d2e-5f6a7b8c9d0e"})
	}
	switch m.Class {
	case classInternal, classProviderSelf:
		for _, n := range []string{"ServiceName", "ServiceTimestamp", "ServiceNonce", "ServiceSignatureVersion", "ServiceSignature"} {
			params = append(params, M{"$ref": "#/components/parameters/" + n})
		}
	case classTenant:
		params = append(params, M{"$ref": "#/components/parameters/BranchID"})
	}
	params = append(params, M{"$ref": "#/components/parameters/CorrelationID"})
	if m.Idempotency != "" {
		params = append(params, M{"name": "Idempotency-Key", "in": "header", "required": m.Idempotency == "required",
			"schema": M{"type": "string", "minLength": 1, "maxLength": 255}, "example": "6f1c2d3e-idem-4b5a-9c8d-7e6f5a4b3c2d"})
	}
	if m.IfMatch != "" {
		params = append(params, M{"name": "If-Match", "in": "header", "required": m.IfMatch == "required",
			"schema": M{"type": "string"}, "example": `"3"`, "description": "Expected aggregate version."})
	}
	if m.StepUp != "" {
		params = append(params, M{"name": stepup.HeaderReference, "in": "header", "required": true,
			"schema": M{"type": "string"}, "description": "Verified step-up grant for action class " + m.StepUp + "."})
	}
	if m.List {
		params = append(params, M{"$ref": "#/components/parameters/Limit"}, M{"$ref": "#/components/parameters/Cursor"})
	}
	return params
}

func operation(m *routeMeta, detailedContracts bool) M {
	op := M{
		"operationId":            operationID(m),
		"tags":                   []any{tagFor(m.Path)},
		"summary":                m.Method + " " + m.Path,
		"description":            describe(m),
		"x-permission":           m.Permission,
		"x-permission-source":    m.PermSource,
		"x-auth-class":           m.Class,
		"x-risk-class":           m.RiskClass,
		"x-idempotency-required": m.Idempotency == "required",
		"x-if-match":             ifMatchFlag(m.IfMatch),
		"security":               security(m.Class),
		"parameters":             parameters(m),
	}
	if m.StepUp != "" {
		op["x-step-up-action-class"] = m.StepUp
	}
	if m.Manifest != nil && m.Manifest.FeatureFlag != "" {
		op["x-feature-flag"] = m.Manifest.FeatureFlag
	}
	if detailedContracts {
		op["x-detailed-contract"] = anySlice(m.Detailed)
	}
	if m.Method != "GET" && m.Method != "DELETE" {
		if m.Request != nil {
			op["x-request-dto"] = m.RequestType
			op["requestBody"] = M{"required": true, "content": M{"application/json": M{
				"schema": m.Request, "example": example(m.Request, "", 0)}}}
		} else {
			desc := "No request DTO is declared by the handler: the command takes its target from the path and an empty JSON object is sufficient."
			if m.Manifest != nil || m.Registered == nil || m.Registered.Package == "" {
				desc = "Operation-specific JSON command. The field-level schema is in the detailed contract named by x-detailed-contract, or Section 57's table for the resource (spec 59.10)."
			}
			op["requestBody"] = M{"required": false, "description": desc, "content": M{"application/json": M{
				"schema": M{"$ref": "#/components/schemas/Command"}, "example": M{}}}}
		}
	}
	responses := errorResponses(m)
	dataExample := any(M{"id": "0190f2a4-7c1e-7b3a-9d2e-5f6a7b8c9d0e", "organizationId": "0190f2a4-0000-7000-8000-000000000001", "status": "ACTIVE", "version": 3, "createdAt": "2026-01-15T09:30:00Z", "updatedAt": "2026-01-15T09:30:00Z"})
	if m.Class == classPublicHealth || m.Class == classMetrics {
		dataExample = M{"status": "ok"}
	}
	schema := "#/components/schemas/Envelope"
	if m.List {
		schema = "#/components/schemas/ListEnvelope"
		dataExample = []any{dataExample}
	}
	meta := M{"requestId": "req_01J2X4ZK7Q9W8E6R5T4Y3U2I1O"}
	if m.List {
		meta["nextCursor"] = "eyJpZCI6IjAxOTAifQ"
	}
	responses[m.Success] = M{"description": "Success. Standard Fleet envelope: the resource in data, request metadata in meta.",
		"content": M{"application/json": M{"schema": M{"$ref": schema}, "example": M{"data": dataExample, "meta": meta}}}}
	op["responses"] = responses
	return op
}

func ifMatchFlag(mode string) any {
	if mode == "" {
		return "none"
	}
	return mode
}

func anySlice(values []string) []any {
	out := make([]any, 0, len(values))
	for _, v := range values {
		out = append(out, v)
	}
	return out
}

// ---------------------------------------------------------------------------
// Existing documents

var docParam = regexp.MustCompile(`\{[^}]+\}|:[A-Za-z0-9_]+`)

// documentedBy maps "METHOD normalized-path" to the documents (other than
// this generator's outputs) that describe it. A document's paths are joined
// to its server URL when that URL is a Fleet route prefix; the Section 17/18
// documents' legacy "/api/v1/corporate/fleet" server is the corporate prefix.
func documentedBy(serviceRoot string) map[string][]string {
	out := map[string][]string{}
	for _, dir := range []string{filepath.Join(serviceRoot, "docs", "openapi"), filepath.Join(serviceRoot, "..", "..", "docs", "openapi")} {
		files, _ := filepath.Glob(filepath.Join(dir, "*.json"))
		for _, f := range files {
			name := filepath.Base(f)
			if outputs[name] {
				continue
			}
			raw, err := os.ReadFile(f)
			if err != nil {
				panic(err)
			}
			var doc struct {
				Servers []struct{ URL string } `json:"servers"`
				Paths   map[string]map[string]json.RawMessage
			}
			if err := json.Unmarshal(raw, &doc); err != nil {
				panic(f + ": " + err.Error())
			}
			label := "docs/openapi/" + name
			if !strings.Contains(filepath.ToSlash(f), "fleet-partner-service") {
				label = "../../docs/openapi/" + name
			}
			prefix := serverPrefix(doc.Servers)
			for p, item := range doc.Paths {
				for method := range item {
					key := strings.ToUpper(method) + " " + normalize(joinPrefix(prefix, p))
					out[key] = append(out[key], label)
				}
			}
		}
	}
	return out
}

func serverPrefix(servers []struct{ URL string }) string {
	for _, s := range servers {
		switch {
		case strings.HasPrefix(s.URL, "/internal/") || strings.HasPrefix(s.URL, "/fleet-partner/"):
			return s.URL
		case strings.HasPrefix(s.URL, "/api/"):
			return routecatalogue.TenantPrefix
		}
	}
	return ""
}

func joinPrefix(prefix, path string) string {
	if prefix == "" || strings.HasPrefix(path, "/fleet-partner") || strings.HasPrefix(path, "/internal") {
		return path
	}
	return prefix + path
}

func normalize(path string) string { return docParam.ReplaceAllString(path, "{}") }

// ---------------------------------------------------------------------------
// Documents

func document(title, version, description string, routes []*routeMeta, detailed bool) M {
	paths := M{}
	tagSet := map[string]bool{}
	ids := map[string]string{}
	for _, m := range routes {
		p := openAPIPath(m.Path)
		item, _ := paths[p].(M)
		if item == nil {
			item = M{}
			paths[p] = item
		}
		op := operation(m, detailed)
		id := op["operationId"].(string)
		if prior, dup := ids[id]; dup {
			op["operationId"] = id + strings.ToUpper(m.Method[:1]) + strings.ToLower(m.Method[1:])
			if prior == op["operationId"] {
				panic("duplicate operationId " + id)
			}
		}
		ids[op["operationId"].(string)] = m.Method + " " + m.Path
		tagSet[tagFor(m.Path)] = true
		item[strings.ToLower(m.Method)] = op
	}
	var tags []any
	var names []string
	for t := range tagSet {
		names = append(names, t)
	}
	sort.Strings(names)
	for _, t := range names {
		tags = append(tags, M{"name": t})
	}
	return M{
		"openapi": "3.1.0",
		"info":    M{"title": title, "version": version, "description": description},
		"servers": []any{M{"url": "/", "description": "Fleet Partner service origin; paths are absolute route templates."}},
		"tags":    tags,
		"paths":   paths,
		"components": M{
			"securitySchemes": M{
				"CorporateBearer":       M{"type": "http", "scheme": "bearer", "bearerFormat": "JWT", "description": "Corporate or identity access token."},
				"ServiceHMACv2":         M{"type": "apiKey", "in": "header", "name": "X-Service-Signature", "description": "HMAC v2 service signature over the request (with X-Service-Name, X-Service-Timestamp, X-Service-Nonce, X-Service-Signature-Version)."},
				"OrganizationAPIClient": M{"type": "http", "scheme": "bearer", "description": "Organization API client credential."},
				"MetricsBearer":         M{"type": "http", "scheme": "bearer", "description": "Metrics scrape token."},
				"QuotationToken":        M{"type": "apiKey", "in": "query", "name": "token", "description": "Hashed single-resource quotation token."},
			},
			"parameters": M{
				"ServiceName":             M{"name": "X-Service-Name", "in": "header", "required": true, "schema": M{"type": "string"}, "example": "driver-dispatch-delivery-service"},
				"ServiceTimestamp":        M{"name": "X-Service-Timestamp", "in": "header", "required": true, "schema": M{"type": "string"}, "example": "1767000000"},
				"ServiceNonce":            M{"name": "X-Service-Nonce", "in": "header", "required": true, "schema": M{"type": "string"}, "example": "8d1e6f0a-nonce"},
				"ServiceSignatureVersion": M{"name": "X-Service-Signature-Version", "in": "header", "required": true, "schema": M{"type": "string"}, "example": "2"},
				"ServiceSignature":        M{"name": "X-Service-Signature", "in": "header", "required": true, "schema": M{"type": "string"}},
				"BranchID":                M{"name": "branchId", "in": "query", "required": false, "schema": M{"type": "string"}, "description": "Narrows to one permitted branch; never widens the session's branch scope."},
				"CorrelationID":           M{"name": "X-Correlation-ID", "in": "header", "required": false, "schema": M{"type": "string"}},
				"Limit":                   M{"name": "limit", "in": "query", "required": false, "schema": M{"type": "integer", "minimum": 1, "maximum": 100, "default": 20}},
				"Cursor":                  M{"name": "cursor", "in": "query", "required": false, "schema": M{"type": "string"}},
			},
			"schemas": M{
				"Command":      M{"type": "object", "additionalProperties": true, "description": "Operation-specific JSON command."},
				"Envelope":     M{"type": "object", "required": []any{"data", "meta"}, "properties": M{"data": M{}, "meta": M{"$ref": "#/components/schemas/Meta"}}},
				"ListEnvelope": M{"type": "object", "required": []any{"data", "meta"}, "properties": M{"data": M{"type": "array", "items": M{}}, "meta": M{"$ref": "#/components/schemas/Meta"}}},
				"Meta":         M{"type": "object", "required": []any{"requestId"}, "properties": M{"requestId": M{"type": "string"}, "nextCursor": M{"type": []any{"string", "null"}}}},
				"ErrorEnvelope": M{"type": "object", "required": []any{"error"}, "properties": M{"error": M{"type": "object",
					"required": []any{"code", "message", "retryable", "details", "requestId"},
					"properties": M{
						"code":      M{"type": "string", "description": "Section 63 catalogue code."},
						"reason":    M{"type": "string", "description": "Specific domain code when it differs from code (ADR-004)."},
						"message":   M{"type": "string"},
						"retryable": M{"type": "boolean"},
						"details":   M{"type": "array", "items": M{"type": "object", "properties": M{"field": M{"type": "string"}, "message": M{"type": "string"}}}},
						"requestId": M{"type": "string"},
					}}}},
			},
		},
	}
}

func write(dir, name string, doc M) {
	b, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		panic(err)
	}
	b = append(b, '\n')
	if err := os.WriteFile(filepath.Join(dir, name), b, 0o644); err != nil {
		panic(err)
	}
	fmt.Printf("wrote %s (%d paths)\n", name, len(doc["paths"].(M)))
}

func main() {
	_, here, _, _ := runtime.Caller(0)
	outDir := filepath.Dir(here)
	serviceRoot := filepath.Clean(filepath.Join(outDir, "..", ".."))
	routes := collect(serviceRoot)
	documented := documentedBy(serviceRoot)

	var tenant, internal []*routeMeta
	for _, m := range routes {
		key := m.Method + " " + normalize(m.Path)
		existing := documented[key]
		sort.Strings(existing)
		if len(existing) == 0 {
			if strings.HasPrefix(m.Path, routecatalogue.InternalPrefix) || !strings.HasPrefix(m.Path, "/fleet-partner") {
				internal = append(internal, m)
				existing = []string{"docs/openapi/" + internalDoc}
			} else {
				tenant = append(tenant, m)
				existing = []string{"docs/openapi/" + tenantDoc}
			}
		}
		m.Detailed = existing
	}

	write(outDir, tenantDoc, document("KarryGo Fleet Partner - core corporate routes (Sections 8-13 and other previously undocumented routes)", "71.3.1",
		"Generated by docs/openapi/generate_core.go. Every corporate route that no other OpenAPI document describes: organization settings, closure and activation, branches, departments, teams, cost centres, locations, roles, permissions, staff and invitations, sessions, approvals, policies and delegations, eligibility, managed providers (including sub-wallet allocations and withdrawals, availability, branches, capabilities and service roles), the company wallet, marketplace offers, assignments, trips, requests and metrics, finance operations, projections, reconciliation, settlements, refunds and reversals, safety references, retention runs and the quotation secure link. Permissions and request DTOs are read from the handler source; error examples use the Section 63 catalogue.",
		tenant, false))
	write(outDir, internalDoc, document("KarryGo Fleet Partner - internal provider-facing, ingest and platform routes", "71.3.1",
		"Generated by docs/openapi/generate_core.go. Internal HMAC routes no other document describes (provider self-service sub-wallet, schedule, qualifications, training, performance and availability; provider offer and assignment responses; wallet, marketplace and verification event ingestion; finance replays; meta) and the platform /metrics route.",
		internal, false))
	write(outDir, catalogueDoc, document("KarryGo Fleet Partner - complete route catalogue", "71.3.1",
		"Generated by docs/openapi/generate_core.go. Every live route exactly once (the internal/platform/riskregistry set, which section28contract ties to the mounted manifests), with its permission, route class, risk class, step-up, Idempotency-Key and If-Match requirements and Section 63 error examples. x-detailed-contract names the document(s) that carry the route's full request and response schemas.",
		routes, true))
}
