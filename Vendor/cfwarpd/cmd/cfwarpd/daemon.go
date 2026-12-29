package main

import (
	"context"
	"log/slog"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/AdguardTeam/dnsproxy/proxy"
)

type Daemon struct {
	confPath string // ~/.config/cfwarp/config.yml
	listen   string // host:port the embedded resolver binds
	sock     string // control socket path - netwatch re-hands it to the GUI user after login
	manage   bool   // when false: never touch the system resolver or persist (test mode)
	dryRun   bool   // print route commands instead of running them
	log      *slog.Logger
	dnsLog   *slog.Logger // quieter logger for the embedded dnsproxy (per-query noise)

	mu     sync.Mutex // guards DNS state
	px     *proxy.Proxy
	mode   string
	up     string
	dnsErr string // why DNS failed open ("" when healthy) - status would otherwise under/over-report

	opMu      sync.Mutex // serializes whole start/stop/reconnect operations (outermost)
	tmu       sync.Mutex // guards tunnel state
	tunCancel context.CancelFunc
	tunDone   chan struct{} // closed when the tunnel goroutine (nativetun.Run) exits
	prevDone  chan struct{} // previous slot's tunDone - start refuses until it's closed (no two Runs may overlap)
	tunIface  string
	tunEp     string // endpoint the running tunnel dials, snapshotted at start (see tunnelEp)
	tunnelOn  bool
	tunErr    string // last unexpected tunnel-exit error, "" once connected (surfaced in status)

	shuttingDown atomic.Bool // set by gracefulShutdown; blocks new tunnel starts racing os.Exit

	rmu        sync.Mutex      // serializes assertRouting vs clearRouting (stop must win)
	exRoutes   []routeSpec     // direct routes cfwarpd installed (local nets + user excludes), for symmetric teardown (rmu)
	exRoutesGw string          // gateway exRoutes were installed for; lets assert skip re-install when unchanged (rmu)
	domMu      sync.Mutex      // serializes the on-demand direct pins
	directPins map[string]bool // IPs pinned on-demand for domain excludes via the DNS hook (domMu)

	rtsockOnce sync.Once   // lazily opens the AF_ROUTE writer (nil => exec fallback)
	rtsockV    *rtSock     //
	rtsockWarn atomic.Bool // log the first socket->exec fallback only

	directDoms atomic.Pointer[[]string] // cached domain-exclude suffixes, lock-free read on the DNS hot path
	gwMu       sync.Mutex               // guards the gateway cache below
	gwVal      string
	gwAt       time.Time
	gwEpoch    int // bumped by netwatch on a detected gateway change; queued asserts re-adopt the cache when it moved

	assertBusy atomic.Bool // one invariant-break assert in flight at a time (see goAssertRoutingCoalesced)

	// perf/ops counters (roadmap Phase 4) - one-line increments at existing sites,
	// surfaced by `ctl stats`. startedAt is set once in main before anything runs.
	startedAt        time.Time
	statReconnects   atomic.Int64 // tunnel (re)connects (OnConnectFunc)
	statAsserts      atomic.Int64 // assertRouting runs that reached the mutation section
	statHeals        atomic.Int64 // invariant-break re-asserts (netwatch !ok)
	statGwChanges    atomic.Int64 // gateway changes netwatch acted on
	statLastAssertUS atomic.Int64 // duration of the last completed assert, µs
	statDNSQueries   atomic.Int64 // queries served by the embedded resolver
	statDNSCacheHits atomic.Int64 // …answered from cache (incl. optimistic stale)
	statDNSFallbacks atomic.Int64 // …answered by the fallback upstream (primary erred)

	dlmu       sync.Mutex
	dryLog     []string // captures route commands under -dry (tests/preview)
	gwOverride string   // forces gateway() (tests)
}

// ---- config helpers (~/.config/cfwarp: config.yml + state + identity) ----

// confDir is the per-machine dir (~/.config/cfwarp): config.yml + state + identity, so the
// repo stays code-only. cfg resolves a file within it.
func (d *Daemon) confDir() string       { return filepath.Dir(d.confPath) }
func (d *Daemon) cfg(rel string) string { return filepath.Join(d.confDir(), rel) }

// fileCfg loads the YAML config (~/.config/cfwarp/config.yml) for typed field access.
func (d *Daemon) fileCfg() *fileConfig { return loadFileConfig(d.confPath) }

func (d *Daemon) status() *statusPayload {
	d.mu.Lock()
	s := &statusPayload{DNSMode: d.mode, DNSUpstream: d.up, DNSRunning: d.px != nil, DNSErr: d.dnsErr, Listen: d.listen}
	d.mu.Unlock()
	d.tmu.Lock()
	s.TunnelOn = d.tunnelOn
	s.TunIface = d.tunIface
	s.TunErr = d.tunErr
	d.tmu.Unlock()
	s.Excludes = d.fileCfg().Excludes
	// While the config is broken the route/domain layers are FROZEN on last-good state -
	// but the Excludes list above reads the (broken, shrunken) file. Say so, or the
	// operator's primary diagnostic contradicts both the routing table and the logs.
	if err := configHealth(d.confPath); err != nil {
		s.ConfigErr = "config broken (split-tunnel frozen on last-good): " + err.Error()
	}
	return s
}

// recoverLog turns a goroutine panic into a logged event instead of a whole-daemon crash
// (launchd would restart us, but a stuck resolver/route mid-panic is worse than a log line).
func (d *Daemon) recoverLog(where string) {
	if r := recover(); r != nil {
		d.log.Error("recovered from panic", "where", where, "panic", r)
	}
}

// goAssertRouting runs the slow routing work off the caller's goroutine, guarded so a
// panic in it can't take down the daemon.
func (d *Daemon) goAssertRouting(iface string) {
	go func() { defer d.recoverLog("assertRouting"); d.assertRouting(iface) }()
}

// goAssertRoutingCoalesced spawns an assert unless one is already in flight. Used by the
// invariant-break path ONLY: while broken, every 4s tick fires, and at exclude-file scale
// one assert takes seconds - uncoalesced ticks would stack redundant multi-second
// reinstalls behind rmu (blocking stop the whole time). Skipping is safe here because the
// trigger re-fires: the invariant stays broken until an assert actually heals it.
// Gateway-change and connect asserts are never coalesced - each carries new state that a
// skipped run would leave unapplied.
func (d *Daemon) goAssertRoutingCoalesced(iface string) {
	if !d.assertBusy.CompareAndSwap(false, true) {
		return
	}
	go func() {
		defer d.assertBusy.Store(false)
		defer d.recoverLog("assertRouting")
		d.assertRouting(iface)
	}()
}

func consoleUser() string {
	out, err := cmdOut("stat", "-f%Su", "/dev/console")
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}
