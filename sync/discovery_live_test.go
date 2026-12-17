package main

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"
)

// Opt-in integration probe: publishes only synthetic test device metadata.
func TestLocalDiscoveryIntegration(t *testing.T) {
	if os.Getenv("BC_RUN_DISCOVERY_TEST") != "1" {
		t.Skip("requires local multicast")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	a := strings.Repeat("a", 64)
	b := strings.Repeat("b", 64)
	found := make(chan string, 16)
	fail := make(chan error, 16)
	go discoverDevices(ctx, a, "Discovery Test A", 32701, nil, func(d nearbyDevice) {
		if d.ID == b {
			found <- "A"
		}
	}, func(e error) { fail <- e })
	go discoverDevices(ctx, b, "Discovery Test B", 32702, nil, func(d nearbyDevice) {
		if d.ID == a {
			found <- "B"
		}
	}, func(e error) { fail <- e })
	seen := map[string]bool{}
	for len(seen) < 2 {
		select {
		case side := <-found:
			seen[side] = true
		case e := <-fail:
			t.Fatal(e)
		case <-ctx.Done():
			t.Fatalf("local multicast discovery incomplete (%d/2 sides)", len(seen))
		}
	}
}
