package models

import (
	"encoding/json"
	"errors"
	"testing"
	"time"
)

func TestDecodeChangePayloadIsClosedAndKindSpecific(t *testing.T) {
	now := time.Date(2026, 12, 5, 12, 0, 0, 0, time.UTC)
	shape := `{"type":"CIRCLE","center_lat_e6":6500000,"center_lng_e6":3400000,"radius_m":2500}`
	valid := map[string]string{
		ChangeZoneCreate:  `{"code":" NG-LAG-ISLAND ","name":"Island","shape":` + shape + `}`,
		ChangeZoneShape:   `{"zone_id":"zn_1","shape":` + shape + `}`,
		ChangeZoneStatus:  `{"zone_id":"zn_1","status":"INACTIVE"}`,
		ChangeZoneMapping: `{"zone_id":"zn_1","consumer_service":"driver-taxi-service","consumer_zone_id":"lagos-island","valid_from":"2026-12-06T00:00:00+01:00"}`,
	}
	for kind, raw := range valid {
		payload, err := DecodeChangePayload(kind, json.RawMessage(raw), now)
		if err != nil {
			t.Fatalf("%s: %v", kind, err)
		}
		if kind == ChangeZoneCreate && payload.Code != "NG-LAG-ISLAND" {
			t.Fatalf("code not trimmed: %q", payload.Code)
		}
		if kind == ChangeZoneMapping && payload.ValidFrom != "2026-12-05T23:00:00Z" {
			t.Fatalf("valid_from not normalized to UTC: %q", payload.ValidFrom)
		}
	}
	invalid := map[string][2]string{
		"unknown field":       {ChangeZoneStatus, `{"zone_id":"zn_1","status":"ACTIVE","rate":5}`},
		"unknown kind":        {"MARKET_CREATE", `{}`},
		"create needs shape":  {ChangeZoneCreate, `{"code":"A","name":"B"}`},
		"create with zone":    {ChangeZoneCreate, `{"zone_id":"zn_1","code":"A","name":"B","shape":` + shape + `}`},
		"bad status":          {ChangeZoneStatus, `{"zone_id":"zn_1","status":"PAUSED"}`},
		"status with shape":   {ChangeZoneStatus, `{"zone_id":"zn_1","status":"ACTIVE","shape":` + shape + `}`},
		"bad radius":          {ChangeZoneShape, `{"zone_id":"zn_1","shape":{"type":"CIRCLE","center_lat_e6":1,"center_lng_e6":1,"radius_m":0}}`},
		"float coordinate":    {ChangeZoneShape, `{"zone_id":"zn_1","shape":{"type":"CIRCLE","center_lat_e6":1.5,"center_lng_e6":1,"radius_m":10}}`},
		"back-dated mapping":  {ChangeZoneMapping, `{"zone_id":"zn_1","consumer_service":"s","consumer_zone_id":"z","valid_from":"2026-12-01T00:00:00Z"}`},
		"mapping needs start": {ChangeZoneMapping, `{"zone_id":"zn_1","consumer_service":"s","consumer_zone_id":"z"}`},
	}
	for name, c := range invalid {
		if _, err := DecodeChangePayload(c[0], json.RawMessage(c[1]), now); !errors.Is(err, ErrInvalidChange) {
			t.Errorf("%s: err = %v, want ErrInvalidChange", name, err)
		}
	}
}
