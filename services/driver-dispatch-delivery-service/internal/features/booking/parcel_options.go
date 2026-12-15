package booking

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/apiresponse"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

// Send parcel offers a bike (this service) or a car (Taxi, ride_purpose
// parcel). POST /parcel-options prices both in one call and says which fits,
// so the app never has to combine two services' answers itself.

// BikeMaxWeightKg is the heaviest parcel offered on a bike. A rider's box
// carries a shopping bag or a small carton, not a suitcase.
const BikeMaxWeightKg = 20

// SizeExtraLarge is a parcel too big for a rider's box: car only.
const SizeExtraLarge = "extra_large"

type ParcelOptionsRequest struct {
	PickupLat   float64 `json:"pickup_lat"`
	PickupLng   float64 `json:"pickup_lng"`
	DropoffLat  float64 `json:"dropoff_lat"`
	DropoffLng  float64 `json:"dropoff_lng"`
	PackageSize string  `json:"package_size"`
	WeightKg    float64 `json:"weight_kg"`
	IsFragile   bool    `json:"is_fragile"`
}

// ParcelOption is one way to send the parcel. Mode is "bike" or "car"; a car
// option carries the Taxi vehicle class the app books with.
type ParcelOption struct {
	Mode           string  `json:"mode"`
	VehicleClass   string  `json:"vehicle_class,omitempty"`
	Label          string  `json:"label"`
	Fits           bool    `json:"fits"`
	Reason         string  `json:"reason,omitempty"`
	Available      bool    `json:"available"`
	FareKobo       int64   `json:"fare_kobo"`
	DistanceKm     float64 `json:"distance_km"`
	DurationMin    int     `json:"duration_min,omitempty"`
	ETA            string  `json:"eta,omitempty"`
	QuoteReference string  `json:"quote_reference,omitempty"`
}

type ParcelOptionsResponse struct {
	Options []ParcelOption `json:"options"`
	// Recommended indexes Options; -1 when nothing can carry the parcel.
	Recommended int `json:"recommended"`
	// CarError is set when the car prices could not be read, so the app can
	// say so instead of implying no car exists.
	CarError string `json:"car_error,omitempty"`
}

// TaxiFareClient reads Taxi's public fare estimate.
type TaxiFareClient struct {
	baseURL string
	http    *http.Client
}

// NewTaxiFareClient returns nil when baseURL is empty: car options are then
// reported as unavailable rather than invented.
func NewTaxiFareClient(baseURL string) *TaxiFareClient {
	baseURL = strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if baseURL == "" {
		return nil
	}
	return &TaxiFareClient{baseURL: baseURL, http: &http.Client{Timeout: 5 * time.Second}}
}

type taxiFare struct {
	VehicleClass   string  `json:"vehicle_class"`
	Label          string  `json:"label"`
	FareKobo       int64   `json:"fare_kobo"`
	DistanceKm     float64 `json:"distance_km"`
	DurationMin    int     `json:"duration_min"`
	QuoteReference string  `json:"quote_reference"`
	Available      bool    `json:"available"`
}

func (t *TaxiFareClient) fares(ctx context.Context, in ParcelOptionsRequest) ([]taxiFare, error) {
	body, _ := json.Marshal(map[string]float64{
		"pickup_lat": in.PickupLat, "pickup_lng": in.PickupLng,
		"dropoff_lat": in.DropoffLat, "dropoff_lng": in.DropoffLng,
	})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost,
		t.baseURL+"/api/v1/taxi/customer/bookings/estimate", bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := t.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("taxi estimate returned %d", resp.StatusCode)
	}
	var envelope struct {
		Data struct {
			Fares []taxiFare `json:"fares"`
		} `json:"data"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&envelope); err != nil {
		return nil, err
	}
	return envelope.Data.Fares, nil
}

// WithTaxiFares enables car prices on POST /parcel-options.
func (h *Handler) WithTaxiFares(client *TaxiFareClient) *Handler {
	h.taxi = client
	return h
}

// bikeFit says whether a parcel can go on a bike and, if not, why.
func bikeFit(in ParcelOptionsRequest) (bool, string) {
	if strings.EqualFold(strings.TrimSpace(in.PackageSize), SizeExtraLarge) {
		return false, "Too big for a bike."
	}
	if in.WeightKg > BikeMaxWeightKg {
		return false, fmt.Sprintf("Over %d kg is too heavy for a bike.", BikeMaxWeightKg)
	}
	return true, ""
}

func (h *Handler) ParcelOptions(c *gin.Context) {
	var in ParcelOptionsRequest
	if err := c.ShouldBindJSON(&in); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}
	if in.WeightKg < 0 {
		httpx.Abort(c, apperrors.BadRequest("weight_kg cannot be negative.", nil))
		return
	}
	size := in.PackageSize
	if strings.EqualFold(strings.TrimSpace(size), SizeExtraLarge) {
		size = "large" // priced as large; only used if a bike could carry it
	}
	bike, err := h.service.Estimate(c.Request.Context(), EstimateRequest{
		PickupLat: in.PickupLat, PickupLng: in.PickupLng,
		DropoffLat: in.DropoffLat, DropoffLng: in.DropoffLng,
		PackageSize: size,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	fits, reason := bikeFit(in)
	// A bike is only offered when a rider is near the pickup. An unreadable
	// rider index fails open, the same as Taxi: one empty search is better
	// than hiding every bike during a blip.
	bikeAvailable := fits
	if fits {
		if riders, err := h.service.CheckAvailability(c.Request.Context(), in.PickupLat, in.PickupLng); err == nil {
			bikeAvailable = riders.Available
		}
	}
	out := ParcelOptionsResponse{Recommended: -1, Options: []ParcelOption{{
		Mode: "bike", Label: "Bike", Fits: fits, Reason: reason, Available: bikeAvailable,
		FareKobo: bike.FareEstimateKobo, DistanceKm: bike.DistanceKM, ETA: bike.ETA,
	}}}

	if h.taxi == nil {
		out.CarError = "Car prices are not available right now."
	} else if fares, err := h.taxi.fares(c.Request.Context(), in); err != nil {
		out.CarError = "Car prices are not available right now."
	} else {
		for _, f := range fares {
			out.Options = append(out.Options, ParcelOption{
				Mode: "car", VehicleClass: f.VehicleClass, Label: f.Label,
				Fits: true, Available: f.Available, FareKobo: f.FareKobo,
				DistanceKm: f.DistanceKm, DurationMin: f.DurationMin,
				QuoteReference: f.QuoteReference,
			})
		}
	}
	out.Recommended = recommend(out.Options, in.IsFragile)
	apiresponse.RespondSuccess(c, http.StatusOK, "Parcel options priced.", out)
}

// recommend picks the bike whenever it can carry the parcel and a rider is
// free: parcels are a bike job first. A fragile parcel, or one a bike cannot
// take, gets the cheapest free car instead. -1 when nothing is free.
func recommend(options []ParcelOption, fragile bool) int {
	bike, car := -1, -1
	for i, o := range options {
		if !o.Fits || !o.Available {
			continue
		}
		if o.Mode == "bike" && bike == -1 {
			bike = i
		}
		if o.Mode == "car" && (car == -1 || o.FareKobo < options[car].FareKobo) {
			car = i
		}
	}
	if bike != -1 && (!fragile || car == -1) {
		return bike
	}
	return car
}
