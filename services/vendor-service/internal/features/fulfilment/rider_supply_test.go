package fulfilment

import (
	"errors"
	"testing"

	"cosmicforge/logistics/services/vendor-service/internal/features/delivery"
)

func TestLiveRiderAvailability(t *testing.T) {
	cases := []struct {
		name       string
		mode       delivery.DeliveryMode
		free, busy int
		err        error
		want       delivery.RiderAvailability
	}{
		{"a free rider", delivery.ModeVendor, 1, 0, nil, delivery.RiderAvailable},
		{"a free rider with backup", delivery.ModeHybrid, 2, 3, nil, delivery.RiderAvailable},
		{"all busy, own riders only: the order waits", delivery.ModeVendor, 0, 2, nil, delivery.RiderAvailable},
		{"all busy with backup: Karryam takes it", delivery.ModeHybrid, 0, 2, nil, delivery.RiderUnavailable},
		{"nobody switched on", delivery.ModeVendor, 0, 0, nil, delivery.RiderUnavailable},
		{"nobody switched on with backup", delivery.ModeHybrid, 0, 0, nil, delivery.RiderUnavailable},
		{"read failed", delivery.ModeVendor, 4, 0, errors.New("down"), delivery.RiderUnavailable},
	}
	for _, c := range cases {
		if got := liveRiderAvailability(c.mode, c.free, c.busy, c.err); got != c.want {
			t.Errorf("%s: got %s, want %s", c.name, got, c.want)
		}
	}
}
