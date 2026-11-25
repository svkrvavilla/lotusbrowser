// ========================================================
// LOTUS SHIELDS: SECURE WEBKIT CONTENT BLOCKER MANAGER
// ========================================================
// Production-grade ad & tracker protection engine:
// - Native WebKit WKContentRuleList compilation & lifecycle
// - Hostname-bounded network blocking & cosmetic hiding
// - Safe JSON-encoded fallback scriptlet injection
// - Cold startup race prevention & atomic rule updates
// - Per-site exceptions & truthful status reporting
// - Full compatibility with SOCKS5 multi-tunnel routing
// ========================================================

import Foundation
import WebKit
import CryptoKit
import SwiftUI

@MainActor
public final class LotusShields: NSObject, ObservableObject, WKScriptMessageHandler {
    public static let shared = LotusShields()
    
    public enum ShieldsStatus: Equatable, Sendable {
        case loading(String)
        case ready(rules: Int, date: Date, identifier: String)
        case disabled
        case failed(String)
        
        public var title: String {
            switch self {
            case .loading(let msg): return "Compiling (\(msg))"
            case .ready(let rules, _, _): return "Ready (\(rules) rules)"
            case .disabled: return "Disabled"
            case .failed(let err): return "Failed: \(err)"
            }
        }
    }
    
    // MARK: - Published Properties
    
    @Published public var shieldsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(shieldsEnabled, forKey: "LotusShieldsEnabled")
            if !shieldsEnabled {
                status = .disabled
            } else if compiledRuleList != nil {
                status = .ready(rules: activeRuleCount, date: lastUpdated ?? Date(), identifier: activeIdentifier)
            } else {
                lookupOrCompileRules()
            }
            applyToAll()
        }
    }
    
    @Published public private(set) var status: ShieldsStatus = .loading("Initializing...")
    @Published public private(set) var activeRuleCount: Int = 0
    @Published public private(set) var skippedRuleCount: Int = 0
    @Published public private(set) var activeFilterVersion: String = LotusShieldsDefaultRules.filterVersion
    @Published public private(set) var lastUpdated: Date?
    @Published public var blockedCount: Int = 0 // Measured: Navigation & Popups intercepted
    @Published public var siteExceptions: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(siteExceptions), forKey: "LotusShieldsSiteExceptions")
            applyToAll()
        }
    }
    
    public private(set) var compiledRuleList: WKContentRuleList?
    private var activeIdentifier: String = ""
    private var isCompiling: Bool = false
    
    // Controlled diagnostic switches to isolate layers (Phase 5)
    @Published public var networkBlockingEnabled: Bool = true {
        didSet { applyToAll() }
    }
    @Published public var cosmeticFilteringEnabled: Bool = true {
        didSet { applyToAll() }
    }
    @Published public var glassStylingEnabled: Bool = true
    
    // Weak references to registered WKUserContentControllers and their associated tabs
    private let registeredControllers = NSHashTable<WKUserContentController>.weakObjects()
    private let tabByController = NSMapTable<WKUserContentController, BrowserTabItem>.weakToWeakObjects()
    private let attachedIdentifierByController = NSMapTable<WKUserContentController, NSString>.weakToStrongObjects()
    
    // MARK: - Ad Domains for Fast-Path Navigation & Popup Interception
    
    private let knownAdHosts: Set<String> = [
        "doubleclick.net", "googleadservices.com", "googlesyndication.com",
        "adservice.google.com", "pagead2.googlesyndication.com", "tpc.googlesyndication.com",
        "adnxs.com", "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
        "rubiconproject.com", "pubmatic.com", "openx.net", "casalemedia.com",
        "advertising.com", "adroll.com", "smartadserver.com", "popads.net",
        "popcash.net", "propellerads.com", "adsterra.com", "clickadu.com",
        "exoclick.com", "syndication.exoclick.com", "trafficjunky.com",
        "juicyads.com", "magsrv.com", "a.magsrv.com", "s.magsrv.com",
        "syndication.magsrv.com", "creative.magsrv.com", "zeroredirect.com",
        "ad-delivery.net", "trafficfactory.biz", "plugrush.com", "tsyndicate.com",
        "etahub.com", "realsrv.com", "ptgncdn.com", "rtmark.net", "wpmob.com",
        "ero-advertising.com", "adxpansion.com", "bngpt.com", "bongacams.com",
        "bongacash.com", "camsoda.com", "chaturbate.com", "stripchat.com",
        "livejasmin.com", "google-analytics.com", "static.hotjar.com", "clarity.ms"
    ]
    
    // MARK: - Conservative Cosmetic CSS (Destructive selectors like .sponsor, .chat-widget removed)
    
    public let shieldsCss: String = """
    .adsbygoogle, ins.adsbygoogle,
    [id^="google_ads_iframe"], [id^="div-gpt-ad"],
    iframe[src*="doubleclick.net"], iframe[src*="googlesyndication.com"],
    iframe[src*="magsrv"], iframe[src*="exoclick"], iframe[src*="trafficjunky"],
    iframe[src*="juicyads"], iframe[src*="popads"], iframe[src*="tsyndicate"],
    iframe[src*="adsterra"], iframe[src*="realsrv"], iframe[src*="rtmark"],
    #taboola-below-article-thumbnails, .trc_related_container, .OUTBRAIN,
    [data-ad-slot], [data-ad-client], #a-ads,
    .ad-banner, .banner-ad, div[class*="ad-container"],
    .video-ad, .ad-overlay, #movieplayer-box-adv,
    #deskadmiddle, #ifdeskadmiddle, #footadframe, #adstripe, #adinhead {
        display: none !important;
        visibility: hidden !important;
        height: 0px !important;
        width: 0px !important;
        opacity: 0 !important;
        pointer-events: none !important;
    }
    """
    
    // MARK: - Initialization & Lifecycle
    
    private override init() {
        self.shieldsEnabled = UserDefaults.standard.object(forKey: "LotusShieldsEnabled") as? Bool ?? true
        let savedExceptions = UserDefaults.standard.stringArray(forKey: "LotusShieldsSiteExceptions") ?? []
        self.siteExceptions = Set(savedExceptions)
        super.init()
        
        if shieldsEnabled {
            lookupOrCompileRules()
        } else {
            status = .disabled
        }
    }
    
    /// Pre-warms or awaits rule readiness before page load to eliminate cold startup races
    public func ensureReady(timeoutSeconds: Double = 3.0) async -> Bool {
        if compiledRuleList != nil { return true }
        if !shieldsEnabled { return true }
        if case .failed = status { return false }
        
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if compiledRuleList != nil { return true }
            if case .failed = status { return false }
            try? await Task.sleep(nanoseconds: 50_000_000) // 50ms
        }
        return compiledRuleList != nil
    }
    
    public func lookupOrCompileRules() {
        guard shieldsEnabled else {
            status = .disabled
            return
        }
        guard !isCompiling else { return }
        
        let converter = LotusShieldsRuleConverter()
        let result = converter.convert(LotusShieldsDefaultRules.rawRules)
        self.activeRuleCount = result.rules.count
        self.skippedRuleCount = result.skippedCount
        
        guard let jsonString = try? result.encodedJSON() else {
            self.status = .failed("Failed to serialize rule list into JSON")
            return
        }
        
        let digest = SHA256.hash(data: Data(jsonString.utf8)).compactMap { String(format: "%02x", $0) }.joined()
        let identifier = "lotus-shields-v\(LotusShieldsRuleConverter.version)-\(digest.prefix(16))"
        self.activeIdentifier = identifier
        
        guard let store = WKContentRuleListStore.default() else {
            self.status = .failed("WebKit Content Rule List Store unavailable")
            return
        }
        
        self.status = .loading("Checking cache...")
        
        store.lookUpContentRuleList(forIdentifier: identifier) { [weak self] list, error in
            Task { @MainActor in
                guard let self = self else { return }
                if let list = list {
                    self.compiledRuleList = list
                    self.lastUpdated = Date()
                    self.status = .ready(rules: result.rules.count, date: Date(), identifier: identifier)
                    self.applyToAll()
                } else {
                    self.compileRuleJSON(jsonString, identifier: identifier, ruleCount: result.rules.count)
                }
            }
        }
    }
    
    private func compileRuleJSON(_ jsonString: String, identifier: String, ruleCount: Int) {
        guard let store = WKContentRuleListStore.default() else {
            self.status = .failed("WebKit Content Rule List Store unavailable")
            return
        }
        
        self.isCompiling = true
        self.status = .loading("Compiling \(ruleCount) rules...")
        
        store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: jsonString) { [weak self] list, error in
            Task { @MainActor in
                guard let self = self else { return }
                self.isCompiling = false
                
                if let list = list {
                    self.compiledRuleList = list
                    self.lastUpdated = Date()
                    self.status = .ready(rules: ruleCount, date: Date(), identifier: identifier)
                    self.applyToAll()
                    LotusLog("[LotusShields] Successfully compiled and cached \(ruleCount) rules (\(identifier))")
                } else {
                    let errMsg = error?.localizedDescription ?? "Unknown compilation failure"
                    LotusLog("[LotusShields] Compilation error: \(errMsg)")
                    // CRITICAL: If we already have working rules, RETAIN them rather than dropping protection!
                    if self.compiledRuleList != nil {
                        self.status = .failed("Update failed: \(errMsg) (retaining last working rules)")
                    } else {
                        self.status = .failed("Compilation failed: \(errMsg)")
                    }
                }
            }
        }
    }
    
    /// Manual retry action if compilation previously failed
    public func retryCompilation() {
        self.lookupOrCompileRules()
    }
    
    // MARK: - Controller Registration & Dynamic Rules Binding
    
    /// Registers a WKUserContentController and instantly applies the current rule state.
    /// Weak tracking guarantees normal and private browsing controllers are updated
    /// without retaining or persisting private session resources.
    public func register(_ controller: WKUserContentController, for tab: BrowserTabItem?) {
        registeredControllers.add(controller)
        if let tab = tab {
            tabByController.setObject(tab, forKey: controller)
        }
        apply(to: controller, for: tab)
    }
    
    /// Re-evaluates content rules on all currently open tabs
    public func applyToAll() {
        for controller in registeredControllers.allObjects {
            let tab = tabByController.object(forKey: controller)
            apply(to: controller, for: tab)
            if let webView = tab?.webView {
                let tabUrl = tab?.committedURL ?? tab?.currentURL
                updateLiveCosmeticShields(in: webView, active: isShieldsActive(for: tabUrl))
            }
        }
    }
    
    /// Applies or removes content blocking rules on a specific controller
    public func apply(to controller: WKUserContentController, for tab: BrowserTabItem?) {
        let tabUrl = tab?.committedURL ?? tab?.currentURL
        apply(to: controller, forDestinationURL: tabUrl)
        if let webView = tab?.webView {
            updateLiveCosmeticShields(in: webView, active: isShieldsActive(for: tabUrl))
        }
    }
    
    public func apply(to controller: WKUserContentController, forDestinationURL urlString: String?) {
        let active = isShieldsActive(for: urlString) && networkBlockingEnabled
        let targetIdentifier: String? = (active && compiledRuleList != nil) ? activeIdentifier : nil
        let currentAttached = attachedIdentifierByController.object(forKey: controller) as String?
        
        if currentAttached == targetIdentifier {
            // Already in desired state; avoid redundant removal/re-addition
            return
        }
        
        controller.removeAllContentRuleLists()
        if let ruleList = self.compiledRuleList, targetIdentifier != nil {
            controller.add(ruleList)
            attachedIdentifierByController.setObject((targetIdentifier ?? "") as NSString, forKey: controller)
        } else {
            attachedIdentifierByController.removeObject(forKey: controller)
        }
    }
    
    public func updateLiveCosmeticShields(in webView: WKWebView, active: Bool) {
        let shouldHide = active && cosmeticFilteringEnabled && shieldsEnabled
        let script: String
        if shouldHide {
            let safeCssJson: String
            if let data = try? JSONSerialization.data(withJSONObject: [shieldsCss]),
               let str = String(data: data, encoding: .utf8) {
                safeCssJson = str
            } else {
                safeCssJson = "[]"
            }
            script = """
            (function() {
                var el = document.getElementById('lotus-shields-css');
                if (!el) {
                    var cssList = \(safeCssJson);
                    var css = (cssList && cssList.length > 0) ? cssList[0] : '';
                    if (css) {
                        var style = document.createElement('style');
                        style.id = 'lotus-shields-css';
                        style.type = 'text/css';
                        style.textContent = css;
                        var parent = document.head || document.documentElement;
                        if (parent) parent.appendChild(style);
                    }
                }
            })();
            """
        } else {
            script = """
            (function() {
                var el = document.getElementById('lotus-shields-css');
                if (el) el.remove();
            })();
            """
        }
        webView.evaluateJavaScript(script, completionHandler: nil)
    }
    
    // MARK: - Per-Site Exceptions
    
    public func normalizeHost(_ hostOrUrl: String) -> String {
        if let url = URL(string: hostOrUrl), let host = url.host {
            return host.lowercased().replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        }
        let clean = hostOrUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let withoutScheme = clean.replacingOccurrences(of: "https?://", with: "", options: .regularExpression)
        let hostOnly = withoutScheme.split(separator: "/").first.map(String.init) ?? withoutScheme
        let withoutPort = hostOnly.split(separator: ":").first.map(String.init) ?? hostOnly
        return withoutPort.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
    }
    
    public func isSiteExcepted(hostOrUrl: String) -> Bool {
        let norm = normalizeHost(hostOrUrl)
        guard !norm.isEmpty else { return false }
        if siteExceptions.contains(norm) { return true }
        for ex in siteExceptions {
            if norm.hasSuffix("." + ex) {
                return true
            }
        }
        return false
    }
    
    public func setShields(enabled: Bool, forHost rawHost: String) {
        let norm = normalizeHost(rawHost)
        guard !norm.isEmpty else { return }
        
        if enabled {
            siteExceptions.remove(norm)
        } else {
            siteExceptions.insert(norm)
        }
        applyToAll()
    }
    
    public func toggleShields(forHost rawHost: String) {
        let norm = normalizeHost(rawHost)
        guard !norm.isEmpty else { return }
        setShields(enabled: siteExceptions.contains(norm), forHost: norm)
    }
    
    public func isShieldsActive(for urlString: String?) -> Bool {
        guard shieldsEnabled else { return false }
        guard let urlString = urlString, !urlString.isEmpty else { return false }
        if urlString == "about:blank" || urlString.lowercased().hasPrefix("lotus://") {
            return false
        }
        let norm = normalizeHost(urlString)
        if norm.isEmpty { return false }
        return !isSiteExcepted(hostOrUrl: norm)
    }
    
    // MARK: - Fast-Path Host Matcher for Navigation & Popups
    
    public func isAdUrl(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString), let host = url.host?.lowercased() else {
            return false
        }
        let norm = host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        
        // Exact host match or proper subdomain boundary match
        for adHost in knownAdHosts {
            if norm == adHost || norm.hasSuffix("." + adHost) {
                return true
            }
        }
        return false
    }
    
    public func recordBlockedItem(url: String) {
        self.blockedCount += 1
        LotusLog("[LotusShields] Intercepted ad load: '\(url)' (Total intercepted: \(blockedCount))")
    }
    
    // MARK: - Safe JavaScript Cosmetic Script Injection
    
    /// Generates safe UserScript for cosmetic injection with verified JSON serialization
    public func makeShieldsUserScript() -> WKUserScript {
        let safeCssJson: String
        if let data = try? JSONSerialization.data(withJSONObject: [shieldsCss]),
           let str = String(data: data, encoding: .utf8) {
            safeCssJson = str
        } else {
            safeCssJson = "[]"
        }
        let safeExceptionsJson: String
        if let data = try? JSONSerialization.data(withJSONObject: Array(siteExceptions)),
           let str = String(data: data, encoding: .utf8) {
            safeExceptionsJson = str
        } else {
            safeExceptionsJson = "[]"
        }
        
        let globalCosmeticEnabled = shieldsEnabled && cosmeticFilteringEnabled
        
        let scriptSource = """
        (function() {
            var globalCosmetic = \(globalCosmeticEnabled);
            var exceptions = \(safeExceptionsJson);
            var host = (window.location.hostname || '').toLowerCase().replace(/^www\\./, '');
            
            function isSiteExcepted(h) {
                if (!h) return false;
                for (var i = 0; i < exceptions.length; i++) {
                    var ex = exceptions[i];
                    if (h === ex || h.endsWith('.' + ex)) return true;
                }
                return false;
            }
            
            var siteExcepted = isSiteExcepted(host);
            
            // Cosmetic stylesheet injection only when global shields & cosmetic filtering are active and site is not excepted
            if (globalCosmetic && !siteExcepted) {
                var cssList = \(safeCssJson);
                var css = (cssList && cssList.length > 0) ? cssList[0] : '';
                if (css) {
                    function inject() {
                        if (document.getElementById('lotus-shields-css')) return;
                        var style = document.createElement('style');
                        style.id = 'lotus-shields-css';
                        style.type = 'text/css';
                        style.textContent = css;
                        var parent = document.head || document.documentElement;
                        if (parent) {
                            parent.appendChild(style);
                        } else {
                            document.addEventListener('DOMContentLoaded', function() {
                                var p = document.head || document.documentElement;
                                if (p && !document.getElementById('lotus-shields-css')) {
                                    p.appendChild(style);
                                }
                            });
                        }
                    }
                    inject();
                    if (document.readyState === 'loading') {
                        document.addEventListener('DOMContentLoaded', inject);
                    }
                }
            }
            
            // Catch intrusive ad click popunders only when shields is not excepted for this site
            if (!siteExcepted) {
                document.addEventListener('click', function(e) {
                    var target = e.target;
                    while (target && target !== document.body && target !== document.documentElement) {
                        if (target.tagName === 'A') {
                            var h = (target.hostname || '').toLowerCase();
                            var bad = ['magsrv.com', 'exoclick.com', 'trafficjunky.com', 'juicyads.com', 'popads.net', 'adsterra.com', 'realsrv.com', 'clickadu.com', 'popcash.net'];
                            for (var i = 0; i < bad.length; i++) {
                                if (h === bad[i] || h.endsWith('.' + bad[i])) {
                                    e.preventDefault();
                                    e.stopPropagation();
                                    e.stopImmediatePropagation();
                                    try { window.webkit.messageHandlers.adBlockHandler.postMessage(1); } catch(err) {}
                                    return false;
                                }
                            }
                        }
                        target = target.parentElement;
                    }
                }, true);
            }
        })();
        """
        
        return WKUserScript(source: scriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }
    
    public var shieldsScript: String {
        makeShieldsUserScript().source
    }
    
    // MARK: - WKScriptMessageHandler
    
    nonisolated public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        Task { @MainActor in
            if message.name == "adBlockHandler", let count = message.body as? Int {
                self.blockedCount += count
            }
        }
    }
}

// ========================================================
// LOTUS SHIELDS: NATIVE FROSTED POPOVER VIEW
// ========================================================

public struct LotusShieldsPopoverView: View {
    @ObservedObject var shields = LotusShields.shared
    @ObservedObject var appearanceMgr = AppearanceManager.shared
    @ObservedObject var tab: BrowserTabItem
    @State private var needsReload: Bool = false
    
    public init(tab: BrowserTabItem) {
        self.tab = tab
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: headerIcon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(statusColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lotus Shields")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(appearanceMgr.primaryLabel)
                    Text(shields.activeFilterVersion)
                        .font(.system(size: 9))
                        .foregroundColor(appearanceMgr.tertiaryLabel)
                }
                Spacer()
                Text(statusPillText)
                    .font(.system(size: 9.5, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(statusColor.opacity(0.18))
                    .foregroundColor(statusColor)
                    .clipShape(Capsule())
            }
            
            Divider()
            
            // Site Protection Card
            if let host = tab.currentHost, !host.isEmpty, !tab.isHomePage {
                let siteActive = shields.isShieldsActive(for: tab.committedURL)
                VStack(alignment: .leading, spacing: 6) {
                    Text("SHIELDS FOR THIS SITE")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(appearanceMgr.tertiaryLabel)
                    
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            shields.toggleShields(forHost: host)
                            needsReload = true
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: siteActive ? "checkmark.shield.fill" : "shield.slash.fill")
                                .font(.system(size: 14))
                                .foregroundColor(siteActive ? .green : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(siteActive ? "Shields Active on \(host)" : "Shields Paused on \(host)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(appearanceMgr.primaryLabel)
                                Text(siteActive ? "Blocking ads and tracking subresources" : "Allowing ads and subresources on this site")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(appearanceMgr.secondaryLabel)
                            }
                            Spacer()
                            Text(siteActive ? "PAUSE" : "ENABLE")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(appearanceMgr.capsuleBackground)
                                .foregroundColor(appearanceMgr.primaryLabel)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .padding(8)
                        .background(siteActive ? Color.green.opacity(0.10) : Color.orange.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(siteActive ? Color.green.opacity(0.25) : Color.orange.opacity(0.35), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    
                    if needsReload {
                        Button {
                            tab.webView?.reload()
                            needsReload = false
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10))
                                Text("Reload Tab to Apply Changes (⌘R)")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity)
                            .background(appearanceMgr.accentColor.opacity(0.2))
                            .foregroundColor(appearanceMgr.accentColor)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                
                Divider()
            }
            
            // Global Switch
            VStack(alignment: .leading, spacing: 6) {
                Text("GLOBAL PROTECTION")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(appearanceMgr.tertiaryLabel)
                
                Toggle(isOn: $shields.shieldsEnabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Block Ads & Trackers Everywhere")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(appearanceMgr.primaryLabel)
                        Text("Filters network requests and hides ad containers")
                            .font(.system(size: 9.5))
                            .foregroundColor(appearanceMgr.secondaryLabel)
                    }
                }
                .toggleStyle(.switch)
            }
            
            Divider()
            
            // Protection Telemetry & Metrics
            VStack(alignment: .leading, spacing: 5) {
                Text("PROTECTION METRICS")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(appearanceMgr.tertiaryLabel)
                
                metricRow(title: "Active Protection Rules", value: "\(shields.activeRuleCount.formatted())")
                metricRow(title: "Intercepted (Nav & Popups)", value: "\(shields.blockedCount.formatted())")
                metricRow(title: "Unsupported Syntax Skipped", value: "\(shields.skippedRuleCount.formatted())")
                
                if let updated = shields.lastUpdated {
                    metricRow(title: "Last Compilation", value: updated.formatted(date: .omitted, time: .standard))
                }
            }
            
            // Error State & Retry
            if case .failed(let errorMsg) = shields.status {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                        Text("Compilation Warning")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.red)
                    }
                    Text(errorMsg)
                        .font(.system(size: 9.5))
                        .foregroundColor(appearanceMgr.secondaryLabel)
                    
                    HStack {
                        Button("Retry Compilation") {
                            shields.retryCompilation()
                        }
                        .buttonStyle(.borderedProminent)
                        .font(.system(size: 10))
                        
                        Button("Turn Off Shields") {
                            shields.shieldsEnabled = false
                        }
                        .buttonStyle(.bordered)
                        .font(.system(size: 10))
                    }
                }
                .padding(8)
                .background(Color.red.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(14)
        .frame(width: 320)
    }
    
    private func metricRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(appearanceMgr.secondaryLabel)
            Spacer()
            Text(value)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(appearanceMgr.primaryLabel)
        }
    }
    
    private var headerIcon: String {
        switch shields.status {
        case .loading: return "hourglass"
        case .ready:
            if tab.currentHost != nil, !shields.isShieldsActive(for: tab.committedURL) {
                return "shield.slash.fill"
            }
            return "shield.checkerboard"
        case .disabled: return "shield.slash"
        case .failed: return "exclamationmark.shield.fill"
        }
    }
    
    private var statusColor: Color {
        switch shields.status {
        case .loading: return .orange
        case .ready:
            if tab.currentHost != nil, !shields.isShieldsActive(for: tab.committedURL) {
                return .orange
            }
            return .green
        case .disabled: return .gray
        case .failed: return .red
        }
    }
    
    private var statusPillText: String {
        switch shields.status {
        case .loading: return "Compiling..."
        case .ready:
            if tab.currentHost != nil, !shields.isShieldsActive(for: tab.committedURL) {
                return "PAUSED"
            }
            return "ACTIVE"
        case .disabled: return "OFF"
        case .failed: return "ERROR"
        }
    }
}
