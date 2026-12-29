package main

import (
	"bytes"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/user"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"

	"gopkg.in/yaml.v3"
)

// configMu serializes the daemon's config read-modify-writes so concurrent socket
// requests can't lose an update (temp+rename below prevents torn reads, not lost writes).
var configMu sync.Mutex

// fileConfig mirrors ~/.config/cfwarp/config.yml, used for typed READS. Writes go through
// editConfig (a yaml.Node round-trip) so comments, key order and unknown keys survive.
type fileConfig struct {
	NextDNS struct {
		Profile string `yaml:"profile"`
		Device  string `yaml:"device"`
	} `yaml:"nextdns"`
	DNS struct {
		Mode   string `yaml:"mode"`   // nextdns | cloudflare | custom | default
		Custom string `yaml:"custom"` // upstream URL, only when mode=custom
		// Fallback answers only when the primary upstream ERRORS (never raced - ADR-002).
		// Unset => Cloudflare DoH (direct-path, survives tunnel death); "none" => fail
		// closed (no DNS during a primary outage); any upstream URL => use that.
		Fallback string `yaml:"fallback"`
		// Tailscale, when true, forwards *.ts.net to the local MagicDNS resolver
		// (100.100.100.100) so tailnet peer names resolve while NextDNS stays the default.
		Tailscale bool `yaml:"tailscale"`
	} `yaml:"dns"`
	Interface string `yaml:"interface"`
	// Excludes is the split-tunnel list: mix IPs, CIDRs and domains. Addresses get a direct
	// route immediately; domains are matched (suffix) by the DNS hook and their resolved IPs
	// pinned direct on-demand - "netflix.com" also covers "cdn.netflix.com".
	Excludes []string `yaml:"excludes"`
	// ExcludeFile points at a data file (one entry per line, # comments ok) whose entries
	// are merged into Excludes - how a large generated list (provider CIDR ranges) stays
	// out of config.yml. A bare name resolves inside ~/.config/cfwarp/; absolute paths are
	// used as-is (see resolveExcludeFile).
	ExcludeFile string `yaml:"exclude-file"`
}

func contains(s []string, v string) bool {
	for _, x := range s {
		if x == v {
			return true
		}
	}
	return false
}

// loadFileConfigE is the ONE read+parse of config.yml everything else builds on. Absent
// or empty file => defaults, nil error. An unreadable file (EACCES/TCC - NOT the same as
// absent) or a parse/type error returns the error alongside whatever partially decoded;
// callers that only want best-effort content use loadFileConfig, callers that care about
// health check the error. Single-parse matters twice: the netwatch tick runs this every
// 4s, and separate check-then-load reads could straddle a rewrite and disagree.
func loadFileConfigE(path string) (*fileConfig, error) {
	c := &fileConfig{}
	b, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, fs.ErrNotExist) {
			return c, nil // absent => defaults; not an error
		}
		return c, fmt.Errorf("unreadable %s: %w", path, err)
	}
	if len(bytes.TrimSpace(b)) == 0 {
		return c, nil
	}
	if err := yaml.Unmarshal(b, c); err != nil {
		return c, fmt.Errorf("malformed %s: %w", path, err)
	}
	return c, nil
}

// loadFileConfig is the best-effort read: a broken file reads as (partially) empty. Stay
// silent here - this is hot-path adjacent; health is surfaced by configHealth (netwatch
// edge-log, boot warning, `config check` / doctor).
func loadFileConfig(path string) *fileConfig {
	c, _ := loadFileConfigE(path)
	return c
}

// configOK reports whether the config file is absent (fine - all defaults) or parses.
func configOK(path string) error {
	_, err := loadFileConfigE(path)
	return err
}

// resolveExcludeFile resolves the exclude-file setting against the config's directory -
// a bare name lives in ~/.config/cfwarp; absolute paths are kept as-is. One resolver for
// the daemon (allExcludes), the health check, and `config check`, so they can't diverge.
func resolveExcludeFile(confPath, p string) string {
	if filepath.IsAbs(p) {
		return p
	}
	return filepath.Join(filepath.Dir(confPath), p)
}

// configHealth is the single-error health check behind the boot warning, netwatch's
// edge-triggered log, and `status`: the config parses AND the exclude-file, if
// configured, is readable. Either failure silently empties split-tunnel state, so both
// count as "config broken".
func configHealth(path string) error {
	c, err := loadFileConfigE(path)
	if err != nil {
		return err
	}
	if c.ExcludeFile != "" {
		if _, err := os.ReadFile(resolveExcludeFile(path, c.ExcludeFile)); err != nil {
			return fmt.Errorf("exclude-file unreadable (%s): %w", c.ExcludeFile, err)
		}
	}
	return nil
}

// addExclude/removeExclude add or remove one entry in the excludes list and save. Both
// refuse on an unhealthy config: a type-broken `excludes:` key reads as EMPTY, so writing
// back would replace the user's whole list with just this change - and while the config
// is broken the route layer is FROZEN on last-good state, so an "edit" would report
// success without taking effect. These are user-facing one-shots; an error beats both.
func addExclude(path, val string) error {
	configMu.Lock()
	defer configMu.Unlock()
	if err := configHealth(path); err != nil {
		return fmt.Errorf("refusing to edit excludes: %w", err)
	}
	cur := loadFileConfig(path).Excludes
	if contains(cur, val) {
		return nil
	}
	return editConfig(path, func(root *yaml.Node) { setSeq(root, "excludes", append(cur, val)) })
}
func removeExclude(path, val string) error {
	configMu.Lock()
	defer configMu.Unlock()
	if err := configHealth(path); err != nil {
		return fmt.Errorf("refusing to edit excludes: %w", err)
	}
	cur := loadFileConfig(path).Excludes
	out := cur[:0:0]
	for _, x := range cur {
		if x != val {
			out = append(out, x)
		}
	}
	return editConfig(path, func(root *yaml.Node) { setSeq(root, "excludes", out) })
}

// ---- yaml.Node-preserving writer ----

// editConfig loads config.yml as a YAML node, lets mutate() change specific keys, and
// writes it back atomically. Everything it doesn't touch - comments, key order, keys the
// struct doesn't know about - is preserved, and the file keeps its original owner so a
// root-daemon write never locks the user out of editing it.
func editConfig(path string, mutate func(root *yaml.Node)) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	var doc yaml.Node
	if b, err := os.ReadFile(path); err == nil && len(bytes.TrimSpace(b)) > 0 {
		if err := yaml.Unmarshal(b, &doc); err != nil {
			return fmt.Errorf("parse %s: %w", path, err)
		}
	}
	if doc.Kind != yaml.DocumentNode {
		doc = yaml.Node{Kind: yaml.DocumentNode}
	}
	if len(doc.Content) == 0 || doc.Content[0].Kind != yaml.MappingNode {
		doc.Content = []*yaml.Node{{Kind: yaml.MappingNode}}
	}
	mutate(doc.Content[0])

	var buf bytes.Buffer
	enc := yaml.NewEncoder(&buf)
	enc.SetIndent(2)
	if err := enc.Encode(&doc); err != nil {
		return err
	}
	enc.Close()
	return writeAtomicKeepOwner(path, buf.Bytes())
}

// writeAtomicKeepOwner writes via temp+rename and restores the file's prior uid/gid, so a
// root write (the daemon) leaves the user as owner and able to hand-edit the file.
func writeAtomicKeepOwner(path string, data []byte) error {
	uid, gid := -1, -1
	if fi, err := os.Stat(path); err == nil {
		if st, ok := fi.Sys().(*syscall.Stat_t); ok {
			uid, gid = int(st.Uid), int(st.Gid)
		}
	}
	// unique temp in the same dir: a shared "<path>.tmp" could be clobbered by a concurrent
	// writer (the daemon's persist vs a CLI `config set` in another process), and rename is
	// only atomic within a directory.
	tmp, err := os.CreateTemp(filepath.Dir(path), filepath.Base(path)+".*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName) // harmless no-op once the rename below succeeds
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Chmod(tmpName, 0o644); err != nil { // CreateTemp makes 0600
		return err
	}
	if err := os.Rename(tmpName, path); err != nil {
		return err
	}
	if uid >= 0 {
		_ = os.Chown(path, uid, gid)
	}
	return nil
}

// mapping returns the value node for key, creating an empty mapping child if absent.
func mapping(m *yaml.Node, key string) *yaml.Node {
	for i := 0; i+1 < len(m.Content); i += 2 {
		if m.Content[i].Value == key {
			return m.Content[i+1]
		}
	}
	child := &yaml.Node{Kind: yaml.MappingNode}
	m.Content = append(m.Content, &yaml.Node{Kind: yaml.ScalarNode, Value: key}, child)
	return child
}

// setScalar upserts key -> val in mapping m (preserving the key node + its comment).
func setScalar(m *yaml.Node, key, val string) {
	for i := 0; i+1 < len(m.Content); i += 2 {
		if m.Content[i].Value == key {
			m.Content[i+1].Kind, m.Content[i+1].Tag, m.Content[i+1].Style, m.Content[i+1].Value = yaml.ScalarNode, "", 0, val
			return
		}
	}
	m.Content = append(m.Content, &yaml.Node{Kind: yaml.ScalarNode, Value: key}, &yaml.Node{Kind: yaml.ScalarNode, Value: val})
}

// deleteKey removes key (+ its value) from mapping m if present.
func deleteKey(m *yaml.Node, key string) {
	for i := 0; i+1 < len(m.Content); i += 2 {
		if m.Content[i].Value == key {
			m.Content = append(m.Content[:i], m.Content[i+2:]...)
			return
		}
	}
}

// setDotted sets a "a.b" key to val, creating parent mappings; an empty val deletes the
// leaf (so cleared optional fields fall back to auto-detect rather than persist "").
func setDotted(root *yaml.Node, dotted, val string) {
	parts := strings.Split(dotted, ".")
	m := root
	for _, p := range parts[:len(parts)-1] {
		m = mapping(m, p)
	}
	leaf := parts[len(parts)-1]
	if val == "" {
		deleteKey(m, leaf)
	} else {
		setScalar(m, leaf, val)
	}
}

// setSeq replaces key's value with a sequence of scalars (empty -> flow `[]`), keeping the
// key node's comment and reusing existing item nodes so per-entry inline comments survive.
func setSeq(m *yaml.Node, key string, vals []string) {
	kept := map[string]*yaml.Node{}
	for i := 0; i+1 < len(m.Content); i += 2 {
		if m.Content[i].Value == key && m.Content[i+1].Kind == yaml.SequenceNode {
			for _, n := range m.Content[i+1].Content {
				kept[n.Value] = n
			}
		}
	}
	seq := &yaml.Node{Kind: yaml.SequenceNode}
	if len(vals) == 0 {
		seq.Style = yaml.FlowStyle
	}
	for _, v := range vals {
		if n := kept[v]; n != nil {
			seq.Content = append(seq.Content, n) // reuse → keeps its inline comment
		} else {
			seq.Content = append(seq.Content, &yaml.Node{Kind: yaml.ScalarNode, Value: v})
		}
	}
	for i := 0; i+1 < len(m.Content); i += 2 {
		if m.Content[i].Value == key {
			m.Content[i+1] = seq
			return
		}
	}
	m.Content = append(m.Content, &yaml.Node{Kind: yaml.ScalarNode, Value: key}, seq)
}

// configPathForUser returns username's ~/.config/cfwarp/config.yml ("" = current user).
func configPathForUser(username string) string {
	home := ""
	if username == "" {
		home, _ = os.UserHomeDir()
	} else if u, err := user.Lookup(username); err == nil {
		home = u.HomeDir
	}
	if home == "" {
		return ""
	}
	return filepath.Join(home, ".config", "cfwarp", "config.yml")
}

// configKeys is the set of dotted keys `config get/set` accepts, with typed getters.
var configKeys = map[string]func(*fileConfig) string{
	"nextdns.profile": func(c *fileConfig) string { return c.NextDNS.Profile },
	"nextdns.device":  func(c *fileConfig) string { return c.NextDNS.Device },
	"dns.mode":        func(c *fileConfig) string { return c.DNS.Mode },
	"dns.custom":      func(c *fileConfig) string { return c.DNS.Custom },
	"dns.fallback":    func(c *fileConfig) string { return c.DNS.Fallback },
	"dns.tailscale":   func(c *fileConfig) string { return strconv.FormatBool(c.DNS.Tailscale) },
	"interface":       func(c *fileConfig) string { return c.Interface },
}

const configKeyList = "nextdns.profile, nextdns.device, dns.mode, dns.custom, dns.fallback, dns.tailscale, interface"

// runConfigCmd implements `cfwarpd config <get|set> <key> [value]` against $CFWARP_CONFIG
// (or the invoking user's config), so the CLI + menubar read/write config without parsing YAML.
func runConfigCmd(args []string) int {
	path := os.Getenv("CFWARP_CONFIG")
	if path == "" {
		path = configPathForUser("")
	}
	if len(args) >= 1 && args[0] == "check" { // `cfwarpd config check` - used by `cfwarp doctor`
		rc := 0
		if err := configOK(path); err != nil {
			fmt.Fprintln(os.Stderr, "ERR", err)
			rc = 1
		} else {
			fmt.Println("OK config.yml parses")
		}
		if c := loadFileConfig(path); c.ExcludeFile != "" { // a silently-unreadable one is a split-tunnel leak
			if _, err := os.ReadFile(resolveExcludeFile(path, c.ExcludeFile)); err != nil {
				fmt.Fprintf(os.Stderr, "ERR exclude-file unreadable (%s): %v\n", c.ExcludeFile, err)
				rc = 1
			} else {
				fmt.Println("OK exclude-file readable:", c.ExcludeFile)
			}
		}
		return rc
	}
	if len(args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: cfwarpd config <get|set|check> <key> [value]\nkeys: "+configKeyList)
		return 2
	}
	get, ok := configKeys[args[1]]
	if !ok {
		fmt.Fprintf(os.Stderr, "unknown key %q (keys: %s)\n", args[1], configKeyList)
		return 2
	}
	switch args[0] {
	case "get":
		fmt.Println(get(loadFileConfig(path)))
		return 0
	case "set":
		if len(args) < 3 {
			fmt.Fprintln(os.Stderr, "usage: cfwarpd config set <key> <value>")
			return 2
		}
		if args[1] == "dns.mode" { // reject a typo before it persists and bricks DNS on next boot
			switch args[2] {
			case "nextdns", "cloudflare", "custom", "default":
			default:
				fmt.Fprintln(os.Stderr, "invalid dns.mode (want: nextdns | cloudflare | custom | default)")
				return 2
			}
		}
		if args[1] == "dns.tailscale" { // a non-bool would parse as false and silently disable it
			if _, err := strconv.ParseBool(args[2]); err != nil {
				fmt.Fprintln(os.Stderr, "invalid dns.tailscale (want: true | false)")
				return 2
			}
		}
		configMu.Lock()
		defer configMu.Unlock()
		if err := editConfig(path, func(root *yaml.Node) { setDotted(root, args[1], args[2]) }); err != nil {
			fmt.Fprintln(os.Stderr, "write:", err)
			return 1
		}
		return 0
	default:
		fmt.Fprintln(os.Stderr, "usage: cfwarpd config <get|set> <key> [value]")
		return 2
	}
}
