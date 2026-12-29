package main

// rtsock.go - route programming via the AF_ROUTE socket (docs/perf-roadmap.md ADR-001).
// A route(8) exec costs 1.8-3.5ms; a routing-socket write costs ~5.7µs (measured) - the
// ~70-350× difference is what makes a 10k-entry exclude list installable in well under a
// second, and what removed the only reason Akamai/Microsoft stayed tunneled. The exec
// path remains as the -dry test seam and the per-operation fallback (see applyRoute).

import (
	"fmt"
	"net"
	"net/netip"
	"os"
	"sync"
	"syscall"

	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
)

// rtSock is a write-side AF_ROUTE socket; methods are safe for concurrent use.
type rtSock struct {
	mu  sync.Mutex
	fd  int
	seq int
}

func newRTSock() (*rtSock, error) {
	fd, err := unix.Socket(unix.AF_ROUTE, unix.SOCK_RAW, unix.AF_UNSPEC)
	if err != nil {
		return nil, err
	}
	// Don't echo our own messages back to us: the write() errno already carries each
	// operation's result, and the future event listener (roadmap Phase 3) filters by pid.
	_ = unix.SetsockoptInt(fd, unix.SOL_SOCKET, unix.SO_USELOOPBACK, 0)
	return &rtSock{fd: fd}, nil
}

// apply installs or removes one route with route(8)-equivalent semantics for the three
// shapes cfwarpd uses: host-via-gateway, net-via-gateway, net-via-interface.
// ESRCH on delete = already gone = success. EEXIST on add = a (possibly stale-gateway)
// route holds the slot → delete+add. Deletes match on destination+mask, so no gateway is
// sent for them (mirroring `route -n delete`).
func (r *rtSock) apply(del bool, dst netip.Prefix, host bool, gw netip.Addr, ifIndex int) error {
	err := r.write(del, dst, host, gw, ifIndex)
	switch {
	case err == nil:
		return nil
	case del && err == unix.ESRCH:
		return nil
	case !del && err == unix.EEXIST:
		if derr := r.write(true, dst, host, gw, ifIndex); derr != nil && derr != unix.ESRCH {
			return derr
		}
		return r.write(false, dst, host, gw, ifIndex)
	}
	return err
}

func (r *rtSock) write(del bool, dst netip.Prefix, host bool, gw netip.Addr, ifIndex int) error {
	if !dst.Addr().Is4() {
		return fmt.Errorf("rtsock: IPv4 destinations only, got %s", dst)
	}
	typ := unix.RTM_ADD
	if del {
		typ = unix.RTM_DELETE
	}
	flags := unix.RTF_UP | unix.RTF_STATIC
	addrs := make([]route.Addr, unix.RTAX_NETMASK+1)
	addrs[unix.RTAX_DST] = &route.Inet4Addr{IP: dst.Addr().As4()}
	if !del { // deletes match dst+mask; sending a gateway is unnecessary (route(8) doesn't)
		switch {
		case ifIndex > 0:
			addrs[unix.RTAX_GATEWAY] = &route.LinkAddr{Index: ifIndex}
		case gw.Is4():
			flags |= unix.RTF_GATEWAY
			addrs[unix.RTAX_GATEWAY] = &route.Inet4Addr{IP: gw.As4()}
		default:
			return fmt.Errorf("rtsock: add %s needs a gateway or interface", dst)
		}
	}
	if host {
		flags |= unix.RTF_HOST // exact-host route: no netmask, like `route -host`
	} else {
		var m [4]byte
		copy(m[:], net.CIDRMask(dst.Bits(), 32))
		addrs[unix.RTAX_NETMASK] = &route.Inet4Addr{IP: m}
	}

	r.mu.Lock()
	defer r.mu.Unlock()
	r.seq++
	msg := &route.RouteMessage{
		Version: syscall.RTM_VERSION,
		Type:    typ,
		Flags:   flags,
		ID:      uintptr(os.Getpid()),
		Seq:     r.seq,
		Addrs:   addrs,
	}
	b, err := msg.Marshal()
	if err != nil {
		return err
	}
	// The write errno IS the operation's result (EEXIST/ESRCH/EPERM/ENETUNREACH). Never
	// consult RouteMessage.Err from a read-back: x/net v0.56.0 parses it from bytes 28:32
	// while darwin's rt_msghdr keeps rtm_errno at offset 24 - empirically confirmed to
	// report nil on a real EPERM (ADR-001; worth an upstream report).
	if _, err := unix.Write(r.fd, b); err != nil {
		return err
	}
	return nil
}

// close releases the socket (tests; the daemon keeps it for life).
func (r *rtSock) close() {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.fd > 0 {
		_ = unix.Close(r.fd)
		r.fd = -1
	}
}
