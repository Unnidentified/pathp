import Foundation

enum WarpConnectionState: String, Equatable {
    case connected = "Connected"
    case connecting = "Connecting"
    case disconnected = "Disconnected"
    case unable = "Unable"
    case unknown = "Unknown"

    var isConnected: Bool { self == .connected }
}

enum NextDnsProbeMode: String, CaseIterable, Equatable {
    case nextdns = "nextdns"
    case cloudflare = "cloudflare"
    case systemDefault = "default"

    var segmentIndex: Int {
        switch self {
        case .nextdns: return 0
        case .cloudflare: return 1
        case .systemDefault: return 2
        }
    }

    static func fromSegment(_ index: Int) -> NextDnsProbeMode {
        switch index {
        case 1: return .cloudflare
        case 2: return .systemDefault
        default: return .nextdns
        }
    }

    var shortLabel: String {
        switch self {
        case .nextdns: return "NextDNS"
        case .cloudflare: return "1.1.1.1"
        case .systemDefault: return "Default"
        }
    }
}

struct CfWarpDaemonStatus: Codable, Equatable {
    let dnsMode: String
    let dnsUpstream: String?
    let dnsRunning: Bool
    let dnsErr: String?
    let listen: String?
    let tunnelOn: Bool
    let tunIface: String?
    let tunErr: String?
    let excludes: [String]?
    let configErr: String?

    enum CodingKeys: String, CodingKey {
        case dnsMode = "dns_mode"
        case dnsUpstream = "dns_upstream"
        case dnsRunning = "dns_running"
        case dnsErr = "dns_err"
        case listen
        case tunnelOn = "tunnel_on"
        case tunIface = "tun_iface"
        case tunErr = "tun_err"
        case excludes
        case configErr = "config_err"
    }
}

struct CfWarpDaemonStats: Codable, Equatable {
    let uptimeSec: Int64
    let reconnects: Int64
    let asserts: Int64
    let heals: Int64
    let gwChanges: Int64
    let lastAssertUs: Int64
    let dnsQueries: Int64
    let dnsCacheHits: Int64
    let dnsCacheRate: Double
    let dnsFallbacks: Int64
    let directPins: Int
    let directRoutes: Int
    let configHealthy: Bool

    enum CodingKeys: String, CodingKey {
        case uptimeSec = "uptime_sec"
        case reconnects
        case asserts
        case heals
        case gwChanges = "gw_changes"
        case lastAssertUs = "last_assert_us"
        case dnsQueries = "dns_queries"
        case dnsCacheHits = "dns_cache_hits"
        case dnsCacheRate = "dns_cache_rate"
        case dnsFallbacks = "dns_fallbacks"
        case directPins = "direct_pins"
        case directRoutes = "direct_routes"
        case configHealthy = "config_healthy"
    }
}

struct CfWarpDaemonReply: Codable, Equatable {
    let ok: Bool
    let msg: String?
    let status: CfWarpDaemonStatus?
    let stats: CfWarpDaemonStats?
}

enum DaemonInstallState: Equatable {
    case ready
    case needsInstall
    case needsUpdate
    case stopped
}

struct CloudflareTraceResult: Equatable {
    let warp: String?
    let colo: String?
    let ip: String?
    let loc: String?
    let tls: String?
    let http: String?
    let gateway: String?

    var isWarpOn: Bool {
        let val = (warp ?? "").lowercased()
        return val == "on" || val == "plus"
    }
}

struct NextDnsTestResult: Equatable {
    let status: String
    let protocolName: String?
    let profileFingerprint: String?
    let server: String?
    let clientName: String?
    let deviceName: String?
    let resolver: String?
    let srcIP: String?

    var isNextDnsActive: Bool {
        status.lowercased() == "ok"
    }

    var hasRecognizedProfile: Bool {
        guard let fp = profileFingerprint else { return false }
        return !fp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct NextDnsDoHResult: Equatable {
    let statusCode: Int
    let answers: [String]
    let filteredByNextDns: Bool
    let filterDetail: String?
}

struct InstalledNextDnsProfile: Equatable {
    let displayName: String
    let profileId: String?
    let serverURL: String?
    let identifier: String?
    let prohibitDisablement: Bool
}

struct CurlTimingMetrics: Equatable {
    let dnsMs: Double?
    let connectMs: Double?
    let ttfbMs: Double?
    let totalMs: Double?
    let httpCode: Int?
}

struct DnsGateSample {
    let timestamp: Date
    let daemonInstallState: DaemonInstallState
    let daemonStatus: CfWarpDaemonStatus?
    let daemonStats: CfWarpDaemonStats?
    let warpState: WarpConnectionState
    let cfTraceLatencyMs: Double?
    let cfTrace: CloudflareTraceResult?
    let nextDnsProbeMode: NextDnsProbeMode
    let nextDnsProfileId: String
    let nextDnsDeviceName: String
    let nextDnsResult: NextDnsTestResult?
    let nextDnsLatencyMs: Double?
    let dohProbeResult: NextDnsDoHResult?
    let dohProbeLatencyMs: Double?
    let errorSummary: String?

    var isWarpTraceOn: Bool {
        cfTrace?.isWarpOn == true
    }

    var isNextDnsActive: Bool {
        nextDnsResult?.isNextDnsActive == true
    }
}

struct DnsGateRememberedState: Equatable {
    var warpOn: Bool
    var dnsMode: NextDnsProbeMode
    var stoppedByModuleQuit: Bool
    var restoreOnLaunch: Bool

    var hasActiveTargets: Bool {
        warpOn || dnsMode != .systemDefault
    }

    func effectiveRestoreTargets(profileId: String) -> (warpOn: Bool, dnsMode: NextDnsProbeMode) {
        let safeDns = DnsGateLogic.effectiveDnsMode(requested: dnsMode, profileId: profileId)
        return (warpOn, safeDns)
    }

    func preparedForAppTermination(isDaemonActive: Bool) -> DnsGateRememberedState {
        var next = self
        // Restore on next pathp launch only if dnsgate had active toggles at quit time
        // (and had not already been stopped by Quit module / Config disable).
        next.restoreOnLaunch = !stoppedByModuleQuit && (isDaemonActive || hasActiveTargets)
        return next
    }
}

enum DnsGateLogic {
    static let timingMarker = "__PATHP_TIMING__"
    static let daemonLabel = "com.gefaass.pathp.dnsgate"
    static let daemonBinaryPath = "/usr/local/libexec/pathp-dnsgate"
    static let daemonVersionPath = "/usr/local/libexec/pathp-dnsgate.sha256"
    static let daemonPlistPath = "/Library/LaunchDaemons/com.gefaass.pathp.dnsgate.plist"
    static let daemonSocketPath = "/var/run/pathp-dnsgate.sock"

    static func normalizeDeviceName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return ""
        }
        guard trimmed.count <= 64,
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        return trimmed
    }

    static func effectiveDeviceName(custom: String?, computerName: String) -> String {
        if let clean = normalizeDeviceName(custom ?? ""), !clean.isEmpty {
            return clean
        }
        let fallback = computerName.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "Mac" : fallback
    }

    static func pathEscapedDeviceName(_ deviceName: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let clean = effectiveDeviceName(custom: deviceName, computerName: "Mac")
        return clean.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "Mac"
    }

    static func nextDnsUpstreamURL(profileId: String, deviceName: String) -> String? {
        guard let cleanId = normalizeProfileId(profileId) else { return nil }
        let encodedDev = pathEscapedDeviceName(deviceName)
        return "https://dns.nextdns.io/\(cleanId)/\(encodedDev)"
    }

    static func nextDnsDoHJsonURL(
        profileId: String,
        deviceName: String,
        queryName: String = "doubleclick.net",
        recordType: String = "A"
    ) -> String? {
        guard let upstream = nextDnsUpstreamURL(profileId: profileId, deviceName: deviceName) else {
            return nil
        }
        return "\(upstream)?name=\(queryName)&type=\(recordType)"
    }

    static func yamlScalar(_ value: String) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 ._~-")
        if !value.isEmpty,
           !value.hasPrefix(" "),
           !value.hasSuffix(" "),
           !value.hasPrefix("-"),
           value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    static func normalizeProfileId(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Allow pasting full DoH / Apple profile URLs like
        // https://dns.nextdns.io/abc123 or https://apple.dns.nextdns.io/abc123/MacBook
        if let url = URL(string: trimmed),
           let host = url.host?.lowercased(),
           host.contains("nextdns.io") {
            let comps = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
            if let first = comps.first {
                trimmed = first
            }
        } else if trimmed.contains("/") {
            let comps = trimmed.split(separator: "/").map(String.init)
            if let first = comps.first, !first.isEmpty {
                trimmed = first
            }
        }

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard trimmed.count >= 3,
              trimmed.count <= 32,
              trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return trimmed
    }

    static func parseDaemonReply(_ raw: String) -> CfWarpDaemonReply? {
        guard let line = raw.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              let data = line.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(CfWarpDaemonReply.self, from: data)
    }

    static func deriveWarpState(installState: DaemonInstallState, status: CfWarpDaemonStatus?, trace: CloudflareTraceResult?) -> WarpConnectionState {
        if installState == .needsInstall {
            return .disconnected
        }
        guard let status = status else {
            return installState == .stopped ? .disconnected : .unknown
        }
        if !status.tunnelOn {
            return .disconnected
        }
        if !(status.tunIface ?? "").isEmpty || trace?.isWarpOn == true {
            return .connected
        }
        return .connecting
    }

    static func effectiveDnsMode(requested: NextDnsProbeMode, profileId: String) -> NextDnsProbeMode {
        if requested == .nextdns && normalizeProfileId(profileId) == nil {
            return .systemDefault
        }
        return requested
    }

    static func buildInitialConfigYml(profileId: String, deviceName: String? = nil, dnsMode: NextDnsProbeMode) -> String {
        let cleanId = normalizeProfileId(profileId)
        let cleanDev = normalizeDeviceName(deviceName ?? "") ?? ""
        let effectiveMode = effectiveDnsMode(requested: dnsMode, profileId: cleanId ?? "")

        var nextdnsLines: [String] = []
        if let cleanId = cleanId {
            nextdnsLines.append("  profile: \(cleanId)")
        }
        if !cleanDev.isEmpty {
            nextdnsLines.append("  device: \(yamlScalar(cleanDev))")
        }
        let nextdnsBlock = nextdnsLines.isEmpty
            ? "nextdns: {}"
            : "nextdns:\n" + nextdnsLines.joined(separator: "\n")

        return """
        # pathp dnsgate config

        \(nextdnsBlock)

        dns:
          mode: \(effectiveMode.rawValue)

        excludes: []
        """
    }

    static func buildLaunchDaemonPlist(
        configPath: String,
        logPath: String,
        startupLogPath: String,
        binaryPath: String = daemonBinaryPath,
        socketPath: String = daemonSocketPath,
        label: String = daemonLabel
    ) -> String {
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(xmlEscape(label))</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(xmlEscape(binaryPath))</string>
                <string>-config</string>
                <string>\(xmlEscape(configPath))</string>
                <string>-log</string>
                <string>\(xmlEscape(logPath))</string>
                <string>-sock</string>
                <string>\(xmlEscape(socketPath))</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>ProcessType</key>
            <string>Interactive</string>
            <key>EnvironmentVariables</key>
            <dict>
                <key>GOGC</key>
                <string>300</string>
            </dict>
            <key>ThrottleInterval</key>
            <integer>5</integer>
            <key>ExitTimeOut</key>
            <integer>8</integer>
            <key>StandardOutPath</key>
            <string>\(xmlEscape(startupLogPath))</string>
            <key>StandardErrorPath</key>
            <string>\(xmlEscape(startupLogPath))</string>
        </dict>
        </plist>
        """
    }

    static func parseCloudflareTrace(_ raw: String) -> CloudflareTraceResult? {
        var map: [String: String] = [:]
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq])
            let val = String(trimmed[trimmed.index(after: eq)...])
            if !key.isEmpty {
                map[key] = val
            }
        }
        guard map["warp"] != nil || map["colo"] != nil || map["ip"] != nil else {
            return nil
        }
        return CloudflareTraceResult(
            warp: map["warp"],
            colo: map["colo"],
            ip: map["ip"],
            loc: map["loc"],
            tls: map["tls"],
            http: map["http"],
            gateway: map["gateway"]
        )
    }

    static func parseNextDnsTestJSON(_ raw: String) -> NextDnsTestResult? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = obj["status"] as? String else {
            return nil
        }
        return NextDnsTestResult(
            status: status,
            protocolName: obj["protocol"] as? String,
            profileFingerprint: obj["profile"] as? String,
            server: obj["server"] as? String,
            clientName: obj["clientName"] as? String,
            deviceName: obj["deviceName"] as? String,
            resolver: obj["resolver"] as? String,
            srcIP: obj["srcIP"] as? String
        )
    }

    static func parseDoHJson(_ raw: String) -> NextDnsDoHResult? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = (obj["Status"] as? NSNumber)?.intValue else {
            return nil
        }

        var answers: [String] = []
        if let ansArr = obj["Answer"] as? [[String: Any]] {
            for entry in ansArr {
                if let d = entry["data"] as? String, !d.isEmpty {
                    answers.append(d)
                }
            }
        }

        var filtered = false
        var detail: String?
        if let addArr = obj["Additional"] as? [[String: Any]] {
            for entry in addArr {
                if let d = entry["data"] as? String {
                    for line in d.components(separatedBy: .newlines) {
                        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if t.localizedCaseInsensitiveContains("Filtered") || t.localizedCaseInsensitiveContains("Blocked by NextDNS") {
                            filtered = true
                            detail = t.replacingOccurrences(of: "; ", with: "")
                            break
                        }
                    }
                }
            }
        }

        return NextDnsDoHResult(
            statusCode: status,
            answers: answers,
            filteredByNextDns: filtered,
            filterDetail: detail
        )
    }

    static func parseCurlTimingOutput(_ raw: String) -> (body: String, timing: CurlTimingMetrics) {
        guard let range = raw.range(of: timingMarker, options: .backwards) else {
            return (
                raw.trimmingCharacters(in: .whitespacesAndNewlines),
                CurlTimingMetrics(dnsMs: nil, connectMs: nil, ttfbMs: nil, totalMs: nil, httpCode: nil)
            )
        }
        let body = String(raw[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = String(raw[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

        var kv: [String: String] = [:]
        for token in tail.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }) {
            let parts = token.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                kv[parts[0]] = parts[1]
            }
        }

        func ms(_ key: String) -> Double? {
            guard let s = kv[key], let v = Double(s), v.isFinite, v >= 0 else { return nil }
            return v * 1000.0
        }

        let code = kv["code"].flatMap { Int($0) }
        return (
            body,
            CurlTimingMetrics(
                dnsMs: ms("dns"),
                connectMs: ms("conn"),
                ttfbMs: ms("ttfb"),
                totalMs: ms("total"),
                httpCode: code
            )
        )
    }

    static func parseInstalledNextDnsProfile(_ raw: String) -> InstalledNextDnsProfile? {
        let lines = raw.components(separatedBy: .newlines)
        var best: InstalledNextDnsProfile?

        var currentTitle: String?
        var currentIdentifier: String?
        var currentServerURL: String?
        var currentProhibit = false
        var sawNextDns = false

        func flushIfMatched() {
            if sawNextDns || (currentServerURL?.localizedCaseInsensitiveContains("nextdns.io") == true) {
                var extractedId: String?
                if let urlStr = currentServerURL {
                    extractedId = extractProfileId(fromServerURL: urlStr)
                }
                if extractedId == nil, let ident = currentIdentifier {
                    let parts = ident.split(separator: ".").map(String.init)
                    if parts.count >= 3, parts[0] == "io", parts[1] == "nextdns" {
                        extractedId = normalizeProfileId(parts[2])
                    }
                }
                best = InstalledNextDnsProfile(
                    displayName: currentTitle ?? "NextDNS",
                    profileId: extractedId,
                    serverURL: currentServerURL,
                    identifier: currentIdentifier,
                    prohibitDisablement: currentProhibit
                )
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            let indent = line.prefix(while: { $0 == " " }).count
            if indent <= 10 && trimmed.hasSuffix(":") && !trimmed.hasPrefix("com.apple.") {
                flushIfMatched()
                currentTitle = String(trimmed.dropLast())
                currentIdentifier = nil
                currentServerURL = nil
                currentProhibit = false
                sawNextDns = currentTitle?.localizedCaseInsensitiveContains("nextdns") == true
                continue
            }

            if trimmed.hasPrefix("Identifier:") {
                let val = trimmed.replacingOccurrences(of: "Identifier:", with: "").trimmingCharacters(in: .whitespaces)
                if currentIdentifier == nil || val.localizedCaseInsensitiveContains("nextdns") {
                    currentIdentifier = val
                }
                if val.localizedCaseInsensitiveContains("nextdns") {
                    sawNextDns = true
                }
            } else if trimmed.contains("ServerURL =") {
                if let urlRange = trimmed.range(of: "ServerURL = ") {
                    var val = String(trimmed[urlRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if val.hasSuffix(";") { val.removeLast() }
                    val = val.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    currentServerURL = val
                    if val.localizedCaseInsensitiveContains("nextdns.io") {
                        sawNextDns = true
                    }
                }
            } else if trimmed.contains("ProhibitDisablement =") {
                if trimmed.contains("1") || trimmed.localizedCaseInsensitiveContains("true") {
                    currentProhibit = true
                }
            }
        }
        flushIfMatched()
        return best
    }

    static func extractProfileId(fromServerURL urlStr: String) -> String? {
        guard let url = URL(string: urlStr),
              let host = url.host?.lowercased(),
              host.contains("nextdns.io") else {
            return nil
        }
        let comps = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard let first = comps.first else { return nil }
        return normalizeProfileId(first)
    }

    static func xmlEscape(_ text: String) -> String {
        var out = text
        let amp = String(Character(UnicodeScalar(38)))
        out = out.replacingOccurrences(of: amp, with: amp + "amp;")
        out = out.replacingOccurrences(of: "<", with: amp + "lt;")
        out = out.replacingOccurrences(of: ">", with: amp + "gt;")
        out = out.replacingOccurrences(of: "\"", with: amp + "quot;")
        out = out.replacingOccurrences(of: "'", with: amp + "apos;")
        return out
    }

    static func buildMobileConfigPlist(
        profileId: String,
        deviceName: String,
        prohibitDisablement: Bool
    ) -> String? {
        guard let cleanId = normalizeProfileId(profileId) else { return nil }
        let cleanDevice = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let serverURL = cleanDevice.isEmpty
            ? "https://apple.dns.nextdns.io/\(cleanId)"
            : "https://apple.dns.nextdns.io/\(cleanId)/\(pathEscapedDeviceName(cleanDevice))"
        let uuid = UUID().uuidString

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
          <dict>
            <key>PayloadDisplayName</key>
            <string>NextDNS (\(xmlEscape(cleanId)))</string>
            <key>PayloadDescription</key>
            <string>Enables NextDNS Encrypted DNS (DoH) for profile \(xmlEscape(cleanId)).</string>
            <key>PayloadIdentifier</key>
            <string>io.nextdns.\(xmlEscape(cleanId)).pathp.profile</string>
            <key>PayloadScope</key>
            <string>System</string>
            <key>PayloadType</key>
            <string>Configuration</string>
            <key>PayloadUUID</key>
            <string>\(uuid).\(xmlEscape(cleanId))</string>
            <key>PayloadVersion</key>
            <integer>1</integer>
            <key>PayloadContent</key>
            <array>
              <dict>
                <key>DNSSettings</key>
                <dict>
                  <key>DNSProtocol</key>
                  <string>HTTPS</string>
                  <key>ServerURL</key>
                  <string>\(xmlEscape(serverURL))</string>
                </dict>
                <key>OnDemandRules</key>
                <array>
                  <dict>
                    <key>Action</key>
                    <string>EvaluateConnection</string>
                    <key>ActionParameters</key>
                    <array>
                      <dict>
                        <key>DomainAction</key>
                        <string>NeverConnect</string>
                        <key>Domains</key>
                        <array>
                          <string>captive.apple.com</string>
                        </array>
                      </dict>
                    </array>
                  </dict>
                  <dict>
                    <key>Action</key>
                    <string>Connect</string>
                  </dict>
                </array>
                <key>PayloadType</key>
                <string>com.apple.dnsSettings.managed</string>
                <key>PayloadIdentifier</key>
                <string>io.nextdns.\(xmlEscape(cleanId)).pathp.dnsSettings.managed</string>
                <key>PayloadUUID</key>
                <string>\(uuid).\(xmlEscape(cleanId)).dns</string>
                <key>PayloadDisplayName</key>
                <string>NextDNS (\(xmlEscape(cleanId)))</string>
                <key>PayloadOrganization</key>
                <string>NextDNS</string>
                <key>PayloadVersion</key>
                <integer>1</integer>
                <key>ProhibitDisablement</key>
                <\(prohibitDisablement ? "true" : "false")/>
              </dict>
            </array>
          </dict>
        </plist>
        """
    }

    static func formatMs(_ ms: Double?) -> String {
        guard let ms = ms, ms.isFinite, ms >= 0 else { return "--" }
        if ms < 10 {
            return String(format: "%.1f ms", ms)
        }
        return "\(Int(ms.rounded())) ms"
    }

    static let rememberedWarpOnKey = "dnsgate.rememberedWarpOn"
    static let rememberedDnsModeKey = "dnsgate.rememberedDnsMode"
    static let stoppedByModuleQuitKey = "dnsgate.stoppedByModuleQuit"
    static let restoreOnLaunchKey = "dnsgate.restoreOnLaunch"

    static func loadRememberedState(defaults: UserDefaults = .standard) -> DnsGateRememberedState {
        let warpOn = defaults.bool(forKey: rememberedWarpOnKey)
        let rawDns = defaults.string(forKey: rememberedDnsModeKey) ?? NextDnsProbeMode.systemDefault.rawValue
        let dnsMode = NextDnsProbeMode(rawValue: rawDns) ?? .systemDefault
        let stoppedByModuleQuit = defaults.bool(forKey: stoppedByModuleQuitKey)
        let restoreOnLaunch = defaults.bool(forKey: restoreOnLaunchKey)
        return DnsGateRememberedState(
            warpOn: warpOn,
            dnsMode: dnsMode,
            stoppedByModuleQuit: stoppedByModuleQuit,
            restoreOnLaunch: restoreOnLaunch
        )
    }

    static func saveRememberedState(_ state: DnsGateRememberedState, defaults: UserDefaults = .standard) {
        defaults.set(state.warpOn, forKey: rememberedWarpOnKey)
        defaults.set(state.dnsMode.rawValue, forKey: rememberedDnsModeKey)
        defaults.set(state.stoppedByModuleQuit, forKey: stoppedByModuleQuitKey)
        defaults.set(state.restoreOnLaunch, forKey: restoreOnLaunchKey)
    }

    static func hasPersistedRememberedTargets(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: rememberedWarpOnKey) != nil || defaults.object(forKey: rememberedDnsModeKey) != nil
    }
}
