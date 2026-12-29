//go:build live

package main

// Live-system integration check for the RIB read path: run explicitly with
//
//	go test -tags live -run TestLiveRIB ./cmd/cfwarpd/
//
// on a machine where the daemon's tunnel is up. Unprivileged (NET_RT_DUMP needs no root).
// Not part of CI - it depends on live routing state.

import (
	"net"
	"net/netip"
	"os/exec"
	"strings"
	"testing"

	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
)

func TestLiveRIBIntact(t *testing.T) {
	// find a live utun carrying our split-default via the same dump we're testing
	b, err := route.FetchRIB(unix.AF_INET, route.RIBTypeRoute, 0)
	if err != nil {
		t.Fatalf("FetchRIB: %v", err)
	}
	msgs, err := route.ParseRIB(route.RIBTypeRoute, b)
	if err != nil {
		t.Fatalf("ParseRIB: %v", err)
	}
	half := [4]byte{128, 0, 0, 0}
	tunIdx := 0
	for _, m := range msgs {
		rm, ok := m.(*route.RouteMessage)
		if !ok || len(rm.Addrs) <= unix.RTAX_NETMASK {
			continue
		}
		dst, ok := rm.Addrs[unix.RTAX_DST].(*route.Inet4Addr)
		mask, mok := rm.Addrs[unix.RTAX_NETMASK].(*route.Inet4Addr)
		if ok && mok && dst.IP == [4]byte{0, 0, 0, 0} && mask.IP == half {
			tunIdx = rm.Index
		}
	}
	if tunIdx == 0 {
		t.Skip("no split-default in the live table (tunnel down) - nothing to verify")
	}
	ifi, err := net.InterfaceByIndex(tunIdx)
	if err != nil {
		t.Fatalf("InterfaceByIndex(%d): %v", tunIdx, err)
	}
	t.Logf("split-default found on %s (index %d)", ifi.Name, tunIdx)

	// the daemon's endpoint pin, from the identity the running tunnel uses
	out, _ := exec.Command("route", "-n", "get", "162.159.198.2").Output()
	_ = out // informational only; the assertions below are self-contained

	if !ribIntact(msgs, tunIdx, netip.Addr{}) {
		t.Error("live table must satisfy the halves invariant on the live utun")
	}
	if ribIntact(msgs, tunIdx+100, netip.Addr{}) {
		t.Error("a bogus tun index must fail the invariant")
	}
	// a made-up endpoint that has no host route must fail the pin check
	if ribIntact(msgs, tunIdx, netip.MustParseAddr("198.51.100.77")) {
		t.Error("an unpinned endpoint must fail the invariant")
	}
	// every IPv4 host on the LAN gateway typically has a cloned host entry on the
	// physical iface; find any host entry off-tun and confirm it passes as a "pin"
	for _, m := range msgs {
		rm, ok := m.(*route.RouteMessage)
		if !ok || len(rm.Addrs) <= unix.RTAX_DST || rm.Index == tunIdx {
			continue
		}
		dst, ok := rm.Addrs[unix.RTAX_DST].(*route.Inet4Addr)
		if !ok {
			continue
		}
		var mask *route.Inet4Addr
		if len(rm.Addrs) > unix.RTAX_NETMASK {
			mask, _ = rm.Addrs[unix.RTAX_NETMASK].(*route.Inet4Addr)
		}
		if mask != nil {
			continue // want a pure host entry
		}
		a := netip.AddrFrom4(dst.IP)
		if !a.IsGlobalUnicast() && !a.IsPrivate() {
			continue
		}
		if !ribIntact(msgs, tunIdx, a) {
			t.Errorf("host entry %s off-tun should satisfy the pin check", a)
		}
		t.Logf("verified pin-shape detection against live host entry %s (%s)",
			a, strings.TrimSpace(ifi.Name))
		break
	}
}
