import Foundation
import WebKit
import Combine
import SwiftUI

// MARK: - SMARTER MEDIA DISCOVERY & GROUPING ENGINE
// Inspired by cat-catch (https://github.com/xifangczy/cat-catch)
// Clean-room adaptation designed for public WebKit APIs on macOS.

public enum MediaKind: String, Codable, Sendable, CaseIterable {
    case directVideo = "Direct Video"
    case directAudio = "Direct Audio"
    case hlsManifest = "HLS Stream (.m3u8)"
    case dashManifest = "DASH Manifest (.mpd)"
    case streamVariant = "Stream Variant"
    
    public var iconName: String {
        switch self {
        case .directVideo: return "film"
        case .directAudio: return "waveform"
        case .hlsManifest: return "play.tv"
        case .dashManifest: return "square.stack.3d.forward.dottedline"
        case .streamVariant: return "slider.horizontal.3"
        }
    }
    
    public var badgeColor: Color {
        switch self {
        case .directVideo: return Color(red: 0.2, green: 0.6, blue: 1.0)
        case .directAudio: return Color(red: 0.9, green: 0.5, blue: 0.2)
        case .hlsManifest: return Color(red: 0.85, green: 0.65, blue: 0.15)
        case .dashManifest: return Color(red: 0.7, green: 0.4, blue: 0.9)
        case .streamVariant: return Color(red: 0.3, green: 0.8, blue: 0.6)
        }
    }
    
    public static func classify(url: String, mimeType: String = "") -> MediaKind {
        let u = url.lowercased()
        let m = mimeType.lowercased()
        if u.contains(".m3u8") || m.contains("application/x-mpegurl") || m.contains("application/vnd.apple.mpegurl") {
            return .hlsManifest
        }
        if u.contains(".mpd") || m.contains("application/dash+xml") {
            return .dashManifest
        }
        if u.contains(".mp3") || u.contains(".m4a") || u.contains(".aac") || u.contains(".flac") || m.contains("audio/") {
            return .directAudio
        }
        if u.contains(".mp4") || u.contains(".webm") || u.contains(".mov") || m.contains("video/") {
            return .directVideo
        }
        return .streamVariant
    }
}

public struct MediaVariant: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public let label: String
    public let url: String
    public let mimeType: String
    public let resolution: String?
    public let estimatedBytes: Int64?
    public let bitrate: Int?
    
    public init(
        id: String = UUID().uuidString,
        label: String,
        url: String,
        mimeType: String = "",
        resolution: String? = nil,
        estimatedBytes: Int64? = nil,
        bitrate: Int? = nil
    ) {
        self.id = id
        self.label = label
        self.url = url
        self.mimeType = mimeType
        self.resolution = resolution
        self.estimatedBytes = estimatedBytes
        self.bitrate = bitrate
    }
}

public struct DiscoveredMediaItem: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public var title: String
    public let sourcePageURL: String
    public let sourceHost: String
    public let kind: MediaKind
    public var thumbnailURL: String?
    public var durationSeconds: Double?
    public var variants: [MediaVariant]
    public var selectedVariantId: String
    public var targetSaveFolder: String?
    public var targetTunnelPort: Int?
    public var targetTunnelName: String?
    public let detectedDate: Date
    
    public init(
        id: String = UUID().uuidString,
        title: String,
        sourcePageURL: String,
        sourceHost: String,
        kind: MediaKind,
        thumbnailURL: String? = nil,
        durationSeconds: Double? = nil,
        variants: [MediaVariant],
        selectedVariantId: String? = nil,
        targetSaveFolder: String? = nil,
        targetTunnelPort: Int? = nil,
        targetTunnelName: String? = nil,
        detectedDate: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.sourcePageURL = sourcePageURL
        self.sourceHost = sourceHost
        self.kind = kind
        self.thumbnailURL = thumbnailURL
        self.durationSeconds = durationSeconds
        self.variants = variants
        self.selectedVariantId = selectedVariantId ?? variants.first?.id ?? ""
        self.targetSaveFolder = targetSaveFolder
        self.targetTunnelPort = targetTunnelPort
        self.targetTunnelName = targetTunnelName
        self.detectedDate = detectedDate
    }
    
    public var activeVariant: MediaVariant? {
        variants.first(where: { $0.id == selectedVariantId }) ?? variants.first
    }
    
    public var formattedDuration: String? {
        guard let d = durationSeconds, d > 0 else { return nil }
        let total = Int(d)
        let mins = total / 60
        let secs = total % 60
        if mins >= 60 {
            let hours = mins / 60
            let m = mins % 60
            return String(format: "%d:%02d:%02d", hours, m, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}

// MARK: - JAVASCRIPT DISCOVERY & DYNAMIC SCANNER
public enum MediaDiscoveryScanner {
    /// Injected JavaScript that performs comprehensive DOM media discovery:
    /// - <video> & <audio> tags with currentSrc / src / poster / duration / dimensions
    /// - <source> elements inside media containers
    /// - <a href="..."> direct file links (.mp4, .webm, .m3u8, .mpd, .mov, etc.)
    /// - Meta open-graph video tags
    /// - Deduplicates and groups items with their variants
    public static let scannerScript = """
    (function() {
        var results = [];
        var seenUrls = {};
        
        function cleanUrl(u) {
            if (!u || typeof u !== 'string') return null;
            var trimmed = u.trim();
            if (trimmed.indexOf('blob:') === 0 || trimmed.indexOf('data:') === 0 || trimmed.indexOf('javascript:') === 0) return null;
            try {
                var parsed = new URL(trimmed, document.baseURI || window.location.href);
                return parsed.href;
            } catch(e) {
                return null;
            }
        }
        
        function classify(url, mime) {
            var lower = url.toLowerCase();
            var m = (mime || '').toLowerCase();
            if (lower.indexOf('.m3u8') !== -1 || m.indexOf('mpegurl') !== -1) return 'HLS Stream (.m3u8)';
            if (lower.indexOf('.mpd') !== -1 || m.indexOf('dash+xml') !== -1) return 'DASH Manifest (.mpd)';
            if (lower.match(/\\.(mp3|m4a|aac|flac|wav|ogg)(\\?.*)?$/i) || m.indexOf('audio/') === 0) return 'Direct Audio';
            return 'Direct Video';
        }
        
        // 1. Inspect all <video> and <audio> elements
        var mediaEls = document.querySelectorAll('video, audio');
        for (var i = 0; i < mediaEls.length; i++) {
            var el = mediaEls[i];
            var isAudio = el.tagName.toLowerCase() === 'audio';
            var mainSrc = cleanUrl(el.currentSrc || el.src);
            var poster = el.poster ? cleanUrl(el.poster) : null;
            var dur = (!isNaN(el.duration) && el.duration > 0 && isFinite(el.duration)) ? el.duration : null;
            var w = el.videoWidth || null;
            var h = el.videoHeight || null;
            var res = (w && h) ? (w + 'x' + h) : null;
            
            var variants = [];
            if (mainSrc && !seenUrls[mainSrc]) {
                seenUrls[mainSrc] = true;
                variants.push({
                    label: res || (isAudio ? 'Audio Stream' : 'Default Stream'),
                    url: mainSrc,
                    mimeType: isAudio ? 'audio/mpeg' : 'video/mp4',
                    resolution: res
                });
            }
            
            // Check child <source> elements
            var sources = el.querySelectorAll('source');
            for (var j = 0; j < sources.length; j++) {
                var s = sources[j];
                var sUrl = cleanUrl(s.src);
                if (sUrl && !seenUrls[sUrl]) {
                    seenUrls[sUrl] = true;
                    var sRes = s.getAttribute('size') || s.getAttribute('label') || null;
                    variants.push({
                        label: sRes || ('Variant ' + (variants.length + 1)),
                        url: sUrl,
                        mimeType: s.type || (isAudio ? 'audio/mpeg' : 'video/mp4'),
                        resolution: sRes
                    });
                }
            }
            
            if (variants.length > 0) {
                var primeKind = isAudio ? 'Direct Audio' : classify(variants[0].url, variants[0].mimeType);
                var title = el.title || el.getAttribute('aria-label') || document.title || 'Discovered Media';
                results.push({
                    title: title.substring(0, 120),
                    kind: primeKind,
                    thumbnailURL: poster,
                    durationSeconds: dur,
                    variants: variants
                });
            }
        }
        
        // 2. Direct anchor links (.mp4, .m3u8, .mpd, .webm, .mov)
        var anchors = document.querySelectorAll('a[href]');
        for (var k = 0; k < anchors.length; k++) {
            var a = anchors[k];
            var href = cleanUrl(a.href);
            if (!href || seenUrls[href]) continue;
            
            var lowerHref = href.toLowerCase();
            if (lowerHref.match(/\\.(mp4|webm|m3u8|mpd|mov|mp3|m4a)(\\?.*)?$/i)) {
                seenUrls[href] = true;
                var kind = classify(href, '');
                var linkText = (a.innerText || a.getAttribute('title') || a.getAttribute('download') || '').trim();
                var fallbackTitle = linkText.length > 2 ? linkText : (href.split('/').pop().split('?')[0] || 'Media Link');
                results.push({
                    title: fallbackTitle.substring(0, 120),
                    kind: kind,
                    thumbnailURL: null,
                    durationSeconds: null,
                    variants: [{
                        label: kind,
                        url: href,
                        mimeType: ''
                    }]
                });
            }
        }
        
        // 3. OpenGraph / Twitter video tags
        var ogVideo = document.querySelector('meta[property="og:video"], meta[property="og:video:url"], meta[name="twitter:player:stream"]');
        if (ogVideo) {
            var ogUrl = cleanUrl(ogVideo.getAttribute('content'));
            if (ogUrl && !seenUrls[ogUrl]) {
                seenUrls[ogUrl] = true;
                var ogPoster = document.querySelector('meta[property="og:image"]');
                var posterUrl = ogPoster ? cleanUrl(ogPoster.getAttribute('content')) : null;
                results.push({
                    title: (document.title || 'Featured Video').substring(0, 120),
                    kind: classify(ogUrl, ''),
                    thumbnailURL: posterUrl,
                    durationSeconds: null,
                    variants: [{
                        label: 'Master Stream',
                        url: ogUrl,
                        mimeType: 'video/mp4'
                    }]
                });
            }
        }
        
        return results;
    })();
    """
}

// MARK: - MEDIA DISCOVERY SERVICE (SAFE WEBVIEW BRIDGE)
@MainActor
public final class MediaDiscoveryManager: ObservableObject {
    public static let shared = MediaDiscoveryManager()
    
    private init() {}
    
    /// Scans the given WKWebView and populates the tab's discoveredMediaItems array.
    /// Deduplicates repeated resources, groups variants, and inherits the tab's current route.
    /// Protects against stale scan results populating a tab if navigation occurs mid-scan.
    public func performScan(tab: BrowserTabItem) {
        guard let webView = tab.webView else { return }
        
        let scanGeneration = tab.navigationGeneration
        let scanURL = webView.url?.absoluteString ?? tab.currentURL
        
        webView.evaluateJavaScript(MediaDiscoveryScanner.scannerScript) { [weak tab] result, error in
            Task { @MainActor in
                guard let tab = tab else { return }
                
                // Stale scan result protection: If user navigated away or started a new navigation, discard!
                guard tab.navigationGeneration == scanGeneration && tab.currentURL == scanURL else {
                    return
                }
                
                var discovered: [DiscoveredMediaItem] = []
                let pageURL = scanURL
                let pageHost = URL(string: pageURL)?.host ?? "Web Page"
                
                if let rawList = result as? [[String: Any]] {
                    for itemDict in rawList {
                        let title = (itemDict["title"] as? String) ?? "Discovered Media"
                        let kindStr = (itemDict["kind"] as? String) ?? "Direct Video"
                        let kind = MediaKind(rawValue: kindStr) ?? .directVideo
                        let thumb = itemDict["thumbnailURL"] as? String
                        let dur = itemDict["durationSeconds"] as? Double
                        
                        var variants: [MediaVariant] = []
                        if let rawVariants = itemDict["variants"] as? [[String: Any]] {
                            for vDict in rawVariants {
                                if let u = vDict["url"] as? String, !u.isEmpty {
                                    let label = (vDict["label"] as? String) ?? "Default"
                                    let mime = (vDict["mimeType"] as? String) ?? ""
                                    let res = vDict["resolution"] as? String
                                    variants.append(MediaVariant(
                                        label: label,
                                        url: u,
                                        mimeType: mime,
                                        resolution: res
                                    ))
                                }
                            }
                        }
                        
                        if !variants.isEmpty {
                            let item = DiscoveredMediaItem(
                                title: title,
                                sourcePageURL: pageURL,
                                sourceHost: pageHost,
                                kind: kind,
                                thumbnailURL: thumb,
                                durationSeconds: dur,
                                variants: variants,
                                targetTunnelPort: tab.assignedPort,
                                targetTunnelName: tab.assignedName
                            )
                            discovered.append(item)
                        }
                    }
                }
                
                // If page itself looks like a video link (e.g. YouTube, ePorner, etc.) and not already present
                if (pageURL.contains("watch?v=") || pageURL.contains("/video-") || pageURL.contains("/video/")) {
                    if !discovered.contains(where: { $0.variants.contains(where: { $0.url == pageURL }) }) {
                        let item = DiscoveredMediaItem(
                            title: webView.title ?? "Current Page Video",
                            sourcePageURL: pageURL,
                            sourceHost: pageHost,
                            kind: .streamVariant,
                            variants: [MediaVariant(label: "Source Page Stream", url: pageURL)],
                            targetTunnelPort: tab.assignedPort,
                            targetTunnelName: tab.assignedName
                        )
                        discovered.insert(item, at: 0)
                    }
                }
                
                // Double check generation before writing
                guard tab.navigationGeneration == scanGeneration else { return }
                
                // Update tab's discovered items
                tab.discoveredMediaItems = discovered
                tab.lastScanDate = Date()
                
                // Also update legacy detectedVideos for backwards compatibility
                tab.detectedVideos = discovered.compactMap { item in
                    guard let primary = item.activeVariant else { return nil }
                    return DetectedVideo(id: item.id, url: primary.url, title: item.title, type: item.kind.rawValue)
                }
            }
        }
    }
    
    /// Bounded, debounced scanner for media elements appearing after page load (e.g. single-page apps).
    /// Bounded to a maximum of 5 dynamic scans per page load to ensure zero browsing slowdown.
    public func performDebouncedDynamicScan(tab: BrowserTabItem, delaySeconds: Double = 1.5) {
        guard tab.dynamicScanCount < 5 else { return }
        tab.dynamicScanCount += 1
        
        let gen = tab.navigationGeneration
        let url = tab.currentURL
        
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard tab.navigationGeneration == gen && tab.currentURL == url else { return }
            self.performScan(tab: tab)
        }
    }
}
