package branches

import (
	"context"
	"math/rand"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/vendor-service/internal/database"
)

var foodCapabilities = []string{"RESTAURANT", "FAST_FOOD"}

// directoryEnv isolates one test inside a shared database: every row it seeds
// carries a unique suffix and sits around a random point, and only those rows
// are removed afterwards. Truncating would wipe migration-seeded data that
// other packages depend on.
type directoryEnv struct {
	pool       *pgxpool.Pool
	ctx        context.Context
	suffix     string
	lat, lng   float64
	businesses map[string]bool
}

type seedBranch struct {
	id, business                 string
	latOffset                    float64
	radiusMeters                 int
	branchStatus, businessStatus string
	capability, capabilityStatus string
	accepting                    bool
	openNow                      bool
}

func newDirectoryEnv(t *testing.T) *directoryEnv {
	t.Helper()
	dsn := os.Getenv("VENDOR_SERVICE_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("VENDOR_SERVICE_TEST_DATABASE_URL not set; skipping real-Postgres storefront directory test")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	t.Cleanup(cancel)
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	if err = database.ApplyMigrations(ctx, pool, "../../../migrations"); err != nil {
		t.Fatal(err)
	}
	env := &directoryEnv{
		pool: pool, ctx: ctx, businesses: map[string]bool{},
		suffix: "_" + strings.ReplaceAll(uuid.NewString(), "-", "")[:12],
		lat:    -50 + rand.Float64()*100,
		lng:    -170 + rand.Float64()*340,
	}
	t.Cleanup(env.cleanup)
	return env
}

func (e *directoryEnv) ref(id string) string { return id + e.suffix }

func (e *directoryEnv) cleanup() {
	ctx := context.Background()
	for business := range e.businesses {
		for _, sql := range []string{
			`DELETE FROM vendor_branch_hours WHERE business_id=$1`,
			`DELETE FROM vendor_branch_settings WHERE business_id=$1`,
			`DELETE FROM vendor_branch_service_areas WHERE business_id=$1`,
			`DELETE FROM vendor_branch_capabilities WHERE business_id=$1`,
			`DELETE FROM vendor_capabilities WHERE business_id=$1`,
			`DELETE FROM vendor_branches WHERE business_id=$1`,
			`DELETE FROM vendor_businesses WHERE id=$1`,
			`DELETE FROM vendor_staff WHERE vendor_id=$1`,
		} {
			_, _ = e.pool.Exec(ctx, sql, business)
		}
		_, _ = e.pool.Exec(ctx, `DELETE FROM vendor_users WHERE id=$1`, "vu_"+business)
	}
}

func (e *directoryEnv) seed(t *testing.T, branches []seedBranch) {
	t.Helper()
	exec := func(sql string, args ...any) {
		t.Helper()
		if _, err := e.pool.Exec(e.ctx, sql, args...); err != nil {
			t.Fatal(err)
		}
	}
	statuses := map[string]string{}
	for _, b := range branches {
		statuses[e.ref(b.business)] = b.businessStatus
	}
	for id, status := range statuses {
		e.businesses[id] = true
		exec(`INSERT INTO vendor_users(id,email) VALUES($1,$1||'@example.test')`, "vu_"+id)
		exec(`INSERT INTO vendor_staff(id,vendor_id,user_id,status) VALUES($1,$2,$3,'active')`, "vs_"+id, id, "vu_"+id)
		exec(`INSERT INTO vendor_businesses(id,legal_name,status,owner_ref,currency,timezone)
			VALUES($1,$1||' Limited',$2,$3,'NGN','Africa/Lagos')`, id, status, "vs_"+id)
	}
	for _, b := range branches {
		id, business := e.ref(b.id), e.ref(b.business)
		lat := e.lat + b.latOffset
		exec(`INSERT INTO vendor_branches(id,business_id,display_name,address_line1,city,region,country_code,latitude,longitude,timezone,status)
			VALUES($1,$2,'Test Kitchen','1 Test Road','Lagos','Lagos','NG',$3,$4,'Africa/Lagos',$5)`,
			id, business, lat, e.lng, b.branchStatus)
		exec(`INSERT INTO vendor_branch_service_areas(branch_id,business_id,center_latitude,center_longitude,radius_meters)
			VALUES($1,$2,$3,$4,$5)`, id, business, lat, e.lng, b.radiusMeters)
		exec(`INSERT INTO vendor_branch_settings(branch_id,business_id,accepting_new_orders) VALUES($1,$2,$3)`,
			id, business, b.accepting)
		capabilityID := "vcp_" + business + "_" + b.capability
		exec(`INSERT INTO vendor_capabilities(id,business_id,capability_type,status) VALUES($1,$2,$3,$4)
			ON CONFLICT (business_id,capability_type) DO NOTHING`, capabilityID, business, b.capability, b.capabilityStatus)
		exec(`INSERT INTO vendor_branch_capabilities(id,business_id,branch_id,vendor_capability_id,capability_type,status)
			VALUES($1,$2,$3,$4,$5,'ACTIVE')`, "vbc_"+id, business, id, capabilityID, b.capability)
		if b.openNow {
			exec(`INSERT INTO vendor_branch_hours(id,business_id,branch_id,weekday,opens_at,closes_at)
				VALUES($1,$2,$3,EXTRACT(ISODOW FROM now() AT TIME ZONE 'Africa/Lagos'),'00:00','23:59:59')`,
				"vbh_"+id, business, id)
		}
	}
}

func (e *directoryEnv) list(t *testing.T, limit, offset int) Page {
	t.Helper()
	page, err := NewRepository(e.pool).List(e.ctx, Query{Latitude: e.lat, Longitude: e.lng, Capabilities: foodCapabilities, Limit: limit, Offset: offset})
	if err != nil {
		t.Fatal(err)
	}
	return page
}

func (e *directoryEnv) ids(page Page) []string {
	out := make([]string, 0, len(page.Storefronts))
	for _, s := range page.Storefronts {
		out = append(out, strings.TrimSuffix(s.BranchID, e.suffix))
	}
	return out
}

func TestDirectoryListsOnlyEligibleBranchesInDeliveryRange(t *testing.T) {
	env := newDirectoryEnv(t)
	near := func(id, business string) seedBranch {
		return seedBranch{id: id, business: business, latOffset: 0.01, radiusMeters: 5000,
			branchStatus: "ACTIVE", businessStatus: "ACTIVE", capability: "RESTAURANT", capabilityStatus: "ACTIVE",
			accepting: true, openNow: true}
	}
	far := near("far", "biz_ok")
	far.latOffset = 0.2
	paused := near("paused", "biz_ok")
	paused.branchStatus = "PAUSED"
	suspended := near("suspended", "biz_suspended")
	suspended.businessStatus = "SUSPENDED"
	shop := near("shop", "biz_shop")
	shop.capability = "SHOP_GROCERY"
	inactiveCapability := near("cap_paused", "biz_cap")
	inactiveCapability.capabilityStatus = "PAUSED"

	env.seed(t, []seedBranch{near("ok", "biz_ok"), far, paused, suspended, shop, inactiveCapability})

	page := env.list(t, 20, 0)
	if got := env.ids(page); len(got) != 1 || got[0] != "ok" {
		t.Fatalf("storefronts = %v, want only ok", got)
	}
	s := page.Storefronts[0]
	if !s.IsOpen || !s.AcceptingOrders || s.BrandName != env.ref("biz_ok")+" Limited" || s.DistanceMeters < 1000 || s.DistanceMeters > 1200 {
		t.Fatalf("unexpected storefront: %+v", s)
	}
}

func TestDirectoryOrdersOpenFirstThenNearestAndPages(t *testing.T) {
	env := newDirectoryEnv(t)
	branch := func(id string, offset float64, open bool) seedBranch {
		return seedBranch{id: id, business: "biz_" + id, latOffset: offset, radiusMeters: 20000,
			branchStatus: "ACTIVE", businessStatus: "ACTIVE", capability: "FAST_FOOD", capabilityStatus: "ACTIVE",
			accepting: true, openNow: open}
	}
	env.seed(t, []seedBranch{
		branch("closed_nearest", 0.001, false),
		branch("open_far", 0.05, true),
		branch("open_near", 0.01, true),
	})

	first := env.list(t, 2, 0)
	if got := env.ids(first); len(got) != 2 || got[0] != "open_near" || got[1] != "open_far" || !first.HasMore {
		t.Fatalf("first page = %v hasMore=%v", got, first.HasMore)
	}
	second := env.list(t, 2, 2)
	if got := env.ids(second); len(got) != 1 || got[0] != "closed_nearest" || second.HasMore {
		t.Fatalf("second page = %v hasMore=%v", got, second.HasMore)
	}
}
