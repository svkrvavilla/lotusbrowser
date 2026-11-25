import Foundation
import Combine
import SwiftUI

// MARK: - PER-SITE CONNECTION RULES ENGINE
// Precedence hierarchy:
// 1. Explicit per-tab override
// 2. Matching saved site rule (strict hostname/subdomain matching)
// 3. Default connection (ConnectionManager primary port / preferred mode)

public struct SiteConnectionRule: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var hostPattern: String // e.g. "youtube.com"
    public var assignedPort: Int? // nil = Follow default, 0 = Direct, specific = SOCKS port
    public var assignedName: String
    public var isEnabled: Bool
    public let createdAt: Date
    
    public init(
        id: UUID = UUID(),
        hostPattern: String,
        assignedPort: Int?,
        assignedName: String,
        isEnabled: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.hostPattern = hostPattern.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        self.assignedPort = assignedPort
        self.assignedName = assignedName
        self.isEnabled = isEnabled
        self.createdAt = createdAt
}
}

public enum RouteReason: CustomStringConvertible, Equatable, Sendable {
    case tabOverride(String)
    case siteRule(SiteConnectionRule)
    case defaultRoute(String)
    
    public var description: String {
        switch self {
        case .tabOverride(let name): return "Tab Override (\(name))"
        case .siteRule(let rule): return "Site Rule (\(rule.hostPattern) ➔ \(rule.assignedName))"
        case .defaultRoute(let name): return "Default VPN Route (\(name))"
        }
    }
}

@MainActor
public final class SiteRulesManager: ObservableObject {
    public static let shared = SiteRulesManager()
    
    @Published public var rules: [SiteConnectionRule] = []
    public var onRulesChanged: (@MainActor () -> Void)? = nil
    
    private var rulesStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("LotusBrowser", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("site_connection_rules.json")
    }
    
    private init() {
        loadRules()
    }

    // MARK: - Route Resolution (3-Tier Precedence)
    
    public func resolveRoute(
        tabOverridePort: Int?,
        tabOverrideName: String?,
        url: String,
        defaultPort: Int,
        defaultName: String
    ) -> (port: Int, name: String, reason: RouteReason) {
        // Tier 1: Explicit per-tab override
        if let tabPort = tabOverridePort {
            let name = tabOverrideName ?? (tabPort == 0 ? "Direct ISP" : "Tunnel :\(tabPort)")
            return (tabPort, name, .tabOverride(name))
        }
        
        // Tier 2: Matching saved site rule
        if let host = extractHost(from: url), let rule = matchingRule(forHost: host) {
            let port = rule.assignedPort ?? defaultPort
            return (port, rule.assignedName, .siteRule(rule))
        }
        
        // Tier 3: Default connection
        return (defaultPort, defaultName, .defaultRoute(defaultName))
    }
    
    // MARK: - Strict Hostname Matching
    
    /// Conforms strictly to RFC 6265 hostname matching rules.
    /// Matches exact hostname and subdomains (e.g. sub.example.com matches example.com),
    /// but safely rejects partial substring matches (e.g. evil-example.com will NOT match example.com).
    public static func hostMatches(host: String, pattern: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let p = pattern.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty && !p.isEmpty else { return false }
        
        // Exact match
        if h == p { return true }
        
        // Proper subdomain match: host must end with ".pattern"
        if h.hasSuffix("." + p) { return true }
        
        return false
    }
    
    public func matchingRule(forHost host: String) -> SiteConnectionRule? {
        rules.first(where: { $0.isEnabled && Self.hostMatches(host: host, pattern: $0.hostPattern) })
    }
    
    public func extractHost(from urlString: String) -> String? {
        guard let url = URL(string: urlString), let h = url.host else {
            // Check if input is a raw domain
            let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if clean.contains(".") && !clean.contains(" ") && !clean.contains("/") {
                return clean
            }
            return nil
        }
        return h.lowercased()
    }
    
    // MARK: - Management
    
    public func setRule(host: String, port: Int?, name: String) {
        guard let cleanHost = extractHost(from: host) ?? (host.isEmpty ? nil : host.lowercased()) else { return }
        
        if let idx = rules.firstIndex(where: { $0.hostPattern == cleanHost }) {
            rules[idx].assignedPort = port
            rules[idx].assignedName = name
            rules[idx].isEnabled = true
        } else {
            let rule = SiteConnectionRule(hostPattern: cleanHost, assignedPort: port, assignedName: name)
            rules.append(rule)
        }
        saveRules()
    }
    
    public func toggleRule(id: UUID) {
        if let idx = rules.firstIndex(where: { $0.id == id }) {
            rules[idx].isEnabled.toggle()
            saveRules()
        }
    }
    
    public func ruleFor(host: String) -> SiteConnectionRule? {
        guard let clean = extractHost(from: host) else { return nil }
        return matchingRule(forHost: clean)
    }
    
    public func removeRule(host: String) {
        guard let clean = extractHost(from: host) else { return }
        rules.removeAll(where: { $0.hostPattern == clean })
        saveRules()
    }
    
    public func deleteRule(id: UUID) {
        rules.removeAll(where: { $0.id == id })
        saveRules()
    }
    
    // MARK: - Persistence
    
    private func saveRules() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        let parentDir = rulesStorageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        try? data.write(to: rulesStorageURL, options: .atomic)
        onRulesChanged?()
    }
    
    private func loadRules() {
        guard FileManager.default.fileExists(atPath: rulesStorageURL.path),
              let data = try? Data(contentsOf: rulesStorageURL),
              let loaded = try? JSONDecoder().decode([SiteConnectionRule].self, from: data) else {
            return
        }
        self.rules = loaded
    }
}
