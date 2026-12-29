package main

import (
	"log/slog"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
)

func testDaemon(t *testing.T) *Daemon {
	t.Helper()
	dir := t.TempDir()
	_ = os.MkdirAll(filepath.Join(dir, "config"), 0o755)
	_ = os.WriteFile(filepath.Join(dir, "config", "config-native.json"), []byte(`{"endpoint_v4":"162.159.198.2"}`), 0o644)
	_ = os.WriteFile(filepath.Join(dir, "config", "config.yml"), []byte("interface: en0\nexcludes:\n  - 10.20.0.0/16\n  - 1.2.3.4\n"), 0o644)
	return &Daemon{
		confPath:   filepath.Join(dir, "config", "config.yml"), // confDir = dir/config
		dryRun:     true,
		tunnelOn:   true,    // assertRouting no-ops when the tunnel is down
		tunIface:   "utun9", // …or when the utun the assert was spawned for is no longer current
		gwOverride: "192.168.1.1",
		log:        slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelError})),
	}
}

// assertRouting must emit this exact `route` sequence: pin the endpoint direct,
// split-default via the utun, then excludes direct.
func TestAssertRoutingSequence(t *testing.T) {
	d := testDaemon(t)
	d.assertRouting("utun9")
	got := strings.Join(d.dryCommands(), "\n")
	want := []string{
		"route -n delete -host 162.159.198.2",
		"route -n add -host 162.159.198.2 192.168.1.1",
		"route -n delete -net 0.0.0.0/1",
		"route -n add -net 0.0.0.0/1 -interface utun9",
		"route -n delete -net 128.0.0.0/1",
		"route -n add -net 128.0.0.0/1 -interface utun9",
		// direct routes: delete-before-add, all via the gateway - local private nets first,
		// then the configured IP/CIDR excludes.
		"route -n delete -net 10.0.0.0/8",
		"route -n add -net 10.0.0.0/8 192.168.1.1",
		"route -n delete -net 10.20.0.0/16",
		"route -n add -net 10.20.0.0/16 192.168.1.1",
		"route -n delete -host 1.2.3.4",
		"route -n add -host 1.2.3.4 192.168.1.1",
	}
	for _, w := range want {
		if !strings.Contains(got, w) {
			t.Errorf("assertRouting missing:\n  %q\ngot:\n%s", w, got)
		}
	}
	// the link-local / multicast / reserved ranges are macOS-owned, and CGNAT space
	// belongs to Tailscale on tailnet machines - cfwarpd must NOT touch any of them
	// (claiming 100.64/10 at the gateway blackholed tailnet peers; see localGatewayNets).
	for _, forbidden := range []string{"224.0.0.0/4", "169.254", "240.0.0.0/4", "100.64"} {
		if strings.Contains(got, forbidden) {
			t.Errorf("assertRouting must not manage macOS-owned range %q\ngot:\n%s", forbidden, got)
		}
	}
	// endpoint pin must precede the split-default (else usque's QUIC recurses)
	if strings.Index(got, "162.159.198.2 192.168.1.1") > strings.Index(got, "0.0.0.0/1 -interface") {
		t.Error("endpoint pin must come before the split-default routes")
	}
}

func TestClearRoutingSequence(t *testing.T) {
	d := testDaemon(t)
	d.clearRouting()
	got := strings.Join(d.dryCommands(), "\n")
	// split-default deleted first (fast failover to physical), then the endpoint pin
	for _, w := range []string{
		"route -n delete -net 0.0.0.0/1",
		"route -n delete -net 128.0.0.0/1",
		"route -n delete -host 162.159.198.2",
	} {
		if !strings.Contains(got, w) {
			t.Errorf("clearRouting missing: %q\ngot:\n%s", w, got)
		}
	}
	if strings.Index(got, "delete -net 0.0.0.0/1") > strings.Index(got, "delete -host 162.159.198.2") {
		t.Error("split-default must be deleted before the endpoint pin (failover first)")
	}
}

// #6 regression: once assertRouting has installed the excludes, a stop must delete them too
// (both the local nets and the user's IP/CIDR excludes) - otherwise they keep routing direct
// past whatever the user switches to after cfwarpd stops.
func TestExcludesCleanedUpOnStop(t *testing.T) {
	d := testDaemon(t)
	d.assertRouting("utun9")
	d.dlmu.Lock()
	d.dryLog = nil // isolate the teardown sequence from the assert above
	d.dlmu.Unlock()
	d.clearRouting()
	got := strings.Join(d.dryCommands(), "\n")
	for _, w := range []string{
		"route -n delete -net 10.0.0.0/8",   // local net
		"route -n delete -net 10.20.0.0/16", // user CIDR exclude
		"route -n delete -host 1.2.3.4",     // user host exclude
	} {
		if !strings.Contains(got, w) {
			t.Errorf("stop after assert must delete %q\ngot:\n%s", w, got)
		}
	}
}

// A forced reinstall (invariant break clears exRoutesGw) with an UNCHANGED spec set must
// not run the delete-old pass - the per-spec delete already covers it, and at exclude-file
// scale the redundant pass doubles the healing latency while excluded traffic is tunneled.
func TestApplyDirectRoutesNoRedundantDeletes(t *testing.T) {
	d := testDaemon(t)
	d.assertRouting("utun9")
	d.dlmu.Lock()
	d.dryLog = nil
	d.dlmu.Unlock()
	d.exRoutesGw = "" // simulate netwatch's invariant-break clear (specs unchanged)
	d.assertRouting("utun9")
	got := d.dryCommands()
	dels := 0
	for _, c := range got {
		if c == "route -n delete -net 10.20.0.0/16" {
			dels++
		}
	}
	if dels != 1 {
		t.Errorf("reinstall with unchanged specs ran %d deletes of the same spec, want 1:\n%s",
			dels, strings.Join(got, "\n"))
	}
	if !strings.Contains(strings.Join(got, "\n"), "route -n add -net 10.20.0.0/16 192.168.1.1") {
		t.Error("reinstall must still re-add the exclude routes")
	}
}

// A config.yml that stops parsing mid-run must NOT shrink the installed exclude set -
// applyDirectRoutes freezes on the last-good specs until the file parses again.
func TestApplyDirectRoutesFreezeOnMalformedConfig(t *testing.T) {
	d := testDaemon(t)
	d.assertRouting("utun9")
	if err := os.WriteFile(d.confPath, []byte("excludes: [10.20.0.0/16\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	d.dlmu.Lock()
	d.dryLog = nil
	d.dlmu.Unlock()
	d.exRoutesGw = "" // force a reinstall while the config is broken
	d.assertRouting("utun9")
	got := strings.Join(d.dryCommands(), "\n")
	if !strings.Contains(got, "route -n add -net 10.20.0.0/16 192.168.1.1") {
		t.Errorf("broken config must reinstall the frozen exclude set, got:\n%s", got)
	}
	if !strings.Contains(got, "route -n add -host 1.2.3.4 192.168.1.1") {
		t.Errorf("broken config must keep the host exclude, got:\n%s", got)
	}
	// and once the file is fixed, the parsed set takes over again
	if err := os.WriteFile(d.confPath, []byte("interface: en0\nexcludes:\n  - 9.9.9.0/24\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	d.dlmu.Lock()
	d.dryLog = nil
	d.dlmu.Unlock()
	d.assertRouting("utun9")
	got = strings.Join(d.dryCommands(), "\n")
	if !strings.Contains(got, "route -n add -net 9.9.9.0/24 192.168.1.1") {
		t.Errorf("fixed config must reconcile to the new exclude set, got:\n%s", got)
	}
	if !strings.Contains(got, "route -n delete -net 10.20.0.0/16") {
		t.Errorf("fixed config must delete the no-longer-configured exclude, got:\n%s", got)
	}
}

// matchesSuffix drives the on-demand direct-domain hook on every DNS answer, so it must
// match subdomains and the apex but never a domain that merely ends with the same string.
func TestMatchesSuffix(t *testing.T) {
	doms := []string{"netflix.com", "google.com", "fbcdn.net"}
	yes := []string{"netflix.com.", "cdn.netflix.com.", "a.b.c.netflix.com.", "www.google.com.", "NETFLIX.COM.", "scontent.fbcdn.net."}
	no := []string{"example.org.", "evil-netflix.com.", "notnetflix.com.", "netflix.com.evil.com.", "google.com.attacker.net."}
	for _, n := range yes {
		if !matchesSuffix(n, doms) {
			t.Errorf("matchesSuffix(%q) = false, want true", n)
		}
	}
	for _, n := range no {
		if matchesSuffix(n, doms) {
			t.Errorf("matchesSuffix(%q) = true, want false", n)
		}
	}
}

// waitForRoute polls the dry-run log for an expected route command (applyExcludeCmd runs
// the assert asynchronously so the socket reply isn't blocked behind a large reinstall).
func waitForRoute(t *testing.T, d *Daemon, want string) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if strings.Contains(strings.Join(d.dryCommands(), "\n"), want) {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %q in:\n%s", want, strings.Join(d.dryCommands(), "\n"))
}

// A live `cfwarp exclude <ip>` must flow through the tracked assert path so the route is
// recorded in exRoutes - an untracked add would survive stop's symmetric teardown.
func TestApplyExcludeCmdTracked(t *testing.T) {
	d := testDaemon(t)
	d.assertRouting("utun9") // baseline install so exRoutes exists
	if _, err := d.applyExcludeCmd(true, "8.8.8.0/24"); err != nil {
		t.Fatal(err)
	}
	waitForRoute(t, d, "route -n add -net 8.8.8.0/24 192.168.1.1")
	d.rmu.Lock()
	tracked := false
	for _, s := range d.exRoutes {
		if !s.Host && s.Pfx == netip.MustParsePrefix("8.8.8.0/24") {
			tracked = true
		}
	}
	d.rmu.Unlock()
	if !tracked {
		t.Error("live-added exclude must be recorded in exRoutes for symmetric teardown")
	}
	if _, err := d.applyExcludeCmd(false, "8.8.8.0/24"); err != nil {
		t.Fatal(err)
	}
	waitForRoute(t, d, "route -n delete -net 8.8.8.0/24")
}

// Adding an exclude while the tunnel is down must not plant a route - everything is
// already direct, and the route would point at a gateway that goes stale.
func TestApplyExcludeCmdNoRouteWhileDown(t *testing.T) {
	d := testDaemon(t)
	d.tunnelOn = false
	if _, err := d.applyExcludeCmd(true, "9.9.9.9"); err != nil {
		t.Fatal(err)
	}
	time.Sleep(50 * time.Millisecond) // give a (wrongly) spawned assert time to surface
	if got := strings.Join(d.dryCommands(), "\n"); strings.Contains(got, "add") {
		t.Errorf("exclude-while-down must not install routes, got:\n%s", got)
	}
}

// loadDirectDoms must normalize every entry shape that means "domain + subdomains" -
// trailing dot, leading dot, wildcard - or the exclude looks configured but never matches.
func TestLoadDirectDomsNormalization(t *testing.T) {
	d := testDaemon(t)
	cfg := "excludes:\n  - netflix.com.\n  - .fbcdn.net\n  - '*.google.com'\n  - NETFLIX.ORG..\n  - '.'\n  - 1.2.3.4\n"
	if err := os.WriteFile(d.confPath, []byte(cfg), 0o644); err != nil {
		t.Fatal(err)
	}
	d.loadDirectDoms()
	got := *d.directDoms.Load()
	want := []string{"netflix.com", "fbcdn.net", "google.com", "netflix.org"}
	if len(got) != len(want) {
		t.Fatalf("directDoms = %v, want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Errorf("directDoms[%d] = %q, want %q", i, got[i], want[i])
		}
	}
	for _, q := range []string{"netflix.com.", "cdn.fbcdn.net.", "www.google.com.", "a.netflix.org."} {
		if !matchesSuffix(q, got) {
			t.Errorf("query %q must match the normalized excludes", q)
		}
	}
}

// configOK gates the doctor's config-health check: absent/empty = fine, malformed = error.
func TestConfigOK(t *testing.T) {
	dir := t.TempDir()
	write := func(name, body string) string {
		p := filepath.Join(dir, name)
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		return p
	}
	if err := configOK(filepath.Join(dir, "absent.yml")); err != nil {
		t.Errorf("absent config should be OK, got %v", err)
	}
	if err := configOK(write("empty.yml", "   \n")); err != nil {
		t.Errorf("empty config should be OK, got %v", err)
	}
	if err := configOK(write("good.yml", "dns:\n  mode: nextdns\nexcludes: [1.2.3.4]\n")); err != nil {
		t.Errorf("valid config should be OK, got %v", err)
	}
	if configOK(write("bad.yml", "excludes: [1, 2, 3\n")) == nil { // unclosed flow sequence
		t.Error("malformed config should return an error")
	}
	if os.Geteuid() != 0 { // root reads through 0o000, so the case only exists unprivileged
		p := write("noperm.yml", "dns:\n  mode: nextdns\n")
		if err := os.Chmod(p, 0o000); err != nil {
			t.Fatal(err)
		}
		if configOK(p) == nil {
			t.Error("unreadable config must NOT pass as absent-ok (EACCES/TCC is a real failure)")
		}
	}
}

// A type-broken excludes key reads as empty, so an addExclude write-back would replace
// the user's whole list with just the new entry - the mutators must refuse instead.
func TestAddExcludeRefusesBrokenConfig(t *testing.T) {
	dir := t.TempDir()
	conf := filepath.Join(dir, "config.yml")
	orig := "excludes: 10.20.0.0/16 # scalar, not a list - type error\n"
	if err := os.WriteFile(conf, []byte(orig), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := addExclude(conf, "figma.com"); err == nil {
		t.Fatal("addExclude on a type-broken config must refuse, not rewrite")
	}
	b, err := os.ReadFile(conf)
	if err != nil {
		t.Fatal(err)
	}
	if string(b) != orig {
		t.Errorf("refused edit must leave the file untouched, got:\n%s", b)
	}
}

// configHealth extends configOK with exclude-file readability - an unreadable exclude-file
// silently drops every entry it holds, so it must count as a config problem.
func TestConfigHealth(t *testing.T) {
	dir := t.TempDir()
	conf := filepath.Join(dir, "config.yml")
	if err := os.WriteFile(conf, []byte("exclude-file: direct.txt\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if configHealth(conf) == nil {
		t.Error("missing exclude-file must be a health error")
	}
	if err := os.WriteFile(filepath.Join(dir, "direct.txt"), []byte("1.2.3.0/24\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := configHealth(conf); err != nil {
		t.Errorf("readable exclude-file should be healthy, got %v", err)
	}
	// absolute paths resolve as-is (the relative form resolves against the config dir)
	abs := filepath.Join(dir, "abs.txt")
	if err := os.WriteFile(abs, []byte("5.6.7.8\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(conf, []byte("exclude-file: "+abs+"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := configHealth(conf); err != nil {
		t.Errorf("absolute exclude-file should be healthy, got %v", err)
	}
}

// rib4 builds a synthetic RIB entry: dst + optional mask + egress interface index.
func rib4(dst [4]byte, mask *[4]byte, index int) *route.RouteMessage {
	addrs := make([]route.Addr, unix.RTAX_NETMASK+1)
	addrs[unix.RTAX_DST] = &route.Inet4Addr{IP: dst}
	if mask != nil {
		addrs[unix.RTAX_NETMASK] = &route.Inet4Addr{IP: *mask}
	}
	return &route.RouteMessage{Index: index, Addrs: addrs}
}

// ribIntact is the netwatch invariant: both split-default halves on our utun (by index)
// and the endpoint /32 pinned off it. Synthetic RIB dumps cover every divergence.
func TestRIBIntact(t *testing.T) {
	const tunIdx, physIdx, otherTun = 9, 4, 5
	ep := netip.MustParseAddr("162.159.198.2")
	half := [4]byte{128, 0, 0, 0}
	all := [4]byte{255, 255, 255, 255}
	zero := [4]byte{0, 0, 0, 0}
	lo := rib4([4]byte{0, 0, 0, 0}, &half, tunIdx)
	hi := rib4([4]byte{128, 0, 0, 0}, &half, tunIdx)
	deflt := rib4([4]byte{0, 0, 0, 0}, &zero, physIdx) // real default route must not confuse the halves
	pin := rib4(ep.As4(), nil, physIdx)                // host pin: no netmask

	cases := []struct {
		name string
		msgs []route.Message
		ep   netip.Addr
		want bool
	}{
		{"intact", []route.Message{deflt, lo, hi, pin}, ep, true},
		{"half missing", []route.Message{deflt, lo, pin}, ep, false},
		{"half on wrong iface only", []route.Message{rib4([4]byte{0, 0, 0, 0}, &half, otherTun), hi, pin}, ep, false},
		// a foreign IFSCOPE duplicate coexisting with ours must NOT fail - re-asserting
		// can never remove it, so failing here would fight every 4s forever
		{"foreign scoped duplicate tolerated", []route.Message{lo, hi, rib4([4]byte{0, 0, 0, 0}, &half, otherTun), pin}, ep, true},
		{"endpoint pin culled", []route.Message{lo, hi}, ep, false},
		{"endpoint clone on tun only", []route.Message{lo, hi, rib4(ep.As4(), nil, tunIdx)}, ep, false},
		// a cached clone coexisting with the pin must NOT fail: our pin governs, and
		// re-asserting can never remove the clone - failing would loop
		{"endpoint pinned, stale clone on tun tolerated", []route.Message{lo, hi, pin, rib4(ep.As4(), nil, tunIdx)}, ep, true},
		{"endpoint with /32 netmask", []route.Message{lo, hi, rib4(ep.As4(), &all, physIdx)}, ep, true},
		{"no endpoint known skips the pin check", []route.Message{lo, hi}, netip.Addr{}, true},
	}
	for _, c := range cases {
		if got := ribIntact(c.msgs, tunIdx, c.ep); got != c.want {
			t.Errorf("%s: ribIntact = %v, want %v", c.name, got, c.want)
		}
	}
}

// parseRouteSpec feeds both route backends from one typed value - rendering must round-
// trip exactly (the dry/exec seam depends on it), v6 and junk must be rejected.
func TestParseRouteSpec(t *testing.T) {
	for in, want := range map[string]string{
		"1.2.3.4":       "-host 1.2.3.4",
		"10.20.0.0/16":  "-net 10.20.0.0/16",
		"0.0.0.0/1":     "-net 0.0.0.0/1",
		"2001:db8::/32": "", // v6: classified as an address elsewhere, but never routed
		"2001:db8::1":   "",
		"netflix.com":   "",
	} {
		s, ok := parseRouteSpec(in)
		if want == "" {
			if ok {
				t.Errorf("parseRouteSpec(%q) accepted, want reject", in)
			}
			continue
		}
		if !ok {
			t.Errorf("parseRouteSpec(%q) rejected, want %q", in, want)
			continue
		}
		if got := strings.Join(s.dstArgs(), " "); got != want {
			t.Errorf("parseRouteSpec(%q) renders %q, want %q", in, got, want)
		}
	}
}
