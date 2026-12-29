package main

import (
	"bufio"
	"encoding/json"
	"net"
	"os"
	"os/user"
	"strconv"
	"syscall"
	"time"
)

type request struct {
	Cmd  string   `json:"cmd"`
	Args []string `json:"args,omitempty"`
}
type reply struct {
	OK     bool           `json:"ok"`
	Msg    string         `json:"msg,omitempty"`
	Status *statusPayload `json:"status,omitempty"`
	Stats  *statsPayload  `json:"stats,omitempty"`
}

// statsPayload is the perf/ops counter surface (roadmap Phase 4): cheap atomics
// incremented at already-existing sites, for `cfwarp stats` and future monitoring.
type statsPayload struct {
	UptimeSec     int64   `json:"uptime_sec"`
	Reconnects    int64   `json:"reconnects"`
	Asserts       int64   `json:"asserts"`
	Heals         int64   `json:"heals"`
	GwChanges     int64   `json:"gw_changes"`
	LastAssertUS  int64   `json:"last_assert_us"`
	DNSQueries    int64   `json:"dns_queries"`
	DNSCacheHits  int64   `json:"dns_cache_hits"`
	DNSCacheRate  float64 `json:"dns_cache_rate"` // hits/queries, 0 when no queries yet
	DNSFallbacks  int64   `json:"dns_fallbacks"`
	DirectPins    int     `json:"direct_pins"`
	DirectRoutes  int     `json:"direct_routes"`
	ConfigHealthy bool    `json:"config_healthy"`
}

func (d *Daemon) stats() *statsPayload {
	s := &statsPayload{
		UptimeSec:    int64(time.Since(d.startedAt).Seconds()),
		Reconnects:   d.statReconnects.Load(),
		Asserts:      d.statAsserts.Load(),
		Heals:        d.statHeals.Load(),
		GwChanges:    d.statGwChanges.Load(),
		LastAssertUS: d.statLastAssertUS.Load(),
		DNSQueries:   d.statDNSQueries.Load(),
		DNSCacheHits: d.statDNSCacheHits.Load(),
		DNSFallbacks: d.statDNSFallbacks.Load(),
	}
	if s.DNSQueries > 0 {
		s.DNSCacheRate = float64(s.DNSCacheHits) / float64(s.DNSQueries)
	}
	d.domMu.Lock()
	s.DirectPins = len(d.directPins)
	d.domMu.Unlock()
	d.rmu.Lock()
	s.DirectRoutes = len(d.exRoutes)
	d.rmu.Unlock()
	s.ConfigHealthy = configHealth(d.confPath) == nil
	return s
}

type statusPayload struct {
	DNSMode     string   `json:"dns_mode"`
	DNSUpstream string   `json:"dns_upstream"`
	DNSRunning  bool     `json:"dns_running"`
	DNSErr      string   `json:"dns_err,omitempty"` // set while DNS is failed open (bad config at boot, bind failure)
	Listen      string   `json:"listen"`
	TunnelOn    bool     `json:"tunnel_on"`
	TunIface    string   `json:"tun_iface"`
	TunErr      string   `json:"tun_err,omitempty"`
	Excludes    []string `json:"excludes,omitempty"`   // from the daemon's config, not the caller's
	ConfigErr   string   `json:"config_err,omitempty"` // set while config.yml/exclude-file is broken (state frozen on last-good)
}

// ---- unix-socket control server ----

func (d *Daemon) serve(sock string) error {
	_ = os.Remove(sock)
	// umask so the socket is born owner-only - it grants root-level control, and
	// net.Listen would otherwise leave it world-accessible until the chmod below
	old := syscall.Umask(0o177)
	ln, err := net.Listen("unix", sock)
	syscall.Umask(old)
	if err != nil {
		return err
	}
	defer ln.Close()
	d.chownSocket(sock)
	d.log.Info("cfwarpd listening", "sock", sock, "dns", d.listen, "manage", d.manage)

	for {
		conn, err := ln.Accept()
		if err != nil {
			return err
		}
		go d.handle(conn)
	}
}

func (d *Daemon) handle(conn net.Conn) {
	defer d.recoverLog("handle") // one bad request must not crash the daemon
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(30 * time.Second))
	var req request
	if err := json.NewDecoder(bufio.NewReader(conn)).Decode(&req); err != nil {
		writeReply(conn, reply{OK: false, Msg: "bad request: " + err.Error()})
		return
	}
	switch req.Cmd {
	case "ping":
		writeReply(conn, reply{OK: true, Msg: "pong"})
	case "status":
		writeReply(conn, reply{OK: true, Status: d.status()})
	case "stats":
		writeReply(conn, reply{OK: true, Stats: d.stats()})
	case "dns":
		if len(req.Args) == 0 {
			writeReply(conn, reply{OK: false, Msg: "usage: dns <nextdns|cloudflare|custom <url>|default>"})
			return
		}
		custom := ""
		if len(req.Args) > 1 {
			custom = req.Args[1]
		}
		msg, err := d.applyDNS(req.Args[0], custom)
		if err != nil {
			writeReply(conn, reply{OK: false, Msg: err.Error()})
			return
		}
		writeReply(conn, reply{OK: true, Msg: msg, Status: d.status()})
	case "start":
		if err := d.startTunnel(); err != nil {
			writeReply(conn, reply{OK: false, Msg: "start: " + err.Error()})
			return
		}
		writeReply(conn, reply{OK: true, Msg: "tunnel starting", Status: d.status()})
	case "stop":
		d.stopTunnel()
		writeReply(conn, reply{OK: true, Msg: "tunnel stopped -> direct", Status: d.status()})
	case "restart":
		if err := d.reconnectTunnel(); err != nil {
			writeReply(conn, reply{OK: false, Msg: "restart: " + err.Error(), Status: d.status()})
			return
		}
		writeReply(conn, reply{OK: true, Msg: "tunnel reconnecting", Status: d.status()})
	case "exclude", "include":
		if len(req.Args) == 0 {
			writeReply(conn, reply{OK: false, Msg: "usage: " + req.Cmd + " <ip|cidr|domain>"})
			return
		}
		msg, err := d.applyExcludeCmd(req.Cmd == "exclude", req.Args[0])
		if err != nil {
			writeReply(conn, reply{OK: false, Msg: err.Error()})
			return
		}
		writeReply(conn, reply{OK: true, Msg: msg})
	default:
		writeReply(conn, reply{OK: false, Msg: "unknown cmd: " + req.Cmd})
	}
}

// applyExcludeCmd adds/removes a split-tunnel exclude and applies it live. Config keeps
// one flat excludes list; the kind (IP/CIDR vs domain) is classified from the value, so
// the user never says which - like adding a host in the official client.
func (d *Daemon) applyExcludeCmd(add bool, val string) (string, error) {
	verb := map[bool]string{true: "excluded (direct)", false: "back in tunnel"}[add]
	if add {
		if err := addExclude(d.confPath, val); err != nil {
			return "", err
		}
	} else if err := removeExclude(d.confPath, val); err != nil {
		return "", err
	}
	// an address takes effect before we reply; a domain is pinned on-demand by the DNS
	// hook as it's resolved - refresh the hook's snapshot so it matches immediately.
	if isIPorCIDR(val) {
		spec, routable := parseRouteSpec(val) // IPv6 entries classify as addresses but get no v4 route
		if routable && d.tunnelUp() {
			// Synchronous AND tracked: scripts rely on `cfwarp exclude X && connect X`, so
			// the route must be in effect when the reply lands - but a raw untracked add
			// would survive teardown (the silent leak clearRoutesLocked exists to prevent).
			// The config edit is already saved, so the post-edit spec set IS the installed
			// truth once this one route is applied (all other specs were installed before);
			// record it as exRoutes. Delete-before-add so a stray same-destination route
			// can't mask the install.
			specs := d.directRouteSpecs()
			d.rmu.Lock()
			gw := d.exRoutesGw
			if gw == "" {
				gw = d.gwCached()
			}
			if gw != "" {
				d.applyRoute(true, spec, "", "")
				if add {
					d.applyRoute(false, spec, gw, "")
				}
				if d.exRoutes != nil {
					// amend the installed record; never CREATE one here - claiming the whole
					// set installed before the first full assert would make it skip installing
					d.exRoutes = specs
				}
			}
			d.rmu.Unlock()
		} else if routable && !add {
			// tunnel down: excludes install nothing, but delete a possible stray from an
			// unclean exit (an add while down would just plant a route that goes stale on
			// the next network).
			d.applyRoute(true, spec, "", "")
		}
		return verb + ": " + val + " (ip)", nil
	}
	d.loadDirectDoms()
	if !add { // on remove, drop any pins so the domain's IPs stop going direct
		d.dropDirectPins()
	}
	return verb + ": " + val + " (domain, pinned direct on-demand)", nil
}

func writeReply(conn net.Conn, r reply) {
	b, _ := json.Marshal(r)
	conn.Write(append(b, '\n'))
}

// chownSocket hands the control socket to the logged-in GUI user - the CLI + menubar run
// as that user (root still connects fine, being owner-or-superuser). Owner-only perms.
func (d *Daemon) chownSocket(sock string) {
	if u := consoleUser(); u != "" && u != "root" {
		if usr, err := user.Lookup(u); err == nil {
			if uid, err := strconv.Atoi(usr.Uid); err == nil {
				_ = os.Chown(sock, uid, -1)
			}
		}
	}
	_ = os.Chmod(sock, 0o600)
}

// rechownSocketIfNeeded fixes the boot race: a daemon started before anyone logs in chowns
// the socket while /dev/console is still root, so it stays root-owned and the user's CLI +
// menubar can't reach it. netwatch calls this each tick, but it only does work (and only
// execs consoleUser) while the socket is still root-owned - a no-op once a login has claimed it.
func (d *Daemon) rechownSocketIfNeeded() {
	if d.sock == "" {
		return
	}
	fi, err := os.Stat(d.sock)
	if err != nil {
		return
	}
	if st, ok := fi.Sys().(*syscall.Stat_t); ok && st.Uid == 0 {
		d.chownSocket(d.sock)
	}
}
