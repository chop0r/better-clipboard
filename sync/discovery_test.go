package main

import (
	"net"
	"strings"
	"testing"

	zeroconf "github.com/libp2p/zeroconf/v2"
)

func TestDiscoveryRejectsPublicAddressAndMalformedIdentity(t *testing.T) {
	id := strings.Repeat("a", 64)
	entry := &zeroconf.ServiceEntry{Port: 12345, Text: []string{"v=2", "id=" + id, "name=\u202eLaptop\n"}, AddrIPv4: []net.IP{net.ParseIP("192.168.10.2")}}
	device, ok := parseDiscoveredDevice(entry, "")
	if !ok || device.Name != "Laptop" || device.Address != "192.168.10.2:12345" {
		t.Fatal("valid hint not parsed/sanitized")
	}
	entry.AddrIPv4 = []net.IP{net.ParseIP("8.8.8.8")}
	if _, ok = parseDiscoveredDevice(entry, ""); ok {
		t.Fatal("public address accepted")
	}
	entry.AddrIPv4 = []net.IP{net.ParseIP("192.168.10.2")}
	if _, ok = parseDiscoveredDevice(entry, id); ok {
		t.Fatal("self entry accepted")
	}
	entry.Text = append(entry.Text, "id="+strings.Repeat("b", 64))
	if _, ok = parseDiscoveredDevice(entry, ""); ok {
		t.Fatal("ambiguous identity accepted")
	}
}

func TestDiscoveryNameFitsDNSTextRecord(t *testing.T) {
	name := safeDeviceName(strings.Repeat("Ё", 200))
	if len(name) > 180 || !strings.HasSuffix(name, "Ё") {
		t.Fatal("name truncation broke UTF8")
	}
}

func TestDiscoveryRetainsAlternatePrivateAddresses(t *testing.T) {
	entry := &zeroconf.ServiceEntry{Port: 12345, Text: []string{"v=2", "id=" + strings.Repeat("a", 64)}, AddrIPv4: []net.IP{net.ParseIP("10.77.0.3"), net.ParseIP("192.168.168.114"), net.ParseIP("8.8.8.8"), net.ParseIP("192.168.168.114")}}
	device, ok := parseDiscoveredDevice(entry, "")
	if !ok || len(device.Addresses) != 2 || device.Addresses[1] != "192.168.168.114:12345" {
		t.Fatal("usable alternate LAN address lost")
	}
}
