package main

import (
	"context"
	"encoding/hex"
	"errors"
	"net"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	zeroconf "github.com/libp2p/zeroconf/v2"
)

const discoveryService = "_betterclipboard._tcp"

type nearbyDevice struct {
	ID        string
	Name      string
	Address   string
	Addresses []string
	Expires   time.Time
}

func safeDeviceName(value string) string {
	value = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) {
			return -1
		}
		return r
	}, value)
	for len(value) > 180 {
		_, size := utf8.DecodeLastRuneInString(value)
		value = value[:len(value)-size]
	}
	return strings.TrimSpace(value)
}

// Discovery records are only hints. The ID is verified against the TLS public
// key before pairing/resume; neither a name nor an IP grants trust.
func parseDiscoveredDevice(entry *zeroconf.ServiceEntry, self string) (nearbyDevice, bool) {
	if entry == nil || entry.Port < 1 || entry.Port > 65535 || len(entry.Text) > 16 {
		return nearbyDevice{}, false
	}
	fields := map[string]string{}
	for _, txt := range entry.Text {
		if len(txt) > 255 {
			return nearbyDevice{}, false
		}
		key, value, ok := strings.Cut(txt, "=")
		if ok {
			if _, exists := fields[key]; exists {
				return nearbyDevice{}, false
			}
			fields[key] = value
		}
	}
	id := fields["id"]
	raw, err := hex.DecodeString(id)
	if fields["v"] != "2" || err != nil || len(raw) != 32 || id != strings.ToLower(id) || id == self {
		return nearbyDevice{}, false
	}
	name := safeDeviceName(fields["name"])
	if name == "" {
		name = "Nearby device"
	}
	addresses := []string{}
	seen := map[string]bool{}
	for _, ip := range entry.AddrIPv4 {
		if ip.To4() == nil || !validIP(ip) || ip.IsLoopback() {
			continue
		}
		address := net.JoinHostPort(ip.String(), strconv.Itoa(entry.Port))
		if !seen[address] && len(addresses) < 8 {
			addresses = append(addresses, address)
			seen[address] = true
		}
	}
	if len(addresses) == 0 {
		return nearbyDevice{}, false
	}
	expiry := time.Now().Add(45 * time.Second)
	if !entry.Expiry.IsZero() && entry.Expiry.Before(expiry) {
		expiry = entry.Expiry
	}
	return nearbyDevice{ID: id, Name: name, Address: addresses[0], Addresses: addresses, Expires: expiry}, true
}

func discoveryInterfaces() ([]net.Interface, []string, error) {
	all, err := net.Interfaces()
	if err != nil {
		return nil, nil, err
	}
	var interfaces []net.Interface
	ips := map[string]bool{}
	for _, iface := range all {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagMulticast == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addresses, err := iface.Addrs()
		if err != nil {
			continue
		}
		included := false
		for _, address := range addresses {
			ip, _, err := net.ParseCIDR(address.String())
			if err != nil || ip.To4() == nil || !validIP(ip) || ip.IsLoopback() {
				continue
			}
			ips[ip.String()] = true
			included = true
		}
		if included {
			interfaces = append(interfaces, iface)
		}
	}
	values := make([]string, 0, len(ips))
	for ip := range ips {
		values = append(values, ip)
	}
	sort.Strings(values)
	if len(values) == 0 {
		return nil, nil, errors.New("no multicast-capable local IPv4 interface")
	}
	return interfaces, values, nil
}

// Restart advertising/browsing when interfaces or DHCP addresses change. All
// state is scoped to ctx; Offline cancels it rather than leaving a background
// listener/discovery registration behind.
func discoverDevices(ctx context.Context, id, name string, port int, rebrowse <-chan struct{}, found func(nearbyDevice), failure func(error)) {
	if raw, err := hex.DecodeString(id); err != nil || len(raw) != 32 || port < 1 || port > 65535 {
		failure(errors.New("invalid discovery identity or port"))
		return
	}
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	browseTicker := time.NewTicker(20 * time.Second)
	defer browseTicker.Stop()
	var signature string
	var currentIfaces []net.Interface
	var server *zeroconf.Server
	var stop context.CancelFunc
	var stopBrowse context.CancelFunc
	retry := make(chan struct{}, 1)
	resetBrowse := func() {
		if stopBrowse != nil {
			stopBrowse()
			stopBrowse = nil
		}
	}
	reset := func() {
		resetBrowse()
		if stop != nil {
			stop()
			stop = nil
		}
		if server != nil {
			server.Shutdown()
			server = nil
		}
		signature = ""
		currentIfaces = nil
	}
	defer reset()

	startBrowse := func(parent context.Context, interfaces []net.Interface) {
		if parent == nil || len(interfaces) == 0 {
			return
		}
		resetBrowse()
		bctx, bcancel := context.WithCancel(parent)
		stopBrowse = bcancel
		// zeroconf.Browse closes its entries channel on exit, so each browse pass owns a fresh channel.
		entries := make(chan *zeroconf.ServiceEntry, 32)
		go func() {
			for {
				select {
				case entry, ok := <-entries:
					if !ok {
						return
					}
					if device, ok := parseDiscoveredDevice(entry, id); ok {
						found(device)
					}
				case <-bctx.Done():
					return
				}
			}
		}()
		go func() {
			if err := zeroconf.Browse(bctx, discoveryService, "local.", entries, zeroconf.SelectIfaces(interfaces), zeroconf.SelectIPTraffic(zeroconf.IPv4)); err != nil && bctx.Err() == nil {
				failure(err)
				select {
				case retry <- struct{}{}:
				case <-bctx.Done():
				}
			}
		}()
	}

	var runCtx context.Context
	refresh := func() {
		interfaces, ips, err := discoveryInterfaces()
		if err != nil {
			reset()
			runCtx = nil
			failure(err)
			return
		}
		next := strings.Join(ips, ",")
		for _, iface := range interfaces {
			next += ";" + iface.Name
		}
		if next == signature {
			return
		}
		reset()
		run, cancel := context.WithCancel(ctx)
		runCtx = run
		stop = cancel
		server, err = zeroconf.RegisterProxy("bc-"+id[:32], discoveryService, "local.", port, "bc-"+id[:32]+".local.", ips, []string{"v=2", "id=" + id, "name=" + safeDeviceName(name)}, interfaces, zeroconf.TTL(30))
		if err != nil {
			cancel()
			runCtx = nil
			failure(err)
			return
		}
		signature = next
		currentIfaces = interfaces
		startBrowse(run, interfaces)
	}
	refresh()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			refresh()
		case <-browseTicker.C:
			if runCtx != nil && len(currentIfaces) > 0 {
				startBrowse(runCtx, currentIfaces)
			}
		case <-rebrowse:
			if runCtx != nil && len(currentIfaces) > 0 {
				startBrowse(runCtx, currentIfaces)
			}
		case <-retry:
			reset()
			runCtx = nil
		}
	}
}
