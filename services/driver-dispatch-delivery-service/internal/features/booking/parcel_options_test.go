package booking

import "testing"

func TestBikeFit(t *testing.T) {
	if ok, _ := bikeFit(ParcelOptionsRequest{PackageSize: "large", WeightKg: 20}); !ok {
		t.Fatal("20 kg large parcel should fit a bike")
	}
	if ok, _ := bikeFit(ParcelOptionsRequest{WeightKg: 21}); ok {
		t.Fatal("21 kg should not fit a bike")
	}
	if ok, _ := bikeFit(ParcelOptionsRequest{PackageSize: "extra_large"}); ok {
		t.Fatal("extra_large should not fit a bike")
	}
}

func TestRecommend(t *testing.T) {
	opts := []ParcelOption{
		{Mode: "bike", Fits: true, Available: true, FareKobo: 150000},
		{Mode: "car", Fits: true, Available: true, FareKobo: 300000},
		{Mode: "car", Fits: true, Available: true, FareKobo: 250000},
	}
	if got := recommend(opts, false); got != 0 {
		t.Fatalf("a free bike comes first, got %d", got)
	}
	opts[0].FareKobo = 900000
	if got := recommend(opts, false); got != 0 {
		t.Fatalf("bike first even when a car is cheaper, got %d", got)
	}
	if got := recommend(opts, true); got != 2 {
		t.Fatalf("fragile prefers cheapest car, got %d", got)
	}
	opts[1].Available, opts[2].Available = false, false
	if got := recommend(opts, true); got != 0 {
		t.Fatalf("fragile with no free car falls back to bike, got %d", got)
	}
	opts[1].Available, opts[2].Available = true, true
	opts[0].Fits = false
	if got := recommend(opts, false); got != 2 {
		t.Fatalf("bike does not fit, got %d", got)
	}
	if got := recommend(nil, false); got != -1 {
		t.Fatalf("no options, got %d", got)
	}
}
