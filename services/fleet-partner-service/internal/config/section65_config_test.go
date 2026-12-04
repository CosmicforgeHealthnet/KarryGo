package config

import (
	"strings"
	"testing"
	"time"
)

func TestSection65OTLPEndpointResolution(t *testing.T) {
	if otlpTracesEndpoint("", "") != "" {
		t.Fatal("unset means export off")
	}
	if got := otlpTracesEndpoint("http://collector:4318/", ""); got != "http://collector:4318/v1/traces" {
		t.Fatalf("generic endpoint = %q", got)
	}
	if got := otlpTracesEndpoint("http://collector:4318", "https://traces.example/x"); got != "https://traces.example/x" {
		t.Fatalf("signal endpoint = %q", got)
	}
}

func TestSection65ObservabilityValidation(t *testing.T) {
	for _, tc := range []struct {
		name    string
		mutate  func(*Config)
		problem string
	}{
		{"bad otlp endpoint", func(c *Config) { c.OTLPTracesEndpoint = "collector:4318" }, "OTEL_EXPORTER_OTLP_ENDPOINT"},
		{"tiny durable interval", func(c *Config) { c.DurableMetricsInterval = time.Second }, "FLEET_PARTNER_DURABLE_METRICS_INTERVAL"},
	} {
		cfg := validConfig()
		tc.mutate(&cfg)
		err := cfg.Validate()
		if err == nil || !strings.Contains(err.Error(), tc.problem) {
			t.Errorf("%s: err = %v", tc.name, err)
		}
	}
	cfg := validConfig()
	cfg.OTLPTracesEndpoint = "https://collector.example/v1/traces"
	cfg.DurableMetricsInterval = 30 * time.Second
	if err := cfg.Validate(); err != nil {
		t.Fatalf("valid observability config rejected: %v", err)
	}
}
