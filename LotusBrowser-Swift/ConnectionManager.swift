import Foundation
import Combine
import Network

// MARK: - CONNECTION MANAGER (CONNECTION STATE & PROTECTED ROUTING)

public enum ConnectionMode: String, CaseIterable, Identifiable, Codable {
    case direct = "Direct (ISP)"
    case wireguard = "WireGuard"
    case tor = "Tor Network"
    
    public var id: String { rawValue }
    
    public var iconName: String {
        switch self {
        case .direct: return "network"
        case .wireguard: return "shield.lefthalf.filled"
        case .tor: return "globe.badge.shield.chevron.backward"
        }
    }
}

public enum ConnectionStatus: Equatable {
    case disconnected
    case connecting(detail: String)
    case connected(ip: String, country: String, verifiedCount: Int)
    case failed(reason: String)
    
    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
    
    public var isConnecting: Bool {
        if case .connecting = self { return true }
        return false
    }
    
    public var statusText: String {
        switch self {
        case .disconnected:
            return "Disconnected"
        case .connecting(let detail):
            return "Connecting (\(detail))..."
        case .connected(let ip, let country, let count):
            let countStr = count > 1 ? "\(count) Tunnels Online • " : ""
            let geo = country.isEmpty ? "" : "\(country) "
            return "● \(countStr)\(geo)(\(ip))"
        case .failed(let reason):
            return "Offline: \(reason)"
        }
    }
}

public struct WireGuardConf: Identifiable, Hashable, Codable {
    public let id: String
    public let name: String
    public let path: String
    public var isSelected: Bool
    
    public init(id: String, name: String, path: String, isSelected: Bool = true) {
        self.id = id
        self.name = name
        self.path = path
        self.isSelected = isSelected
    }
}

public struct ActiveTunnel: Identifiable, Hashable, Sendable {
    public let id: String
    public let confName: String
    public let confPath: String
    public let port: Int
    public var publicIP: String
    public var country: String
    public var isOnline: Bool
    public var isSubMesh: Bool
    
    public init(id: String, confName: String, confPath: String, port: Int, publicIP: String = "Connecting...", country: String = "", isOnline: Bool = false, isSubMesh: Bool = true) {
        self.id = id
        self.confName = confName
        self.confPath = confPath
        self.port = port
        self.publicIP = publicIP
        self.country = country
        self.isOnline = isOnline
        self.isSubMesh = isSubMesh
    }
    
    public init(id: String, name: String, mode: ConnectionMode = .wireguard, port: Int, country: String = "") {
        self.id = id
        self.confName = name
        self.confPath = ""
        self.port = port
        self.publicIP = "Connecting..."
        self.country = country
        self.isOnline = false
        self.isSubMesh = true
    }
}

@MainActor
public final class ConnectionManager: ObservableObject {
    public static let shared = ConnectionManager()
    
    // MARK: - Preferences vs Actual State
    
    /// User's chosen preferred mode
    @Published public var preferredMode: ConnectionMode {
        didSet {
            UserDefaults.standard.set(preferredMode.rawValue, forKey: "PreferredConnectionMode")
        }
    }
    
    /// Actual live connection status (disconnected, connecting, connected, failed)
    @Published public private(set) var status: ConnectionStatus = .disconnected
    
    /// Policy: browsing and downloads MUST wait or fail clearly if selected tunnel is down.
    /// Never silently fall back to direct ISP.
    @Published public var requireProtectedConnection: Bool {
        didSet {
            UserDefaults.standard.set(requireProtectedConnection, forKey: "RequireProtectedConnection")
        }
    }
    
    @Published public var availableConfs: [WireGuardConf] = []
    @Published public var activeTunnels: [ActiveTunnel] = []
    @Published public var primaryTunnelId: String = "" {
        didSet {
            UserDefaults.standard.set(primaryTunnelId, forKey: "PrimaryTunnelId")
        }
    }
    
    @Published public private(set) var primaryIP: String = ""
    @Published public private(set) var primaryCountry: String = ""
    @Published public private(set) var verifiedOnlineCount: Int = 0
    
    public var onlineTunnelsCount: Int {
        activeTunnels.filter { $0.isOnline }.count
    }
    
    // Generation token to prevent stale async health checks from overwriting newer state
    public private(set) var currentCheckToken = UUID()
    
    public func advanceGenerationToken() {
        self.currentCheckToken = UUID()
    }
    
    @discardableResult
    public func recordHealthCheckResult(token: UUID, tunnelId: String, ip: String, country: String, isHealthy: Bool) -> Bool {
        guard self.currentCheckToken == token else { return false }
        if let idx = self.activeTunnels.firstIndex(where: { $0.id == tunnelId }) {
            self.activeTunnels[idx].publicIP = ip
            self.activeTunnels[idx].country = country
            self.activeTunnels[idx].isOnline = isHealthy
        }
        
        let onlineCount = self.activeTunnels.filter { $0.isOnline }.count
        self.verifiedOnlineCount = onlineCount
        
        // Displayed primary IP must belong to the selected primary tunnel
        if !self.primaryTunnelId.isEmpty, let explicitPrimary = self.activeTunnels.first(where: { $0.id == self.primaryTunnelId }) {
            self.primaryIP = explicitPrimary.isOnline ? explicitPrimary.publicIP : explicitPrimary.publicIP
            self.primaryCountry = explicitPrimary.country
        } else if let firstOnline = self.activeTunnels.first(where: { $0.isOnline }) {
            self.primaryIP = firstOnline.publicIP
            self.primaryCountry = firstOnline.country
        } else {
            self.primaryIP = ""
            self.primaryCountry = ""
        }
        return true
    }
    
    private init() {
        if let savedMode = UserDefaults.standard.string(forKey: "PreferredConnectionMode"),
           let mode = ConnectionMode(rawValue: savedMode) {
            self.preferredMode = mode
        } else if let legacyMode = UserDefaults.standard.string(forKey: "ProxyMode") {
            // Migrate legacy ProxyMode setting
            if legacyMode.contains("Tor") {
                self.preferredMode = .tor
            } else if legacyMode.contains("Direct") {
                self.preferredMode = .direct
            } else {
                self.preferredMode = .wireguard
            }
        } else {
            self.preferredMode = .wireguard
        }
        
        self.requireProtectedConnection = UserDefaults.standard.object(forKey: "RequireProtectedConnection") as? Bool ?? true
        self.primaryTunnelId = UserDefaults.standard.string(forKey: "PrimaryTunnelId") ?? ""
        
        scanSavedConfigurations()
    }
    
    // MARK: - Country Detection Helper
    
    public nonisolated static func resolveCountry(from name: String) -> (flag: String, country: String) {
        let upper = name.uppercased()
        if upper.contains("-SG-") || upper.contains("SINGAPORE") { return ("🇸🇬", "Singapore") }
        if upper.contains("-NL-") || upper.contains("NETHERLANDS") { return ("🇳🇱", "Netherlands") }
        if upper.contains("-CA-") || upper.contains("CANADA") { return ("🇨🇦", "Canada") }
        if upper.contains("-US-") || upper.contains("UNITED") { return ("🇺🇸", "United States") }
        if upper.contains("-MX-") || upper.contains("MEXICO") { return ("🇲🇽", "Mexico") }
        if upper.contains("-JP-") || upper.contains("JAPAN") { return ("🇯🇵", "Japan") }
        if upper.contains("-DE-") || upper.contains("GERMANY") { return ("🇩🇪", "Germany") }
        if upper.contains("-UK-") || upper.contains("-GB-") { return ("🇬🇧", "United Kingdom") }
        if upper.contains("-CH-") || upper.contains("SWITZERLAND") { return ("🇨🇭", "Switzerland") }
        if upper.contains("-SE-") || upper.contains("SWEDEN") { return ("🇸🇪", "Sweden") }
        return ("🌐", "VPN Gateway")
    }
    
    // MARK: - Primary Tunnel Resolution
    
    public var primaryTunnel: ActiveTunnel? {
        if !primaryTunnelId.isEmpty, let match = activeTunnels.first(where: { $0.id == primaryTunnelId || $0.confName == URL(fileURLWithPath: primaryTunnelId).lastPathComponent }), match.isOnline {
            return match
        }
        if let firstOnline = activeTunnels.first(where: { $0.isOnline }) {
            return firstOnline
        }
        if !primaryTunnelId.isEmpty, let match = activeTunnels.first(where: { $0.id == primaryTunnelId || $0.confName == URL(fileURLWithPath: primaryTunnelId).lastPathComponent }) {
            return match
        }
        return activeTunnels.first
    }
    
    public var primaryPort: Int {
        if preferredMode == .wireguard {
            if let tunnel = primaryTunnel, tunnel.isOnline {
                return tunnel.port
            }
            if let firstOnline = activeTunnels.first(where: { $0.isOnline }) {
                return firstOnline.port
            }
            if requireProtectedConnection {
                return primaryTunnel?.port ?? 10800
            }
            return 0
        } else if preferredMode == .tor {
            return 9050
        } else {
            return 0
        }
    }
    
    // MARK: - Connection Switch (Connect / Disconnect Actions)
    
    /// Initiates connection according to preferredMode
    public func connect() {
        switch preferredMode {
        case .wireguard:
            connectWireGuard()
        case .tor:
            connectTor()
        case .direct:
            connectDirect()
        }
    }
    
    /// Disconnects active tunnels and sets status to disconnected
    public func disconnect() {
        currentCheckToken = UUID() // Invalidate any running health checks
        TunnelProcessManager.shared.terminateAllTunnels()
        activeTunnels.removeAll()
        verifiedOnlineCount = 0
        primaryIP = ""
        primaryCountry = ""
        status = .disconnected
    }
    
    /// Change preferred mode and transition connection cleanly
    public func setPreferredMode(_ mode: ConnectionMode) {
        guard mode != preferredMode else { return }
        preferredMode = mode
        disconnect()
        connect()
    }
    
    // MARK: - WireGuard Mesh Startup
    
    public func connectWireGuard() {
        let selectedConfs = availableConfs.filter { $0.isSelected }
        guard !selectedConfs.isEmpty else {
            status = .failed(reason: "No WireGuard .conf files selected")
            activeTunnels.removeAll()
            return
        }
        
        guard let wireproxyURL = DependencyManager.shared.locateBinary(named: "wireproxy") else {
            status = .failed(reason: "wireproxy binary not found. Run: brew install wireproxy")
            return
        }
        
        // Retrieve WireGuard PrivateKey securely from Keychain
        let privateKey = KeychainStore.migrateUserDefaultsKeyIfNeeded()
        let trimmedKey = privateKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        
        status = .connecting(detail: "Starting \(selectedConfs.count) WireGuard Tunnel(s)")
        
        // Terminate existing processes cleanly
        TunnelProcessManager.shared.terminateAllTunnels()
        
        var started: [ActiveTunnel] = []
        
        for (idx, conf) in selectedConfs.enumerated() {
            let port = 10800 + idx
            guard let rawContent = try? String(contentsOfFile: conf.path, encoding: .utf8) else { continue }
            
            // Rewrite conf cleanly for wireproxy
            var lines: [String] = []
            for rawLine in rawContent.components(separatedBy: .newlines) {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("Address") {
                    lines.append("Address = 10.2.0.2/32")
                } else if trimmed.hasPrefix("DNS") {
                    lines.append(rawLine)
                } else if trimmed.hasPrefix("AllowedIPs") {
                    lines.append("AllowedIPs = 0.0.0.0/0")
                } else if trimmed.hasPrefix("# Endpoint = [") || (trimmed.hasPrefix("Endpoint") && trimmed.contains("[")) {
                    continue
                } else {
                    lines.append(rawLine)
                }
            }
            var modified = lines.joined(separator: "\n")
            
            // Inject private key from Keychain if template placeholder
            if modified.contains("PrivateKey = *****") {
                if !trimmedKey.isEmpty {
                    modified = modified.replacingOccurrences(of: "PrivateKey = *****", with: "PrivateKey = \(trimmedKey)")
                } else {
                    let geo = ConnectionManager.resolveCountry(from: conf.name)
                    started.append(ActiveTunnel(
                        id: conf.id,
                        confName: conf.name,
                        confPath: conf.path,
                        port: port,
                        publicIP: "Key Required",
                        country: geo.country,
                        isOnline: false
                    ))
                    continue
                }
            }
            
            if !modified.contains("MTU") {
                modified = modified.replacingOccurrences(of: "[Interface]", with: "[Interface]\nMTU = 1280")
            }
            if !modified.contains("DNS") {
                modified = modified.replacingOccurrences(of: "[Interface]", with: "[Interface]\nDNS = 10.2.0.1, 1.1.1.1")
            }
            if !modified.contains("[Socks5]") {
                modified += "\n\n[Socks5]\nBindAddress = 127.0.0.1:\(port)\n"
            } else {
                modified = modified.replacingOccurrences(of: "BindAddress = 127.0.0.1:1080", with: "BindAddress = 127.0.0.1:\(port)")
            }
            
            let launchId = UUID()
            do {
                // Terminate any existing tunnel process and old configs on this port before writing the new one
                TunnelProcessManager.shared.terminateTunnel(onPort: port)
                
                let configURL = try TunnelProcessManager.shared.writeSecureConfig(content: modified, port: port, launchId: launchId)
                try TunnelProcessManager.shared.spawnTunnel(executableURL: wireproxyURL, configURL: configURL, port: port, launchId: launchId) { [weak self] exitCode in
                    Task { @MainActor [weak self] in
                        self?.handleTunnelProcessExit(port: port, exitCode: exitCode)
                    }
                }
                
                let geo = ConnectionManager.resolveCountry(from: conf.name)
                started.append(ActiveTunnel(
                    id: conf.id,
                    confName: conf.name,
                    confPath: conf.path,
                    port: port,
                    publicIP: "Connecting...",
                    country: geo.country,
                    isOnline: false
                ))
            } catch {
                continue
            }
        }
        
        self.activeTunnels = started
        
        // Wait 1.5s for wireproxy sockets to bind and complete handshakes, then run verification
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.verifyActiveTunnels()
        }
    }
    
    private func handleTunnelProcessExit(port: Int, exitCode: Int) {
        if let idx = activeTunnels.firstIndex(where: { $0.port == port }) {
            activeTunnels[idx].isOnline = false
            activeTunnels[idx].publicIP = "Exited (\(exitCode))"
        }
        verifyActiveTunnels()
    }
    
    // MARK: - Tor Connection
    
    public func connectTor() {
        status = .connecting(detail: "Verifying Tor SOCKS5 on 127.0.0.1:9050")
        verifyTor()
    }
    
    // MARK: - Direct Connection
    
    public func connectDirect() {
        if requireProtectedConnection {
            // If protected connection is required, warn but allow explicit direct mode if user selected it
        }
        status = .connecting(detail: "Checking Direct ISP IP")
        verifyDirect()
    }
    
    // MARK: - Stale-Protected Health Checks
    
    public func verifyActiveTunnels() {
        let token = UUID()
        self.currentCheckToken = token
        let tunnelsToCheck = self.activeTunnels
        let targetPrimaryId = self.primaryTunnelId
        
        status = .connecting(detail: "Verifying \(tunnelsToCheck.count) Tunnels")
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let group = DispatchGroup()
            let lock = NSLock()
            var results: [String: String] = [:]
            var onlineCount = 0
            
            for tunnel in tunnelsToCheck {
                if tunnel.publicIP == "Key Required" || tunnel.publicIP.hasPrefix("Exited") { continue }
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    var verifiedIP = ""
                    for endpoint in ["https://1.1.1.1/cdn-cgi/trace", "https://icanhazip.com", "https://api.ipify.org"] {
                        let proc = Process()
                        proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                        proc.arguments = ["-s", "-m", "5.0", "--socks5-hostname", "127.0.0.1:\(tunnel.port)", endpoint]
                        let pipe = Pipe()
                        proc.standardOutput = pipe
                        try? proc.run()
                        proc.waitUntilExit()
                        let res = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if endpoint.contains("trace") {
                            if let ipLine = res.components(separatedBy: .newlines).first(where: { $0.hasPrefix("ip=") }) {
                                let ipVal = String(ipLine.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                                if !ipVal.isEmpty && ipVal.count <= 45 {
                                    verifiedIP = ipVal
                                    break
                                }
                            }
                        } else if !res.isEmpty && !res.contains("<") && res.count <= 45 {
                            verifiedIP = res
                            break
                        }
                    }
                    
                    lock.lock()
                    results[tunnel.id] = verifiedIP
                    if !verifiedIP.isEmpty {
                        onlineCount += 1
                    }
                    lock.unlock()
                    group.leave()
                }
            }
            
            group.wait()
            
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                // 1. Guard against stale check token
                guard self.currentCheckToken == token else { return }
                guard self.preferredMode == .wireguard else { return }
                
                var primaryFoundIP = ""
                var primaryFoundCountry = ""
                
                for (tunnelId, ip) in results {
                    if let idx = self.activeTunnels.firstIndex(where: { $0.id == tunnelId }) {
                        if !ip.isEmpty {
                            self.activeTunnels[idx].publicIP = ip
                            self.activeTunnels[idx].isOnline = true
                        } else {
                            if self.activeTunnels[idx].publicIP != "Key Required" && !self.activeTunnels[idx].publicIP.hasPrefix("Exited") {
                                self.activeTunnels[idx].publicIP = "Offline / Timeout"
                            }
                            self.activeTunnels[idx].isOnline = false
                        }
                    }
                }
                
                // 2. Displayed primary IP must belong to the selected primary tunnel if online, else fallback to first online tunnel
                if !targetPrimaryId.isEmpty, let explicitPrimary = self.activeTunnels.first(where: { $0.id == targetPrimaryId || $0.confName == URL(fileURLWithPath: targetPrimaryId).lastPathComponent }), explicitPrimary.isOnline {
                    primaryFoundIP = explicitPrimary.publicIP
                    primaryFoundCountry = explicitPrimary.country
                } else if let firstOnline = self.activeTunnels.first(where: { $0.isOnline }) {
                    primaryFoundIP = firstOnline.publicIP
                    primaryFoundCountry = firstOnline.country
                    self.primaryTunnelId = firstOnline.id
                } else if !targetPrimaryId.isEmpty, let explicitPrimary = self.activeTunnels.first(where: { $0.id == targetPrimaryId || $0.confName == URL(fileURLWithPath: targetPrimaryId).lastPathComponent }) {
                    primaryFoundIP = explicitPrimary.publicIP
                    primaryFoundCountry = explicitPrimary.country
                }
                
                self.verifiedOnlineCount = onlineCount
                self.primaryIP = primaryFoundIP
                self.primaryCountry = primaryFoundCountry
                
                if onlineCount > 0 {
                    self.status = .connected(ip: primaryFoundIP, country: primaryFoundCountry, verifiedCount: onlineCount)
                    BrowserTabManager.shared.reapplyRoutesForAllTabs()
                } else {
                    self.status = .failed(reason: "All WireGuard tunnels are offline")
                }
            }
        }
    }
    
    public func verifyTor() {
        let token = UUID()
        self.currentCheckToken = token
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var verifiedIP = ""
            for endpoint in ["https://api.ipify.org", "https://icanhazip.com", "https://ifconfig.me/ip"] {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                proc.arguments = ["-s", "-m", "4.0", "--socks5-hostname", "127.0.0.1:9050", endpoint]
                let pipe = Pipe()
                proc.standardOutput = pipe
                try? proc.run()
                proc.waitUntilExit()
                let res = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !res.isEmpty && !res.contains("<") && res.count <= 45 {
                    verifiedIP = res
                    break
                }
            }
            
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard self.currentCheckToken == token else { return }
                guard self.preferredMode == .tor else { return }
                
                if !verifiedIP.isEmpty {
                    self.primaryIP = verifiedIP
                    self.primaryCountry = "Tor Exit"
                    self.verifiedOnlineCount = 1
                    self.status = .connected(ip: verifiedIP, country: "Tor Exit", verifiedCount: 1)
                } else {
                    self.primaryIP = ""
                    self.primaryCountry = ""
                    self.verifiedOnlineCount = 0
                    self.status = .failed(reason: "Tor daemon not responding on 127.0.0.1:9050")
                }
            }
        }
    }
    
    public func verifyDirect() {
        let token = UUID()
        self.currentCheckToken = token
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            proc.arguments = ["-s", "-m", "4.0", "https://api.ipify.org"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            try? proc.run()
            proc.waitUntilExit()
            let ip = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard self.currentCheckToken == token else { return }
                guard self.preferredMode == .direct else { return }
                
                if !ip.isEmpty {
                    self.primaryIP = ip
                    self.primaryCountry = "Direct ISP"
                    self.verifiedOnlineCount = 1
                    self.status = .connected(ip: ip, country: "Direct ISP", verifiedCount: 1)
                } else {
                    self.primaryIP = ""
                    self.primaryCountry = ""
                    self.verifiedOnlineCount = 0
                    self.status = .failed(reason: "No internet connection detected")
                }
            }
        }
    }
    
    // MARK: - Configuration File Discovery
    
    public func scanSavedConfigurations() {
        var confs: [WireGuardConf] = []
        var seen = Set<String>()
        
        if let savedPaths = UserDefaults.standard.stringArray(forKey: "SavedConfPaths") {
            for path in savedPaths {
                if !seen.contains(path),
                   FileManager.default.fileExists(atPath: path),
                   let content = try? String(contentsOfFile: path, encoding: .utf8),
                   content.contains("[Interface]") && content.contains("[Peer]") {
                    confs.append(WireGuardConf(id: path, name: URL(fileURLWithPath: path).lastPathComponent, path: path, isSelected: true))
                    seen.insert(path)
                }
            }
        }
        
        let appSupportConfs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LotusDownloader/WireGuardConfs")
        if let appSupportConfs = appSupportConfs {
            try? FileManager.default.createDirectory(at: appSupportConfs, withIntermediateDirectories: true)
        }
        
        let home = FileManager.default.homeDirectoryForCurrentUser
        var searchDirs = [
            home.appendingPathComponent("Downloads/conf")
        ]
        if let appSupportConfs = appSupportConfs {
            searchDirs.insert(appSupportConfs, at: 0)
        }
        
        for dir in searchDirs {
            guard let contents = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for fileURL in contents where fileURL.pathExtension.lowercased() == "conf" {
                let path = fileURL.path
                if seen.contains(path) { continue }
                if let content = try? String(contentsOf: fileURL, encoding: .utf8),
                   content.contains("[Interface]") && content.contains("[Peer]") {
                    confs.append(WireGuardConf(id: path, name: fileURL.lastPathComponent, path: path, isSelected: true))
                    seen.insert(path)
                }
            }
        }
        
        confs.sort { a, b in
            let aName = a.name.uppercased()
            let bName = b.name.uppercased()
            func score(_ n: String) -> Int {
                if n.contains("-SG-") || n.contains("SINGAPORE") { return 100 }
                if n.contains("-NL-") || n.contains("NETHERLANDS") { return 80 }
                if n.contains("-CA-") { return 60 }
                if n.contains("-US-") { return 50 }
                if n.contains("-MX-") { return 40 }
                return 10
            }
            return score(aName) > score(bName)
        }
        
        self.availableConfs = confs
        UserDefaults.standard.set(confs.map { $0.path }, forKey: "SavedConfPaths")
    }
    
    public func toggleConfSelection(_ conf: WireGuardConf) {
        if let idx = availableConfs.firstIndex(where: { $0.id == conf.id }) {
            availableConfs[idx].isSelected.toggle()
            if preferredMode == .wireguard {
                connectWireGuard()
            }
        }
    }
    
    public func setPrimaryTunnel(tunnel: ActiveTunnel) {
        self.primaryTunnelId = tunnel.id
        if tunnel.isOnline {
            self.primaryIP = tunnel.publicIP
            self.primaryCountry = tunnel.country
        }
    }
}
