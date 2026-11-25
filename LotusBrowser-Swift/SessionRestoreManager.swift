import Foundation
import Combine

public struct PersistedTabItem: Codable {
    public let id: UUID
    public let url: String
    public let title: String
    public let isPinned: Bool
    public let assignedTunnelConfName: String?
    public let assignedName: String
    
    public init(id: UUID, url: String, title: String, isPinned: Bool, assignedTunnelConfName: String?, assignedName: String) {
        self.id = id
        self.url = url
        self.title = title
        self.isPinned = isPinned
        self.assignedTunnelConfName = assignedTunnelConfName
        self.assignedName = assignedName
    }
}

public struct PersistedSession: Codable {
    public let activeTabId: UUID
    public let tabs: [PersistedTabItem]
    public let savedAt: Date
    
    public init(activeTabId: UUID, tabs: [PersistedTabItem], savedAt: Date = Date()) {
        self.activeTabId = activeTabId
        self.tabs = tabs
        self.savedAt = savedAt
    }
}

@MainActor
public final class SessionRestoreManager {
    public static let shared = SessionRestoreManager()
    
    private var sessionFile: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("LotusBrowser", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("lotus_session.json")
    }
    
    private init() {}
    
    // MARK: - Save Session
    
    public func saveSession(tabManager: BrowserTabManager) {
        // Exclude private tabs strictly from session persistence!
        let nonPrivateTabs = tabManager.tabs.filter { !$0.isPrivate }
        guard !nonPrivateTabs.isEmpty else { return }
        
        let persistedTabs = nonPrivateTabs.map { tab in
            PersistedTabItem(
                id: tab.id,
                url: tab.committedURL.isEmpty ? tab.urlInput : tab.committedURL,
                title: tab.title,
                isPinned: tab.isPinned,
                assignedTunnelConfName: tab.assignedTunnelConfName,
                assignedName: tab.assignedName
            )
        }
        
        let activeId = tabManager.activeTab.isPrivate ? (nonPrivateTabs.first?.id ?? tabManager.activeTabId) : tabManager.activeTabId
        let session = PersistedSession(activeTabId: activeId, tabs: persistedTabs)
        
        if let data = try? JSONEncoder().encode(session) {
            try? data.write(to: sessionFile, options: .atomic)
        }
    }
    
    public func saveCurrentSession(tabManager: BrowserTabManager) {
        saveSession(tabManager: tabManager)
    }
    
    // MARK: - Restore Session
    
    @discardableResult
    public func restoreSession(tabManager: BrowserTabManager, connectionManager: ConnectionManager) -> Bool {
        guard FileManager.default.fileExists(atPath: sessionFile.path),
              let data = try? Data(contentsOf: sessionFile),
              let session = try? JSONDecoder().decode(PersistedSession.self, from: data),
              !session.tabs.isEmpty else {
            return false
        }
        
        LotusLog("SessionRestore: Restoring \(session.tabs.count) tabs from saved session.")
        var restoredTabs: [BrowserTabItem] = []
        
        for item in session.tabs {
            let tab = BrowserTabItem(
                id: item.id,
                title: item.title,
                url: item.url,
                isPrivate: false,
                isPinned: item.isPinned,
                assignedConfName: item.assignedTunnelConfName
            )
            tab.assignedName = item.assignedName
            
            // Stable Tunnel Identity Resolution:
            // Match by stable confName rather than assuming an ephemeral port survived restart
            if let confName = item.assignedTunnelConfName {
                if let matchedTunnel = connectionManager.activeTunnels.first(where: { $0.confName == confName && $0.isOnline }) {
                    tab.assignedPort = matchedTunnel.port
                    tab.assignedName = matchedTunnel.confName
                } else {
                    // Mark as waiting for tunnel route to become verified online
                    tab.tunnelNotice = "Waiting for tunnel '\(confName)' to establish..."
                    tab.assignedPort = nil
                }
            }
            
            restoredTabs.append(tab)
        }
        
        tabManager.tabs = restoredTabs
        tabManager.activeTabId = session.activeTabId
        
        // Initial navigation for active tab
        if let active = tabManager.tabs.first(where: { $0.id == tabManager.activeTabId }) {
            tabManager.navigate(tab: active, to: active.urlInput)
        }
        
        return true
    }
    
    // MARK: - Re-check Routes When Tunnels Come Online
    
    public func reconnectWaitingTabs(tabManager: BrowserTabManager, connectionManager: ConnectionManager) {
        for tab in tabManager.tabs where tab.assignedTunnelConfName != nil && tab.assignedPort == nil {
            if let confName = tab.assignedTunnelConfName,
               let matched = connectionManager.activeTunnels.first(where: { $0.confName == confName && $0.isOnline }) {
                tab.assignedPort = matched.port
                tab.assignedName = matched.confName
                tab.tunnelNotice = nil
                tab.applyRoute(primaryPort: connectionManager.primaryPort)
                tabManager.navigate(tab: tab, to: tab.currentURL)
            }
        }
    }
}
