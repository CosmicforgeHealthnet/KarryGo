package shop

import (
	"context"
	"testing"

	"github.com/google/uuid"
)

// createUntrackedListing lists a product whose stock the vendor chose not to
// count: no stock basis, no receipt.
func createUntrackedListing(t *testing.T, f shopFixture, name string) (Product, BranchListing, SellUnit) {
	t.Helper()
	ctx := context.Background()
	scope := Scope{Global: true}
	_, _ = f.service.SetOperatingModels(ctx, f.actorA, scope, f.branchShop, SetOperatingModelsInput{PrimaryModel: ModelSupermarket, Models: []string{ModelSupermarket}})
	category, err := f.service.CreateCategory(ctx, f.actorA, scope, CreateCategoryInput{Name: "Untracked " + name + " " + uuid.NewString()[:8]})
	if err != nil {
		t.Fatal(err)
	}
	product, err := f.service.CreateProduct(ctx, f.actorA, scope, CreateProductInput{CategoryID: category.ID, Name: name, ProductClass: "PACKAGED", OperatingModels: []string{ModelSupermarket}})
	if err != nil {
		t.Fatal(err)
	}
	status := StatusActive
	if product, err = f.service.UpdateProduct(ctx, f.actorA, scope, product.ID, UpdateProductInput{Status: &status, ExpectedVersion: product.Version}); err != nil {
		t.Fatal(err)
	}
	variant, err := f.service.CreateVariant(ctx, f.actorA, scope, product.ID, CreateVariantInput{Name: name + " each", PackageLevel: "EACH", RetailPriceMinor: int64p(1000)})
	if err != nil {
		t.Fatal(err)
	}
	unit, err := f.service.CreateSellUnit(ctx, f.actorA, scope, product.ID, CreateSellUnitInput{VariantID: variant.ID, MeasureID: "smd_piece", MeasurementMode: ModeFixed, PriceMinor: int64p(1000), RetailEnabled: boolp(true)})
	if err != nil {
		t.Fatal(err)
	}
	listing, err := f.service.CreateListing(ctx, f.actorA, scope, f.branchShop, CreateListingInput{VariantID: variant.ID, OperatingModel: ModelSupermarket, RetailEnabled: boolp(true), AutoHideUnavailable: boolp(false), SellUnitIDs: []string{unit.ID}, StockTracking: StockUntracked})
	if err != nil {
		t.Fatal(err)
	}
	return product, listing, unit
}

func TestUntrackedListingSellsWithoutStockUntilSoldOut(t *testing.T) {
	f := section12Fixture(t)
	ctx := context.Background()
	scope := Scope{Global: true}
	product, listing, unit := createUntrackedListing(t, f, "Market Tomatoes")
	if listing.StockTracking != StockUntracked || listing.SoldOut {
		t.Fatalf("created listing mode=%q sold_out=%v", listing.StockTracking, listing.SoldOut)
	}

	result, err := f.service.ResolveSellability(ctx, f.actorA, scope, f.branchShop, listing.VariantID, unit.ID, 3, false)
	if err != nil || !result.Sellable || !result.StockUntracked || result.ReasonCode != "SELLABLE" {
		t.Fatalf("untracked line must sell with no stock: %+v err=%v", result, err)
	}
	items, _, _, _, err := f.service.DiscoverCatalogue(ctx, f.actorA, scope, f.branchShop, DiscoveryOptions{ProductID: product.ID, InStockOnly: true, Limit: 10})
	if err != nil || len(items) != 1 || !items[0].Sellability.Sellable || !items[0].Sellability.StockUntracked {
		t.Fatalf("untracked item must be discoverable and in stock: %+v err=%v", items, err)
	}

	soldOut := true
	listing, err = f.service.UpdateListing(ctx, f.actorA, scope, listing.ID, UpdateListingInput{SoldOut: &soldOut, ExpectedVersion: listing.Version})
	if err != nil || !listing.SoldOut {
		t.Fatalf("mark sold out: %+v err=%v", listing, err)
	}
	result, err = f.service.ResolveSellability(ctx, f.actorA, scope, f.branchShop, listing.VariantID, unit.ID, 1, false)
	if err != nil || result.Sellable || result.ReasonCode != ReasonSoldOut {
		t.Fatalf("sold-out untracked line must refuse: %+v err=%v", result, err)
	}
	items, _, _, _, err = f.service.DiscoverCatalogue(ctx, f.actorA, scope, f.branchShop, DiscoveryOptions{ProductID: product.ID, Limit: 10})
	if err != nil || len(items) != 1 || items[0].Sellability.Sellable || items[0].Sellability.ReasonCode != ReasonSoldOut {
		t.Fatalf("sold-out item must stay listed, unavailable: %+v err=%v", items, err)
	}
}

func TestSoldOutRefusesATrackedListingWithStock(t *testing.T) {
	f := section12Fixture(t)
	ctx := context.Background()
	scope := Scope{Global: true}
	basis := createInventoryBasis(t, f, "Tracked Sold Out", 10)
	listing, err := f.service.UpdateListing(ctx, f.actorA, scope, basis.ListingRef, UpdateListingInput{SoldOut: boolp(true), ExpectedVersion: mustListingVersion(t, f, basis.ListingRef)})
	if err != nil || listing.StockTracking != StockTracked || !listing.SoldOut {
		t.Fatalf("mark tracked listing sold out: %+v err=%v", listing, err)
	}
	items, _, _, _, err := f.service.DiscoverCatalogue(ctx, f.actorA, scope, f.branchShop, DiscoveryOptions{ProductID: basis.ProductRef, Limit: 10})
	if err != nil {
		t.Fatal(err)
	}
	for _, item := range items {
		if item.Sellability.Sellable || item.Sellability.ReasonCode != ReasonSoldOut {
			t.Fatalf("sold out must win over counted stock: %+v", item.Sellability)
		}
	}
}

func TestStockTrackingRejectsUnknownMode(t *testing.T) {
	f := section12Fixture(t)
	ctx := context.Background()
	scope := Scope{Global: true}
	_, listing, _ := createUntrackedListing(t, f, "Mode Check")
	mode := "SOMETIMES"
	if _, err := f.service.UpdateListing(ctx, f.actorA, scope, listing.ID, UpdateListingInput{StockTracking: &mode, ExpectedVersion: listing.Version}); err == nil {
		t.Fatal("unknown stock mode must be refused")
	}
}

func mustListingVersion(t *testing.T, f shopFixture, listingID string) int64 {
	t.Helper()
	listing, _, err := f.service.GetListing(context.Background(), f.actorA, Scope{Global: true}, listingID)
	if err != nil {
		t.Fatal(err)
	}
	return listing.Version
}
