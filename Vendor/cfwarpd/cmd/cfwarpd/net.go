package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"slices"
	"strings"
	"time"

	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
)

// execTimeout bounds every child process on the routing/DNS-management paths: the exec
// fallback of applyRoute runs under rmu or domMu, and scutil/networksetup drive the
// netwatch tick and resolver management - one hung child would otherwise block that lock
// forever, wedging stop/start AND the self-heal loop simultaneously. 10s is ~1000× the
// normal runtime of any of these, so a hit means the child was truly stuck.
const execTimeout = 10 * time.Second

func cmdOut(name string, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), execTimeout)
	defer cancel()
	return exec.CommandContext(ctx, name, args...).Output()
}

func cmdRun(name string, args ...string) error {
	ctx, cancel := context.WithTimeout(context.Background(), execTimeout)
	defer cancel()
	return exec.CommandContext(ctx, name, args...).Run()
}

// scutilShow runs `scutil` with a "show <key>" script on stdin, bounded like cmdOut.
func scutilShow(key string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), execTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, "scutil")
	cmd.Stdin = strings.NewReader("show " + key)
	return cmd.Output()
}

// scutilField extracts "<key> : value" from a scutil dictionary dump.
func scutilField(out []byte, key string) string {
	for _, l := range strings.Split(string(out), "\n") {
		l = strings.TrimSpace(l)
		if strings.HasPrefix(l, key+" :") {
			return strings.TrimSpace(strings.TrimPrefix(l, key+" :"))
		}
	}
	return ""
}

// gateway returns the primary physical gateway (the split-default leaves the real
// 0.0.0.0/0 pointing at it, so this stays the physical router even with the tunnel up).
func (d *Daemon) gateway() string {
	if d.gwOverride != "" {
		return d.gwOverride
	}
	out, err := scutilShow("State:/Network/Global/IPv4")
	if err != nil {
		return ""
	}
	return scutilField(out, "Router")
}

// gwCached returns the gateway cached for a few seconds, so the on-demand DNS hook can pin
// direct routes without a scutil call per query. netwatch already re-reads the live gateway
// every 4s, so a 5s cache never masks a real change for long.
func (d *Daemon) gwCached() string {
	d.gwMu.Lock()
	defer d.gwMu.Unlock()
	if d.gwVal != "" && time.Since(d.gwAt) < 5*time.Second {
		return d.gwVal
	}
	if g := d.gateway(); g != "" {
		d.gwVal, d.gwAt = g, time.Now()
	}
	return d.gwVal
}

// primaryInterface is the physical egress interface (what the default route uses). macOS
// publishes it in the dynamic store, so we auto-detect it like the official WARP client
// instead of requiring it in config.
func (d *Daemon) primaryInterface() string {
	out, err := scutilShow("State:/Network/Global/IPv4")
	if err != nil {
		return ""
	}
	return scutilField(out, "PrimaryInterface")
}

// iface returns the physical interface: the config override if set, else auto-detected.
func (d *Daemon) iface() string {
	if o := d.fileCfg().Interface; o != "" {
		return o
	}
	if p := d.primaryInterface(); p != "" {
		return p
	}
	return "en0"
}

// tunnelEp is the endpoint the RUNNING tunnel dials - snapshotted at start, because usque
// loads the identity once per start: re-reading the file here would let a mid-run
// re-register silently diverge the pin from what the tunnel actually dials (an unhealable
// wedge). Falls back to the identity file when no snapshot exists (tests drive
// assertRouting without startTunnel).
func (d *Daemon) tunnelEp() string {
	d.tmu.Lock()
	ep := d.tunEp
	d.tmu.Unlock()
	if ep != "" {
		return ep
	}
	return d.endpoint()
}

// endpoint reads the MASQUE endpoint IP from the registered identity.
func (d *Daemon) endpoint() string {
	b, err := os.ReadFile(d.cfg("config-native.json"))
	if err != nil {
		return ""
	}
	var m map[string]any
	if json.Unmarshal(b, &m) != nil {
		return ""
	}
	if v, ok := m["endpoint_v4"].(string); ok {
		return v
	}
	return ""
}

// routeSpec is one direct-route destination (ADR-007): typed, comparable, and the single
// source both backends render from - the exec/dry path derives the exact route(8) args,
// the routing socket marshals the same value - so they can't drift. At 10k-entry scale
// this is one slice instead of ~30k strings.
type routeSpec struct {
	Pfx  netip.Prefix
	Host bool // rendered -host (no netmask); Pfx is a /32
}

func (s routeSpec) dstArgs() []string {
	if s.Host {
		return []string{"-host", s.Pfx.Addr().String()}
	}
	return []string{"-net", s.Pfx.String()}
}

// parseRouteSpec turns an exclude entry into a routable spec. IPv4 only - the tunnel
// carries only IPv4 (TunnelIPv4), so a v6 entry gets no route (it used to produce a
// silently-failing route exec).
func parseRouteSpec(e string) (routeSpec, bool) {
	if a, err := netip.ParseAddr(e); err == nil {
		if !a.Is4() {
			return routeSpec{}, false
		}
		return routeSpec{Pfx: netip.PrefixFrom(a, 32), Host: true}, true
	}
	if p, err := netip.ParsePrefix(e); err == nil && p.Addr().Is4() {
		return routeSpec{Pfx: p.Masked()}, true
	}
	return routeSpec{}, false
}

// applyRoute is the ONE seam every route mutation goes through. -dry logs the exact
// route(8) command line (the test seam). Otherwise the routing socket does the work
// (~5.7µs vs 1.8-3.5ms - ADR-001) with the exec path as a per-operation fallback; errors
// are non-fatal either way (delete-before-add races and "not in table" are expected).
// Exactly one of gw/iface is set for adds; deletes need neither.
func (d *Daemon) applyRoute(del bool, spec routeSpec, gw, iface string) {
	verb := "add"
	if del {
		verb = "delete"
	}
	args := append([]string{"-n", verb}, spec.dstArgs()...)
	if !del {
		if iface != "" {
			args = append(args, "-interface", iface)
		} else {
			args = append(args, gw)
		}
	}
	if d.dryRun {
		cmd := "route " + strings.Join(args, " ")
		d.dlmu.Lock()
		d.dryLog = append(d.dryLog, cmd)
		d.dlmu.Unlock()
		d.log.Info("route(dry)", "cmd", cmd)
		return
	}
	if rs := d.routeSock(); rs != nil {
		gwA, _ := netip.ParseAddr(gw) // zero value when unset/unparseable
		idx := 0
		if iface != "" {
			if ifi, err := net.InterfaceByName(iface); err == nil {
				idx = ifi.Index
			}
		}
		// Only route via the socket when the op is fully expressible; odd values (a
		// non-IP gateway from scutil, a vanished iface) keep the old exec behavior.
		if del || idx > 0 || gwA.Is4() {
			if err := rs.apply(del, spec.Pfx, spec.Host, gwA, idx); err == nil {
				return
			} else if d.rtsockWarn.CompareAndSwap(false, true) {
				d.log.Warn("routing-socket op failed; falling back to route exec", "err", err)
			}
		}
	}
	_ = cmdRun("route", args...)
}

// routeSock lazily opens the AF_ROUTE writer; nil (permanent exec fallback) if the
// socket can't be created (e.g. an unprivileged test run).
func (d *Daemon) routeSock() *rtSock {
	d.rtsockOnce.Do(func() {
		rs, err := newRTSock()
		if err != nil {
			d.log.Warn("routing socket unavailable; using route exec", "err", err)
			return
		}
		d.rtsockV = rs
	})
	return d.rtsockV
}

// dryCommands returns a snapshot of the captured -dry route commands (thread-safe).
func (d *Daemon) dryCommands() []string {
	d.dlmu.Lock()
	defer d.dlmu.Unlock()
	return append([]string(nil), d.dryLog...)
}

// assertRouting re-establishes the full routing state on every (re)connect: pin the
// MASQUE endpoint direct, point the split-default at the utun, re-apply excludes.
func (d *Daemon) assertRouting(tun string) {
	// resolve gateway + config OUTSIDE the routing lock (scutil/file reads are slow);
	// holding rmu only for the actual route mutations keeps a concurrent stop fast. The
	// epoch snapshot lets the rmu section detect a gateway change that lands while this
	// assert is queued behind the lock.
	d.gwMu.Lock()
	epoch := d.gwEpoch
	d.gwMu.Unlock()
	gw := d.gateway()
	resolvedAt := time.Now() // when OUR gateway observation completed (freshness compare below)
	if tun == "" || gw == "" {
		d.log.Warn("assertRouting skipped", "tun", tun, "gw", gw)
		return
	}
	ex, cfgErr := d.excludesChecked()
	specs := directRouteSpecsFrom(ex)

	d.rmu.Lock()
	// Re-check under the lock: if the tunnel was stopped (or is stopping) don't re-add
	// routes - this is the race a late async OnConnectFunc would otherwise lose against
	// clearRouting, leaving the split-default pointed at a dead utun. The utun name must
	// also still be current: a reconnect swaps the utun while an assert is queued, and
	// asserting the old name would delete the NEW split-default and re-add it on a
	// dead/foreign device.
	on, curTun := d.tunnelState()
	if !on || curTun != tun {
		d.rmu.Unlock()
		if on {
			d.log.Info("assertRouting skipped: utun changed while queued", "was", tun, "now", curTun)
		}
		return
	}
	// The endpoint is read HERE, after the utun check, from the running slot's snapshot:
	// resolving it before the lock could pin the previous slot's endpoint when a reconnect
	// (with macOS reusing the same utunN name) landed while this assert was queued.
	ep := d.tunnelEp()
	// The gateway snapshot can equally go stale while queued - and the LAST assert wins,
	// so one that captured the pre-flip gateway would re-home every route onto a dead
	// router, undetectable by routingIntact when that gateway is still link-resolvable.
	// Adopt the cache only when netwatch detected a change (epoch moved) AND its value was
	// observed after ours (gwAt) - the epoch alone can't order two near-simultaneous
	// observations, and blind adoption would replace a post-flip read with a pre-flip one
	// when flips come back-to-back.
	d.gwMu.Lock()
	if d.gwEpoch != epoch && d.gwVal != "" && d.gwAt.After(resolvedAt) {
		gw = d.gwVal
	}
	d.gwMu.Unlock()
	d.statAsserts.Add(1)
	assertStart := time.Now()
	if epSpec, ok := parseRouteSpec(ep); ok && epSpec.Host {
		d.applyRoute(true, epSpec, "", "")
		d.applyRoute(false, epSpec, gw, "") // endpoint egresses direct, never via itself
	}
	for _, half := range splitDefaultSpecs {
		d.applyRoute(true, half, "", "")
		d.applyRoute(false, half, "", tun)
	}
	d.applyDirectRoutes(gw, specs, cfgErr == nil)
	d.rmu.Unlock()
	d.statLastAssertUS.Store(time.Since(assertStart).Microseconds())
	// domain excludes need no work here: the DNS hook pins their IPs on-demand as they're
	// resolved, and dropDirectPins on a gateway change re-homes them.
	d.log.Info("routing asserted", "tun", tun, "gw", gw)
}

// excludesChecked returns the merged exclude list (inline + exclude-file entries; the
// file holds one entry per line, # comments and blanks ignored - how a large generated
// provider-CIDR list stays out of config.yml) plus the config-health error, from ONE
// read+parse of each file. The netwatch tick, the route layer and the DNS-hook loader all
// consume this snapshot instead of re-reading per consumer.
func (d *Daemon) excludesChecked() ([]string, error) {
	c, err := loadFileConfigE(d.confPath)
	out := append([]string{}, c.Excludes...)
	if err != nil {
		return out, err
	}
	if c.ExcludeFile != "" {
		b, ferr := os.ReadFile(resolveExcludeFile(d.confPath, c.ExcludeFile))
		if ferr != nil {
			return out, fmt.Errorf("exclude-file unreadable (%s): %w", c.ExcludeFile, ferr)
		}
		for _, line := range strings.Split(string(b), "\n") {
			if line = strings.TrimSpace(line); line != "" && !strings.HasPrefix(line, "#") {
				out = append(out, line)
			}
		}
	}
	return out, nil
}

// allExcludes is the best-effort form of excludesChecked (broken parts read as empty).
func (d *Daemon) allExcludes() []string {
	ex, _ := d.excludesChecked()
	return ex
}

// isIPorCIDR reports whether s is a bare IP address or a CIDR block (vs a domain name).
func isIPorCIDR(s string) bool {
	if net.ParseIP(s) != nil {
		return true
	}
	_, _, err := net.ParseCIDR(s)
	return err == nil
}

// localGatewayNets (RFC1918 private) stay OFF the tunnel so LAN devices and the router
// admin page keep working while tunneled. macOS does NOT have routes for these, so
// cfwarpd owns the ones it installs (and deletes exactly those on teardown).
//
// CGNAT space (100.64.0.0/10) is deliberately NOT claimed: on any machine running a
// tailnet, that range belongs to Tailscale - routing it at the physical gateway
// blackholed every tailnet peer (packets never reached the tailscale utun for
// encapsulation; live-debugged 2026-07-14). The niche it served - an ISP that CGNATs
// your WAN - is config territory: add 100.64.0.0/10 to `excludes:` yourself.
//
// Link-scoped ranges (169.254.0.0/16, 224.0.0.0/4, 240.0.0.0/4 - link-local, multicast,
// reserved) are deliberately NOT managed here: macOS installs its own routes for all three,
// each more specific than our split-default, so multicast/mDNS/Bonjour already stay local.
// Adding our own would be redundant, and deleting them on stop would tear down routes the
// OS owns.
var localGatewayNets = []string{"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"}

// mustSpecs parses compile-time-constant route lists (panics only on a programmer typo).
func mustSpecs(entries []string) []routeSpec {
	specs := make([]routeSpec, 0, len(entries))
	for _, e := range entries {
		s, ok := parseRouteSpec(e)
		if !ok {
			panic("bad builtin route spec: " + e)
		}
		specs = append(specs, s)
	}
	return specs
}

var (
	localGatewayNetSpecs = mustSpecs(localGatewayNets)
	splitDefaultSpecs    = mustSpecs([]string{"0.0.0.0/1", "128.0.0.0/1"})
)

// directRouteSpecs is every destination cfwarpd routes direct via the gateway: the local
// private nets plus each configured IP/CIDR exclude, as typed routeSpecs - the same value
// drives add, delete, and both backends, guaranteeing teardown removes exactly what setup
// added. Domain excludes are handled separately (the DNS hook pins their resolved IPs
// on-demand).
func (d *Daemon) directRouteSpecs() []routeSpec { return directRouteSpecsFrom(d.allExcludes()) }

// directRouteSpecsFrom builds the spec list from an already-read exclude list, so callers
// holding a tick/assert snapshot don't re-read the config.
func directRouteSpecsFrom(excludes []string) []routeSpec {
	specs := make([]routeSpec, 0, len(localGatewayNetSpecs)+len(excludes))
	specs = append(specs, localGatewayNetSpecs...)
	for _, e := range excludes {
		if s, ok := parseRouteSpec(e); ok {
			specs = append(specs, s)
		}
	}
	return specs
}

// applyDirectRoutes (re)pins every direct-via-gateway destination and records the set in
// d.exRoutes so clearRoutesLocked can delete precisely those. It re-homes routes onto the
// current gateway after a network change. Caller must hold rmu.
//
// It SKIPS when nothing changed: same gateway AND same spec set means the routes are
// already installed. Even at routing-socket speed (a ~1.1k-route reinstall measures
// ~20ms) there's no reason to churn the kernel table on every reconnect - only a gateway
// change or an edited excludes list actually re-installs.
func (d *Daemon) applyDirectRoutes(gw string, specs []routeSpec, cfgHealthy bool) {
	// A malformed config.yml (or unreadable exclude-file) reads as all/partly-empty, which
	// would silently DELETE installed user excludes below and send that traffic into the
	// tunnel. Freeze on the last-good set instead (still re-homed onto the current
	// gateway); netwatch surfaces the problem and the routes reconcile once it's fixed.
	// specs/cfgHealthy are computed by the caller BEFORE taking rmu - no file I/O here.
	if !cfgHealthy && d.exRoutes != nil {
		specs = d.exRoutes
	}
	same := slices.Equal(d.exRoutes, specs)
	if gw == d.exRoutesGw && same {
		return
	}
	if !same {
		// the previous set may contain specs the new one doesn't - drop it first. Skipped
		// when the sets match: the delete-before-add below already removes each spec, and
		// at exclude-file scale this pass is half the ops of a post-flush reinstall.
		for _, s := range d.exRoutes {
			d.applyRoute(true, s, "", "")
		}
	}
	for _, s := range specs {
		d.applyRoute(true, s, "", "")
		d.applyRoute(false, s, gw, "")
	}
	d.exRoutes, d.exRoutesGw = specs, gw
}

// clearRouting tears down the split-default (failover to physical first) + endpoint
// pin + the on-demand domain pins.
func (d *Daemon) clearRouting() {
	d.rmu.Lock()
	d.clearRoutesLocked()
	d.rmu.Unlock()
	d.dropDirectPins() // outside rmu, under domMu
}

// clearRoutesLocked deletes the split-default + endpoint pin + every direct route cfwarpd
// installed (local nets AND user IP/CIDR excludes, tracked in d.exRoutes). Deleting the
// user excludes matters: left behind, they'd send that traffic direct after the tunnel is
// down - a silent leak past whatever the user switches to next. Caller must hold rmu.
func (d *Daemon) clearRoutesLocked() {
	for _, half := range splitDefaultSpecs {
		d.applyRoute(true, half, "", "")
	}
	if epSpec, ok := parseRouteSpec(d.tunnelEp()); ok && epSpec.Host {
		d.applyRoute(true, epSpec, "", "")
	}
	// delete exactly what applyDirectRoutes added; fall back to the local nets if we never
	// asserted (e.g. clear-before-first-assert) so a stale boot-time route can't linger.
	specs := d.exRoutes
	if specs == nil {
		specs = localGatewayNetSpecs
	}
	for _, s := range specs {
		d.applyRoute(true, s, "", "")
	}
	d.exRoutes, d.exRoutesGw = nil, ""
}

// pinDirect routes each IP direct via the gateway (bypassing the tunnel), skipping IPs
// already pinned. Called from the DNS hook when a query matches a direct-domain, so only
// IPs actually resolved get a route - a handful, not a CDN's whole CIDR space. Cheap on the
// common path (all IPs already pinned = map lookups); a genuinely new IP costs one route add.
func (d *Daemon) pinDirect(ips []string) {
	if len(ips) == 0 || !d.tunnelUp() { // no tunnel = already direct, nothing to pin
		return
	}
	d.domMu.Lock()
	defer d.domMu.Unlock()
	// Re-check under domMu: a stop can run dropDirectPins between the check above and the
	// lock - a pin landing after that would be recorded as pinned yet never re-homed,
	// leaving an orphan host route at whatever gateway happens to be cached (it would even
	// survive daemon exit: dnsproxy's Shutdown doesn't drain in-flight handlers).
	if !d.tunnelUp() {
		return
	}
	var gw string
	for _, ip := range ips {
		if d.directPins[ip] {
			continue
		}
		spec, ok := parseRouteSpec(ip)
		if !ok || !spec.Host {
			continue // non-IPv4 answer - nothing the v4 split-default would capture
		}
		if gw == "" { // resolve the gateway only once we know there's a new IP to add
			if gw = d.gwCached(); gw == "" {
				return
			}
		}
		if d.directPins == nil {
			d.directPins = map[string]bool{}
		}
		d.applyRoute(true, spec, "", "") // idempotent: re-home if a stale route exists
		d.applyRoute(false, spec, gw, "")
		d.directPins[ip] = true
	}
}

// dropDirectPins deletes every on-demand direct pin so they re-pin fresh (via the current
// gateway) on the next matching query. Used on a gateway change: the old pins point at the
// old gateway and must not linger.
func (d *Daemon) dropDirectPins() {
	d.domMu.Lock()
	defer d.domMu.Unlock()
	for ip := range d.directPins {
		if spec, ok := parseRouteSpec(ip); ok {
			d.applyRoute(true, spec, "", "")
		}
	}
	d.directPins = nil
}

// routingIntact reports whether the routing state cfwarpd installed is still in place on
// the given utun. It checks OUR routes specifically - not "does 8.8.8.8 reach the utun",
// which another VPN's more-specific route would spoof - so it's the honest invariant.
// False means it was flushed, or a woken VPN/DHCP client captured it, or the utun was
// replaced. Reads the RIB via sysctl (~73µs) instead of exec'ing netstat (~3.5ms) and
// parsing its abbreviated text (roadmap Phase 2).
func (d *Daemon) routingIntact(tun string) bool {
	if d.dryRun || tun == "" {
		return true // nothing real to check
	}
	ifi, err := net.InterfaceByName(tun)
	if err != nil {
		return false // the utun itself is gone - invariant definitely broken
	}
	b, err := route.FetchRIB(unix.AF_INET, route.RIBTypeRoute, 0)
	if err != nil {
		return true // can't tell - don't thrash on a transient sysctl failure
	}
	msgs, err := route.ParseRIB(route.RIBTypeRoute, b)
	if err != nil {
		return true
	}
	var ep netip.Addr
	if s := d.tunnelEp(); s != "" {
		ep, _ = netip.ParseAddr(s)
	}
	return ribIntact(msgs, ifi.Index, ep)
}

// ribIntact scans a parsed RIB dump for the invariant:
//
//   - both split-default halves (0.0.0.0/1 + 128.0.0.0/1) present on OUR utun (by
//     interface index). A foreign entry for the same destination is tolerated, not a
//     failure: a coexisting duplicate is necessarily IFSCOPE (the kernel EEXISTs an
//     unscoped one), scoped routes don't govern normal lookups, and re-adding ours can't
//     remove it - failing on it would just re-assert fruitlessly every 4s. Our half being
//     MISSING from the utun still fails.
//
//   - the endpoint /32 (when known) pinned OFF the tunnel. If it's culled (a same-gateway
//     iface flap or sleep/wake drops routes whose gateway sat on the physical link, while
//     the utun's split-default survives), the endpoint falls through to the split-default
//     and usque's QUIC recurses into its own tunnel - a permanent wedge, since usque then
//     never reconnects and never fires OnConnectFunc. The pin is a host entry (no netmask,
//     or a /32 one) for the endpoint whose egress index is NOT the tun. Requiring OUR pin
//     - rather than asking where the endpoint would resolve - also catches the pin being
//     culled while another VPN's covering route happens to carry it; endpoint entries ON
//     the tun (cached/scoped clones) are ignored for the same no-false-fight reason as
//     the halves.
func ribIntact(msgs []route.Message, tunIndex int, ep netip.Addr) bool {
	var lo, hi, epDirect bool
	halfMask := [4]byte{128, 0, 0, 0}
	hostMask := [4]byte{255, 255, 255, 255}
	for _, m := range msgs {
		rm, ok := m.(*route.RouteMessage)
		if !ok || len(rm.Addrs) <= unix.RTAX_DST {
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
		if mask != nil && mask.IP == halfMask {
			if rm.Index == tunIndex {
				switch dst.IP {
				case [4]byte{0, 0, 0, 0}:
					lo = true
				case [4]byte{128, 0, 0, 0}:
					hi = true
				}
			}
			continue
		}
		if ep.Is4() && dst.IP == ep.As4() && (mask == nil || mask.IP == hostMask) && rm.Index != tunIndex {
			epDirect = true
		}
	}
	if !(lo && hi) {
		return false // a split-default half is missing from our utun (flushed or captured)
	}
	if ep.Is4() && !epDirect {
		return false // endpoint pin culled - it's falling through to the split-default; re-pin
	}
	return true
}

// netwatch keeps routing correct against network churn. Two independent triggers per tick:
//   - the gateway VALUE changed (Wi-Fi hop, Ethernet plug) - re-pin onto the new gateway;
//   - the routing INVARIANT broke while the value looks unchanged (the sleep/wake wedge:
//     macOS flushes routes or a woken client re-adds a default, gateway string identical).
//
// Both re-assert (idempotent, delete-before-add); usque's keepalive handles the session.
// Each tick also reloads exclude edits and re-hands the socket to the GUI user after login.
func (d *Daemon) netwatch() {
	defer d.recoverLog("netwatch") // a panic here must not silently kill self-healing
	last := d.gateway()
	tick := 0
	intact := true     // edge-trigger the invariant warning so a wedge logs once, not every 4s
	cfgBroken := false // edge-trigger config-health transitions the same way
	noGw := false      // edge-trigger the no-gateway pause note
	for {
		time.Sleep(4 * time.Second)
		tick++
		// ONE config snapshot per tick - health, the domain reload and the spec-diff below
		// all consume it, instead of each re-reading the same two files. Health transitions
		// are edge-logged in BOTH directions: silence while broken would hide that
		// excludes/domains are frozen on their last-good state, and silence on recovery
		// would hide that the frozen state got reconciled.
		ex, cfgErr := d.excludesChecked()
		if (cfgErr != nil) != cfgBroken {
			cfgBroken = cfgErr != nil
			if cfgBroken {
				d.log.Warn("config broken; keeping last-good excludes/domains until it's fixed", "err", cfgErr)
			} else {
				d.log.Info("config healthy again; reconciling excludes")
			}
		}
		d.loadDirectDomsFrom(ex, cfgErr) // exclude edits apply within a tick; freezes itself on a broken config
		d.rechownSocketIfNeeded()        // hand the socket to the GUI user once they log in (boot race)
		on, iface := d.tunnelState()
		if !on {
			last = d.gateway()
			continue
		}

		cur := d.gateway()
		if cur == "" {
			// No gateway (Wi-Fi off, link down): an assert can do nothing but warn-skip, so
			// pause the checks instead of spamming one warn per tick. `last` keeps its value -
			// when the network returns on a different gateway, gwChanged below re-pins; on the
			// same gateway, the invariant check catches whatever the outage culled.
			if !noGw {
				d.log.Warn("no gateway (network down?); pausing routing asserts")
				noGw = true
			}
			continue
		}
		if noGw {
			d.log.Info("gateway back; resuming routing checks", "gw", cur)
			noGw = false
		}
		gwChanged := last != "" && cur != last
		ok := d.routingIntact(iface)
		switch {
		case gwChanged:
			// Re-assert onto the new gateway; usque reconnects the MASQUE session over the
			// new path. Don't stop+start - that needlessly recreates the utun.
			d.log.Info("gateway changed; re-asserting routing", "from", last, "to", cur)
			d.statGwChanges.Add(1)
			d.gwMu.Lock()
			d.gwVal, d.gwAt = cur, time.Now() // refresh the cache NOW, so on-demand pins re-home to the new gw
			d.gwEpoch++                       // …and queued asserts adopt it instead of their pre-flip snapshot
			d.gwMu.Unlock()
			d.goAssertRouting(iface)
			d.dropDirectPins() // on-demand pins point at the old gateway; re-pin fresh on next resolve
			intact = true      // assert will restore it; avoid a redundant invariant log next tick
		case !ok:
			if intact {
				d.log.Warn("routing invariant broken (routes flushed or captured); re-asserting", "iface", iface)
			}
			intact = false
			d.statHeals.Add(1)
			// The invariant broke - routes were flushed/culled, so exRoutes no longer reflects
			// the kernel. Clear exRoutesGw so the coming assert re-installs the direct routes too
			// (applyDirectRoutes' skip trusts exRoutes as kernel state, which a flush invalidates).
			d.rmu.Lock()
			d.exRoutesGw = ""
			d.rmu.Unlock()
			// The on-demand domain pins are the same shape as the endpoint pin (-host via gw),
			// so the same flush culled them while directPins still marks them pinned - and
			// pinDirect would skip re-pinning forever. Drop them; they re-pin on next resolve.
			d.dropDirectPins()
			d.goAssertRoutingCoalesced(iface)
		default:
			intact = true
			// Config edits (or a just-fixed config) change the direct-route set without any
			// gateway/invariant event - reconcile within a tick, like domain edits above.
			if !cfgBroken {
				specs := directRouteSpecsFrom(ex)
				d.rmu.Lock()
				diverged := d.exRoutes != nil && !slices.Equal(d.exRoutes, specs)
				d.rmu.Unlock()
				if diverged {
					d.log.Info("exclude set changed; re-asserting direct routes")
					d.goAssertRouting(iface)
				}
			}
		}
		if cur != "" {
			last = cur
		}
	}
}
