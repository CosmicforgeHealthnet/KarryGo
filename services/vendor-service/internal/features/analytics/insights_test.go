package analytics

import (
	"testing"
	"time"
)

func TestSummariseCountsSalesBusyTimesAndCustomers(t *testing.T) {
	from := time.Date(2026, 12, 21, 23, 0, 0, 0, time.UTC) // Tue 22 Dec 00:00 Lagos
	to := from.Add(3 * 24 * time.Hour)
	at := func(day, hour int) time.Time {
		return time.Date(2026, 12, day, hour, 0, 0, 0, lagos)
	}
	rows := []orderRow{
		{customer: "a", status: "COMPLETED", sales: 5000, at: at(22, 12)},
		{customer: "a", status: "PREPARING", sales: 3000, at: at(23, 12)},
		{customer: "b", status: "COMPLETED", sales: 1000, at: at(23, 19)},
		{customer: "c", status: "CANCELLED", reason: "OUT_OF_STOCK", sales: 9000, at: at(24, 9)},
	}
	got := Summarise(rows, from, to)
	if got.Orders != 4 || got.Cancelled != 1 || got.Completed != 2 {
		t.Fatalf("orders %d cancelled %d completed %d", got.Orders, got.Cancelled, got.Completed)
	}
	if got.SalesMinor != 9000 || got.AverageOrderMinor != 3000 {
		t.Fatalf("sales %d average %d", got.SalesMinor, got.AverageOrderMinor)
	}
	if got.Customers != 2 || got.RepeatCustomers != 1 {
		t.Fatalf("customers %d repeat %d", got.Customers, got.RepeatCustomers)
	}
	if len(got.Days) != 3 || got.Days[0].Date != "2026-12-22" || got.Days[1].SalesMinor != 4000 {
		t.Fatalf("days %+v", got.Days)
	}
	if got.Hours[12] != 2 || got.Hours[19] != 1 || got.Hours[9] != 0 {
		t.Fatalf("hours %v", got.Hours)
	}
	// Tuesday is index 1 (Monday first); Wednesday 2.
	if got.Weekdays[1] != 1 || got.Weekdays[2] != 2 {
		t.Fatalf("weekdays %v", got.Weekdays)
	}
	if len(got.CancelReasons) != 1 || got.CancelReasons[0].Code != "OUT_OF_STOCK" {
		t.Fatalf("reasons %+v", got.CancelReasons)
	}
}
