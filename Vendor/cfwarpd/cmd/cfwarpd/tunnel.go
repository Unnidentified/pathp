package main

import (
	"context"
	"fmt"
	"time"

	"github.com/Diniboy1123/usque/config"
	"github.com/Diniboy1123/usque/nativetun"
)

// tunnelMTU is the inner MTU, fixed at 1280. It is NOT a throughput lever, despite the
// intuition that bigger inner packets = fewer packets = less per-packet CPU. The whole
// MASQUE/connect-ip stack is built around 1280:
//   - connect-ip-go hardcodes minMTU=1280 and, for any inner packet too big for the QUIC
//     DATAGRAM, signals ICMP-packet-too-large back down to 1280;
//   - Cloudflare's own WARP client uses 1280.
//
// Measured directly (2026-07): the physical path to the CF endpoint is 1492, but the usable
// inner MTU tops out at ~1320 - the QUIC datagram size (bounded by Cloudflare's advertised
// transport params, not the path) is the real cap. Above ~1320 inner packets exceed the
// datagram and blackhole, because usque's ICMP-too-large feedback is lossy by design. The
// 1280→1320 window is worth <3% and is fragile (breaks if the path MTU ever drops), so there
// is deliberately no config knob for it.
const tunnelMTU = 1280

// startTunnel brings up the MASQUE tunnel by running the fork's real nativetun.Run (the
// same code path the usque CLI runs) in a supervised goroutine, wiring routing to its
// callbacks. opMu serializes the whole operation against stop/reconnect.
func (d *Daemon) startTunnel() error {
	d.opMu.Lock()
	defer d.opMu.Unlock()
	return d.startTunnelLocked()
}

func (d *Daemon) startTunnelLocked() error {
	if d.shuttingDown.Load() {
		// a queued start/restart racing gracefulShutdown would re-install gateway routes
		// (endpoint pin + excludes) that survive process death - the lingering-direct leak
		return fmt.Errorf("daemon shutting down")
	}
	// Never overlap two nativetun.Run instances: stop bounds its wait at 3s, so a hung
	// teardown can leave the old Run alive - its late OnDeviceUp would poison tunIface
	// with a dead utun, and config.LoadConfig below would race its reads of usque's
	// global AppConfig. Wait a further bounded stretch here (nothing retries a refused
	// start automatically - an instant refusal would turn a slow teardown into "restart
	// reported success but the tunnel stayed down"); refuse only when it's truly wedged.
	// Safe to wait outside tmu: prevDone/tunnelOn only mutate under opMu, which we hold.
	d.tmu.Lock()
	prev := d.prevDone
	d.tmu.Unlock()
	if prev != nil {
		select {
		case <-prev:
		case <-time.After(5 * time.Second):
			return fmt.Errorf("previous tunnel still shutting down; retry, or kickstart the daemon if this persists")
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	ep := d.endpoint() // snapshot: this slot's tunnel dials THIS identity until it stops

	d.tmu.Lock()
	if d.tunnelOn {
		d.tmu.Unlock()
		cancel()
		return nil
	}
	// Claim the slot AND publish cancel/done together so a concurrent stop always sees a
	// valid cancel - never orphans the goroutine we're about to launch.
	d.tunnelOn = true
	d.tunCancel = cancel
	d.tunDone = done
	d.tunErr = ""
	d.tunEp = ep
	d.tmu.Unlock()

	if err := config.LoadConfig(d.cfg("config-native.json")); err != nil {
		d.tmu.Lock()
		if d.tunDone == done {
			d.tunnelOn, d.tunCancel, d.tunDone = false, nil, nil
		}
		d.tmu.Unlock()
		cancel()    // release the context (lostcancel)
		close(done) // unblock a stop that may already be waiting on us
		return fmt.Errorf("load config: %w", err)
	}

	go d.superviseTunnel(ctx, done)
	d.log.Info("tunnel starting (embedded usque)")
	return nil
}

// superviseTunnel keeps nativetun.Run up: it only returns cleanly on context-cancel, so
// any other return is an early failure (bad identity, utun EBUSY at boot) - surface it
// in status and retry with backoff. (A log.Fatalf inside usque would bypass this;
// unreachable for our fixed UDP config, and launchd restarts us if it ever fires.)
func (d *Daemon) superviseTunnel(ctx context.Context, done chan struct{}) {
	defer close(done)
	defer func() {
		if r := recover(); r != nil {
			d.log.Error("tunnel goroutine panicked", "panic", r)
		}
	}()

	backoff := time.Second
	for {
		err := nativetun.Run(ctx, nativetun.Options{
			Name:            "utun",
			MTU:             tunnelMTU,
			KeepalivePeriod: 10 * time.Second,
			ReconnectDelay:  1 * time.Second,
			AlwaysReconnect: true,
			ConnectPort:     443,
			TunnelIPv4:      true, // IPv6 disabled inside the tunnel (matches usque -S)
			// device ready, before first connect: record the utun + assert routing so we
			// fail closed (traffic drops until connected, never leaks direct).
			OnDeviceUp: func(iface string) {
				d.tmu.Lock()
				if !d.tunnelOn {
					// a stop already abandoned this slot (e.g. it timed out while device
					// creation hung) - recording the iface now would poison netwatch with
					// a utun that's about to be destroyed
					d.tmu.Unlock()
					return
				}
				d.tunIface = iface
				d.tmu.Unlock()
				d.assertRouting(iface)
			},
			// every (re)connect: clear the last error and re-pin the endpoint to the current
			// gateway. Async so it never blocks the tunnel loop.
			OnConnectFunc: func() {
				d.statReconnects.Add(1)
				d.tmu.Lock()
				d.tunErr = ""
				iface := d.tunIface
				d.tmu.Unlock()
				d.goAssertRouting(iface)
			},
		})
		if ctx.Err() != nil {
			return // intended stop - stopTunnel owns the routing teardown
		}
		// unexpected early return: Run's deferred close destroyed the utun and the kernel
		// culled its interface routes with it, so traffic falls back to the physical
		// default - fail OPEN (direct, untunneled) - until a retry brings the tunnel back
		// and OnDeviceUp re-asserts. The direct/exclude routes survive; they point at the
		// gateway either way.
		msg := "exited before connect"
		if err != nil {
			msg = err.Error()
		}
		d.tmu.Lock()
		d.tunErr = msg
		d.tmu.Unlock()
		d.log.Warn("tunnel exited unexpectedly; retrying", "err", err, "in", backoff)
		select {
		case <-ctx.Done():
			return
		case <-time.After(backoff):
		}
		if backoff < 30*time.Second {
			backoff *= 2
		}
	}
}

// stopTunnel cancels nativetun.Run (which closes the utun) and tears down routing.
func (d *Daemon) stopTunnel() {
	d.opMu.Lock()
	defer d.opMu.Unlock()
	d.stopTunnelLocked()
}

func (d *Daemon) stopTunnelLocked() {
	d.tmu.Lock()
	cancel := d.tunCancel
	done := d.tunDone
	if done != nil {
		// remember the slot we're abandoning so start can refuse until its Run has really
		// exited. Only overwrite when this stop owned a slot - a second stop must not wipe
		// the record of an earlier one whose Run may still be hanging.
		d.prevDone = done
	}
	// clear tunIface too: netwatch snapshots it and asserts on it - a stale name during a
	// restart would re-pin the split-default on the dead old utun (routingIntact("")=true skips).
	// tunEp is deliberately NOT cleared: clearRouting below still needs it to delete the
	// endpoint pin, and the next start overwrites it.
	d.tunCancel, d.tunDone, d.tunnelOn, d.tunErr, d.tunIface = nil, nil, false, "", ""
	d.tmu.Unlock()

	d.clearRouting() // failover to physical default first
	if cancel != nil {
		cancel()
	}
	// wait for nativetun.Run to return (utun closed) before a restart creates a new one -
	// otherwise the old utun leaks. Bounded so a hung tunnel can't wedge stop.
	if done != nil {
		select {
		case <-done:
		case <-time.After(3 * time.Second):
			d.log.Warn("tunnel did not stop within 3s; utun may linger")
		}
	}
	d.log.Info("tunnel stopped")
}

// reconnectTunnel restarts the tunnel (fresh utun + re-assert). Used only for an explicit
// `restart`; netwatch re-asserts routing instead (usque reconnects internally). The error
// must reach the client: nothing in the daemon retries a failed start, so a swallowed
// error here means "restart reported success while the tunnel silently stayed down".
func (d *Daemon) reconnectTunnel() error {
	d.opMu.Lock()
	defer d.opMu.Unlock()
	d.stopTunnelLocked()
	if err := d.startTunnelLocked(); err != nil {
		d.log.Warn("reconnect: startTunnel failed", "err", err)
		return err
	}
	return nil
}

func (d *Daemon) tunnelUp() bool {
	d.tmu.Lock()
	defer d.tmu.Unlock()
	return d.tunnelOn
}

// tunnelState atomically snapshots (on, iface): the pair is consumed together in several
// places, and two separate tmu acquisitions could straddle a stop or reconnect.
func (d *Daemon) tunnelState() (bool, string) {
	d.tmu.Lock()
	defer d.tmu.Unlock()
	return d.tunnelOn, d.tunIface
}
