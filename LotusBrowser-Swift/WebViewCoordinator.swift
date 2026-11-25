import Foundation
import WebKit
import SwiftUI
import Network

// MARK: - WEBVIEW COORDINATOR & PER-TAB SANDBOX CONTAINER

public struct TabbedWebContainerView: NSViewRepresentable {
    @ObservedObject var tabManager: BrowserTabManager
    @ObservedObject var shields: LotusShields
    let proxyPort: Int
    let useProxy: Bool
    
    @MainActor
    public init(tabManager: BrowserTabManager, shields: LotusShields, proxyPort: Int, useProxy: Bool) {
        self.tabManager = tabManager
        self.shields = shields
        self.proxyPort = proxyPort
        self.useProxy = useProxy
    }
    
    @MainActor
    public init(tabManager: BrowserTabManager, proxyPort: Int, useProxy: Bool) {
        self.tabManager = tabManager
        self.shields = LotusShields.shared
        self.proxyPort = proxyPort
        self.useProxy = useProxy
    }
    
    public func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        container.wantsLayer = true
        container.layer?.backgroundColor = .clear
        
        let effectView = NSVisualEffectView(frame: container.bounds)
        effectView.identifier = NSUserInterfaceItemIdentifier("LotusWebGlassBacking")
        effectView.autoresizingMask = [.width, .height]
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.material = AppearanceManager.shared.glassStrength.blurMaterial
        effectView.appearance = NSAppearance(named: .vibrantDark)
        container.addSubview(effectView)
        
        return container
    }
    
    public func updateNSView(_ nsView: NSView, context: Context) {
        nsView.wantsLayer = true
        
        let activeTab = tabManager.activeTab
        let siteMode = AppearanceManager.shared.pageAppearanceMode(for: activeTab.committedURL)
        let isGlass = AppearanceManager.shared.isGlassActive(for: activeTab.committedURL)
        
        if let effectView = nsView.subviews.first(where: { $0.identifier?.rawValue == "LotusWebGlassBacking" }) as? NSVisualEffectView {
            if !isGlass || AppearanceManager.shared.reduceTransparency {
                effectView.isHidden = true
                nsView.layer?.backgroundColor = NSColor.clear.cgColor
            } else {
                effectView.isHidden = false
                effectView.material = AppearanceManager.shared.glassStrength.blurMaterial
                effectView.appearance = (siteMode == .lightGlass) ? NSAppearance(named: .vibrantLight) : NSAppearance(named: .vibrantDark)
                let tintAlpha = AppearanceManager.shared.glassStrength.tintAlpha
                let tint = (siteMode == .lightGlass) ? NSColor.white.withAlphaComponent(tintAlpha + 0.10) : NSColor.black.withAlphaComponent(tintAlpha + 0.10)
                nsView.layer?.backgroundColor = tint.cgColor
            }
        }
        
        let targetPort = activeTab.effectivePort(primaryPort: proxyPort)
        
        // Always refresh coordinator's parent reference to current struct instance
        context.coordinator.parent = self
        
        let webView: WKWebView
        if let existing = activeTab.webView {
            existing.appearance = (siteMode == .lightGlass) ? NSAppearance(named: .vibrantLight) : NSAppearance(named: .vibrantDark)
            AppearanceManager.shared.applyGlassStyling(to: existing, for: activeTab.committedURL)
            if existing.navigationDelegate !== context.coordinator {
                LotusLog("updateNSView: updating navigationDelegate on existing webView \(ObjectIdentifier(existing))")
                existing.navigationDelegate = context.coordinator
            }
            if existing.uiDelegate !== context.coordinator {
                LotusLog("updateNSView: updating uiDelegate on existing webView \(ObjectIdentifier(existing))")
                existing.uiDelegate = context.coordinator
            }
            context.coordinator.setupObservers(for: existing, tab: activeTab)
            
            if !activeTab.isLoading && activeTab.currentBoundPort != targetPort {
                LotusLog("updateNSView: applying port \(targetPort) to existing webView")
                activeTab.applyProxyPort(targetPort)
            }
            webView = existing
        } else {
            let config = WKWebViewConfiguration()
            
            // 1. SOCKS5 Proxy Routing on WKWebsiteDataStore (Explicit Normal / Private Session Separation)
            let store: WKWebsiteDataStore
            if activeTab.isPrivate {
                store = WKWebsiteDataStore.nonPersistent()
            } else if #available(macOS 14.0, *) {
                if let confName = activeTab.assignedTunnelConfName, !confName.isEmpty {
                    let confUUID = UUID(uuidString: "00000000-0000-0000-0000-" + String(format: "%012x", abs(confName.hashValue))) ?? UUID()
                    store = WKWebsiteDataStore(forIdentifier: confUUID)
                } else {
                    store = WKWebsiteDataStore.default()
                }
            } else {
                store = WKWebsiteDataStore.default()
            }
            
            if #available(macOS 14.0, *), targetPort > 0 {
                let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(integerLiteral: UInt16(targetPort)))
                let proxyConfig = ProxyConfiguration(socksv5Proxy: endpoint)
                store.proxyConfigurations = [proxyConfig]
            } else if #available(macOS 14.0, *) {
                store.proxyConfigurations = []
            }
            config.websiteDataStore = store
            
            // 2. Lotus Shields Content Blocker & Controller Registration
            shields.register(config.userContentController, for: activeTab)
            
            // 3. Script Message Handler for Ad Counter
            config.userContentController.add(shields, name: "adBlockHandler")
            
            // 4. Synchronous Lotus Shields Scriptlet & Cosmetic Injection
            config.userContentController.addUserScript(shields.makeShieldsUserScript())
            
            // 5. Browser Config, Fullscreen & PiP Media Capabilities
            config.preferences.javaScriptCanOpenWindowsAutomatically = true
            config.preferences.isElementFullscreenEnabled = true
            config.allowsAirPlayForMediaPlayback = true
            config.applicationNameForUserAgent = "Version/17.5 Safari/605.1.15"
            
            // 6. Audio Monitor Script & Message Handler
            config.userContentController.addUserScript(MediaControlManager.shared.audioWatcherUserScript)
            config.userContentController.add(MediaControlManager.shared, name: "lotusAudioState")
            
            let wv = WKWebView(frame: nsView.bounds, configuration: config)
            wv.autoresizingMask = [.width, .height]
            wv.wantsLayer = true
            wv.appearance = AppearanceManager.shared.windowAppearance
            
            let coordinator = context.coordinator
            wv.navigationDelegate = coordinator
            wv.uiDelegate = coordinator
            coordinator.setupObservers(for: wv, tab: activeTab)
            
            activeTab.webView = wv
            activeTab.currentBoundPort = targetPort
            activeTab.applyZoom()
            AppearanceManager.shared.applyGlassStyling(to: wv, for: activeTab.committedURL)
            let initialTarget = activeTab.pendingURL ?? activeTab.committedURL
            if let url = URL(string: initialTarget) {
                LotusLog("updateNSView: initial load of '\(initialTarget)' on new webView \(ObjectIdentifier(wv))")
                if url.isFileURL || initialTarget.lowercased().hasPrefix("file://") {
                    let fileURL = url.isFileURL ? url : URL(fileURLWithPath: initialTarget.replacingOccurrences(of: "file://", with: ""))
                    wv.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
                } else {
                    wv.load(URLRequest(url: url))
                }
            }
            webView = wv
        }
        
        let attachedWv = nsView.subviews.first(where: { $0 is WKWebView }) as? WKWebView
        let attachedDesc = attachedWv != nil ? "\(ObjectIdentifier(attachedWv!))" : "none"
        let webViewDesc = "\(ObjectIdentifier(webView))"
        
        if attachedWv !== webView {
            LotusLog("updateNSView: switching container subview from \(attachedDesc) to \(webViewDesc)")
            nsView.subviews.filter { $0 is WKWebView }.forEach { $0.removeFromSuperview() }
            webView.frame = nsView.bounds
            webView.autoresizingMask = [.width, .height]
            nsView.addSubview(webView)
            AppearanceManager.shared.applyGlassStyling(to: webView, for: activeTab.committedURL)
        } else {
            webView.frame = nsView.bounds
        }
    }
    
    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    // MARK: - Navigation Coordinator (Strict Owning Tab Routing)
    
    public class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: TabbedWebContainerView
        var progressObservations: [UUID: NSKeyValueObservation] = [:]
        
        public init(_ parent: TabbedWebContainerView) {
            self.parent = parent
        }
        
        public func setupObservers(for webView: WKWebView, tab: BrowserTabItem) {
            guard progressObservations[tab.id] == nil else { return }
            let obs = webView.observe(\.estimatedProgress, options: [.new]) { [weak tab] wv, _ in
                Task { @MainActor in
                    tab?.progress = wv.estimatedProgress
                }
            }
            progressObservations[tab.id] = obs
        }
        
        public func cleanupObservers(for tabId: UUID) {
            progressObservations[tabId]?.invalidate()
            progressObservations.removeValue(forKey: tabId)
        }
        
        // Intercept window.open / popup requests from webpage (e.g. target="_blank")
        public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard let targetUrl = navigationAction.request.url?.absoluteString, !targetUrl.isEmpty, targetUrl != "about:blank" else {
                return nil
            }
            LotusLog("createWebViewWithConfiguration: target=_blank request for '\(targetUrl)'")
            let owningTab = self.parent.tabManager.tab(for: webView)
            let isShieldsActive = LotusShields.shared.isShieldsActive(for: owningTab?.committedURL)
            if isShieldsActive && LotusShields.shared.isAdUrl(targetUrl) {
                Task { @MainActor in
                    LotusShields.shared.recordBlockedItem(url: targetUrl)
                }
                return nil
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let isPrivate = self.parent.tabManager.tab(for: webView)?.isPrivate ?? false
                self.parent.tabManager.createNewTab(url: targetUrl, isPrivate: isPrivate)
            }
            return nil
        }
        
        public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            let navDesc = navigation != nil ? "\(ObjectIdentifier(navigation))" : "nil"
            LotusLog("didStartProvisionalNavigation: webView=\(ObjectIdentifier(webView)) WKNavigation=\(navDesc)")
            Task { @MainActor in
                // Route strictly to the owning tab, never to activeTab blindly
                guard let tab = self.parent.tabManager.tab(for: webView) else {
                    LotusLog("didStartProvisionalNavigation: no owning tab found for webView \(ObjectIdentifier(webView))")
                    return
                }
                tab.isLoading = true
                tab.navigationGeneration += 1
                tab.dynamicScanCount = 0
                tab.discoveredMediaItems.removeAll()
                tab.detectedVideos.removeAll()
                tab.closeFindInPage()
                // CRITICAL: Do NOT read webView.url or assign tab.committedURL here!
                // During provisional navigation, webView.url is still the previous page!
            }
        }
        
        public func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
            let navDesc = navigation != nil ? "\(ObjectIdentifier(navigation))" : "nil"
            LotusLog("didReceiveServerRedirect: webView=\(ObjectIdentifier(webView)) WKNavigation=\(navDesc)")
            Task { @MainActor in
                guard let tab = self.parent.tabManager.tab(for: webView) else { return }
                if let redirectUrl = webView.url?.absoluteString, !redirectUrl.isEmpty {
                    LotusLog("didReceiveServerRedirect: redirected to '\(redirectUrl)'")
                    tab.pendingURL = redirectUrl
                    
                    let primaryPort = ConnectionManager.shared.primaryPort
                    let targetPort = tab.effectivePort(for: redirectUrl, primaryPort: primaryPort)
                    if tab.currentBoundPort != targetPort {
                        LotusLog("didReceiveServerRedirect: route change on redirect to \(targetPort)")
                        tab.applyProxyPort(targetPort)
                    }
                }
            }
        }
        
        public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url?.absoluteString ?? ""
            let isMain = navigationAction.targetFrame?.isMainFrame ?? false
            let navType = navigationAction.navigationType.rawValue
            let targetFrameDesc = navigationAction.targetFrame != nil ? (isMain ? "mainFrame" : "subframe") : "nil(target=_blank)"
            
            LotusLog("decidePolicyFor: url='\(url)' frame=\(targetFrameDesc) navType=\(navType)")
            
            // 0. Subframes/iframes must NEVER mutate top-level tab routes or URLs!
            guard isMain || navigationAction.targetFrame == nil else {
                decisionHandler(.allow)
                return
            }
            
            // 1. Allow about:blank, data: and internal scheme loads without interception
            if url.isEmpty || url == "about:blank" || url.lowercased().hasPrefix("data:") {
                decisionHandler(.allow)
                return
            }
            
            // 2. Block ad networks directly at navigation level
            let owningTabForShields = self.parent.tabManager.tab(for: webView)
            let isShieldsActive = LotusShields.shared.isShieldsActive(for: url) || (owningTabForShields != nil && LotusShields.shared.isShieldsActive(for: owningTabForShields?.committedURL))
            if isShieldsActive && LotusShields.shared.isAdUrl(url) {
                Task { @MainActor in
                    LotusShields.shared.recordBlockedItem(url: url)
                }
                LotusLog("decidePolicyFor: BLOCKED by LotusShields: '\(url)'")
                decisionHandler(.cancel)
                return
            }
            
            // 3. Ordinary file download requested by webpage
            if navigationAction.shouldPerformDownload {
                LotusLog("decidePolicyFor: navigationAction.shouldPerformDownload is true -> .download")
                decisionHandler(.download)
                return
            }
            
            // 4. Cmd-click or Middle-click opens link in a new tab!
            if navigationAction.navigationType == .linkActivated {
                let isCmd = navigationAction.modifierFlags.contains(.command)
                let isMiddle = navigationAction.buttonNumber == 2
                if isCmd || isMiddle {
                    LotusLog("decidePolicyFor: Cmd-click or Middle-click detected. Opening new tab for '\(url)'")
                    Task { @MainActor in
                        let isPrivate = self.parent.tabManager.tab(for: webView)?.isPrivate ?? false
                        self.parent.tabManager.createNewTab(url: url, isPrivate: isPrivate)
                    }
                    decisionHandler(.cancel)
                    return
                }
            }
            
            // 5. Handle requests with no targetFrame (target="_blank", window.open)
            if navigationAction.targetFrame == nil {
                LotusLog("decidePolicyFor: targetFrame==nil link. Opening new tab for '\(url)'")
                Task { @MainActor in
                    let isPrivate = self.parent.tabManager.tab(for: webView)?.isPrivate ?? false
                    self.parent.tabManager.createNewTab(url: url, isPrivate: isPrivate)
                }
                decisionHandler(.cancel)
                return
            }
            
            // 4. Resolve route and check protected connection policy for MAIN FRAME
            guard let owningTab = self.parent.tabManager.tab(for: webView) else {
                LotusLog("decidePolicyFor: no owning tab found for webView \(ObjectIdentifier(webView))")
                decisionHandler(.allow)
                return
            }
            
            let primaryPort = ConnectionManager.shared.primaryPort
            let resolvedPort = owningTab.effectivePort(for: url, primaryPort: primaryPort)
            
            // Protected Connection Policy Check:
            // Prohibit direct unencrypted ISP leaks when protected connection is required.
            if ConnectionManager.shared.requireProtectedConnection && ConnectionManager.shared.preferredMode != .direct {
                if resolvedPort == 0 {
                    LotusLog("decidePolicyFor: BLOCKED by Protected Connection Policy (resolvedPort=0): '\(url)'")
                    decisionHandler(.cancel)
                    let escapedFailedUrl = url.replacingOccurrences(of: "'", with: "\\'").replacingOccurrences(of: "\"", with: "&quot;")
                    let errorHtml = """
                    <html>
                    <head>
                        <style>
                            body { background: #0c0d12; color: #f0f0f5; font-family: -apple-system, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }
                            .card { background: rgba(255,255,255,0.06); padding: 36px; border-radius: 16px; border: 1px solid rgba(255,255,255,0.12); max-width: 480px; text-align: center; }
                            h2 { color: #f59e0b; margin-top: 0; }
                            p { color: #94a3b8; font-size: 14px; line-height: 1.5; }
                            .badge { display: inline-block; padding: 4px 10px; background: rgba(245, 158, 11, 0.2); color: #fbbf24; border-radius: 6px; font-weight: 600; font-size: 12px; margin-bottom: 12px; }
                            button { background: #3b82f6; color: white; border: none; padding: 8px 18px; border-radius: 8px; font-weight: bold; cursor: pointer; margin-top: 14px; }
                        </style>
                    </head>
                    <body>
                        <div class="card">
                            <div class="badge">🛡️ Protected Connection Policy Active</div>
                            <h2>No Tunnel Connected</h2>
                            <p>Lotus Browser blocked this request because direct ISP fallback is prohibited and no active tunnel is connected.</p>
                            <p>Please connect to WireGuard or Tor in the Connections tab.</p>
                            <button onclick="window.location.href='\(escapedFailedUrl)'">Retry Connection</button>
                        </div>
                    </body>
                    </html>
                    """
                    DispatchQueue.main.async {
                        webView.loadHTMLString(errorHtml, baseURL: nil)
                    }
                    return
                }
            }
            
            // Apply proxy ONLY if route port actually changed
            if owningTab.currentBoundPort != resolvedPort {
                LotusLog("decidePolicyFor: proxy port change from \(String(describing: owningTab.currentBoundPort)) to \(resolvedPort)")
                owningTab.applyProxyPort(resolvedPort)
            }
            
            // Set pendingURL for the in-flight main-frame request (do NOT set committedURL!)
            owningTab.pendingURL = url
            
            // Adjust shields content rule lists for destination site before subresources load!
            LotusShields.shared.apply(to: webView.configuration.userContentController, forDestinationURL: url)
            
            LotusLog("decidePolicyFor: ALLOW main frame navigation to '\(url)'")
            decisionHandler(.allow)
        }
        
        public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            let navDesc = navigation != nil ? "\(ObjectIdentifier(navigation))" : "nil"
            let currentUrl = webView.url?.absoluteString ?? "nil"
            LotusLog("didCommitNavigation: webView=\(ObjectIdentifier(webView)) WKNavigation=\(navDesc) webView.url='\(currentUrl)'")
            Task { @MainActor in
                guard let tab = self.parent.tabManager.tab(for: webView) else { return }
                let committed = webView.url?.absoluteString ?? tab.pendingURL ?? ""
                if !committed.isEmpty && committed != "about:blank" {
                    tab.committedURL = committed
                    tab.urlInput = committed
                    tab.pendingURL = nil
                }
                tab.canGoBack = webView.canGoBack
                tab.canGoForward = webView.canGoForward
                LotusLog("didCommitNavigation committed: tab=\(tab.id) committedURL='\(tab.committedURL)'")
                AppearanceManager.shared.applyGlassStyling(to: webView, for: tab.committedURL)
                LotusShields.shared.apply(to: webView.configuration.userContentController, for: tab)
            }
        }
        
        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let navDesc = navigation != nil ? "\(ObjectIdentifier(navigation))" : "nil"
            let finalUrl = webView.url?.absoluteString ?? "nil"
            let pageTitle = webView.title ?? ""
            LotusLog("didFinishNavigation: webView=\(ObjectIdentifier(webView)) WKNavigation=\(navDesc) finalUrl='\(finalUrl)' title='\(pageTitle)'")
            Task { @MainActor in
                guard let tab = self.parent.tabManager.tab(for: webView) else { return }
                tab.isLoading = false
                
                if let url = webView.url?.absoluteString, !url.isEmpty, url != "about:blank" {
                    tab.committedURL = url
                    tab.urlInput = url
                    tab.pendingURL = nil
                }
                if let t = webView.title, !t.isEmpty {
                    tab.title = t
                }
                tab.canGoBack = webView.canGoBack
                tab.canGoForward = webView.canGoForward
                
                // Apply Glass Pages styling if active for this domain
                AppearanceManager.shared.applyGlassStyling(to: webView, for: tab.committedURL)
                
                // Record into Web Browsing History
                if !tab.committedURL.isEmpty && tab.committedURL != "about:blank" {
                    self.parent.tabManager.recordBrowsingHistory(title: tab.title.isEmpty ? tab.committedURL : tab.title, url: tab.committedURL, tab: tab)
                }
                
                // Centralized live cosmetic filter update (replaces legacy purgeScript)
                LotusShields.shared.updateLiveCosmeticShields(in: webView, active: LotusShields.shared.isShieldsActive(for: tab.committedURL))
                
                // Scan for videos on the owning tab (initial load-time scan)
                self.parent.tabManager.scanForVideos(tab: tab)
                
                // Bounded, debounced post-load scan for late-appearing media elements
                MediaDiscoveryManager.shared.performDebouncedDynamicScan(tab: tab, delaySeconds: 1.5)
            }
        }
        
        public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            LotusLog("didFailNavigation: webView=\(ObjectIdentifier(webView)) code=\(nsErr.code) domain=\(nsErr.domain) desc='\(error.localizedDescription)'")
            Task { @MainActor in
                guard let tab = self.parent.tabManager.tab(for: webView) else { return }
                tab.isLoading = false
            }
        }
        
        public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            let failingUrl = nsErr.userInfo[NSURLErrorFailingURLStringErrorKey] as? String
                ?? (nsErr.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString
                ?? ""
            LotusLog("didFailProvisionalNavigation: webView=\(ObjectIdentifier(webView)) code=\(nsErr.code) domain=\(nsErr.domain) failingUrl='\(failingUrl)' desc='\(error.localizedDescription)'")
            
            Task { @MainActor in
                guard let tab = self.parent.tabManager.tab(for: webView) else { return }
                tab.isLoading = false
                
                // Do not show error page for user-initiated cancellations (-999)
                if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                    LotusLog("didFailProvisionalNavigation: NSURLErrorCancelled (-999). tab.pendingURL was: \(String(describing: tab.pendingURL))")
                    return
                }
                let port = tab.effectivePort(primaryPort: ConnectionManager.shared.primaryPort)
                let retryTarget = !failingUrl.isEmpty ? failingUrl : (tab.pendingURL ?? tab.committedURL)
                let escapedRetryTarget = retryTarget.replacingOccurrences(of: "'", with: "\\'").replacingOccurrences(of: "\"", with: "&quot;")
                
                let errHtml = """
                <html><head><style>
                body { background: #0c0d12; color: #f0f0f5; font-family: -apple-system, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }
                .card { background: rgba(255,255,255,0.06); padding: 36px; border-radius: 16px; border: 1px solid rgba(255,255,255,0.12); max-width: 520px; text-align: center; }
                h2 { color: #f87171; margin-top: 0; }
                p { color: #94a3b8; font-size: 14px; line-height: 1.5; }
                .err { font-family: monospace; font-size: 12px; color: #cbd5e1; background: rgba(0,0,0,0.4); padding: 10px; border-radius: 8px; margin: 14px 0; word-break: break-all; }
                button { background: #3b82f6; color: white; border: none; padding: 9px 20px; border-radius: 8px; font-weight: bold; cursor: pointer; margin-top: 10px; }
                </style></head><body>
                <div class="card">
                    <h2>Unable to Load Page</h2>
                    <p>Lotus Browser could not load this website through tunnel port \(port).</p>
                    <div class="err">\(error.localizedDescription)</div>
                    <button onclick="window.location.href='\(escapedRetryTarget)'">Retry</button>
                </div></body></html>
                """
                webView.loadHTMLString(errHtml, baseURL: nil)
            }
        }
        
        public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            LotusLog("webViewWebContentProcessDidTerminate: webView=\(ObjectIdentifier(webView)). Reloading...")
            Task { @MainActor in
                guard let tab = self.parent.tabManager.tab(for: webView) else { return }
                tab.isLoading = true
                webView.reload()
            }
        }
        
        // MARK: - WKNavigationDelegate Downloads
        
        public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if navigationResponse.canShowMIMEType {
                decisionHandler(.allow)
            } else {
                LotusLog("decidePolicyFor navigationResponse: cannot display MIME '\(navigationResponse.response.mimeType ?? "")', routing to .download")
                decisionHandler(.download)
            }
        }
        
        public func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }
        
        public func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }
        
        // MARK: - WKUIDelegate Native Dialogs & File Picker
        
        public func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseFiles = true
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.canCreateDirectories = false
            let window = webView.window ?? NSApp.mainWindow
            if let win = window {
                panel.beginSheetModal(for: win) { response in
                    completionHandler(response == .OK ? panel.urls : nil)
                }
            } else {
                let res = panel.runModal()
                completionHandler(res == .OK ? panel.urls : nil)
            }
        }
        
        public func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = frame.securityOrigin.host.isEmpty ? "Page Notice" : frame.securityOrigin.host
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            let window = webView.window ?? NSApp.mainWindow
            if let win = window {
                alert.beginSheetModal(for: win) { _ in completionHandler() }
            } else {
                alert.runModal()
                completionHandler()
            }
        }
        
        public func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = frame.securityOrigin.host.isEmpty ? "Confirmation Required" : frame.securityOrigin.host
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            let window = webView.window ?? NSApp.mainWindow
            if let win = window {
                alert.beginSheetModal(for: win) { res in
                    completionHandler(res == .alertFirstButtonReturn)
                }
            } else {
                let res = alert.runModal()
                completionHandler(res == .alertFirstButtonReturn)
            }
        }
        
        public func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = frame.securityOrigin.host.isEmpty ? "Input Requested" : frame.securityOrigin.host
            alert.informativeText = prompt
            let inputField = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            inputField.stringValue = defaultText ?? ""
            alert.accessoryView = inputField
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            let window = webView.window ?? NSApp.mainWindow
            if let win = window {
                alert.beginSheetModal(for: win) { res in
                    if res == .alertFirstButtonReturn {
                        completionHandler(inputField.stringValue)
                    } else {
                        completionHandler(nil)
                    }
                }
            } else {
                let res = alert.runModal()
                if res == .alertFirstButtonReturn {
                    completionHandler(inputField.stringValue)
                } else {
                    completionHandler(nil)
                }
            }
        }
    }
}

// MARK: - WKDownloadDelegate

extension TabbedWebContainerView.Coordinator: WKDownloadDelegate {
    public func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let saveDir = URL(fileURLWithPath: DownloadManager.shared.saveFolder)
        var destination = saveDir.appendingPathComponent(suggestedFilename)
        
        var counter = 1
        let baseName = (suggestedFilename as NSString).deletingPathExtension
        let ext = (suggestedFilename as NSString).pathExtension
        while FileManager.default.fileExists(atPath: destination.path) {
            let newName = ext.isEmpty ? "\(baseName) (\(counter))" : "\(baseName) (\(counter)).\(ext)"
            destination = saveDir.appendingPathComponent(newName)
            counter += 1
        }
        
        LotusLog("WKDownload: starting download of '\(suggestedFilename)' to '\(destination.path)'")
        Task { @MainActor in
            MediaControlManager.shared.onShowToast?("⬇️ Downloading '\(suggestedFilename)'...")
        }
        completionHandler(destination)
    }
    
    public func downloadDidFinish(_ download: WKDownload) {
        LotusLog("WKDownload: finished successfully")
        Task { @MainActor in
            MediaControlManager.shared.onShowToast?("✅ Download finished")
        }
    }
    
    public func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        LotusLog("WKDownload: failed with error: \(error.localizedDescription)")
        Task { @MainActor in
            MediaControlManager.shared.onShowToast?("⚠️ Download failed: \(error.localizedDescription)")
        }
    }
}
