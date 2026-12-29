package main

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/AdguardTeam/dnsproxy/proxy"
)

// buildProxyConfig carries the Phase-1 miss-path decisions (docs/perf-roadmap.md):
// optimistic cache always on, error-only fallback defaulting to Cloudflare DoH,
// `dns.fallback: none` disabling it.
func TestBuildProxyConfig(t *testing.T) {
	d := testDaemon(t)
	d.listen = "127.0.0.1:5353"
	conf, err := d.buildProxyConfig("https://dns.nextdns.io/abc/dev")
	if err != nil {
		t.Fatal(err)
	}
	if !conf.CacheOptimistic {
		t.Error("CacheOptimistic must be on (Phase 1)")
	}
	if conf.Fallbacks == nil {
		t.Error("default config must carry the Cloudflare fallback")
	}
	if err := os.WriteFile(d.confPath, []byte("dns:\n  fallback: none\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	conf, err = d.buildProxyConfig("https://dns.nextdns.io/abc/dev")
	if err != nil {
		t.Fatal(err)
	}
	if conf.Fallbacks != nil {
		t.Error("dns.fallback: none must fail closed (no fallback upstream)")
	}
	// a fallback identical to the primary is pointless - must be dropped, not doubled
	if err := os.WriteFile(d.confPath, []byte("dns:\n  fallback: https://x.example/dns-query\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	conf, err = d.buildProxyConfig("https://x.example/dns-query")
	if err != nil {
		t.Fatal(err)
	}
	if conf.Fallbacks != nil {
		t.Error("fallback equal to the primary must be dropped")
	}
}

// dns.tailscale adds a reserved upstream so *.ts.net resolves via MagicDNS while the
// filtered upstream stays the default; off by default.
func TestBuildProxyConfigTailscale(t *testing.T) {
	d := testDaemon(t)
	d.listen = "127.0.0.1:5354"
	hasReserved := func(uc *proxy.UpstreamConfig) bool {
		// the reserved [/ts.net/] entry lands in the domain-specific map, not Upstreams
		return uc != nil && len(uc.Upstreams) >= 1 && len(uc.DomainReservedUpstreams) > 0
	}
	conf, err := d.buildProxyConfig("https://dns.nextdns.io/abc/dev")
	if err != nil {
		t.Fatal(err)
	}
	if hasReserved(conf.UpstreamConfig) {
		t.Error("dns.tailscale off by default: no reserved ts.net upstream expected")
	}
	if err := os.WriteFile(d.confPath, []byte("dns:\n  tailscale: true\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	conf, err = d.buildProxyConfig("https://dns.nextdns.io/abc/dev")
	if err != nil {
		t.Fatal(err)
	}
	if !hasReserved(conf.UpstreamConfig) {
		t.Error("dns.tailscale true must add the reserved ts.net upstream (default upstream still present)")
	}
}

// The claim record is freeResolver's ownership source: it must round-trip service names
// (spaces included), dedupe, and read back empty when absent.
func TestResolverClaimRecord(t *testing.T) {
	path := filepath.Join(t.TempDir(), "dns-claimed")
	if got := readClaims(path); got != nil {
		t.Errorf("absent record should read empty, got %v", got)
	}
	writeClaims(path, []string{"Wi-Fi", "USB 10/100/1000 LAN"})
	got := readClaims(path)
	want := []string{"Wi-Fi", "USB 10/100/1000 LAN"}
	if len(got) != len(want) {
		t.Fatalf("readClaims = %v, want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Errorf("claims[%d] = %q, want %q", i, got[i], want[i])
		}
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
}

// firstLine decides "still ours": networksetup prints one server per line, and 127.0.0.1
// only counts while it leads the list ("There aren't any DNS Servers set…" must not match).
func TestFirstLine(t *testing.T) {
	for in, want := range map[string]string{
		"127.0.0.1\n":                            "127.0.0.1",
		"127.0.0.1\n1.1.1.1\n":                   "127.0.0.1",
		"9.9.9.9\n127.0.0.1\n":                   "9.9.9.9",
		"There aren't any DNS Servers set on X.": "There aren't any DNS Servers set on X.",
		"\n\n127.0.0.1":                          "127.0.0.1",
		"":                                       "",
	} {
		if got := firstLine(in); got != want {
			t.Errorf("firstLine(%q) = %q, want %q", in, got, want)
		}
	}
}

// fmtUptime renders d/h/m/s at the right granularity per scale.
func TestFmtUptime(t *testing.T) {
	for in, want := range map[int64]string{
		0:      "0s",
		59:     "59s",
		3548:   "59m 8s",
		3661:   "1h 1m 1s",
		90061:  "1d 1h 1m", // seconds are noise at day scale
		172800: "2d 0h 0m",
	} {
		if got := fmtUptime(in); got != want {
			t.Errorf("fmtUptime(%d) = %q, want %q", in, got, want)
		}
	}
}

// serviceForDevice must return the SERVICE name for a device - which can diverge from the
// hardware-port name (renamed/duplicated services) - and handle disabled "(*)" entries.
func TestServiceForDevice(t *testing.T) {
	out := "An asterisk (*) denotes that a network service is disabled.\n" +
		"(1) Corp Ethernet\n" +
		"(Hardware Port: USB 10/100/1000 LAN, Device: en7)\n" +
		"\n" +
		"(2) Wi-Fi\n" +
		"(Hardware Port: Wi-Fi, Device: en0)\n" +
		"\n" +
		"(*) Thunderbolt Bridge\n" +
		"(Hardware Port: Thunderbolt Bridge, Device: bridge0)\n"
	for dev, want := range map[string]string{
		"en0":     "Wi-Fi",
		"en7":     "Corp Ethernet", // service name ≠ hardware-port name
		"bridge0": "Thunderbolt Bridge",
		"en5":     "", // no service for the device
	} {
		if got := serviceForDevice(out, dev); got != want {
			t.Errorf("serviceForDevice(%q) = %q, want %q", dev, got, want)
		}
	}
}
