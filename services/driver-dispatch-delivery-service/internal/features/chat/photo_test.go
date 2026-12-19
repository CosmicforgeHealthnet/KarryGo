package chat

import (
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
)

func TestPhotoLinkSignature(t *testing.T) {
	gin.SetMode(gin.TestMode)
	now := time.Unix(1_800_000_000, 0)
	p := &PhotoLinks{key: []byte("k"), now: func() time.Time { return now }}
	exp := now.Add(time.Hour).Unix()
	good := p.sign("rider_1", exp)
	if good == p.sign("rider_2", exp) || good == p.sign("rider_1", exp+1) {
		t.Fatal("signature must bind the rider and the expiry")
	}

	// Refusals never reach storage (p.db is nil): a wrong rider, a forged or
	// missing signature, or an expired link all answer 404.
	engine := gin.New()
	engine.GET(PhotoPath+":rider", p.Serve)
	for _, path := range []string{
		PhotoPath + "rider_2?e=" + strconv.FormatInt(exp, 10) + "&s=" + good,
		PhotoPath + "rider_1?e=" + strconv.FormatInt(exp, 10) + "&s=deadbeef",
		PhotoPath + "rider_1?e=" + strconv.FormatInt(exp, 10),
		PhotoPath + "rider_1?e=" + strconv.FormatInt(now.Add(-time.Minute).Unix(), 10) + "&s=" + p.sign("rider_1", now.Add(-time.Minute).Unix()),
		PhotoPath + "rider_1?e=abc&s=" + good,
	} {
		w := httptest.NewRecorder()
		engine.ServeHTTP(w, httptest.NewRequest(http.MethodGet, path, nil))
		if w.Code != http.StatusNotFound {
			t.Fatalf("%s: got %d, want 404", path, w.Code)
		}
	}
}

func TestPhotoLinksNeedEverything(t *testing.T) {
	if NewPhotoLinks(nil, nil, nil) != nil {
		t.Fatal("no secret must mean no links")
	}
	var p *PhotoLinks
	if p.Link(t.Context(), "rider_1") != "" {
		t.Fatal("a nil PhotoLinks gives no link")
	}
}
