package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"strings"
	"time"
)

// fmtUptime renders seconds as d/h/m/s, dropping units too small to matter at the
// current scale (seconds at day-scale). The JSON payload keeps raw uptime_sec.
func fmtUptime(sec int64) string {
	d, sec := sec/86400, sec%86400
	h, sec := sec/3600, sec%3600
	m, s := sec/60, sec%60
	switch {
	case d > 0:
		return fmt.Sprintf("%dd %dh %dm", d, h, m)
	case h > 0:
		return fmt.Sprintf("%dh %dm %ds", h, m, s)
	case m > 0:
		return fmt.Sprintf("%dm %ds", m, s)
	}
	return fmt.Sprintf("%ds", s)
}

// ---- client mode: cfwarpd ctl <cmd> [args...] ----

func runClient(sock string, args []string) int {
	if len(args) == 0 {
		fmt.Fprintln(os.Stderr, "usage: cfwarpd ctl <status|stats|start|stop|restart|dns <mode> [url]|exclude <host>|include <host>|ping>")
		return 2
	}
	conn, err := net.DialTimeout("unix", sock, 3*time.Second)
	if err != nil {
		fmt.Fprintln(os.Stderr, "cfwarpd not reachable at", sock, "-", err)
		return 1
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(15 * time.Second)) // a wedged daemon must not hang the CLI
	req := request{Cmd: args[0], Args: args[1:]}
	b, _ := json.Marshal(req)
	conn.Write(append(b, '\n'))
	var r reply
	if err := json.NewDecoder(bufio.NewReader(conn)).Decode(&r); err != nil {
		fmt.Fprintln(os.Stderr, "no reply:", err)
		return 1
	}
	if r.Status != nil {
		fmt.Printf("tunnel: on=%v iface=%s\n", r.Status.TunnelOn, r.Status.TunIface)
		if r.Status.TunErr != "" {
			fmt.Printf("        WARN last error: %s\n", r.Status.TunErr)
		}
		fmt.Printf("dns:    %s", r.Status.DNSMode)
		if r.Status.DNSUpstream != "" {
			fmt.Printf(" -> %s", r.Status.DNSUpstream)
		}
		fmt.Printf("  (running=%v, listen=%s)\n", r.Status.DNSRunning, r.Status.Listen)
		if r.Status.DNSErr != "" {
			fmt.Printf("        WARN %s\n", r.Status.DNSErr)
		}
		if len(r.Status.Excludes) > 0 {
			fmt.Printf("direct: %s\n", strings.Join(r.Status.Excludes, ", "))
		}
		if r.Status.ConfigErr != "" {
			fmt.Printf("        WARN %s\n", r.Status.ConfigErr)
		}
	}
	if r.Stats != nil {
		s := r.Stats
		fmt.Printf("uptime: %s   reconnects: %d   gw-changes: %d   heals: %d\n",
			fmtUptime(s.UptimeSec), s.Reconnects, s.GwChanges, s.Heals)
		fmt.Printf("routes: %d direct + %d pins   asserts: %d (last %dµs)\n",
			s.DirectRoutes, s.DirectPins, s.Asserts, s.LastAssertUS)
		fmt.Printf("dns:    %d queries, %.0f%% cached, %d fallback answers\n",
			s.DNSQueries, s.DNSCacheRate*100, s.DNSFallbacks)
		if !s.ConfigHealthy {
			fmt.Println("        WARN config broken (split-tunnel frozen on last-good)")
		}
	}
	if r.Msg != "" {
		fmt.Println(r.Msg)
	}
	if !r.OK {
		return 1
	}
	return 0
}
