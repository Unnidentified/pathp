package main

import (
	"context"
	"fmt"
	"net"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/AdguardTeam/dnsproxy/proxy"
	"github.com/AdguardTeam/dnsproxy/upstream"
	"github.com/miekg/dns"
	"gopkg.in/yaml.v3"
)

// computerName is the Mac's name - the default NextDNS device label when none is set.
func computerName() string {
	out, err := cmdOut("scutil", "--get", "ComputerName")
	if err != nil {
		return "Mac"
	}
	return strings.TrimSpace(string(out))
}

// upstreamFor maps a mode (+ optional custom url) to a dnsproxy upstream address.
func (d *Daemon) upstreamFor(mode, custom string) (string, error) {
	switch mode {
	case "nextdns":
		c := d.fileCfg()
		if c.NextDNS.Profile == "" {
			return "", fmt.Errorf("nextdns.profile not set (cfwarpd config set nextdns.profile <id>)")
		}
		dev := c.NextDNS.Device
		if dev == "" {
			dev = computerName() // auto-detect the device label if unset
		}
		return "https://dns.nextdns.io/" + c.NextDNS.Profile + "/" + url.PathEscape(dev), nil
	case "cloudflare":
		return "https://one.one.one.one/dns-query", nil
	case "custom":
		if custom == "" {
			return "", fmt.Errorf("custom mode needs an upstream (ip | https://… | tls://… | quic://…)")
		}
		return custom, nil
	case "default":
		return "", nil
	}
	return "", fmt.Errorf("unknown mode %q (want nextdns|cloudflare|custom|default)", mode)
}

// defaultDNSFallback answers only when the primary upstream ERRORS (never raced in
// steady state - ADR-002). cloudflare-dns.com sits in an excluded CIDR, so the fallback
// path survives the tunnel being down - exactly the failure mode that kills the primary.
const defaultDNSFallback = "https://cloudflare-dns.com/dns-query"

// Tailscale's MagicDNS: every tailnet name is under .ts.net, and the local tailscaled
// answers for them on 100.100.100.100:53 (served over its own utun when Tailscale is up).
const (
	tailscaleDNSSuffix = "ts.net"
	tailscaleResolver  = "100.100.100.100"
)

// newProxy builds an embedded dnsproxy bound to d.listen, forwarding to upstreamAddr.
// It installs d.serveDNS as the request handler so answers for domain excludes get pinned.
func (d *Daemon) newProxy(upstreamAddr string) (*proxy.Proxy, error) {
	conf, err := d.buildProxyConfig(upstreamAddr)
	if err != nil {
		return nil, err
	}
	return proxy.New(conf)
}

// buildProxyConfig is the testable assembly of the resolver's configuration; the
// perf-relevant choices are documented in docs/perf-roadmap.md (Phase 1, ADR-002).
func (d *Daemon) buildProxyConfig(upstreamAddr string) (*proxy.Config, error) {
	listen, logger := d.listen, d.dnsLog
	host, portStr, err := net.SplitHostPort(listen)
	if err != nil {
		return nil, fmt.Errorf("bad listen %q: %w", listen, err)
	}
	port, err := strconv.Atoi(portStr)
	if err != nil {
		return nil, fmt.Errorf("bad port in %q: %w", listen, err)
	}
	ip := net.ParseIP(host)
	if ip == nil {
		return nil, fmt.Errorf("bad ip in %q", listen)
	}
	// The bootstrap resolves the DoH hostname WITHOUT going through this very proxy (the
	// loop that would otherwise deadlock DNS) - and dnsproxy re-runs it every time the
	// DoH client is re-created, which happens exactly during tunnel flaps. So: cache the
	// results, and race the tunnel-path primary (TCP:53 to 1.1.1.1 - TCP kept for
	// reliability through reconnects, though plain UDP measures fine these days) against
	// a direct-path secondary (8.8.8.8 sits in an excluded CIDR), so bootstrap works even
	// while the tunnel is wedged.
	bootOpts := &upstream.Options{Logger: logger, Timeout: 5 * time.Second}
	boot1, err := upstream.NewUpstreamResolver("tcp://1.1.1.1:53", bootOpts)
	if err != nil {
		return nil, fmt.Errorf("bootstrap resolver: %w", err)
	}
	boot2, err := upstream.NewUpstreamResolver("tcp://8.8.8.8:53", bootOpts)
	if err != nil {
		return nil, fmt.Errorf("bootstrap resolver: %w", err)
	}
	boot := upstream.ParallelResolver{
		upstream.NewCachingResolver(boot1),
		upstream.NewCachingResolver(boot2),
	}
	upOpts := &upstream.Options{
		Logger: logger,
		// 4s (was 5s): with a fallback configured, outage-mode latency per uncached query
		// is primary-timeout + fallback answer. Not lower: live stats showed 2.5s clipping
		// NextDNS's slowest cold recursions into fallback answers (~8% of queries answered
		// unfiltered - a tail-latency bypass ADR-002 forbids). Watch `cfwarp stats`
		// dns_fallbacks: steady growth outside restart windows means the tail moved again.
		Timeout:   4 * time.Second,
		Bootstrap: boot,
	}
	ups := []string{upstreamAddr}
	// dns.tailscale: conditionally forward *.ts.net (Tailscale's MagicDNS names) to the
	// local tailscaled resolver at 100.100.100.100, so peer names resolve WITHOUT letting
	// Tailscale take over the whole system resolver (which would fight cfwarpd for :53).
	// Everything else still goes to the filtered upstream. When Tailscale is down, ts.net
	// queries fail - harmless, those names mean nothing without it. The reserved-upstream
	// entry must come first so dnsproxy routes ts.net to it and all else to the default.
	if d.fileCfg().DNS.Tailscale {
		ups = append([]string{"[/" + tailscaleDNSSuffix + "/]" + tailscaleResolver}, ups...)
	}
	uconf, err := proxy.ParseUpstreamsConfig(ups, upOpts)
	if err != nil {
		return nil, fmt.Errorf("parse upstreams: %w", err)
	}
	conf := &proxy.Config{
		Logger:         logger,
		UpstreamConfig: uconf,
		UDPListenAddr:  []*net.UDPAddr{{IP: ip, Port: port}},
		TCPListenAddr:  []*net.TCPAddr{{IP: ip, Port: port}},
		CacheEnabled:   true,
		CacheSizeBytes: 4 * 1024 * 1024,
		CacheMinTTL:    60,
		// Serve expired entries instantly (TTL 30s) while ONE deduplicated goroutine
		// refreshes in the background - converts the measured 50-300ms+ miss into ~0ms
		// for every revisited name. Stale answers' pins were installed when the answer
		// was first served, so the split-tunnel guarantee holds for stale hits (ADR-002).
		CacheOptimistic: true,
		RequestHandler:  proxy.HandlerFunc(d.serveDNS),
	}
	// Fallback fires ONLY after the primary errors - steady-state filtering is untouched;
	// during an outage queries go unfiltered to the fallback (fail-open; `dns.fallback:
	// none` fails closed instead). Same bootstrap, so it also works tunnel-down.
	fb := d.fileCfg().DNS.Fallback
	if fb == "" {
		fb = defaultDNSFallback
	}
	if fb != "none" && fb != upstreamAddr {
		fconf, err := proxy.ParseUpstreamsConfig([]string{fb}, upOpts)
		if err != nil {
			return nil, fmt.Errorf("parse dns.fallback %q: %w", fb, err)
		}
		conf.Fallbacks = fconf
	}
	return conf, nil
}

// serveDNS resolves the query normally, then - for names matching a direct-domain suffix -
// pins the answer's IPs direct so that traffic bypasses the tunnel. This is the on-demand
// split-tunnel: only IPs actually resolved get a route, and the route is in place before the
// client sees the answer (and connects), so the very first connection already goes direct.
func (d *Daemon) serveDNS(ctx context.Context, p *proxy.Proxy, dctx *proxy.DNSContext) error {
	d.statDNSQueries.Add(1)
	if err := p.Resolve(ctx, dctx); err != nil {
		return err
	}
	if qs := dctx.QueryStatistics(); qs != nil {
		for _, us := range qs.Main() {
			if us.IsCached {
				d.statDNSCacheHits.Add(1)
				break
			}
		}
		if len(qs.Fallback()) > 0 {
			d.statDNSFallbacks.Add(1)
		}
	}
	if dctx.Res == nil || dctx.Req == nil || len(dctx.Req.Question) == 0 {
		return nil
	}
	domsPtr := d.directDoms.Load()
	if domsPtr == nil || len(*domsPtr) == 0 {
		return nil
	}
	if !matchesSuffix(dctx.Req.Question[0].Name, *domsPtr) {
		return nil
	}
	ips := make([]string, 0, len(dctx.Res.Answer))
	for _, rr := range dctx.Res.Answer {
		a, ok := rr.(*dns.A) // IPv4 only - that's what the split-default tunnels
		if !ok {
			continue
		}
		// Skip non-routable answers: a NextDNS/upstream block returns 0.0.0.0 (and :: for
		// AAAA). Pinning that is pointless, and blocking keeps working - we never touch the
		// answer, so the client still gets 0.0.0.0 and the domain stays blocked.
		if !a.A.IsGlobalUnicast() {
			continue
		}
		ips = append(ips, a.A.String())
	}
	d.pinDirect(ips)
	return nil
}

// matchesSuffix reports whether a DNS name (with trailing dot) is, or is a subdomain of,
// any suffix in doms. "cdn.netflix.com." matches "netflix.com".
func matchesSuffix(name string, doms []string) bool {
	name = strings.ToLower(strings.TrimSuffix(name, "."))
	for _, s := range doms {
		if name == s || strings.HasSuffix(name, "."+s) {
			return true
		}
	}
	return false
}

// loadDirectDoms refreshes the cached, lower-cased set of domain entries from the excludes
// list - the ones the DNS hook pins on-demand (IP/CIDR excludes get a route directly). Stored
// in an atomic pointer so serveDNS reads it lock-free; refreshed at proxy start and by
// netwatch, so `cfwarp exclude <domain>` edits take effect within a tick without a restart.
func (d *Daemon) loadDirectDoms() {
	ex, err := d.excludesChecked()
	d.loadDirectDomsFrom(ex, err)
}

// loadDirectDomsFrom rebuilds the set from an already-read exclude list. The last-good
// FREEZE lives here in the loader: when the config is broken and a previous set exists,
// keep it - so every caller (netwatch, applyDNS on a mode switch, exclude edits) inherits
// the guarantee, not just the ones that remember to check.
func (d *Daemon) loadDirectDomsFrom(excludes []string, err error) {
	if err != nil && d.directDoms.Load() != nil {
		return // broken config reads as empty - keep the last-good set until it's fixed
	}
	doms := []string{}
	for _, e := range excludes {
		if isIPorCIDR(e) {
			continue // addresses get a direct route in assertRouting, not the DNS hook
		}
		// Normalize the shapes users write for "this domain and its subdomains": trailing
		// dot(s) ("netflix.com." - matchesSuffix strips the dot from the query name, so it
		// would never match), a dnsmasq-style leading dot (".netflix.com"), and a wildcard
		// prefix ("*.netflix.com"). They all mean what matchesSuffix already implements.
		s := strings.ToLower(strings.TrimSpace(e))
		s = strings.TrimPrefix(s, "*.")
		s = strings.Trim(s, ".")
		if s != "" {
			doms = append(doms, s)
		}
	}
	d.directDoms.Store(&doms)
}

// applyDNS switches modes: tear down the running proxy, (re)start on the new upstream,
// point the system resolver at us (or free it for default), and persist the choice.
func (d *Daemon) applyDNS(mode, custom string) (string, error) {
	up, err := d.upstreamFor(mode, custom)
	if err != nil {
		return "", err
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	// Checked under mu so the shutdown sequence (latch → mu barrier → free) is airtight:
	// any applyDNS that acquires mu after the latch refuses here, so no claim can land
	// after gracefulShutdown's final free - which would exit with the OS pointed at a
	// dead 127.0.0.1.
	if d.shuttingDown.Load() {
		return "", fmt.Errorf("daemon shutting down")
	}
	if mode == "default" {
		if d.px != nil {
			_ = d.px.Shutdown(context.Background())
			d.px = nil
		}
		d.mode, d.up, d.dnsErr = mode, "", ""
		if d.manage {
			d.freeResolver()
			d.persist()
		}
		return "DNS: default (embedded resolver stopped, network DNS)", nil
	}
	// validate the new upstream BEFORE tearing down the working proxy (a malformed custom
	// URL is a no-op); both bind the same port, so a failed Start below must recover
	d.loadDirectDoms() // snapshot the direct-domain suffixes the handler will match against
	px, err := d.newProxy(up)
	if err != nil {
		return "", err
	}
	prevUp := d.up
	if d.px != nil {
		_ = d.px.Shutdown(context.Background())
		d.px = nil
	}
	if err := px.Start(context.Background()); err != nil {
		// transient bind failure: resurrect the previous upstream rather than lose DNS
		if prevUp != "" {
			if oldPx, e2 := d.newProxy(prevUp); e2 == nil && oldPx.Start(context.Background()) == nil {
				d.px = oldPx
				return "", fmt.Errorf("start resolver on %s: %w (kept previous upstream %s)", d.listen, err, prevUp)
			}
		}
		// fail open; in-memory mode reflects reality, the persisted mode stays the user's
		// preference so boot retries it
		d.mode, d.up = "default", ""
		d.dnsErr = fmt.Sprintf("resolver start on %s failed (%v); failed open to network DNS", d.listen, err)
		if d.manage {
			d.freeResolver()
		}
		return "", fmt.Errorf("start resolver on %s: %w (failed open to network DNS)", d.listen, err)
	}
	d.px, d.mode, d.up, d.dnsErr = px, mode, up, ""
	if d.manage {
		d.claimResolver()
		d.persist()
	}
	return fmt.Sprintf("DNS: %s -> %s (listening %s)", mode, up, d.listen), nil
}

// persist saves the active DNS choice into config.yml (mode + the custom upstream when
// in custom mode; nextdns/cloudflare are re-derived on boot, so only the mode is needed).
func (d *Daemon) persist() {
	mode := d.mode
	custom := ""
	if mode == "custom" {
		custom = d.up // in custom mode the resolved upstream IS the user's custom URL
	}
	configMu.Lock()
	defer configMu.Unlock()
	if err := editConfig(d.confPath, func(root *yaml.Node) {
		dns := mapping(root, "dns")
		setScalar(dns, "mode", mode)
		if custom != "" {
			setScalar(dns, "custom", custom)
		} else {
			deleteKey(dns, "custom")
		}
	}); err != nil {
		// non-fatal: the in-memory mode is already applied, but the choice won't survive a
		// reboot - worth a line rather than a silent drop.
		d.log.Warn("persist DNS choice failed", "err", err)
	}
}

// claimResolver points the primary physical service's DNS at our embedded resolver and
// RECORDS the claim (dns-claimed in the config dir). The record is the ownership state:
// it survives ungraceful exits, so a later freeResolver - including next boot's fail-open
// after a crash - resets exactly the services cfwarpd claimed and nothing else. "The
// value is 127.0.0.1" is NOT proof of ownership: local-resolver tools (dnscrypt-proxy,
// unbound, AdGuard Home) write the same value on services cfwarpd never touched.
func (d *Daemon) claimResolver() {
	iface := d.iface()
	svc := hardwareServiceFor(iface)
	if svc == "" {
		d.log.Warn("no network service for iface", "iface", iface)
		return
	}
	if err := cmdRun("networksetup", "-setdnsservers", svc, "127.0.0.1"); err != nil {
		d.log.Warn("setdnsservers failed", "svc", svc, "err", err)
	} else {
		d.recordClaim(svc)
	}
	flushDNSCaches()
}

// freeResolver returns DNS control to the network on every RECORDED service. A recorded
// service is reset only while our 127.0.0.1 still leads its server list - if the user
// replaced it they took ownership back, hands off. Unrecorded services are never touched.
// Claims accumulated across network moves (Wi-Fi one day, Ethernet the next) all clear
// here, which is what heals a stale 127.0.0.1 on a non-primary service.
func (d *Daemon) freeResolver() {
	path := d.cfg("dns-claimed")
	svcs := readClaims(path)
	if len(svcs) == 0 {
		return // nothing recorded => nothing we own => nothing to do
	}
	var remaining []string
	for _, svc := range svcs {
		out, err := cmdOut("networksetup", "-getdnsservers", svc)
		if err != nil {
			remaining = append(remaining, svc) // can't tell - keep it recorded for next time
			continue
		}
		if firstLine(string(out)) != "127.0.0.1" {
			continue // user (or a profile) took the service over - drop the claim, leave DNS
		}
		if err := cmdRun("networksetup", "-setdnsservers", svc, "Empty"); err != nil {
			d.log.Warn("free resolver failed", "svc", svc, "err", err)
			remaining = append(remaining, svc)
		} else {
			d.log.Info("resolver freed to network DNS", "svc", svc)
		}
	}
	if len(remaining) == 0 {
		_ = os.Remove(path)
	} else {
		writeClaims(path, remaining)
	}
	flushDNSCaches()
}

func (d *Daemon) recordClaim(svc string) {
	path := d.cfg("dns-claimed")
	svcs := readClaims(path)
	if contains(svcs, svc) {
		return
	}
	writeClaims(path, append(svcs, svc))
}

func readClaims(path string) []string {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var svcs []string
	for _, l := range strings.Split(string(b), "\n") {
		if l = strings.TrimSpace(l); l != "" {
			svcs = append(svcs, l)
		}
	}
	return svcs
}

func writeClaims(path string, svcs []string) {
	_ = os.WriteFile(path, []byte(strings.Join(svcs, "\n")+"\n"), 0o644)
}

// firstLine returns the first non-empty line - networksetup lists one DNS server per
// line, and ours is only "ours" while it leads the list.
func firstLine(s string) string {
	for _, l := range strings.Split(s, "\n") {
		if l = strings.TrimSpace(l); l != "" {
			return l
		}
	}
	return ""
}

func flushDNSCaches() {
	_ = cmdRun("dscacheutil", "-flushcache")
	_ = cmdRun("killall", "-HUP", "mDNSResponder")
}

// hardwareServiceFor maps a BSD device (en0) to its network-SERVICE name. Parsed from
// -listnetworkserviceorder, which pairs each service with its device: hardware-PORT names
// (-listallhardwareports) can diverge from service names ("Wi-Fi 2", user-renamed
// services), and -setdnsservers accepts only service names.
func hardwareServiceFor(iface string) string {
	out, err := cmdOut("networksetup", "-listnetworkserviceorder")
	if err != nil {
		return ""
	}
	return serviceForDevice(string(out), iface)
}

// serviceForDevice parses `networksetup -listnetworkserviceorder`:
//
//	(1) Wi-Fi
//	(Hardware Port: Wi-Fi, Device: en0)
//
// Disabled services list as "(*) Name" and still count - they keep their DNS settings.
func serviceForDevice(out, iface string) string {
	var svc string
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "(") && !strings.HasPrefix(line, "(Hardware Port:") {
			if i := strings.Index(line, ") "); i >= 0 { // "(1) Wi-Fi" / "(*) Wi-Fi"
				svc = line[i+2:]
			}
			continue
		}
		if strings.HasPrefix(line, "(Hardware Port:") && strings.HasSuffix(line, ", Device: "+iface+")") {
			return svc
		}
	}
	return ""
}
