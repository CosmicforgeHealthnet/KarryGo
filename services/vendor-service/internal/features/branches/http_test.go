package branches

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

type fakeLister struct {
	got  Query
	page Page
	err  error
}

func (f *fakeLister) List(_ context.Context, q Query) (Page, error) {
	f.got = q
	return f.page, f.err
}

func serve(t *testing.T, lister Lister, url string) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	RegisterCustomerRoutes(router.Group("/api/v1/commerce"), "/food", NewHandler(lister, []string{"RESTAURANT", "FAST_FOOD"}))
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, url, nil))
	return rec
}

func TestParseQuery(t *testing.T) {
	cases := []struct {
		name, lat, lng, limit, offset string
		wantErr                       bool
		wantLimit, wantOffset         int
	}{
		{name: "defaults", lat: "6.5244", lng: "3.3792", wantLimit: DefaultLimit},
		{name: "explicit paging", lat: "6.5", lng: "3.3", limit: "5", offset: "10", wantLimit: 5, wantOffset: 10},
		{name: "missing coordinates", wantErr: true},
		{name: "latitude out of range", lat: "91", lng: "3.3", wantErr: true},
		{name: "longitude out of range", lat: "6.5", lng: "-181", wantErr: true},
		{name: "null island", lat: "0", lng: "0", wantErr: true},
		{name: "not a number", lat: "abc", lng: "3.3", wantErr: true},
		{name: "limit too large", lat: "6.5", lng: "3.3", limit: "51", wantErr: true},
		{name: "limit zero", lat: "6.5", lng: "3.3", limit: "0", wantErr: true},
		{name: "negative offset", lat: "6.5", lng: "3.3", offset: "-1", wantErr: true},
		{name: "offset too deep", lat: "6.5", lng: "3.3", offset: "1001", wantErr: true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			q, err := ParseQuery(tc.lat, tc.lng, tc.limit, tc.offset)
			if tc.wantErr {
				if err == nil {
					t.Fatalf("expected validation error, got %+v", q)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if q.Limit != tc.wantLimit || q.Offset != tc.wantOffset {
				t.Fatalf("paging = %d/%d, want %d/%d", q.Limit, q.Offset, tc.wantLimit, tc.wantOffset)
			}
		})
	}
}

func TestListPassesDomainCapabilitiesNotClientInput(t *testing.T) {
	lister := &fakeLister{page: Page{Storefronts: []Storefront{{BranchID: "vbr_1"}}, Limit: 20}}
	rec := serve(t, lister, "/api/v1/commerce/food/branches?lat=6.5&lng=3.3&capabilities=SHOP_GROCERY")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, body = %s", rec.Code, rec.Body)
	}
	if len(lister.got.Capabilities) != 2 || lister.got.Capabilities[0] != "RESTAURANT" {
		t.Fatalf("capabilities = %v, want the handler's food set", lister.got.Capabilities)
	}
	var body struct {
		Success bool `json:"success"`
		Data    Page `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if !body.Success || len(body.Data.Storefronts) != 1 {
		t.Fatalf("unexpected body: %s", rec.Body)
	}
	if rec.Header().Get("Cache-Control") != "no-store" {
		t.Fatal("expected no-store")
	}
}

func TestListRejectsInvalidQuery(t *testing.T) {
	lister := &fakeLister{}
	rec := serve(t, lister, "/api/v1/commerce/food/branches?lat=200&lng=3.3")
	if rec.Code != http.StatusUnprocessableEntity && rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want a validation error", rec.Code)
	}
	if lister.got.Capabilities != nil {
		t.Fatal("repository must not be queried for an invalid request")
	}
}

func TestListHidesRepositoryErrors(t *testing.T) {
	rec := serve(t, &fakeLister{err: errors.New("pq: relation does not exist")}, "/api/v1/commerce/food/branches?lat=6.5&lng=3.3")
	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("status = %d", rec.Code)
	}
	if strings.Contains(rec.Body.String(), "relation") {
		t.Fatalf("internal error leaked: %s", rec.Body)
	}
}
