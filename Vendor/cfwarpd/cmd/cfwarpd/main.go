// cfwarpd - the cfwarp root daemon: one process that runs the MASQUE tunnel (usque
// nativetun, embedded as a library), an AdGuard-dnsproxy resolver on 127.0.0.1:53,
// split-default routing + netwatch, and IP/domain split-tunnel excludes. The CLI and
// menubar are thin clients over a small JSON-over-unix-socket protocol.
//
// Modes match the CLI exactly: nextdns / cloudflare / custom / default.
//
//	daemon:  cfwarpd -config ~/.config/cfwarp/config.yml [-listen 127.0.0.1:53] [-sock …]
//	client:  cfwarpd ctl <status|stats|start|stop|restart|dns <mode> [url]|exclude <host>|include <host>|ping>
package main

import (
	"bytes"
	"context"
	"flag"
	"fmt"
	"io"
	"log"
	"log/slog"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"gopkg.in/natefinch/lumberjack.v2"
)

// dropTTLNoise routes usque/connect-ip-go's standard-logger output to the rotating file
// (so it's bounded, not spilling to the unrotated startup log) and drops the benign
// per-packet "TTL too small" flood: link-local/multicast packets the split-default sweeps
// into the tunnel that connect-ip correctly can't proxy (TTL=1 would decrement to 0).
type dropTTLNoise struct{ w io.Writer }

func (d dropTTLNoise) Write(p []byte) (int, error) {
	if bytes.Contains(p, []byte("TTL too small")) {
		return len(p), nil
	}
	return d.w.Write(p)
}

// gracefulShutdown restores the system to a safe state on SIGTERM/SIGINT: tear down the
// tunnel + routing (fail over to the physical link) and free the resolver back to the
// network's DNS - never leave the OS pointed at a dead 127.0.0.1:53.
func (d *Daemon) gracefulShutdown() {
	d.shuttingDown.Store(true) // latch FIRST: tunnel starts and applyDNS refuse from here on
	d.log.Info("shutting down: restoring resolver + routing")
	d.mu.Lock() // barrier: an applyDNS already inside mu finishes; later ones see the latch
	if d.px != nil {
		_ = d.px.Shutdown(context.Background())
		d.px = nil
	}
	d.mu.Unlock()
	if d.manage {
		// After the barrier no claim can land (applyDNS checks the latch under mu), so ONE
		// ownership-checked free suffices. If launchd SIGKILLs before this line, the
		// recorded claim survives on disk and the next boot cleans it up.
		d.freeResolver()
	}
	d.stopTunnel() // cancels the tunnel + clearRouting()
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "ctl" {
		sock := os.Getenv("CFWARP_SOCK")
		if sock == "" {
			sock = "/var/run/cfwarp.sock"
		}
		os.Exit(runClient(sock, os.Args[2:]))
	}
	if len(os.Args) > 1 && os.Args[1] == "config" {
		os.Exit(runConfigCmd(os.Args[2:]))
	}
	if len(os.Args) > 1 && os.Args[1] == "register" {
		os.Exit(runRegister(os.Args[2:]))
	}

	config := flag.String("config", "", "path to config.yml (default: console user's ~/.config/cfwarp/config.yml)")
	logPath := flag.String("log", "", "rotating log file (empty = stderr)")
	listen := flag.String("listen", "127.0.0.1:53", "embedded resolver bind address")
	sock := flag.String("sock", "/var/run/cfwarp.sock", "control socket path")
	manage := flag.Bool("manage", true, "set the system resolver + persist mode (false = test only)")
	tunnel := flag.Bool("tunnel", true, "supervise usque + own routing/netwatch (false = DNS only)")
	dry := flag.Bool("dry", false, "print route commands instead of running them (test)")
	flag.Parse()
	confPath := *config
	if confPath == "" {
		confPath = configPathForUser(consoleUser()) // fallback; the plist passes -config explicitly
	}
	_ = os.MkdirAll(filepath.Dir(confPath), 0o755) // ~/.config/cfwarp holds config + state + identity

	// log to a self-rotating file (owned by the daemon) when -log is set; only ~2 days are
	// kept - rotate daily so old logs are dropped even if the size threshold isn't hit.
	var out io.Writer = os.Stderr
	if *logPath != "" {
		lj := &lumberjack.Logger{Filename: *logPath, MaxSize: 10, MaxAge: 2, MaxBackups: 2, Compress: true}
		out = lj
		go func() {
			for {
				time.Sleep(24 * time.Hour)
				_ = lj.Rotate()
			}
		}()
	}
	log.SetOutput(dropTTLNoise{out}) // capture usque/connect-ip's std-logger into the rotating file
	// default to Info so routing/lifecycle events are visible; CFWARP_LOG (debug|info|warn|
	// error) overrides. dnsproxy is near-silent by default: its per-query upstream failures
	// spike on every tunnel reconnect (transient, not actionable) and would flood the log -
	// CFWARP_LOG=debug surfaces them when actually debugging DNS.
	level := slog.LevelInfo
	if v := os.Getenv("CFWARP_LOG"); v != "" {
		_ = level.UnmarshalText([]byte(v))
	}
	logger := slog.New(slog.NewTextHandler(out, &slog.HandlerOptions{Level: level}))
	dnsLevel := slog.Level(16) // above Error: drop dnsproxy's per-query chatter
	if level <= slog.LevelDebug {
		dnsLevel = slog.LevelDebug
	}
	dnsLog := slog.New(slog.NewTextHandler(out, &slog.HandlerOptions{Level: dnsLevel}))
	d := &Daemon{confPath: confPath, listen: *listen, sock: *sock, manage: *manage, dryRun: *dry, log: logger, dnsLog: dnsLog, startedAt: time.Now()}

	// install the shutdown handler BEFORE bringing anything up, so a signal during boot
	// still restores DNS/routing instead of falling through to Go's default terminate.
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGINT, syscall.SIGTERM)
	go func() { <-sig; d.gracefulShutdown(); os.Exit(0) }()

	if err := configHealth(confPath); err != nil {
		logger.Warn("config problem - affected settings fall back to defaults/empty", "err", err)
	}
	// apply the persisted mode on boot (from config.yml; default to nextdns if unset)
	cfg := loadFileConfig(d.confPath)
	mode, custom := cfg.DNS.Mode, cfg.DNS.Custom
	if mode == "" {
		mode = "nextdns"
	}
	if msg, err := d.applyDNS(mode, custom); err != nil {
		// Fail OPEN: a bad/empty persisted config (no profile, custom without url, typo'd mode)
		// makes applyDNS return before binding :53. A prior run persisted the system resolver at
		// 127.0.0.1, and an ungraceful exit leaves it there - so without this the whole machine
		// loses DNS while the tunnel still captures traffic. Reset to the network's own DNS.
		logger.Warn("initial DNS apply failed; failing open to network DNS", "mode", mode, "err", err)
		d.mu.Lock()
		// applyDNS's own bind-failure path already failed open (freed + recorded why); only
		// the earlier error paths (upstreamFor/newProxy) return before doing so. Reflect
		// reality like that path does - effective mode "default", the reason in dnsErr - or
		// `status` would claim filtering is on.
		alreadyOpen := d.dnsErr != ""
		if !alreadyOpen {
			d.mode = "default"
			d.dnsErr = fmt.Sprintf("boot: %s apply failed (%v); failed open to network DNS", mode, err)
		}
		d.mu.Unlock()
		if *manage && !alreadyOpen {
			d.freeResolver()
		}
	} else {
		logger.Info("cfwarpd", "startup", msg)
	}

	if *tunnel {
		if err := d.startTunnel(); err != nil {
			logger.Warn("startTunnel failed", "err", err)
		}
		go d.netwatch()
	}

	if err := d.serve(*sock); err != nil {
		logger.Error("serve failed", "err", err)
		os.Exit(1)
	}
}
