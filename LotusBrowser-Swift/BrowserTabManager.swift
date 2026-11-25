import Foundation
import WebKit
import Network
import Combine
import SwiftUI
import os

public final class LotusNavLogger: @unchecked Sendable {
    public static let shared = LotusNavLogger()
    private let logger = Logger(subsystem: "com.lotus.browser", category: "Navigation")
    private let logFileURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("lotus_nav.log")
    }()
    private let queue = DispatchQueue(label: "com.lotus.navlogger")
    
    public init() {
        if !FileManager.default.fileExists(atPath: logFileURL.path) {
            FileManager.default.createFile(atPath: logFileURL.path, contents: nil)
        }
    }
    
    public func log(_ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        let line = "[\(ts)] [LotusNav] \(message)\n"
        print(line, terminator: "")
        fflush(stdout)
        logger.notice("\(message, privacy: .public)")
        NSLog("[LotusNav] %@", message)
        
        queue.async { [logFileURL] in
            if let data = line.data(using: .utf8),
               let handle = try? FileHandle(forWritingTo: logFileURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            }
        }
    }
}

public func LotusLog(_ msg: String) {
    LotusNavLogger.shared.log(msg)
}

// MARK: - MODELS FOR WEB BROWSING

public enum AppTab: String, CaseIterable, Identifiable {
    case browser = "Web Browser"
    case downloader = "Downloader"
    case library = "Media Library"
    case bookmarks = "Bookmarks & Favorites"
    case history = "History"
    case connections = "Connections"
    
    public var id: String { rawValue }
    
    public var iconName: String {
        switch self {
        case .browser: return "safari.fill"
        case .downloader: return "arrow.down.circle.fill"
        case .library: return "film.stack"
        case .bookmarks: return "star.fill"
        case .history: return "clock.arrow.circlepath"
        case .connections: return "point.3.connected.trianglepath.dotted"
        }
    }
}

public struct DetectedVideo: Identifiable, Hashable {
    public let id: String
    public let url: String
    public let title: String
    public let type: String
    
    public init(id: String = UUID().uuidString, url: String, title: String, type: String = "Video") {
        self.id = id
        self.url = url
        self.title = title
        self.type = type
    }
}

public struct BookmarkItem: Identifiable, Codable, Hashable {
    public let id: UUID
    public var title: String
    public var url: String
    public var isFavorite: Bool
    public var folder: String
    public var favicon: String?
    public let dateAdded: Date
    
    public init(id: UUID = UUID(), title: String, url: String, isFavorite: Bool = true, folder: String = "Bookmarks Bar", favicon: String? = nil, dateAdded: Date = Date()) {
        self.id = id
        self.title = title
        self.url = url
        self.isFavorite = isFavorite
        self.folder = folder
        self.favicon = favicon
        self.dateAdded = dateAdded
    }
    
    enum CodingKeys: String, CodingKey {
        case id, title, url, isFavorite, folder, favicon, dateAdded
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        self.folder = try container.decodeIfPresent(String.self, forKey: .folder) ?? "Bookmarks Bar"
        self.favicon = try container.decodeIfPresent(String.self, forKey: .favicon)
        self.dateAdded = try container.decodeIfPresent(Date.self, forKey: .dateAdded) ?? Date()
    }
}

public struct WebHistoryItem: Identifiable, Codable, Hashable {
    public let id: UUID
    public let title: String
    public let url: String
    public let dateVisited: Date
    public var visitedAt: Date { dateVisited }
    
    public init(id: UUID = UUID(), title: String, url: String, dateVisited: Date = Date()) {
        self.id = id
        self.title = title
        self.url = url
        self.dateVisited = dateVisited
    }
}

public enum SearchEngine: String, CaseIterable, Identifiable, Codable {
    case google = "Google"
    case duckduckgo = "DuckDuckGo"
    case brave = "Brave"
    case bing = "Bing"
    
    public var id: String { rawValue }
    
    public var homeURL: String {
        switch self {
        case .google:
            return "https://www.google.com"
        case .duckduckgo:
            return "https://duckduckgo.com"
        case .brave:
            return "https://search.brave.com"
        case .bing:
            return "https://www.bing.com"
        }
    }
    
    public func searchURL(for query: String) -> String {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        switch self {
        case .google:
            return "https://www.google.com/search?q=\(encoded)"
        case .duckduckgo:
            return "https://duckduckgo.com/?q=\(encoded)&t=h_&ia=web"
        case .brave:
            return "https://search.brave.com/search?q=\(encoded)"
        case .bing:
            return "https://www.bing.com/search?q=\(encoded)"
        }
    }
}

@MainActor
public final class BrowserTabItem: Identifiable, ObservableObject, @unchecked Sendable {
    public let id: UUID
    @Published public var title: String
    @Published public var urlInput: String
    @Published public var pendingURL: String? = nil
    @Published public var committedURL: String
    
    public var currentURL: String {
        get { committedURL }
        set { committedURL = newValue }
    }
    @Published public var canGoBack: Bool = false
    @Published public var canGoForward: Bool = false
    @Published public var isLoading: Bool = false
    @Published public var progress: Double = 0.0
    @Published public var detectedVideos: [DetectedVideo] = []
    @Published public var discoveredMediaItems: [DiscoveredMediaItem] = []
    
    // Per-Tab Isolated SOCKS5 WireGuard Tunnel Assignment
    @Published public var assignedPort: Int? = nil // nil = Follow Main VPN; specific port = pinned; 0 = Direct ISP
    @Published public var assignedName: String = "Auto (Main VPN)"
    @Published public var tunnelNotice: String? = nil
    @Published public var isPinned: Bool = false
    @Published public var isMuted: Bool = false
    @Published public var isPrivate: Bool = false
    @Published public var isPlayingAudio: Bool = false
    @Published public var pageZoom: Double = 1.0
    @Published public var isFindInPageVisible: Bool = false
    @Published public var findQuery: String = ""
    @Published public var findMatchFound: Bool? = nil
    @Published public var assignedTunnelConfName: String? = nil
    
    public var currentBoundPort: Int? = nil
    public var navigationGeneration: Int = 0
    public var dynamicScanCount: Int = 0
    public var lastScanDate: Date? = nil
    
    public var webView: WKWebView?
    
    public var isHomePage: Bool {
        if let pending = pendingURL {
            return pending.lowercased() == "lotus://home" || pending.lowercased() == "about:blank"
        }
        return committedURL.isEmpty || committedURL == "about:blank" || committedURL == "lotus://home"
    }
    
    public var currentHost: String? {
        let urlStr = committedURL.isEmpty ? pendingURL : committedURL
        guard let s = urlStr, let u = URL(string: s), let h = u.host else { return nil }
        return h.lowercased().replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
    }
    
    public init(id: UUID = UUID(), title: String = "Google", url: String = "https://www.google.com", isPrivate: Bool = false, isPinned: Bool = false, assignedConfName: String? = nil) {
        self.id = id
        self.title = title
        self.urlInput = url
        self.committedURL = url
        self.pendingURL = nil
        self.isPrivate = isPrivate
        self.isPinned = isPinned
        self.assignedTunnelConfName = assignedConfName
    }
    
    @MainActor
    public func setMuted(_ muted: Bool) {
        self.isMuted = muted
        guard let webView = self.webView else { return }
        let js = """
        (function(m) {
            document.querySelectorAll('video, audio').forEach(function(el) {
                el.muted = m;
            });
            return true;
        })(\(muted ? "true" : "false"));
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
    
    @MainActor
    public func findInPage(query: String, backwards: Bool = false) {
        guard let webView = self.webView else { return }
        self.findQuery = query
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            self.findMatchFound = nil
            return
        }
        let config = WKFindConfiguration()
        config.backwards = backwards
        config.wraps = true
        config.caseSensitive = false
        webView.find(clean, configuration: config) { [weak self] result in
            self?.findMatchFound = result.matchFound
        }
    }
    
    @MainActor
    public func closeFindInPage() {
        self.isFindInPageVisible = false
        self.findQuery = ""
        self.findMatchFound = nil
        self.webView?.evaluateJavaScript("window.getSelection()?.removeAllRanges()", completionHandler: nil)
    }
    
    @MainActor
    public func zoomIn() {
        pageZoom = min(3.0, ((pageZoom + 0.1) * 10).rounded() / 10)
        applyZoom()
    }
    
    @MainActor
    public func zoomOut() {
        pageZoom = max(0.5, ((pageZoom - 0.1) * 10).rounded() / 10)
        applyZoom()
    }
    
    @MainActor
    public func resetZoom() {
        pageZoom = 1.0
        applyZoom()
    }
    
    @MainActor
    public func applyZoom() {
        webView?.pageZoom = CGFloat(pageZoom)
    }
    
    public func effectivePort(for url: String? = nil, primaryPort: Int) -> Int {
        let target = url ?? pendingURL ?? committedURL
        let (port, _, _) = SiteRulesManager.shared.resolveRoute(
            tabOverridePort: assignedPort,
            tabOverrideName: assignedName,
            url: target,
            defaultPort: primaryPort,
            defaultName: "Default"
        )
        return port
    }
    
    public func effectiveRouteName(for url: String? = nil, primaryName: String) -> String {
        let target = url ?? pendingURL ?? committedURL
        let (_, name, _) = SiteRulesManager.shared.resolveRoute(
            tabOverridePort: assignedPort,
            tabOverrideName: assignedName,
            url: target,
            defaultPort: 0,
            defaultName: primaryName
        )
        return name
    }
    
    public func effectiveRoute(for url: String? = nil, primaryPort: Int, primaryName: String) -> (port: Int, name: String, reason: RouteReason) {
        let target = url ?? pendingURL ?? committedURL
        return SiteRulesManager.shared.resolveRoute(
            tabOverridePort: assignedPort,
            tabOverrideName: assignedName,
            url: target,
            defaultPort: primaryPort,
            defaultName: primaryName
        )
    }
    
    @MainActor
    public func applyRoute(for url: String? = nil, primaryPort: Int) {
        let port = effectivePort(for: url, primaryPort: primaryPort)
        applyProxyPort(port)
    }
    
    @MainActor
    public func applyProxyPort(_ targetPort: Int) {
        guard currentBoundPort != targetPort else { return }
        LotusLog("Tab \(id) applyProxyPort: Changing port from \(String(describing: currentBoundPort)) to \(targetPort)")
        currentBoundPort = targetPort
        
        guard let webView = self.webView else { return }
        if #available(macOS 14.0, *) {
            let store = webView.configuration.websiteDataStore
            if targetPort > 0 {
                let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(integerLiteral: UInt16(targetPort)))
                store.proxyConfigurations = [ProxyConfiguration(socksv5Proxy: endpoint)]
            } else {
                store.proxyConfigurations = []
            }
        }
    }
}

// MARK: - LOTUS SHIELDS ARCHITECTURE
// LotusShields and LotusShieldsRuleConverter are implemented in
// LotusShieldsManager.swift, LotusShieldsRuleConverter.swift, and LotusShieldsDefaultRules.swift.

// MARK: - BROWSER TAB MANAGER

@MainActor
public final class BrowserTabManager: ObservableObject {
    public static let shared = BrowserTabManager()
    
    @Published public var tabs: [BrowserTabItem] = []
    @Published public var activeTabId: UUID
    @Published public var showDetectedSheet: Bool = false
    
    @Published public var showBookmarksBar: Bool {
        didSet {
            UserDefaults.standard.set(showBookmarksBar, forKey: "LotusShowBookmarksBar")
        }
    }
    
    @Published public var defaultSearchEngine: SearchEngine {
        didSet {
            UserDefaults.standard.set(defaultSearchEngine.rawValue, forKey: "LotusDefaultSearchEngine")
        }
    }
    
    @Published public var bookmarks: [BookmarkItem] = []
    @Published public var customFolders: [String] = []
    @Published public var webHistory: [WebHistoryItem] = []
    @Published public var tabSearchQuery: String = ""
    public var closedTabsStack: [(url: String, title: String, assignedPort: Int?, assignedName: String)] = []
    
    public var filteredTabs: [BrowserTabItem] {
        let q = tabSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            return tabs
        }
        return tabs.filter {
            $0.title.lowercased().contains(q) || $0.currentURL.lowercased().contains(q)
        }
    }
    
    private var bookmarksFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lotus_bookmarks.json")
    }
    
    private var webHistoryFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lotus_web_history.json")
    }
    
    public init() {
        let showBar = UserDefaults.standard.object(forKey: "LotusShowBookmarksBar") as? Bool ?? true
        self.showBookmarksBar = showBar
        let savedEngine = UserDefaults.standard.string(forKey: "LotusDefaultSearchEngine")
        let engine = SearchEngine(rawValue: savedEngine ?? "") ?? .google
        self.defaultSearchEngine = engine
        let initialTab = BrowserTabItem(title: "Lotus Home", url: "lotus://home")
        self.tabs = [initialTab]
        self.activeTabId = initialTab.id
        loadBookmarks()
        loadWebHistory()
        
        SiteRulesManager.shared.onRulesChanged = { [weak self] in
            self?.reapplyRoutesForAllTabs()
        }
    }
    
    public func reapplyRoutesForAllTabs(primaryPort: Int? = nil) {
        let port = primaryPort ?? ConnectionManager.shared.primaryPort
        for tab in tabs {
            tab.applyRoute(primaryPort: port)
        }
    }
    
    // MARK: - Owning Tab Lookup (Guarantees Background Tabs Never Mutate Active Tab)
    
    public func tab(for webView: WKWebView) -> BrowserTabItem? {
        tabs.first(where: { $0.webView === webView })
    }
    
    public var activeTab: BrowserTabItem {
        tabs.first(where: { $0.id == activeTabId }) ?? tabs[0]
    }
    
    @MainActor
    public func findInPage(query: String, backwards: Bool = false) {
        activeTab.findInPage(query: query, backwards: backwards)
    }
    
    @MainActor
    public func closeFindInPage() {
        activeTab.closeFindInPage()
    }
    
    public func createNewTab(url: String? = nil, isPrivate: Bool = false) {
        let target = url ?? "lotus://home"
        let title = url == nil ? (isPrivate ? "Private Tab" : "Lotus Home") : "New Tab"
        let newTab = BrowserTabItem(title: title, url: target, isPrivate: isPrivate)
        tabs.append(newTab)
        activeTabId = newTab.id
        if url != nil {
            navigate(tab: newTab, to: target)
        }
    }
    
    public func duplicateTab(tab: BrowserTabItem) {
        let newTab = BrowserTabItem(title: tab.title, url: tab.currentURL, isPrivate: tab.isPrivate)
        newTab.assignedPort = tab.assignedPort
        newTab.assignedName = tab.assignedName
        newTab.assignedTunnelConfName = tab.assignedTunnelConfName
        tabs.append(newTab)
        activeTabId = newTab.id
        navigate(tab: newTab, to: tab.currentURL)
    }
    
    public func closeOtherTabs(except tabId: UUID) {
        let toClose = tabs.filter { $0.id != tabId }
        for t in toClose {
            closedTabsStack.append((url: t.committedURL, title: t.title, assignedPort: t.assignedPort, assignedName: t.assignedName))
        }
        tabs.removeAll(where: { $0.id != tabId })
        activeTabId = tabId
    }
    
    public func nextTab() {
        guard tabs.count > 1, let curIdx = tabs.firstIndex(where: { $0.id == activeTabId }) else { return }
        let nextIdx = (curIdx + 1) % tabs.count
        activeTabId = tabs[nextIdx].id
    }
    
    public func previousTab() {
        guard tabs.count > 1, let curIdx = tabs.firstIndex(where: { $0.id == activeTabId }) else { return }
        let prevIdx = (curIdx - 1 + tabs.count) % tabs.count
        activeTabId = tabs[prevIdx].id
    }
    
    public func selectTab(at index: Int) {
        guard !tabs.isEmpty else { return }
        if index == 8 {
            // Cmd+9: select last tab
            if let last = tabs.last {
                activeTabId = last.id
            }
        } else if index >= 0 && index < tabs.count {
            activeTabId = tabs[index].id
        }
    }
    
    public func togglePin(tab: BrowserTabItem) {
        tab.isPinned.toggle()
        tabs.sort { (t1, t2) -> Bool in
            if t1.isPinned != t2.isPinned {
                return t1.isPinned && !t2.isPinned
            }
            return false
        }
    }
    
    public func reopenClosedTab() {
        guard let last = closedTabsStack.popLast() else { return }
        let newTab = BrowserTabItem(title: last.title, url: last.url)
        newTab.assignedPort = last.assignedPort
        newTab.assignedName = last.assignedName
        tabs.append(newTab)
        activeTabId = newTab.id
        navigate(tab: newTab, to: last.url)
    }
    
    /// Session behavior when changing a tab's tunnel:
    /// Re-binds the tab with a newly isolated WKWebsiteDataStore for the selected port.
    public func setTabTunnel(tab: BrowserTabItem, port: Int?, name: String, confName: String? = nil) {
        tab.assignedPort = port
        tab.assignedName = name
        if let cn = confName {
            tab.assignedTunnelConfName = cn
        }
        tab.applyRoute(primaryPort: ConnectionManager.shared.primaryPort)
        tab.tunnelNotice = "Session isolated to \(name)."
        tab.objectWillChange.send()
        objectWillChange.send()
    }
    
    public func closeTab(id: UUID) {
        guard tabs.count > 1 else {
            if let first = tabs.first {
                let home = "lotus://home"
                first.urlInput = ""
                first.title = "Lotus Home"
                navigate(tab: first, to: home)
            }
            return
        }
        
        if let idx = tabs.firstIndex(where: { $0.id == id }) {
            let closingTab = tabs[idx]
            closingTab.webView?.stopLoading()
            closingTab.webView = nil
            closedTabsStack.append((url: closingTab.committedURL, title: closingTab.title, assignedPort: closingTab.assignedPort, assignedName: closingTab.assignedName))
            tabs.remove(at: idx)
            if activeTabId == id {
                let nextIdx = max(0, idx - 1)
                activeTabId = tabs[nextIdx].id
            }
        }
    }
    
    public func navigate(tab: BrowserTabItem, to urlString: String) {
        var clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        
        if clean.lowercased() == "lotus://home" || clean.lowercased() == "about:blank" {
            tab.urlInput = ""
            tab.pendingURL = nil
            tab.committedURL = clean
            tab.title = clean.lowercased() == "lotus://home" ? "Lotus Home" : "New Tab"
            tab.webView?.load(URLRequest(url: URL(string: "about:blank")!))
            return
        }
        
        if clean.lowercased().hasPrefix("file://") {
            tab.urlInput = clean
            tab.pendingURL = clean
            let fileURL = URL(string: clean) ?? URL(fileURLWithPath: clean.replacingOccurrences(of: "file://", with: ""))
            tab.title = fileURL.lastPathComponent
            if let wv = tab.webView {
                wv.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
            }
            return
        }
        
        if !clean.lowercased().hasPrefix("http://") && !clean.lowercased().hasPrefix("https://") {
            if clean.contains(".") && !clean.contains(" ") {
                clean = "https://" + clean
            } else {
                clean = defaultSearchEngine.searchURL(for: clean)
            }
        } else if clean.contains(" ") {
            clean = defaultSearchEngine.searchURL(for: clean)
        }
        
        let wvDesc = tab.webView != nil ? "\(ObjectIdentifier(tab.webView!))" : "nil"
        LotusLog("navigate: tab=\(tab.id) webView=\(wvDesc) urlInput='\(clean)' committedURL='\(tab.committedURL)'")
        
        tab.urlInput = clean
        tab.pendingURL = clean
        // CRITICAL: Do NOT mutate tab.committedURL or tab.currentURL here!
        tab.navigationGeneration += 1
        tab.dynamicScanCount = 0
        tab.discoveredMediaItems.removeAll()
        tab.detectedVideos.removeAll()
        
        let primaryPort = ConnectionManager.shared.primaryPort
        let targetPort = tab.effectivePort(for: clean, primaryPort: primaryPort)
        if tab.currentBoundPort != targetPort {
            LotusLog("navigate: resolving route for \(clean): switching port from \(String(describing: tab.currentBoundPort)) to \(targetPort)")
            tab.applyProxyPort(targetPort)
        }
        
        guard let targetURL = URL(string: clean) ?? URL(string: clean.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "") else {
            LotusLog("navigate: invalid URL: \(clean)")
            return
        }
        
        let navGen = tab.navigationGeneration
        Task { @MainActor in
            if LotusShields.shared.shieldsEnabled && LotusShields.shared.compiledRuleList == nil {
                _ = await LotusShields.shared.ensureReady(timeoutSeconds: 2.0)
            }
            guard tab.navigationGeneration == navGen else { return }
            
            if let wv = tab.webView {
                let nav = wv.load(URLRequest(url: targetURL))
                let navDesc = nav != nil ? "\(ObjectIdentifier(nav!))" : "nil"
                LotusLog("navigate: wv.load initiated for \(clean), WKNavigation=\(navDesc)")
            } else {
                LotusLog("navigate: tab.webView is nil; load deferred until updateNSView")
            }
        }
    }
    
    // MARK: - Media Detection
    
    public func scanForVideos(tab: BrowserTabItem) {
        MediaDiscoveryManager.shared.performScan(tab: tab)
    }
    
    private func legacyScanForVideos(tab: BrowserTabItem) {
        guard let webView = tab.webView else { return }
        
        let js = """
        (function() {
            var items = [];
            var seen = {};
            
            function add(u, t, type) {
                if (!u || typeof u !== 'string') return;
                var s = u.trim();
                if (s.indexOf('blob:') === 0 || s.indexOf('data:') === 0) return;
                if (!seen[s] && (s.indexOf('http://') === 0 || s.indexOf('https://') === 0)) {
                    seen[s] = true;
                    items.push({ url: s, title: (t || s).substring(0, 100), type: type });
                }
            }
            
            var curUrl = window.location.href;
            if (curUrl.indexOf('/video-') !== -1 || curUrl.indexOf('/video/') !== -1 || curUrl.indexOf('watch?v=') !== -1) {
                add(curUrl, document.title || 'Current Video', 'Current Video');
            }
            
            var videos = document.getElementsByTagName('video');
            for (var i = 0; i < videos.length; i++) {
                var v = videos[i];
                if (v.src) add(v.src, 'HTML5 Video Stream', 'Stream Source');
                if (v.currentSrc) add(v.currentSrc, 'HTML5 Current Stream', 'Stream Source');
            }
            
            var sources = document.getElementsByTagName('source');
            for (var j = 0; j < sources.length; j++) {
                if (sources[j].src) add(sources[j].src, 'Source Element Stream', 'Stream Source');
            }
            
            var anchors = document.getElementsByTagName('a');
            for (var k = 0; k < anchors.length; k++) {
                var a = anchors[k];
                var h = a.href;
                if (!h) continue;
                if (h.match(/\\.(mp4|webm|m3u8|mov)(\\?.*)?$/i)) {
                    add(h, a.innerText.trim() || 'Direct Video File', 'Direct File');
                } else if (h.match(/\\/video-[A-Za-z0-9_-]+\\//i) || h.match(/eporner\\.com\\/video-/i)) {
                    add(h, a.innerText.trim() || a.getAttribute('title') || 'Video Page', 'Video Link');
                }
            }
            return items;
        })();
        """
        
        webView.evaluateJavaScript(js) { [weak tab] result, error in
            Task { @MainActor in
                guard let tab = tab else { return }
                var detected: [DetectedVideo] = []
                if let list = result as? [[String: Any]] {
                    for item in list {
                        if let u = item["url"] as? String {
                            let title = (item["title"] as? String) ?? u
                            let type = (item["type"] as? String) ?? "Video"
                            detected.append(DetectedVideo(id: UUID().uuidString, url: u, title: title, type: type))
                        }
                    }
                }
                
                let pageUrl = webView.url?.absoluteString ?? ""
                if (pageUrl.contains("/video-") || pageUrl.contains("watch?v=")) && !detected.contains(where: { $0.url == pageUrl }) {
                    detected.insert(DetectedVideo(id: UUID().uuidString, url: pageUrl, title: webView.title ?? "Current Video", type: "Current Video"), at: 0)
                }
                
                tab.detectedVideos = detected
            }
        }
    }
    
    // MARK: - Bookmarks & History
    
    public func isBookmarked(url: String) -> Bool {
        bookmarks.contains(where: { $0.url == url })
    }
    
    public func toggleBookmark(title: String, url: String, folder: String = "Bookmarks Bar", favicon: String? = nil) {
        if let idx = bookmarks.firstIndex(where: { $0.url == url }) {
            bookmarks.remove(at: idx)
        } else {
            let item = BookmarkItem(title: title.isEmpty ? url : title, url: url, isFavorite: true, folder: folder, favicon: favicon)
            bookmarks.insert(item, at: 0)
        }
        saveBookmarks()
    }
    
    public func addBookmark(title: String, url: String, isFavorite: Bool = true, folder: String = "Bookmarks Bar", favicon: String? = nil) {
        if !bookmarks.contains(where: { $0.url == url }) {
            bookmarks.insert(BookmarkItem(title: title.isEmpty ? url : title, url: url, isFavorite: isFavorite, folder: folder, favicon: favicon), at: 0)
            saveBookmarks()
        }
    }
    
    public func removeBookmark(id: UUID) {
        bookmarks.removeAll(where: { $0.id == id })
        saveBookmarks()
    }
    
    // MARK: - Folder Management
    
    public func allFolders() -> [String] {
        var set = Set<String>()
        set.insert("Bookmarks Bar")
        for b in bookmarks {
            let f = b.folder.trimmingCharacters(in: .whitespacesAndNewlines)
            if !f.isEmpty {
                let parts = f.components(separatedBy: " / ")
                var current = ""
                for p in parts {
                    current = current.isEmpty ? p : "\(current) / \(p)"
                    set.insert(current)
                }
            }
        }
        for cf in customFolders {
            set.insert(cf)
        }
        return Array(set).sorted()
    }
    
    public func immediateSubfolders(of parent: String) -> [String] {
        let cleanParent = parent.trimmingCharacters(in: .whitespacesAndNewlines)
        var subs = Set<String>()
        for f in allFolders() {
            if cleanParent.isEmpty {
                let firstComp = f.components(separatedBy: " / ").first ?? f
                subs.insert(firstComp)
            } else if f.hasPrefix(cleanParent + " / ") {
                let remainder = String(f.dropFirst((cleanParent + " / ").count))
                let nextComp = remainder.components(separatedBy: " / ").first ?? remainder
                subs.insert("\(cleanParent) / \(nextComp)")
            }
        }
        return Array(subs).sorted()
    }
    
    public func bookmarks(in folder: String) -> [BookmarkItem] {
        bookmarks.filter { $0.folder == folder }
    }
    
    public func createFolder(named name: String, in parent: String = "") {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        let fullPath = parent.isEmpty ? cleanName : "\(parent) / \(cleanName)"
        if !customFolders.contains(fullPath) {
            customFolders.append(fullPath)
            saveBookmarks()
        }
    }
    
    public func moveBookmark(id: UUID, to folder: String) {
        if let idx = bookmarks.firstIndex(where: { $0.id == id }) {
            bookmarks[idx].folder = folder
            saveBookmarks()
        }
    }
    
    public func deleteFolder(_ folderPath: String) {
        bookmarks.removeAll(where: { $0.folder == folderPath || $0.folder.hasPrefix(folderPath + " / ") })
        customFolders.removeAll(where: { $0 == folderPath || $0.hasPrefix(folderPath + " / ") })
        saveBookmarks()
    }
    
    public func recordBrowsingHistory(title: String, url: String, tab: BrowserTabItem? = nil) {
        guard !url.isEmpty && url != "about:blank" else { return }
        if let tab = tab, tab.isPrivate {
            return
        }
        if let first = webHistory.first, first.url == url {
            return
        }
        webHistory.insert(WebHistoryItem(title: title.isEmpty ? url : title, url: url), at: 0)
        if webHistory.count > 500 {
            webHistory = Array(webHistory.prefix(500))
        }
        saveWebHistory()
    }
    
    public func clearBrowsingHistory() {
        webHistory.removeAll()
        saveWebHistory()
    }
    
    public func removeWebHistory(id: UUID) {
        webHistory.removeAll(where: { $0.id == id })
        saveWebHistory()
    }
    
    public func importBookmarkItems(_ items: [ImportedBookmarkItem], skipDuplicates: Bool) {
        var existingURLs = Set(bookmarks.map { $0.url })
        for item in items {
            if skipDuplicates && existingURLs.contains(item.url) {
                continue
            }
            bookmarks.append(BookmarkItem(
                title: item.title,
                url: item.url,
                isFavorite: false,
                folder: item.folderPath.isEmpty ? "Bookmarks Bar" : item.folderPath,
                favicon: item.favicon,
                dateAdded: item.dateAdded
            ))
            existingURLs.insert(item.url)
        }
        saveBookmarks()
    }
    
    public func importHistoryEntries(_ entries: [ImportedHistoryEntry]) {
        var existingKeys = Set(webHistory.map { "\($0.url)_\(Int($0.dateVisited.timeIntervalSince1970))" })
        var newItems: [WebHistoryItem] = []
        for e in entries {
            let key = "\(e.url)_\(Int(e.visitedAt.timeIntervalSince1970))"
            if !existingKeys.contains(key) {
                existingKeys.insert(key)
                newItems.append(WebHistoryItem(title: e.title, url: e.url, dateVisited: e.visitedAt))
            }
        }
        webHistory.append(contentsOf: newItems)
        webHistory.sort { $0.dateVisited > $1.dateVisited }
        if webHistory.count > 5000 {
            webHistory = Array(webHistory.prefix(5000))
        }
        saveWebHistory()
    }
    
    private func loadBookmarks() {
        if let data = try? Data(contentsOf: bookmarksFile),
           let items = try? JSONDecoder().decode([BookmarkItem].self, from: data) {
            self.bookmarks = items
        } else {
            self.bookmarks = []
        }
        importFromDownloadsBookmarksIfNeeded()
    }
    
    public func importFromDownloadsBookmarksIfNeeded() {
        let downloadsFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/bookmarks_10_17_26.html")
        guard FileManager.default.fileExists(atPath: downloadsFile.path) else { return }
        let needsEnrichment = bookmarks.isEmpty || !bookmarks.contains(where: { $0.favicon != nil || $0.folder != "Bookmarks Bar" })
        if needsEnrichment {
            if let html = try? String(contentsOf: downloadsFile, encoding: .utf8) {
                let preview = BookmarkSyncManager.shared.parseNetscapeHTML(content: html, existingURLs: [])
                if !preview.items.isEmpty {
                    self.bookmarks = preview.items.map {
                        BookmarkItem(
                            title: $0.title,
                            url: $0.url,
                            isFavorite: false,
                            folder: $0.folderPath.isEmpty ? "Bookmarks Bar" : $0.folderPath,
                            favicon: $0.favicon,
                            dateAdded: $0.dateAdded
                        )
                    }
                    saveBookmarks()
                }
            }
        }
    }
    
    private func saveBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarks) {
            try? data.write(to: bookmarksFile)
        }
    }
    
    private func loadWebHistory() {
        if let data = try? Data(contentsOf: webHistoryFile),
           let items = try? JSONDecoder().decode([WebHistoryItem].self, from: data) {
            self.webHistory = items
        }
    }
    
    private func saveWebHistory() {
        if let data = try? JSONEncoder().encode(webHistory) {
            try? data.write(to: webHistoryFile)
        }
    }
}
