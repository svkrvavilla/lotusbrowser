import SwiftUI
import AppKit
import Foundation
import Combine
import WebKit
import Network

// ========================================================
// MODELS & DATA STRUCTURES
// ========================================================

enum AppTab: String, CaseIterable, Identifiable {
    case browser = "Web Browser"
    case downloader = "Downloader Queue"
    case history = "History & Tracker"
    
    var id: String { rawValue }
    
    var iconName: String {
        switch self {
        case .browser: return "safari.fill"
        case .downloader: return "bolt.horizontal.fill"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

enum ProxyMode: String, CaseIterable, Identifiable {
    case wireguard = "WireGuard"
    case tor = "Tor Network"
    case direct = "Direct (ISP)"
    
    var id: String { rawValue }
    
    var iconName: String {
        switch self {
        case .wireguard: return "shield.lefthalf.filled"
        case .tor: return "globe.badge.shield.chevron.backward"
        case .direct: return "network"
        }
    }
}

enum DownloadQuality: String, CaseIterable, Identifiable {
    case p1080 = "1080p 60fps HD (Recommended)"
    case p720 = "720p HD (Faster)"
    case best = "Best Available (4K / Source)"
    case audioOnly = "MP3 Audio Only (Music / Audio)"
    
    var id: String { rawValue }
    
    var formatArg: [String] {
        switch self {
        case .p1080:
            return ["-f", "bestvideo[height<=1080]+bestaudio/best[height<=1080]/best"]
        case .p720:
            return ["-f", "bestvideo[height<=720]+bestaudio/best[height<=720]/best"]
        case .best:
            return ["-f", "bestvideo+bestaudio/best"]
        case .audioOnly:
            return ["-x", "--audio-format", "mp3"]
        }
    }
}

struct WireGuardConf: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    var isSelected: Bool = false
}

struct ActiveTunnel: Identifiable, Hashable {
    let id: String
    let confName: String
    let confPath: String
    let port: Int
    var publicIP: String
    var isOnline: Bool
    var isSubMesh: Bool = true
}

enum TaskStatus: Equatable {
    case queued
    case downloading
    case completed
    case failed(String)
    case cancelled
}

final class DownloadTask: Identifiable, ObservableObject, @unchecked Sendable {
    let id: String
    let url: String
    @Published var title: String
    @Published var status: TaskStatus = .queued
    @Published var percent: Double = 0.0
    @Published var speed: String = "0 KB/s"
    @Published var eta: String = "--:--"
    @Published var totalSize: String = "Calculating..."
    @Published var filename: String = ""
    @Published var savedPath: String = ""
    @Published var assignedPort: Int = 1080
    @Published var tunnelLabel: String = ""
    var process: Process?
    
    init(id: String, url: String) {
        self.id = id
        self.url = url
        self.title = url
    }
}

struct HistoryItem: Identifiable, Codable {
    let id: String
    let url: String
    let title: String
    let filename: String
    let savedPath: String
    let size: String
    let completedAt: String
}

struct DetectedVideo: Identifiable, Hashable {
    let id: String
    let url: String
    let title: String
    let type: String
}

// ========================================================
// LUXURY THEME TOKENS (CHAMPAGNE GOLD & ROSE GOLD)
// ========================================================

struct Theme {
    static let bgBase = Color(red: 0.04, green: 0.04, blue: 0.05)
    static let bgSurface = Color(red: 0.08, green: 0.07, blue: 0.10).opacity(0.85)
    static let bgElevated = Color(red: 0.11, green: 0.10, blue: 0.14)
    static let borderSubtle = Color(red: 0.87, green: 0.73, blue: 0.45).opacity(0.20)
    static let borderHighlight = Color(red: 0.87, green: 0.73, blue: 0.45).opacity(0.48)
    
    static let gold = Color(red: 0.87, green: 0.73, blue: 0.45)
    static let lightGold = Color(red: 0.98, green: 0.88, blue: 0.61)
    static let rose = Color(red: 0.91, green: 0.65, blue: 0.60)
    
    static let goldGradient = LinearGradient(
        colors: [lightGold, gold, rose],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    
    static let progressGradient = LinearGradient(
        colors: [gold, lightGold, rose],
        startPoint: .leading,
        endPoint: .trailing
    )
    
    // macOS 27 Golden Liquid Glass Refractive Gradient
    static let liquidGoldGradient = LinearGradient(
        stops: [
            .init(color: Color(red: 1.00, green: 0.93, blue: 0.68), location: 0.0),
            .init(color: Color(red: 0.90, green: 0.75, blue: 0.38), location: 0.48),
            .init(color: Color(red: 0.78, green: 0.58, blue: 0.18), location: 1.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

func countryFlag(for confName: String) -> String {
    let upper = confName.uppercased()
    if upper.contains("-SG-") || upper.contains("SINGAPORE") { return "🇸🇬" }
    if upper.contains("-NL-") || upper.contains("NETHERLANDS") { return "🇳🇱" }
    if upper.contains("-CA-") || upper.contains("CANADA") { return "🇨🇦" }
    if upper.contains("-US-") || upper.contains("UNITED") { return "🇺🇸" }
    if upper.contains("-MX-") || upper.contains("MEXICO") { return "🇲🇽" }
    if upper.contains("-JP-") || upper.contains("JAPAN") { return "🇯🇵" }
    if upper.contains("-DE-") || upper.contains("GERMANY") { return "🇩🇪" }
    if upper.contains("-UK-") || upper.contains("-GB-") { return "🇬🇧" }
    return "🌐"
}

// macOS 27 Golden Beta Liquid Glass ViewModifier
struct LiquidGlassButtonModifier: ViewModifier {
    var isPrimary: Bool = true
    var cornerRadius: CGFloat = 8
    
    func body(content: Content) -> some View {
        content
            .foregroundStyle(isPrimary ? Color.black : Theme.lightGold)
            .background(
                ZStack {
                    if isPrimary {
                        Theme.liquidGoldGradient
                    } else {
                        Color.white.opacity(0.08)
                    }
                    
                    // Liquid Glass Specular Reflection Highlight Cap (Top Half)
                    VStack {
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isPrimary ? 0.60 : 0.22),
                                Color.white.opacity(isPrimary ? 0.15 : 0.04),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 14)
                        Spacer()
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                // 3D Refractive Glass Edge
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(isPrimary ? 0.85 : 0.40), location: 0.0),
                                .init(color: Theme.gold.opacity(0.75), location: 0.5),
                                .init(color: Color.white.opacity(0.18), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: isPrimary ? Theme.gold.opacity(0.35) : Color.black.opacity(0.25), radius: 6, x: 0, y: 2)
    }
}

extension View {
    func liquidGlassGold(isPrimary: Bool = true, cornerRadius: CGFloat = 8) -> some View {
        self.modifier(LiquidGlassButtonModifier(isPrimary: isPrimary, cornerRadius: cornerRadius))
    }
}

// MARK: - ThemeEngine Liquid Glass Controls

final class HoverModel: ObservableObject {
    @Published var isHovered = false
}

struct LiquidNavigationControl: View {
    let canGoBack: Bool
    let canGoForward: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    
    @StateObject private var backHover = HoverModel()
    @StateObject private var forwardHover = HoverModel()
    
    var body: some View {
        HStack(spacing: 0) {
            Button(action: { if canGoBack { onBack() } }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(canGoBack ? .white : Color.white.opacity(0.25))
                    .frame(width: 28, height: 28)
                    .background(backHover.isHovered && canGoBack ? Color.white.opacity(0.12) : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoBack)
            .onHover { backHover.isHovered = $0 }
            .help("Back (⌘[)")
            
            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 0.5, height: 14)
            
            Button(action: { if canGoForward { onForward() } }) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(canGoForward ? .white : Color.white.opacity(0.25))
                    .frame(width: 28, height: 28)
                    .background(forwardHover.isHovered && canGoForward ? Color.white.opacity(0.12) : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoForward)
            .onHover { forwardHover.isHovered = $0 }
            .help("Forward (⌘])")
        }
        .frame(width: 57, height: 28)
        .background(
            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.08))
                    .background(.ultraThinMaterial)
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.35),
                                Color.white.opacity(0.12)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
            }
        )
        .clipShape(Capsule())
    }
}

struct LiquidCircleButton: View {
    let systemImage: String
    var size: CGFloat = 28
    var iconSize: CGFloat = 11.5
    var tooltip: String? = nil
    let action: () -> Void
    
    @StateObject private var hover = HoverModel()
    
    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundColor(.white.opacity(hover.isHovered ? 1.0 : 0.8))
                .frame(width: size, height: size)
                .background(
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(hover.isHovered ? 0.14 : 0.07))
                            .background(.ultraThinMaterial)
                        Circle()
                            .strokeBorder(Color.white.opacity(hover.isHovered ? 0.30 : 0.15), lineWidth: 0.5)
                    }
                )
                .clipShape(Circle())
                .scaleEffect(hover.isHovered ? 1.05 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { hover.isHovered = $0 }
        .help(tooltip ?? "")
    }
}

struct LiquidPillButton: View {
    let title: String
    var systemImage: String? = nil
    var isPrimary: Bool = true
    var action: () -> Void
    
    @StateObject private var hover = HoverModel()
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage = systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .bold))
            }
            .foregroundColor(isPrimary ? Color.black : Theme.lightGold)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(
                ZStack {
                    if isPrimary {
                        Theme.liquidGoldGradient
                    } else {
                        Color.white.opacity(hover.isHovered ? 0.12 : 0.06)
                            .background(.ultraThinMaterial)
                    }
                    
                    VStack {
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isPrimary ? 0.55 : 0.20),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 13)
                        Spacer()
                    }
                }
            )
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(isPrimary ? 0.85 : 0.35), location: 0.0),
                                .init(color: Theme.gold.opacity(0.60), location: 0.5),
                                .init(color: Color.white.opacity(0.15), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            )
            .shadow(color: isPrimary ? Theme.gold.opacity(0.35) : Color.black.opacity(0.2), radius: hover.isHovered ? 5 : 3, y: 1.5)
            .scaleEffect(hover.isHovered ? 1.02 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { hover.isHovered = $0 }
    }
}

struct LiquidGlassBadge: View {
    let text: String
    var icon: String? = nil
    var tint: Color = Theme.gold
    
    var body: some View {
        HStack(spacing: 4) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
            }
            Text(text)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundColor(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(tint.opacity(0.18))
                .background(.ultraThinMaterial)
                .overlay(
                    Capsule()
                        .strokeBorder(tint.opacity(0.40), lineWidth: 0.5)
                )
        )
        .clipShape(Capsule())
    }
}

struct LiquidGlassCard<Content: View>: View {
    var cornerRadius: CGFloat = 16
    var tintColor: Color = Color.black.opacity(0.20)
    var borderOpacity: Double = 0.12
    @ViewBuilder let content: () -> Content
    
    var body: some View {
        content()
            .background(
                tintColor
                    .background(.ultraThinMaterial)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(borderOpacity * 2.5), location: 0.0),
                                .init(color: Theme.gold.opacity(borderOpacity * 2.0), location: 0.5),
                                .init(color: Color.white.opacity(borderOpacity * 0.8), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            )
    }
}

extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 16, tintColor: Color = Color.black.opacity(0.20), borderOpacity: Double = 0.12) -> some View {
        LiquidGlassCard(cornerRadius: cornerRadius, tintColor: tintColor, borderOpacity: borderOpacity) {
            self
        }
    }
}

// ========================================================
// UBLOCK ORIGIN & BRAVE SHIELDS MILITARY-GRADE ENGINE
// ========================================================

@MainActor
class AdBlockManager: NSObject, ObservableObject, WKScriptMessageHandler {
    static let shared = AdBlockManager()
    
    @Published var shieldsEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(shieldsEnabled, forKey: "ShieldsEnabled")
        }
    }
    
    @Published var blockedCount: Int = 0
    var compiledRuleList: WKContentRuleList?
    
    func isAdUrl(_ urlString: String) -> Bool {
        let low = urlString.lowercased()
        let badKeywords = [
            "magsrv", "exoclick", "trafficjunky", "juicyads", "popads", "tsyndicate",
            "adsterra", "clickadu", "adnxs", "realsrv", "rtmark", "livejasmin",
            "chaturbate", "stripchat", "etahub", "popcash", "trafficfactory",
            "adxpansion", "plugrush", "bngpt", "zeroredirect", "wpmob", "doubleclick",
            "googleadservices", "googlesyndication", "bongacams", "bongacash",
            "exosrv", "traffichunt", "camsoda", "cam4", "flirt4free", "tubecup",
            "ad-delivery", "ptgncdn", "propellerads", "creative.magsrv"
        ]
        return badKeywords.contains(where: { low.contains($0) })
    }
    
    // Aggressive cosmetic CSS injected synchronously at document start
    let uBlockCss = """
    iframe[src*='magsrv'], iframe[src*='exoclick'], iframe[src*='trafficjunky'],
    iframe[src*='juicyads'], iframe[src*='popads'], iframe[src*='tsyndicate'],
    iframe[src*='adsterra'], iframe[src*='realsrv'], iframe[src*='rtmark'],
    iframe[src*='livejasmin'], iframe[src*='chaturbate'], iframe[src*='stripchat'],
    iframe[src*='etahub'], iframe[src*='clickadu'], iframe[src*='adnxs'],
    iframe[src*='zeroredirect'], iframe[src*='trafficfactory'], iframe[src*='adxpansion'],
    iframe[src*='plugrush'], iframe[src*='bngpt'], iframe[src*='wpmob'],
    iframe[id*='ad'], iframe[class*='ad'], iframe[name*='ad'],
    #deskadmiddle, #ifdeskadmiddle, #ifadmiddle, #footadframe, #adstripe, #adinhead,
    #movieplayer-box-adv, #movieplayer-box-adv-iframe, .movieplayer-box-adv-box,
    #movieplayer-box-adv-NTVA, #movieplayer-box-adv-NTVB, #movieplayer-box-adv-NTVC,
    #admobiletop, #admobilemiddle, #admobilefoot, #admobiletopinside, #admobilefootinside,
    .ep-live, a[href*='/cams'], [data-nav-item*='promo'], .cams-block, .promo-cams,
    #live-cams, .cams_wrapper, .live_cams, .chat-widget, #chat-button, .live-chat,
    #a-ads, #taboola, .outbrain, .mgid, .underplayer_banner, .player_banner,
    #underplayer, #ad-bottom, .video-under-banner, .under-player-ads, .under_player_ads,
    .ad, .ads, .advertisement, .ad-banner, .banner-ad, .sponsor,
    [id*='ad-'], [id*='ad_'], [class*='ad-'], [class*='ad_'],
    [id*='banner'], [class*='banner'], .video-ad, .ad-overlay, .popunder,
    #rmp-player-ad, .ep-ad, .ad-container, .hd-ad,
    div[data-ad], div[data-banner], div[data-ad-unit],
    div[id^="ad_"], div[class^="ad_"], div[id*="_ad_"], div[class*="_ad_"],
    div[id*="sponsor"], div[class*="sponsor"], section[id*="sponsor"], section[class*="sponsor"],
    div[id*="interstitial"], div[class*="interstitial"],
    div[style*="position: fixed"][style*="bottom: 0"],
    div[style*="position: fixed"][style*="bottom:0"],
    div[style*="z-index: 99999"], div[style*="z-index: 2147483647"] {
        display: none !important;
        visibility: hidden !important;
        height: 0px !important;
        width: 0px !important;
        min-height: 0px !important;
        max-height: 0px !important;
        opacity: 0 !important;
        pointer-events: none !important;
        position: absolute !important;
        left: -99999px !important;
        z-index: -9999 !important;
    }
    """
    
    // Continuous MutationObserver script that actively destroys injected ad elements
    var uBlockScript: String {
        """
        (function() {
            // 1. Inject immediate cosmetic CSS
            var style = document.createElement('style');
            style.type = 'text/css';
            style.id = 'lotus-ublock-css';
            style.innerHTML = `\(uBlockCss)`;
            (document.head || document.documentElement).appendChild(style);

            // 2. Intercept window.open popup spam
            var origOpen = window.open;
            window.open = function(url, name, specs) {
                console.log('[uBlock Origin] Blocked popup window.open:', url);
                try { window.webkit.messageHandlers.adBlockHandler.postMessage(1); } catch(e) {}
                return null;
            };

            // 3. Intercept ad clicks in the capture phase before page handlers can hijack
            document.addEventListener('click', function(e) {
                var target = e.target;
                while (target && target !== document.body && target !== document.documentElement) {
                    if (target.tagName === 'A') {
                        var href = (target.getAttribute('href') || '').toLowerCase();
                        var bad = ['magsrv', 'exoclick', 'trafficjunky', 'juicyads', 'popads', 'tsyndicate', 'adsterra', 'chaturbate', 'stripchat', 'livejasmin', 'realsrv', 'rtmark', 'clickadu', 'zeroredirect', 'etahub', 'popcash', 'trafficfactory', 'adxpansion', 'bongacams', 'camsoda'];
                        for (var i = 0; i < bad.length; i++) {
                            if (href.indexOf(bad[i]) !== -1) {
                                e.preventDefault();
                                e.stopPropagation();
                                e.stopImmediatePropagation();
                                console.log('[uBlock Origin] Neutered ad click:', href);
                                try { window.webkit.messageHandlers.adBlockHandler.postMessage(1); } catch(err) {}
                                return false;
                            }
                        }
                    }
                    target = target.parentElement;
                }
            }, true);

            // 4. Purge function destroying player ads, popups, desktop widgets & banners
            var adSelectors = [
                "#deskadmiddle", "#ifdeskadmiddle", "#ifadmiddle", "#footadframe", "#adstripe", "#adinhead",
                "#movieplayer-box-adv", "#movieplayer-box-adv-iframe", ".movieplayer-box-adv-box",
                "#movieplayer-box-adv-NTVA", "#movieplayer-box-adv-NTVB", "#movieplayer-box-adv-NTVC",
                "#admobiletop", "#admobilemiddle", "#admobilefoot", "#admobiletopinside", "#admobilefootinside",
                ".ep-live", "a[href*='/cams']", "[data-nav-item*='promo']",
                ".cams-block", ".promo-cams", "#live-cams", ".cams_wrapper", ".live_cams",
                ".chat-widget", "#chat-button", ".live-chat", "#a-ads", "#taboola", ".outbrain", ".mgid",
                ".underplayer_banner", ".player_banner", "#underplayer", "#ad-bottom", ".video-under-banner",
                ".under-player-ads", ".under_player_ads",
                "iframe[src*='magsrv']", "iframe[src*='exoclick']", "iframe[src*='trafficjunky']",
                "iframe[src*='juicyads']", "iframe[src*='popads']", "iframe[src*='tsyndicate']",
                "iframe[src*='adsterra']", "iframe[src*='realsrv']", "iframe[src*='rtmark']",
                "div[id*='movieplayer-box-adv']", "div[id^='ad_']", "div[class^='ad_']",
                "div[id*='_ad_']", "div[class*='_ad_']", "div[data-ad]", "div[data-banner]",
                "div[style*='z-index: 99999']", "div[style*='z-index: 2147483647']"
            ];

            function purgeAds() {
                var removed = 0;
                adSelectors.forEach(function(sel) {
                    var els = document.querySelectorAll(sel);
                    for (var i = 0; i < els.length; i++) {
                        els[i].remove();
                        removed++;
                    }
                });
                if (removed > 0) {
                    try { window.webkit.messageHandlers.adBlockHandler.postMessage(removed); } catch(e) {}
                }
            }

            // High frequency interval (every 80ms for first 10s, then 250ms)
            purgeAds();
            var count = 0;
            var timer = setInterval(function() {
                purgeAds();
                count++;
                if (count > 120) {
                    clearInterval(timer);
                    setInterval(purgeAds, 250);
                }
            }, 80);

            // Continuous MutationObserver
            var observer = new MutationObserver(function() {
                purgeAds();
            });
            observer.observe(document.documentElement, { childList: true, subtree: true });

            document.addEventListener('DOMContentLoaded', purgeAds);
            window.addEventListener('load', purgeAds);
        })();
        """
    }
    
    // Network blocking rules
    private let adBlockRulesJson = """
    [
        {
            "trigger": {
                "url-filter": ".*",
                "if-domain": [
                    "*doubleclick.net*",
                    "*googlesyndication.com*",
                    "*googleadservices.com*",
                    "*popads.net*",
                    "*propellerads.com*",
                    "*exoclick.com*",
                    "*juicyads.com*",
                    "*trafficjunky.com*",
                    "*adsterra.com*",
                    "*clickadu.com*",
                    "*adnxs.com*",
                    "*ad-delivery.net*",
                    "*a.magsrv.com*",
                    "*s.magsrv.com*",
                    "*syndication.magsrv.com*",
                    "*creative.magsrv.com*",
                    "*syndication.exoclick.com*",
                    "*popcash.net*",
                    "*ero-advertising.com*",
                    "*trafficfactory.biz*",
                    "*adxpansion.com*",
                    "*plugrush.com*",
                    "*tsyndicate.com*",
                    "*etahub.com*",
                    "*chaturbate.com*",
                    "*stripchat.com*",
                    "*livejasmin.com*",
                    "*bngpt.com*",
                    "*realsrv.com*",
                    "*ptgncdn.com*",
                    "*zeroredirect.com*",
                    "*wpmob.com*",
                    "*bongacams.com*",
                    "*bongacash.com*",
                    "*camsoda.com*",
                    "*rtmark.net*"
                ]
            },
            "action": {
                "type": "block"
            }
        },
        {
            "trigger": {
                "url-filter": ".*"
            },
            "action": {
                "type": "css-display-none",
                "selector": ".ad, .ads, .advertisement, .ad-banner, .banner-ad, iframe[src*='ads'], iframe[src*='exoclick'], iframe[src*='trafficjunky'], iframe[src*='juicyads'], iframe[src*='magsrv'], iframe[src*='popads'], .sponsor, div[id*='ad-'], div[class*='ad-container'], .video-ad, .ad-overlay, .popunder, [class*='banner'], #a-ads, div[id*='banner'], .banner_box, .ad_box, #ad-bottom, .sticky-ad, .floating-ad, .video-under-banner, .cams-block, .promo-cams, #live-cams, .cams_wrapper, .live_cams, .chat-widget, #chat-button, .live-chat, #deskadmiddle, #ifdeskadmiddle, #footadframe, #adstripe, #adinhead, #movieplayer-box-adv"
            }
        }
    ]
    """
    
    override init() {
        super.init()
        self.shieldsEnabled = UserDefaults.standard.object(forKey: "ShieldsEnabled") as? Bool ?? true
        lookupOrCompileRules()
    }
    
    func lookupOrCompileRules() {
        guard let store = WKContentRuleListStore.default() else { return }
        
        // Use versioned rule identifier to ensure fresh rules are compiled
        store.lookUpContentRuleList(forIdentifier: "LotusBraveShields_v5") { [weak self] ruleList, _ in
            Task { @MainActor in
                if let ruleList = ruleList {
                    self?.compiledRuleList = ruleList
                } else {
                    self?.compileRules()
                }
            }
        }
    }
    
    func compileRules() {
        guard let store = WKContentRuleListStore.default() else { return }
        store.compileContentRuleList(forIdentifier: "LotusBraveShields_v5", encodedContentRuleList: adBlockRulesJson) { [weak self] ruleList, _ in
            Task { @MainActor in
                if let ruleList = ruleList {
                    self?.compiledRuleList = ruleList
                }
            }
        }
    }
    
    // Script message handler receiving live blocked count from webpage
    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        Task { @MainActor in
            if message.name == "adBlockHandler", let count = message.body as? Int {
                self.blockedCount += count
            }
        }
    }
}

// ========================================================
// MULTI-TAB BROWSER STATE & MANAGEMENT
// ========================================================

class BrowserTabItem: Identifiable, ObservableObject, @unchecked Sendable {
    let id: UUID
    @Published var title: String
    @Published var urlInput: String
    @Published var currentURL: String
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var isLoading: Bool = false
    @Published var progress: Double = 0.0
    @Published var detectedVideos: [DetectedVideo] = []
    
    // Per-Tab Isolated SOCKS5 WireGuard Tunnel Assignment
    @Published var assignedPort: Int? = nil // nil = Follow Main VPN; specific port = pinned; 0 = Direct ISP
    @Published var assignedName: String = "Auto (Main VPN)"
    var currentBoundPort: Int? = nil
    
    var webView: WKWebView?
    
    init(id: UUID = UUID(), title: String = "Eporner", url: String = "https://www.eporner.com") {
        self.id = id
        self.title = title
        self.urlInput = url
        self.currentURL = url
    }
    
    func effectivePort(primaryPort: Int) -> Int {
        if let assigned = assignedPort {
            return assigned
        }
        return primaryPort
    }
}

@MainActor
class BrowserTabManager: ObservableObject {
    @Published var tabs: [BrowserTabItem] = []
    @Published var activeTabId: UUID
    @Published var showDetectedSheet: Bool = false
    
    init() {
        let initialTab = BrowserTabItem(title: "Eporner", url: "https://www.eporner.com")
        self.tabs = [initialTab]
        self.activeTabId = initialTab.id
    }
    
    var activeTab: BrowserTabItem {
        tabs.first(where: { $0.id == activeTabId }) ?? tabs[0]
    }
    
    func createNewTab(url: String = "https://www.eporner.com") {
        let newTab = BrowserTabItem(title: "New Tab", url: url)
        tabs.append(newTab)
        activeTabId = newTab.id
    }
    
    func setTabTunnel(tab: BrowserTabItem, port: Int?, name: String) {
        tab.assignedPort = port
        tab.assignedName = name
        tab.currentBoundPort = nil
        tab.webView = nil
        objectWillChange.send()
    }
    
    func closeTab(id: UUID) {
        guard tabs.count > 1 else {
            if let first = tabs.first {
                first.urlInput = "https://www.eporner.com"
                first.title = "Eporner"
                navigate(tab: first, to: "https://www.eporner.com")
            }
            return
        }
        
        if let idx = tabs.firstIndex(where: { $0.id == id }) {
            tabs.remove(at: idx)
            if activeTabId == id {
                let nextIdx = max(0, idx - 1)
                activeTabId = tabs[nextIdx].id
            }
        }
    }
    
    func navigate(tab: BrowserTabItem, to urlString: String) {
        var clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.lowercased().hasPrefix("http://") && !clean.lowercased().hasPrefix("https://") {
            if clean.contains(".") && !clean.contains(" ") {
                clean = "https://" + clean
            } else {
                clean = "https://duckduckgo.com/?q=" + (clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? clean)
            }
        }
        tab.urlInput = clean
        if let url = URL(string: clean) {
            tab.webView?.load(URLRequest(url: url))
        }
    }
    
    func scanForVideos(tab: BrowserTabItem) {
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
}

// Multi-Tab WebKit Container (Maintains memory & tab state)
struct TabbedWebContainerView: NSViewRepresentable {
    @ObservedObject var tabManager: BrowserTabManager
    @ObservedObject var adBlockManager: AdBlockManager
    let proxyPort: Int
    let useProxy: Bool
    
    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        return container
    }
    
    func updateNSView(_ nsView: NSView, context: Context) {
        let activeTab = tabManager.activeTab
        let targetPort = activeTab.effectivePort(primaryPort: proxyPort)
        let isDirect = (targetPort == 0) || !useProxy
        
        let webView: WKWebView
        if let existing = activeTab.webView, activeTab.currentBoundPort == targetPort {
            webView = existing
        } else {
            let config = WKWebViewConfiguration()
            
            // 1. SOCKS5 Proxy routing on WKWebsiteDataStore (Per-Tab Isolated Sandbox!)
            if #available(macOS 14.0, *), !isDirect {
                let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(integerLiteral: UInt16(targetPort)))
                let proxyConfig = ProxyConfiguration(socksv5Proxy: endpoint)
                let store = WKWebsiteDataStore.nonPersistent()
                store.proxyConfigurations = [proxyConfig]
                config.websiteDataStore = store
            }
            
            // 2. Brave / uBlock AdBlock Rule List
            if adBlockManager.shieldsEnabled, let ruleList = adBlockManager.compiledRuleList {
                config.userContentController.add(ruleList)
            }
            
            // 3. Script Message Handler for Ad Counter
            config.userContentController.add(adBlockManager, name: "adBlockHandler")
            
            // 4. Synchronous uBlock Origin Scriptlet & Cosmetic Injection
            if adBlockManager.shieldsEnabled {
                let uBlockUserScript = WKUserScript(
                    source: adBlockManager.uBlockScript,
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: false
                )
                config.userContentController.addUserScript(uBlockUserScript)
            }
            
            // 5. Suppress automatic popup spam
            config.preferences.javaScriptCanOpenWindowsAutomatically = false
            config.applicationNameForUserAgent = "Version/17.5 Safari/605.1.15"
            
            let wv = WKWebView(frame: nsView.bounds, configuration: config)
            wv.autoresizingMask = [.width, .height]
            
            let coordinator = context.coordinator
            wv.navigationDelegate = coordinator
            wv.uiDelegate = coordinator
            coordinator.setupObservers(for: wv, tab: activeTab)
            
            activeTab.webView = wv
            activeTab.currentBoundPort = targetPort
            if let url = URL(string: activeTab.urlInput) {
                wv.load(URLRequest(url: url))
            }
            webView = wv
        }
        
        if nsView.subviews.first !== webView {
            nsView.subviews.forEach { $0.removeFromSuperview() }
            webView.frame = nsView.bounds
            webView.autoresizingMask = [.width, .height]
            nsView.addSubview(webView)
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: TabbedWebContainerView
        var progressObservations: [UUID: NSKeyValueObservation] = [:]
        
        init(_ parent: TabbedWebContainerView) {
            self.parent = parent
        }
        
        func setupObservers(for webView: WKWebView, tab: BrowserTabItem) {
            let obs = webView.observe(\.estimatedProgress, options: [.new]) { [weak tab] wv, _ in
                Task { @MainActor in
                    tab?.progress = wv.estimatedProgress
                }
            }
            progressObservations[tab.id] = obs
        }
        
        // Intercept window.open / popup requests from webpage
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let targetUrl = navigationAction.request.url?.absoluteString, !targetUrl.isEmpty, targetUrl != "about:blank" {
                if AdBlockManager.shared.isAdUrl(targetUrl) {
                    Task { @MainActor in
                        AdBlockManager.shared.blockedCount += 1
                    }
                    return nil
                }
                // If it's a legitimate user link with target="_blank", open as a new vertical tab in Zen Browser!
                Task { @MainActor in
                    self.parent.tabManager.createNewTab(url: targetUrl)
                }
            }
            return nil
        }
        
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                self.parent.tabManager.activeTab.isLoading = true
            }
        }
        
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url?.absoluteString.lowercased() ?? ""
            
            // 1. Block ad networks directly at navigation level
            if AdBlockManager.shared.isAdUrl(url) {
                Task { @MainActor in
                    AdBlockManager.shared.blockedCount += 1
                }
                decisionHandler(.cancel)
                return
            }
            
            // 2. Block popup new-frame requests (window.open / click-hijack tabs)
            if navigationAction.targetFrame == nil {
                if !url.isEmpty && url != "about:blank" {
                    Task { @MainActor in
                        self.parent.tabManager.createNewTab(url: navigationAction.request.url?.absoluteString ?? url)
                    }
                }
                decisionHandler(.cancel)
                return
            }
            
            decisionHandler(.allow)
        }
        
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                let active = self.parent.tabManager.activeTab
                active.isLoading = false
                if let url = webView.url?.absoluteString {
                    active.currentURL = url
                    active.urlInput = url
                }
                if let t = webView.title, !t.isEmpty {
                    active.title = t
                }
                active.canGoBack = webView.canGoBack
                active.canGoForward = webView.canGoForward
                
                // Force-purge any lingering ad elements & widgets
                let purgeScript = """
                (function() {
                    var bad = document.querySelectorAll("#deskadmiddle, #ifdeskadmiddle, #ifadmiddle, #footadframe, #adstripe, #adinhead, #movieplayer-box-adv, #movieplayer-box-adv-iframe, .movieplayer-box-adv-box, #admobiletop, #admobilemiddle, #admobilefoot, .underplayer_banner, iframe[src*='magsrv'], iframe[src*='exoclick'], .cams-block, .promo-cams, #live-cams, .cams_wrapper, .live_cams, .chat-widget, #chat-button, .live-chat, #a-ads, #taboola, .outbrain, .mgid, .under-player-ads");
                    bad.forEach(function(el) { el.remove(); });
                })();
                """
                _ = try? await webView.evaluateJavaScript(purgeScript)
                
                // Scan for videos on page load
                self.parent.tabManager.scanForVideos(tab: active)
            }
        }
        
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                self.parent.tabManager.activeTab.isLoading = false
            }
        }
    }
}

// ========================================================
// DOWNLOADER ENGINE & MULTI-SOCKS5 TUNNEL MESH
// ========================================================

@MainActor
class DownloaderViewModel: ObservableObject {
    @Published var selectedTab: AppTab = .browser
    @Published var isSidebarCollapsed: Bool = false
    
    @Published var proxyMode: ProxyMode = .wireguard {
        didSet {
            UserDefaults.standard.set(proxyMode.rawValue, forKey: "ProxyMode")
            switchProxyMode()
        }
    }
    
    @Published var availableConfs: [WireGuardConf] = []
    @Published var activeTunnels: [ActiveTunnel] = []
    @Published var primaryTunnelId: String = "" {
        didSet {
            UserDefaults.standard.set(primaryTunnelId, forKey: "PrimaryTunnelId")
        }
    }
    
    var primaryTunnel: ActiveTunnel? {
        if !primaryTunnelId.isEmpty, let match = activeTunnels.first(where: { $0.id == primaryTunnelId }) {
            return match
        }
        return activeTunnels.first
    }
    
    var primaryPort: Int {
        primaryTunnel?.port ?? 1080
    }
    
    func setPrimaryTunnel(tunnel: ActiveTunnel) {
        self.primaryTunnelId = tunnel.id
        showToast("⭐ Main VPN set to \(countryFlag(for: tunnel.confName)) \(tunnel.confName) (Port \(tunnel.port))")
    }
    
    func toggleSubMesh(tunnel: ActiveTunnel) {
        if let idx = activeTunnels.firstIndex(where: { $0.id == tunnel.id }) {
            activeTunnels[idx].isSubMesh.toggle()
            let state = activeTunnels[idx].isSubMesh ? "enabled for downloads" : "excluded from downloads"
            showToast("⚡ \(tunnel.confName) \(state)")
        }
    }
    
    @Published var isMultiTunnelBonding: Bool = true {
        didSet {
            UserDefaults.standard.set(isMultiTunnelBonding, forKey: "MultiTunnelBonding")
        }
    }
    
    @Published var saveFolder: String = "" {
        didSet {
            UserDefaults.standard.set(saveFolder, forKey: "SaveFolder")
        }
    }
    
    @Published var quality: DownloadQuality = .p1080 {
        didSet {
            UserDefaults.standard.set(quality.rawValue, forKey: "Quality")
        }
    }
    
    @Published var proxyActive: Bool = false
    @Published var proxyStatusText: String = "Checking tunnel..."
    @Published var publicIP: String = ""
    
    @Published var urlInputText: String = ""
    @Published var detectedUrlsCount: Int = 0
    
    @Published var tasks: [DownloadTask] = []
    @Published var history: [HistoryItem] = []
    
    @Published var toastMessage: String? = nil
    
    private var tunnelRoundRobinIndex: Int = 0
    private let historyFile: URL
    
    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("LotusDownloader")
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.historyFile = appSupport.appendingPathComponent("history.json")
        self.isMultiTunnelBonding = UserDefaults.standard.object(forKey: "MultiTunnelBonding") as? Bool ?? true
        
        loadSavedPreferences()
        loadHistory()
        scanConfigs()
        
        if proxyMode == .wireguard {
            startWireguardTunnels()
        } else {
            testProxyConnection()
        }
    }
    
    func showToast(_ msg: String) {
        withAnimation(.spring()) {
            self.toastMessage = msg
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            withAnimation(.easeOut) {
                if self.toastMessage == msg {
                    self.toastMessage = nil
                }
            }
        }
    }
    
    private func loadSavedPreferences() {
        if let savedMode = UserDefaults.standard.string(forKey: "ProxyMode"),
           let mode = ProxyMode(rawValue: savedMode) {
            self.proxyMode = mode
        }
        
        if let savedQuality = UserDefaults.standard.string(forKey: "Quality"),
           let q = DownloadQuality(rawValue: savedQuality) {
            self.quality = q
        }
        
        if let savedPrimary = UserDefaults.standard.string(forKey: "PrimaryTunnelId") {
            self.primaryTunnelId = savedPrimary
        }
        
        let preferredFolder = UserDefaults.standard.string(forKey: "SaveFolder")
        if let preferredFolder = preferredFolder, FileManager.default.fileExists(atPath: preferredFolder) {
            self.saveFolder = preferredFolder
        } else {
            self.saveFolder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? "/tmp"
        }
    }
    
    func scanConfigs() {
        var confs: [WireGuardConf] = []
        var seen = Set<String>()
        
        // 1. Saved paths from previous user sessions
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
        
        // 2. Application Support WireGuard directory
        let appSupportConfs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LotusDownloader/WireGuardConfs")
        if let appSupportConfs = appSupportConfs {
            try? FileManager.default.createDirectory(at: appSupportConfs, withIntermediateDirectories: true)
        }
        
        let home = FileManager.default.homeDirectoryForCurrentUser
        var searchDirs = [
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Desktop")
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
        
        // Prioritize ultra-low latency Singapore first for Asia/India (~35ms latency), then Netherlands, then US/CA/MX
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
    
    func toggleConfSelection(conf: WireGuardConf) {
        if let idx = availableConfs.firstIndex(where: { $0.id == conf.id }) {
            availableConfs[idx].isSelected.toggle()
            startWireguardTunnels()
        }
    }
    
    func switchProxyMode() {
        if proxyMode == .wireguard {
            startWireguardTunnels()
        } else {
            let killProc = Process()
            killProc.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            killProc.arguments = ["-f", "wireproxy"]
            try? killProc.run()
            testProxyConnection()
        }
    }
    
    // Multi-SOCKS5 WireGuard Tunnel Mesh launcher
    func startWireguardTunnels() {
        let selected = availableConfs.filter { $0.isSelected }
        guard !selected.isEmpty else {
            self.proxyActive = false
            self.proxyStatusText = "No WireGuard .conf selected"
            self.activeTunnels.removeAll()
            return
        }
        
        self.proxyActive = false
        self.proxyStatusText = "Starting \(selected.count) SOCKS5 Tunnel(s)..."
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            let killProc = Process()
            killProc.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            killProc.arguments = ["-f", "wireproxy"]
            try? killProc.run()
            killProc.waitUntilExit()
            Thread.sleep(forTimeInterval: 0.3)
            
            var startedTunnels: [ActiveTunnel] = []
            
            for (idx, conf) in selected.enumerated() {
                let port = 1080 + idx
                guard let content = try? String(contentsOfFile: conf.path, encoding: .utf8) else { continue }
                
                var lines: [String] = []
                for rawLine in content.components(separatedBy: .newlines) {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("Address") {
                        lines.append("Address = 10.2.0.2/32")
                    } else if trimmed.hasPrefix("DNS") {
                        lines.append("DNS = 10.2.0.1, 1.1.1.1, 8.8.8.8")
                    } else if trimmed.hasPrefix("AllowedIPs") {
                        lines.append("AllowedIPs = 0.0.0.0/0")
                    } else if trimmed.hasPrefix("# Endpoint = [") || (trimmed.hasPrefix("Endpoint") && trimmed.contains("[")) {
                        continue
                    } else {
                        lines.append(rawLine)
                    }
                }
                var modified = lines.joined(separator: "\n")
                if !modified.contains("MTU") {
                    modified = modified.replacingOccurrences(of: "[Interface]", with: "[Interface]\nMTU = 1280")
                }
                if !modified.contains("[Socks5]") {
                    modified += "\n\n[Socks5]\nBindAddress = 127.0.0.1:\(port)\n"
                } else {
                    modified = modified.replacingOccurrences(of: "BindAddress = 127.0.0.1:1080", with: "BindAddress = 127.0.0.1:\(port)")
                }
                
                let tempConf = "/tmp/lotus-wireproxy-\(port).conf"
                try? modified.write(toFile: tempConf, atomically: true, encoding: .utf8)
                
                let wpProc = Process()
                wpProc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/wireproxy")
                wpProc.arguments = ["-c", tempConf]
                wpProc.standardOutput = nil
                wpProc.standardError = nil
                try? wpProc.run()
                
                startedTunnels.append(ActiveTunnel(
                    id: conf.id,
                    confName: conf.name,
                    confPath: conf.path,
                    port: port,
                    publicIP: "Connecting...",
                    isOnline: false
                ))
            }
            
            Thread.sleep(forTimeInterval: 1.5)
            
            DispatchQueue.main.async {
                self.activeTunnels = startedTunnels
                self.testProxyConnection()
            }
        }
    }
    
    func testProxyConnection() {
        self.proxyStatusText = "Testing Tunnel Mesh..."
        let currentMode = self.proxyMode
        let tunnels = self.activeTunnels
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            if currentMode == .direct {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                proc.arguments = ["-s", "-m", "4", "https://api.ipify.org"]
                let pipe = Pipe()
                proc.standardOutput = pipe
                try? proc.run()
                proc.waitUntilExit()
                let ip = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                
                DispatchQueue.main.async {
                    self.proxyActive = !ip.isEmpty
                    self.publicIP = ip
                    self.proxyStatusText = "● Direct ISP (\(ip))"
                }
                return
            }
            
            let group = DispatchGroup()
            let lock = NSLock()
            var results: [String: String] = [:]
            var verifiedCount = 0
            var primaryIP = ""
            
            for tunnel in tunnels {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    var verifiedIP = ""
                    for endpointURL in ["https://api.ipify.org", "https://icanhazip.com", "https://ifconfig.me/ip"] {
                        let proc = Process()
                        proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                        proc.arguments = ["-s", "-m", "3.5", "--socks5-hostname", "127.0.0.1:\(tunnel.port)", endpointURL]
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
                    
                    lock.lock()
                    results[tunnel.id] = verifiedIP
                    if !verifiedIP.isEmpty {
                        verifiedCount += 1
                        if primaryIP.isEmpty { primaryIP = verifiedIP }
                    }
                    lock.unlock()
                    group.leave()
                }
            }
            
            group.wait()
            
            DispatchQueue.main.async {
                for (tunnelId, ip) in results {
                    if let idx = self.activeTunnels.firstIndex(where: { $0.id == tunnelId }) {
                        if !ip.isEmpty {
                            self.activeTunnels[idx].publicIP = ip
                            self.activeTunnels[idx].isOnline = true
                        } else {
                            self.activeTunnels[idx].publicIP = "Offline / Timeout"
                            self.activeTunnels[idx].isOnline = false
                        }
                    }
                }
                
                if verifiedCount > 0 {
                    self.proxyActive = true
                    self.publicIP = primaryIP
                    if currentMode == .wireguard {
                        self.proxyStatusText = "● \(verifiedCount) Tunnel(s) Active (Bonded Mesh)"
                    } else {
                        self.proxyStatusText = "● Tor Active (\(primaryIP))"
                    }
                } else {
                    self.proxyActive = false
                    self.proxyStatusText = "All Tunnels Offline"
                }
            }
        }
    }
    
    func updateDetectedUrls() {
        let urls = extractUrls(from: urlInputText)
        self.detectedUrlsCount = urls.count
    }
    
    func extractUrls(from text: String) -> [String] {
        let lines = text.components(separatedBy: CharacterSet.newlines)
        return lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
    }
    
    func addSingleTask(url: String, title: String? = nil) {
        let task = DownloadTask(id: UUID().uuidString, url: url)
        if let title = title, !title.isEmpty {
            task.title = title
        }
        assignTunnelToTask(task)
        tasks.append(task)
        showToast("⚡ Queued: \(task.title.prefix(30))... (Port \(task.assignedPort))")
        processQueue()
    }
    
    func addBatchTasks(urls: [String]) {
        guard !urls.isEmpty else { return }
        for url in urls {
            let task = DownloadTask(id: UUID().uuidString, url: url)
            assignTunnelToTask(task)
            tasks.append(task)
        }
        showToast("⚡ Queued \(urls.count) video(s) distributed across Multi-SOCKS5 Mesh")
        processQueue()
    }
    
    private func assignTunnelToTask(_ task: DownloadTask) {
        if proxyMode == .wireguard && !activeTunnels.isEmpty {
            let meshTunnels = activeTunnels.filter { $0.isOnline && $0.isSubMesh }
            let pool = !meshTunnels.isEmpty ? meshTunnels : (activeTunnels.filter { $0.isOnline }.isEmpty ? activeTunnels : activeTunnels.filter { $0.isOnline })
            let selected = pool[tunnelRoundRobinIndex % pool.count]
            task.assignedPort = selected.port
            task.tunnelLabel = "\(countryFlag(for: selected.confName)) \(selected.confName) (:\(selected.port))"
            tunnelRoundRobinIndex += 1
        } else if proxyMode == .tor {
            task.assignedPort = 9050
            task.tunnelLabel = "Tor (:9050)"
        } else {
            task.assignedPort = 0
            task.tunnelLabel = "Direct ISP"
        }
    }
    
    func startBatchDownload() {
        let urls = extractUrls(from: urlInputText)
        guard !urls.isEmpty else { return }
        
        for url in urls {
            let task = DownloadTask(id: UUID().uuidString, url: url)
            assignTunnelToTask(task)
            tasks.append(task)
        }
        
        self.urlInputText = ""
        self.detectedUrlsCount = 0
        showToast("⚡ Queued \(urls.count) videos into Multi-Stream Mesh")
        processQueue()
    }
    
    func processQueue() {
        let maxConcurrent = max(2, activeTunnels.count)
        let activeCount = tasks.filter { $0.status == .downloading }.count
        guard activeCount < maxConcurrent else { return }
        
        guard let nextTask = tasks.first(where: { $0.status == .queued }) else { return }
        
        nextTask.status = .downloading
        self.executeDownload(task: nextTask)
    }
    
    private func executeDownload(task: DownloadTask) {
        var args = ["--newline", "--no-mtime"]
        
        if task.assignedPort > 0 {
            args.append(contentsOf: ["--proxy", "socks5://127.0.0.1:\(task.assignedPort)"])
        }
        
        // 16 Parallel Chunk Streams & High-speed TCP window buffering
        args.append(contentsOf: [
            "-N", "16",
            "--buffer-size", "16M",
            "--http-chunk-size", "10M",
            "--socket-timeout", "15",
            "--retries", "10"
        ])
        args.append(contentsOf: quality.formatArg)
        args.append(contentsOf: ["-P", saveFolder])
        args.append(contentsOf: ["-o", "%(title)s [%(id)s].%(ext)s"])
        args.append(task.url)
        
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/yt-dlp")
        proc.arguments = args
        task.process = proc
        
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        
        pipe.fileHandleForReading.readabilityHandler = { [weak task] handle in
            let data = handle.availableData
            guard !data.isEmpty, let task = task, let text = String(data: data, encoding: .utf8) else { return }
            let lines = text.components(separatedBy: .newlines)
            for line in lines where !line.isEmpty {
                DispatchQueue.main.async {
                    self.parseOutputLine(line: line, task: task)
                }
            }
        }
        
        proc.terminationHandler = { [weak self, weak task] p in
            pipe.fileHandleForReading.readabilityHandler = nil
            guard let self = self, let task = task else { return }
            
            DispatchQueue.main.async {
                if p.terminationStatus == 0 {
                    task.percent = 100.0
                    task.status = .completed
                    
                    let historyItem = HistoryItem(
                        id: task.id,
                        url: task.url,
                        title: task.title,
                        filename: task.filename.isEmpty ? (URL(string: task.url)?.lastPathComponent ?? "video.mp4") : task.filename,
                        savedPath: task.savedPath,
                        size: task.totalSize,
                        completedAt: DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
                    )
                    self.history.insert(historyItem, at: 0)
                    self.saveHistory()
                    self.showToast("✓ Download Finished: \(task.title.prefix(30))")
                    
                    let trackerPath = (self.saveFolder as NSString).appendingPathComponent("download_tracker.txt")
                    let entry = "[\(Date().description)] \(task.title) | \(task.url)\n"
                    if let data = entry.data(using: .utf8) {
                        if let fileHandle = FileHandle(forWritingAtPath: trackerPath) {
                            fileHandle.seekToEndOfFile()
                            fileHandle.write(data)
                            fileHandle.closeFile()
                        } else {
                            try? entry.write(toFile: trackerPath, atomically: true, encoding: .utf8)
                        }
                    }
                } else if task.status != .cancelled {
                    task.status = .failed("Exited with code \(p.terminationStatus)")
                }
                
                self.processQueue()
            }
        }
        
        do {
            try proc.run()
        } catch {
            DispatchQueue.main.async {
                task.status = .failed(error.localizedDescription)
                self.processQueue()
            }
        }
    }
    
    private func parseOutputLine(line: String, task: DownloadTask) {
        if line.contains("[download]") && line.contains("%") {
            let parts = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            if let pctIdx = parts.firstIndex(where: { $0.hasSuffix("%") }) {
                let cleanPct = parts[pctIdx].replacingOccurrences(of: "%", with: "")
                if let pct = Double(cleanPct) {
                    task.percent = pct
                }
            }
            if let ofIdx = parts.firstIndex(of: "of"), ofIdx + 1 < parts.count {
                task.totalSize = parts[ofIdx + 1].replacingOccurrences(of: "~", with: "")
            }
            if let atIdx = parts.firstIndex(of: "at"), atIdx + 1 < parts.count {
                task.speed = parts[atIdx + 1]
            }
            if let etaIdx = parts.firstIndex(of: "ETA"), etaIdx + 1 < parts.count {
                task.eta = parts[etaIdx + 1]
            }
        }
        
        if line.contains("[download] Destination:") {
            let path = line.replacingOccurrences(of: "[download] Destination:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            task.savedPath = path
            task.filename = (path as NSString).lastPathComponent
            if task.title == task.url {
                task.title = task.filename
            }
        }
        
        if line.contains("has already been downloaded") {
            task.percent = 100.0
            task.status = .completed
        }
        
        if line.contains("[info]") && line.contains("Downloading 1 format(s):") {
            if let colonIdx = line.firstIndex(of: ":") {
                let sub = String(line[..<colonIdx]).replacingOccurrences(of: "[info]", with: "").trimmingCharacters(in: .whitespaces)
                if !sub.isEmpty {
                    task.title = sub
                }
            }
        }
    }
    
    func cancelTask(_ task: DownloadTask) {
        task.status = .cancelled
        task.process?.terminate()
        processQueue()
    }
    
    func clearHistory() {
        self.history.removeAll()
        saveHistory()
    }
    
    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            try? data.write(to: historyFile)
        }
    }
    
    private func loadHistory() {
        if let data = try? Data(contentsOf: historyFile),
           let list = try? JSONDecoder().decode([HistoryItem].self, from: data) {
            self.history = list
        }
    }
    
    func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: saveFolder)
        if panel.runModal() == .OK, let url = panel.url {
            self.saveFolder = url.path
        }
    }
    
    func chooseConfFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if panel.runModal() == .OK {
            for url in panel.urls where url.pathExtension.lowercased() == "conf" {
                let path = url.path
                if !availableConfs.contains(where: { $0.path == path }) {
                    availableConfs.append(WireGuardConf(id: path, name: url.lastPathComponent, path: path, isSelected: true))
                }
            }
            UserDefaults.standard.set(availableConfs.map { $0.path }, forKey: "SavedConfPaths")
            startWireguardTunnels()
        }
    }
    
    func chooseConfFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if panel.runModal() == .OK, let folderURL = panel.url {
            importConfsFromDirectory(folderURL)
        }
    }
    
    func importConfsFromDirectory(_ dir: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        var addedCount = 0
        for file in files where file.pathExtension.lowercased() == "conf" {
            let path = file.path
            if !availableConfs.contains(where: { $0.path == path }),
               let content = try? String(contentsOf: file, encoding: .utf8),
               content.contains("[Interface]") && content.contains("[Peer]") {
                availableConfs.append(WireGuardConf(id: path, name: file.lastPathComponent, path: path, isSelected: true))
                addedCount += 1
            }
        }
        if addedCount > 0 {
            UserDefaults.standard.set(availableConfs.map { $0.path }, forKey: "SavedConfPaths")
            showToast("⚡ Imported \(addedCount) WireGuard .conf file(s)")
            startWireguardTunnels()
        } else {
            showToast("No new valid .conf files found in folder")
        }
    }
    
    func revealInFinder(path: String) {
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
        } else {
            NSWorkspace.shared.selectFile(saveFolder, inFileViewerRootedAtPath: "")
        }
    }
    
    func openTrackerFile() {
        let path = (saveFolder as NSString).appendingPathComponent("download_tracker.txt")
        revealInFinder(path: path)
    }
}

// ========================================================
// SWIFTUI VIEWS
// ========================================================

struct ContentView: View {
    @StateObject private var vm = DownloaderViewModel()
    @StateObject private var tabManager = BrowserTabManager()
    @StateObject private var adBlockManager = AdBlockManager.shared
    
    var body: some View {
        ZStack(alignment: .bottom) {
            // macOS 27 Golden Beta Frosted Glass Backing with Translucent Obsidian Tint
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                
                Color(red: 0.05, green: 0.05, blue: 0.07).opacity(0.72)
                
                RadialGradient(
                    gradient: Gradient(colors: [
                        Theme.gold.opacity(0.08),
                        Color.clear
                    ]),
                    center: .topLeading,
                    startRadius: 50,
                    endRadius: 600
                )
            }
            .ignoresSafeArea()
            
            HStack(spacing: 0) {
                // 1. ZEN VERTICAL SIDEBAR
                if !vm.isSidebarCollapsed {
                    zenSidebarView
                        .frame(width: 250)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    
                    Rectangle()
                        .fill(Theme.borderSubtle)
                        .frame(width: 1)
                }
                
                // 2. ZEN FLOATING CANVAS / ISLAND
                zenFloatingCanvasView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            
            if let toast = vm.toastMessage {
                toastView(toast)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, 24)
            }
        }
        .sheet(isPresented: $tabManager.showDetectedSheet) {
            detectedVideosSheet
        }
        .frame(minWidth: 1050, minHeight: 750)
        .preferredColorScheme(.dark)
    }
    
    // ====================================================
    // ZEN SIDEBAR (Vertical Tabs, Workspaces, Favorites)
    // ====================================================
    
    private var zenSidebarView: some View {
        VStack(spacing: 0) {
            // App Branding & Collapse Toggle (with traffic light clearance)
            HStack(spacing: 8) {
                Image(systemName: "safari.fill")
                    .resizable()
                    .frame(width: 17, height: 17)
                    .foregroundStyle(Theme.goldGradient)
                
                Text("Lotus Downloader")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                
                Text("ZEN")
                    .font(.system(size: 8, weight: .black))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Theme.gold.opacity(0.2))
                    .clipShape(Capsule())
                    .foregroundStyle(Theme.lightGold)
                
                Spacer()
                
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        vm.isSidebarCollapsed.toggle()
                    }
                }) {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(white: 0.6))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Collapse Sidebar")
            }
            .padding(.horizontal, 14)
            .padding(.top, 28) // Traffic light clearance on macOS
            .padding(.bottom, 12)
            
            Divider().background(Theme.borderSubtle)
            
            // Workspace Mode Selector
            VStack(spacing: 3) {
                ForEach(AppTab.allCases) { tab in
                    Button(action: { vm.selectedTab = tab }) {
                        HStack(spacing: 9) {
                            Image(systemName: tab.iconName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .frame(width: 18)
                                .foregroundStyle(vm.selectedTab == tab ? Theme.lightGold : Color(white: 0.5))
                            
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: vm.selectedTab == tab ? .bold : .medium))
                                .foregroundStyle(vm.selectedTab == tab ? .white : Color(white: 0.7))
                            
                            Spacer()
                            
                            if tab == .browser {
                                Text("\(tabManager.tabs.count)")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.white.opacity(0.08))
                                    .clipShape(Capsule())
                                    .foregroundStyle(Color(white: 0.6))
                            } else if tab == .downloader {
                                let count = vm.tasks.filter { $0.status == .downloading || $0.status == .queued }.count
                                if count > 0 {
                                    Text("\(count)")
                                        .font(.system(size: 9.5, weight: .black))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Theme.gold)
                                        .foregroundStyle(Color.black)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(vm.selectedTab == tab ? Theme.gold.opacity(0.18) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(vm.selectedTab == tab ? Theme.borderHighlight : Color.clear, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            
            Divider().background(Theme.borderSubtle)
            
            // Vertical Tabs Section (Zen hallmark!)
            VStack(spacing: 0) {
                HStack {
                    Text("TABS (\(tabManager.tabs.count))")
                        .font(.system(size: 9.5, weight: .black))
                        .foregroundStyle(Color(white: 0.45))
                        .tracking(0.5)
                    
                    Spacer()
                    
                    Button(action: {
                        tabManager.createNewTab()
                        vm.selectedTab = .browser
                    }) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.lightGold)
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .help("Open New Tab")
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 6)
                
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 3) {
                        ForEach(tabManager.tabs) { tab in
                            let isActive = (tabManager.activeTabId == tab.id && vm.selectedTab == .browser)
                            
                            HStack(spacing: 7) {
                                // Zen active indicator bar
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(isActive ? Theme.gold : Color.clear)
                                    .frame(width: 3, height: 18)
                                
                                let tabPort = tab.effectivePort(primaryPort: vm.primaryPort)
                                let tabFlag = tabPort == 0 ? "🌐" : (vm.activeTunnels.first(where: { $0.port == tabPort }).map { countryFlag(for: $0.confName) } ?? "⭐")
                                Text(tabFlag)
                                    .font(.system(size: 10.5))
                                
                                Text(tab.title.isEmpty ? "New Tab" : tab.title)
                                    .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                                    .foregroundStyle(isActive ? .white : Color(white: 0.7))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                
                                if !tab.detectedVideos.isEmpty {
                                    Text("\(tab.detectedVideos.count)")
                                        .font(.system(size: 8.5, weight: .black))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Theme.gold.opacity(0.25))
                                        .foregroundStyle(Theme.lightGold)
                                        .clipShape(Capsule())
                                }
                                
                                if tabManager.tabs.count > 1 {
                                    Button(action: {
                                        tabManager.closeTab(id: tab.id)
                                    }) {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(Color(white: 0.5))
                                            .padding(3.5)
                                            .background(Color.white.opacity(0.04))
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .background(isActive ? Color.white.opacity(0.08) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(isActive ? Theme.borderHighlight : Color.clear, lineWidth: 0.8)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                tabManager.activeTabId = tab.id
                                vm.selectedTab = .browser
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .frame(maxHeight: 220)
            }
            
            Divider().background(Theme.borderSubtle).padding(.vertical, 6)
            
            // Pinned Favorites / Spaces
            VStack(alignment: .leading, spacing: 5) {
                Text("FAVORITES")
                    .font(.system(size: 9.5, weight: .black))
                    .foregroundStyle(Color(white: 0.45))
                    .tracking(0.5)
                    .padding(.horizontal, 14)
                
                VStack(spacing: 2) {
                    zenFavoriteRow(title: "Eporner", domain: "eporner.com", icon: "film.fill")
                    zenFavoriteRow(title: "DuckDuckGo", domain: "duckduckgo.com", icon: "magnifyingglass")
                    zenFavoriteRow(title: "Google", domain: "google.com", icon: "globe")
                    zenFavoriteRow(title: "YouTube", domain: "youtube.com", icon: "play.tv.fill")
                    zenFavoriteRow(title: "XHamster", domain: "xhamster.com", icon: "video.fill")
                }
                .padding(.horizontal, 8)
            }
            
            Spacer()
            
            Divider().background(Theme.borderSubtle)
            
            // Sidebar Footer: Live WireGuard Mesh & uBlock Shields Capsules
            VStack(spacing: 7) {
                // SOCKS5 Mesh Status Capsule
                Button(action: {
                    vm.selectedTab = .downloader
                }) {
                    HStack(spacing: 8) {
                        Circle()
                           .fill(vm.proxyActive ? Color.green : Color.red)
                           .frame(width: 7, height: 7)
                           .shadow(color: vm.proxyActive ? Color.green.opacity(0.6) : Color.red.opacity(0.6), radius: 3)
                        
                        VStack(alignment: .leading, spacing: 1) {
                            Text(vm.proxyStatusText)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.lightGold)
                            
                            let primaryName = vm.primaryTunnel?.confName ?? vm.activeTunnels.first?.confName ?? "SOCKS5 Mesh"
                            let flag = countryFlag(for: primaryName)
                            let subCount = vm.activeTunnels.filter { $0.isSubMesh }.count
                            Text("⭐ MAIN: \(flag) Port \(vm.primaryPort) • ⚡ \(subCount) Sub")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(Color(white: 0.65))
                        }
                        
                        Spacer()
                        
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5))
                            .foregroundStyle(Color(white: 0.4))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.borderSubtle, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("Manage WireGuard Tunnels & Settings")
                
                // uBlock Shields Capsule
                Button(action: {
                    adBlockManager.shieldsEnabled.toggle()
                    vm.showToast(adBlockManager.shieldsEnabled ? "🛡️ uBlock Shields Active" : "Shields Disabled")
                    tabManager.activeTab.webView?.reload()
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: adBlockManager.shieldsEnabled ? "shield.fill" : "shield.slash")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(adBlockManager.shieldsEnabled ? Theme.lightGold : Color.gray)
                        
                        Text(adBlockManager.shieldsEnabled ? (adBlockManager.blockedCount > 0 ? "Shields (\(adBlockManager.blockedCount) Blocked)" : "Shields Active") : "Shields Disabled")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(adBlockManager.shieldsEnabled ? Theme.lightGold : Color.gray)
                        
                        Spacer()
                        
                        Circle()
                            .fill(adBlockManager.shieldsEnabled ? Theme.gold : Color.gray.opacity(0.5))
                            .frame(width: 6, height: 6)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(adBlockManager.shieldsEnabled ? Theme.gold.opacity(0.12) : Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(adBlockManager.shieldsEnabled ? Theme.borderHighlight : Theme.borderSubtle, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("Toggle uBlock Origin Shields")
            }
            .padding(9)
        }
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 0.06, green: 0.06, blue: 0.08).opacity(0.82)
            }
        )
    }
    
    private func zenFavoriteRow(title: String, domain: String, icon: String) -> some View {
        Button(action: {
            tabManager.navigate(tab: tabManager.activeTab, to: "https://www.\(domain)")
            vm.selectedTab = .browser
        }) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.lightGold)
                    .frame(width: 15)
                
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(white: 0.8))
                
                Spacer()
                
                Text(domain)
                    .font(.system(size: 9))
                    .foregroundStyle(Color(white: 0.4))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(Color.white.opacity(0.025))
            .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }
    
    // ====================================================
    // ZEN FLOATING CANVAS (The Island Canvas)
    // ====================================================
    
    private var zenFloatingCanvasView: some View {
        let active = tabManager.activeTab
        
        return VStack(spacing: 0) {
            switch vm.selectedTab {
            case .browser:
                zenBrowserIslandView(active: active)
            case .downloader:
                zenDownloaderIslandView
            case .history:
                zenHistoryIslandView
            }
        }
        .padding(8) // Signature Zen floating island margin!
        .background(Color.clear)
    }
    
    private func zenBrowserIslandView(active: BrowserTabItem) -> some View {
        VStack(spacing: 0) {
            // Floating Zen Omnibar Header
            HStack(spacing: 8) {
                if vm.isSidebarCollapsed {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            vm.isSidebarCollapsed = false
                        }
                    }) {
                        Image(systemName: "sidebar.leading")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.lightGold)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("Show Sidebar")
                }
                
                // 1. Navigation controls (ThemeEngine Liquid Navigation Pill)
                LiquidNavigationControl(
                    canGoBack: active.canGoBack,
                    canGoForward: active.canGoForward,
                    onBack: { active.webView?.goBack() },
                    onForward: { active.webView?.goForward() }
                )
                
                LiquidCircleButton(
                    systemImage: active.isLoading ? "xmark" : "arrow.clockwise",
                    size: 28,
                    iconSize: 11,
                    tooltip: active.isLoading ? "Stop" : "Reload",
                    action: {
                        if active.isLoading {
                            active.webView?.stopLoading()
                        } else {
                            active.webView?.reload()
                        }
                    }
                )
                
                // Floating Omnibar Capsule
                HStack(spacing: 7) {
                    Image(systemName: vm.proxyActive ? "lock.shield.fill" : "lock.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(vm.proxyActive ? Theme.lightGold : Color(white: 0.45))
                    
                    TextField("Search or enter website address...", text: Binding(
                        get: { active.urlInput },
                        set: { active.urlInput = $0 }
                    ), onCommit: {
                        tabManager.navigate(tab: active, to: active.urlInput)
                    })
                    .font(.system(size: 12, design: .default))
                    .textFieldStyle(.plain)
                    
                    if !active.urlInput.isEmpty {
                        Button(action: { active.urlInput = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color(white: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.borderSubtle, lineWidth: 0.8))
                
                // Per-Tab Isolated VPN Tunnel Switcher
                Menu {
                    Button(action: {
                        tabManager.setTabTunnel(tab: active, port: nil, name: "Auto (Main VPN)")
                    }) {
                        let isSelected = (active.assignedPort == nil)
                        HStack {
                            Text("⭐ Follow Main VPN (\(countryFlag(for: vm.primaryTunnel?.confName ?? "")) Port \(vm.primaryPort))")
                            if isSelected { Image(systemName: "checkmark") }
                        }
                    }
                    
                    Divider()
                    
                    ForEach(vm.activeTunnels) { tunnel in
                        Button(action: {
                            tabManager.setTabTunnel(tab: active, port: tunnel.port, name: "\(countryFlag(for: tunnel.confName)) \(tunnel.confName)")
                        }) {
                            let isSelected = (active.assignedPort == tunnel.port)
                            HStack {
                                Text("\(countryFlag(for: tunnel.confName)) \(tunnel.confName) (Port \(tunnel.port))")
                                if isSelected { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    
                    Divider()
                    
                    Button(action: {
                        tabManager.setTabTunnel(tab: active, port: 0, name: "Direct ISP (No VPN)")
                    }) {
                        let isSelected = (active.assignedPort == 0)
                        HStack {
                            Text("🌐 Direct ISP (No VPN)")
                            if isSelected { Image(systemName: "checkmark") }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        let curPort = active.effectivePort(primaryPort: vm.primaryPort)
                        let flag = curPort == 0 ? "🌐" : (vm.activeTunnels.first(where: { $0.port == curPort }).map { countryFlag(for: $0.confName) } ?? "⭐")
                        Text(flag)
                            .font(.system(size: 11))
                        Text(curPort == 0 ? "Direct" : "Port \(curPort)")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(Color.white.opacity(0.5))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.08))
                            .background(.ultraThinMaterial)
                            .overlay(
                                Capsule().strokeBorder(Theme.gold.opacity(0.35), lineWidth: 0.6)
                            )
                    )
                    .clipShape(Capsule())
                    .foregroundColor(.white)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("Change VPN Tunnel for this specific Tab")
                
                // 1-Click Video Download (ThemeEngine Liquid Pill Button)
                LiquidPillButton(title: "Download Video", systemImage: "bolt.fill", isPrimary: true) {
                    let url = active.currentURL
                    let title = active.title.isEmpty ? url : active.title
                    vm.addSingleTask(url: url, title: title)
                }
                
                // Detected Media Drawer Trigger (ThemeEngine Liquid Pill Button)
                LiquidPillButton(title: "Detected (\(active.detectedVideos.count))", systemImage: "film.stack", isPrimary: !active.detectedVideos.isEmpty) {
                    tabManager.showDetectedSheet = true
                }
                
                // Rescan Button (ThemeEngine Liquid Circle Button)
                LiquidCircleButton(systemImage: "arrow.triangle.2.circlepath", size: 30, iconSize: 11.5, tooltip: "Rescan page for embedded video streams") {
                    tabManager.scanForVideos(tab: active)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.85)
                }
            )
            
            // Slim Animated Loading Bar
            if active.isLoading && active.progress < 1.0 {
                GeometryReader { geo in
                    Rectangle()
                        .fill(Theme.progressGradient)
                        .frame(width: geo.size.width * CGFloat(active.progress), height: 2)
                }
                .frame(height: 2)
            }
            
            // Web View Inside Island - Routed to Primary Main Tunnel
            TabbedWebContainerView(
                tabManager: tabManager,
                adBlockManager: adBlockManager,
                proxyPort: vm.primaryPort,
                useProxy: vm.proxyMode != .direct
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            // Floating Mini Downloader HUD
            if let activeTask = vm.tasks.first(where: { $0.status == .downloading }) {
                miniDownloaderHUD(task: activeTask)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.35), location: 0.0),
                            .init(color: Theme.gold.opacity(0.40), location: 0.5),
                            .init(color: Color.white.opacity(0.10), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.4), radius: 8, x: 0, y: 3)
    }
    
    private var zenDownloaderIslandView: some View {
        VStack(spacing: 0) {
            HStack {
                if vm.isSidebarCollapsed {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            vm.isSidebarCollapsed = false
                        }
                    }) {
                        Image(systemName: "sidebar.leading")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.lightGold)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("Show Sidebar")
                }
                
                Text("⚡ Multi-Tunnel Downloader Queue & SOCKS5 Mesh")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.white)
                
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.85)
                }
            )
            
            Divider().background(Theme.borderSubtle)
            
            downloaderView
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.35), location: 0.0),
                            .init(color: Theme.gold.opacity(0.40), location: 0.5),
                            .init(color: Color.white.opacity(0.10), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.4), radius: 8, x: 0, y: 3)
    }
    
    private var zenHistoryIslandView: some View {
        VStack(spacing: 0) {
            HStack {
                if vm.isSidebarCollapsed {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            vm.isSidebarCollapsed = false
                        }
                    }) {
                        Image(systemName: "sidebar.leading")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.lightGold)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("Show Sidebar")
                }
                
                Text("📜 Download History & Tracker")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(.white)
                
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.85)
                }
            )
            
            Divider().background(Theme.borderSubtle)
            
            historyView
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.35), location: 0.0),
                            .init(color: Theme.gold.opacity(0.40), location: 0.5),
                            .init(color: Color.white.opacity(0.10), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.4), radius: 8, x: 0, y: 3)
    }
    
    private func miniDownloaderHUD(task: DownloadTask) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Theme.goldGradient)
            
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(task.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    
                    if !task.tunnelLabel.isEmpty {
                        Text(task.tunnelLabel)
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Theme.gold.opacity(0.18))
                            .foregroundStyle(Theme.lightGold)
                            .clipShape(Capsule())
                    }
                }
                
                HStack(spacing: 8) {
                    Text("\(String(format: "%.1f", task.percent))%")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.lightGold)
                    Text("•  ⚡ \(task.speed)")
                        .font(.system(size: 10))
                        .foregroundStyle(Color(white: 0.7))
                    Text("•  ETA: \(task.eta)")
                        .font(.system(size: 10))
                        .foregroundStyle(Color(white: 0.5))
                }
            }
            
            Spacer()
            
            ProgressView(value: task.percent, total: 100.0)
                .frame(width: 120)
                .tint(Theme.gold)
            
            Button("View in Queue →") {
                vm.selectedTab = .downloader
            }
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Theme.lightGold)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Theme.gold.opacity(0.18))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(white: 0.08).opacity(0.95))
        .border(Theme.borderSubtle, width: 0.8)
    }
    
    // ====================================================
    // SHEET: DETECTED VIDEOS INSPECTOR (BATCH DOWNLOAD)
    // ====================================================
    
    private var detectedVideosSheet: some View {
        let active = tabManager.activeTab
        
        return VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Detected Videos on Tab: \(active.title)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(active.detectedVideos.count) video links found • Dispatched across Multi-SOCKS5 Mesh (16X parallel chunks)")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(white: 0.6))
                }
                
                Spacer()
                
                if !active.detectedVideos.isEmpty {
                    Button(action: {
                        let urls = active.detectedVideos.map { $0.url }
                        vm.addBatchTasks(urls: urls)
                        tabManager.showDetectedSheet = false
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.fill")
                            Text("Download All (\(active.detectedVideos.count))")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .liquidGlassGold(isPrimary: true, cornerRadius: 8)
                    }
                    .buttonStyle(.plain)
                }
                
                Button(action: { tabManager.showDetectedSheet = false }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color(white: 0.5))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            
            Divider().background(Theme.borderSubtle)
            
            if active.detectedVideos.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "film")
                        .font(.system(size: 36))
                        .foregroundStyle(Color(white: 0.3))
                    Text("No embedded video files or direct links found yet on this page.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(white: 0.5))
                    Button("Rescan Page") {
                        tabManager.scanForVideos(tab: active)
                    }
                    .font(.system(size: 12))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(active.detectedVideos) { vid in
                            HStack(spacing: 12) {
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 22))
                                    .foregroundStyle(Theme.lightGold)
                                
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(vid.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    
                                    HStack(spacing: 6) {
                                        Text(vid.type)
                                            .font(.system(size: 9.5, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Theme.gold.opacity(0.15))
                                            .foregroundStyle(Theme.lightGold)
                                            .clipShape(Capsule())
                                        
                                        Text(vid.url)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(Color(white: 0.45))
                                            .lineLimit(1)
                                    }
                                }
                                
                                Spacer()
                                
                                Button(action: {
                                    vm.addSingleTask(url: vid.url, title: vid.title)
                                }) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "bolt.fill")
                                        Text("Download")
                                    }
                                    .font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .liquidGlassGold(isPrimary: true, cornerRadius: 6)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
        .frame(width: 650, height: 450)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.92)
            }
        )
    }
    
    // ====================================================
    // TAB 2: DOWNLOADER SETTINGS, QUEUE & ACTIVE TASKS
    // ====================================================
    
    private var downloaderView: some View {
        ScrollView {
            VStack(spacing: 18) {
                securityBanner
                multiTunnelCard
                destinationCard
                queueCard
                if !vm.tasks.isEmpty {
                    activeTasksCard
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
    }
    
    // ====================================================
    // TAB 3: HISTORY & TRACKER
    // ====================================================
    
    private var historyView: some View {
        ScrollView {
            VStack(spacing: 18) {
                historyCard
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
    }
    
    private func toastView(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.lightGold)
            Text(message)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(white: 0.12).opacity(0.96))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Theme.borderHighlight, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.5), radius: 10, y: 5)
    }
    
    private var securityBanner: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Theme.gold.opacity(0.15))
                    .frame(width: 42, height: 42)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.borderHighlight, lineWidth: 1))
                
                Image(systemName: "shield.checkerboard")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.lightGold)
            }
            
            VStack(alignment: .leading, spacing: 3) {
                Text("Multi-Tunnel SOCKS5 Mesh & uBlock Origin Shields")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                
                Text("Aggregated WireGuard bandwidth • 0% impact on macOS default gateway & job sites")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color(white: 0.65))
            }
            
            Spacer()
            
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(vm.proxyActive ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                        .shadow(color: vm.proxyActive ? Color.green.opacity(0.6) : Color.red.opacity(0.6), radius: 4)
                    
                    Text(vm.proxyStatusText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.lightGold)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(Theme.gold.opacity(0.12))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.borderSubtle, lineWidth: 1))
                
                Text("🛡️ Multi-SOCKS5 Load-Balanced")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(white: 0.5))
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 14)
    }
    
    private var multiTunnelCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Multi-Tunnel SOCKS5 Mesh (.conf Bonding)", systemImage: "network.badge.shield.half.filled")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.gold)
                    .textCase(.uppercase)
                
                Spacer()
                
                Button(action: { vm.chooseConfFile() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("Add .conf...")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                
                Button(action: { vm.chooseConfFolder() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.badge.plus")
                        Text("Import Folder...")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("Import all .conf files from a folder at once")
                
                Button(action: { vm.testProxyConnection() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("Verify Mesh")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
            }
            
            HStack(spacing: 8) {
                ForEach(ProxyMode.allCases) { mode in
                    Button(action: { vm.proxyMode = mode }) {
                        HStack(spacing: 6) {
                            Image(systemName: mode.iconName)
                            Text(mode.rawValue)
                        }
                        .font(.system(size: 12, weight: vm.proxyMode == mode ? .semibold : .regular))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(vm.proxyMode == mode ? Theme.gold.opacity(0.22) : Color.white.opacity(0.04))
                        .foregroundStyle(vm.proxyMode == mode ? Theme.lightGold : Color(white: 0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(vm.proxyMode == mode ? Theme.borderHighlight : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            
            if vm.proxyMode == .wireguard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Connected WireGuard Tunnels (Choose Main & Sub-Mesh)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                        
                        Spacer()
                        
                        Text("⭐ Main = Web Browser | ⚡ Sub-Mesh = Parallel Downloads")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.lightGold.opacity(0.8))
                    }
                    
                    if vm.availableConfs.isEmpty {
                        Text("No .conf files detected. Click 'Add .conf...' or 'Import Folder...' to load WireGuard configurations.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(white: 0.5))
                            .padding(.vertical, 8)
                    } else {
                        ForEach(vm.availableConfs) { conf in
                            let activeMatch = vm.activeTunnels.first(where: { $0.id == conf.id })
                            let isMain = (vm.primaryTunnel?.id == conf.id)
                            
                            HStack(spacing: 10) {
                                Button(action: { vm.toggleConfSelection(conf: conf) }) {
                                    Image(systemName: conf.isSelected ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 14))
                                        .foregroundStyle(conf.isSelected ? Theme.lightGold : Color.gray)
                                }
                                .buttonStyle(.plain)
                                .help("Enable/disable this tunnel")
                                
                                Text(countryFlag(for: conf.name))
                                    .font(.system(size: 14))
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(conf.name)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.white)
                                        
                                        if let active = activeMatch {
                                            Text("Port \(active.port)")
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(Theme.gold.opacity(0.18))
                                                .foregroundStyle(Theme.lightGold)
                                                .clipShape(Capsule())
                                            
                                            Text(active.publicIP.isEmpty ? "Connecting..." : "IP: \(active.publicIP)")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(active.isOnline ? Color.green : Color.orange)
                                        }
                                    }
                                }
                                
                                Spacer()
                                
                                if let active = activeMatch, active.isOnline {
                                    // Main VPN Selector
                                    if isMain {
                                        HStack(spacing: 4) {
                                            Image(systemName: "star.fill")
                                                .font(.system(size: 9))
                                            Text("MAIN (BROWSER)")
                                                .font(.system(size: 9.5, weight: .black))
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .liquidGlassGold(isPrimary: true, cornerRadius: 6)
                                    } else {
                                        Button(action: { vm.setPrimaryTunnel(tunnel: active) }) {
                                            HStack(spacing: 3) {
                                                Image(systemName: "star")
                                                    .font(.system(size: 9))
                                                Text("Set Main")
                                                    .font(.system(size: 9.5, weight: .bold))
                                            }
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3.5)
                                            .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                                        }
                                        .buttonStyle(.plain)
                                        .help("Route Web Browser through this tunnel")
                                    }
                                    
                                    // Sub-Mesh Download Toggle
                                    Button(action: { vm.toggleSubMesh(tunnel: active) }) {
                                        HStack(spacing: 3) {
                                            Image(systemName: active.isSubMesh ? "bolt.fill" : "bolt.slash")
                                                .font(.system(size: 9))
                                            Text(active.isSubMesh ? "SUB-MESH" : "OFF MESH")
                                                .font(.system(size: 9.5, weight: .bold))
                                        }
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3.5)
                                        .background(active.isSubMesh ? Theme.gold.opacity(0.18) : Color.white.opacity(0.04))
                                        .foregroundStyle(active.isSubMesh ? Theme.lightGold : Color.gray)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(active.isSubMesh ? Theme.borderHighlight : Color.white.opacity(0.1), lineWidth: 0.8)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .help("Include in parallel download mesh")
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(isMain ? Theme.gold.opacity(0.10) : Color.white.opacity(0.03))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(isMain ? Theme.borderHighlight : Color.white.opacity(0.06), lineWidth: isMain ? 1 : 0.6)
                            )
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 14)
    }
    
    private var destinationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Destination Folder & Quality", systemImage: "folder.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.gold)
                .textCase(.uppercase)
            
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save Directory")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                    
                    Text(vm.saveFolder)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.lightGold)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                
                Spacer()
                
                Button(action: { vm.chooseSaveFolder() }) {
                    Text("Choose Folder...")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                
                Button(action: { vm.revealInFinder(path: vm.saveFolder) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.badge.gearshape")
                        Text("Finder")
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
            }
            
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Video / Audio Format")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                    Text("Multi-stream accelerated (16 parallel chunk connections per video)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(white: 0.55))
                }
                
                Spacer()
                
                Picker("", selection: $vm.quality) {
                    ForEach(DownloadQuality.allCases) { q in
                        Text(q.rawValue).tag(q)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 260)
            }
        }
        .padding(18)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 0.08, green: 0.08, blue: 0.11).opacity(0.80)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.30), location: 0.0),
                            .init(color: Theme.gold.opacity(0.35), location: 0.5),
                            .init(color: Color.white.opacity(0.08), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }
    
    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Batch Video URL Queue", systemImage: "link")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.gold)
                    .textCase(.uppercase)
                
                Spacer()
                
                Button(action: {
                    if let string = NSPasteboard.general.string(forType: .string) {
                        vm.urlInputText += (vm.urlInputText.isEmpty ? "" : "\n") + string
                        vm.updateDetectedUrls()
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.clipboard")
                        Text("Paste Clipboard")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
            }
            
            TextEditor(text: $vm.urlInputText)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 100, maxHeight: 180)
                .padding(8)
                .background(Color(white: 0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.borderSubtle, lineWidth: 1))
                .onChange(of: vm.urlInputText) { _, _ in
                    vm.updateDetectedUrls()
                }
            
            HStack {
                HStack(spacing: 6) {
                    Text("\(vm.detectedUrlsCount) URL\(vm.detectedUrlsCount == 1 ? "" : "s") detected")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.gold.opacity(0.14))
                        .foregroundStyle(Theme.lightGold)
                        .clipShape(Capsule())
                    
                    Text("• Duplicates logged to tracker.txt")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(white: 0.5))
                }
                
                Spacer()
                
                Button(action: {
                    vm.urlInputText = ""
                    vm.detectedUrlsCount = 0
                }) {
                    Text("Clear")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                
                Button(action: { vm.startBatchDownload() }) {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                        Text("Start Batch Download")
                    }
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7.5)
                    .liquidGlassGold(isPrimary: true, cornerRadius: 8)
                }
                .buttonStyle(.plain)
                .disabled(vm.detectedUrlsCount == 0)
                .opacity(vm.detectedUrlsCount == 0 ? 0.5 : 1.0)
            }
        }
        .padding(18)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 0.08, green: 0.08, blue: 0.11).opacity(0.80)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.30), location: 0.0),
                            .init(color: Theme.gold.opacity(0.35), location: 0.5),
                            .init(color: Color.white.opacity(0.08), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }
    
    private var activeTasksCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Active Download Tasks", systemImage: "arrow.down.to.line.compact")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.gold)
                    .textCase(.uppercase)
                
                Spacer()
                
                Text("\(vm.tasks.filter { $0.status == .downloading || $0.status == .queued }.count)")
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.gold.opacity(0.2))
                    .foregroundStyle(Theme.lightGold)
                    .clipShape(Capsule())
            }
            
            VStack(spacing: 10) {
                ForEach(vm.tasks) { task in
                    TaskRowView(task: task, onCancel: { vm.cancelTask(task) })
                }
            }
        }
        .padding(18)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 0.08, green: 0.08, blue: 0.11).opacity(0.80)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.30), location: 0.0),
                            .init(color: Theme.gold.opacity(0.35), location: 0.5),
                            .init(color: Color.white.opacity(0.08), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }
    
    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Completed Downloads & Tracker", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.gold)
                    .textCase(.uppercase)
                
                Spacer()
                
                Button(action: { vm.openTrackerFile() }) {
                    Text("View tracker.txt")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                
                Button(action: { vm.clearHistory() }) {
                    Text("Clear History")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .liquidGlassGold(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
            }
            
            if vm.history.isEmpty {
                Text("No downloaded videos yet. Use the Web Browser or paste links above to begin.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(white: 0.5))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else {
                VStack(spacing: 8) {
                    ForEach(vm.history) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.filename.isEmpty ? item.title : item.filename)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                
                                HStack(spacing: 6) {
                                    Text(item.size)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color(white: 0.55))
                                    
                                    Text("• \(item.completedAt)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color(white: 0.45))
                                }
                            }
                            
                            Spacer()
                            
                            Button(action: { vm.revealInFinder(path: item.savedPath) }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder")
                                    Text("Finder")
                                }
                                .font(.system(size: 11))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Color(white: 0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .background(Color.white.opacity(0.02))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(18)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 0.08, green: 0.08, blue: 0.11).opacity(0.80)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.30), location: 0.0),
                            .init(color: Theme.gold.opacity(0.35), location: 0.5),
                            .init(color: Color.white.opacity(0.08), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }
}

// Single Active Task View
struct TaskRowView: View {
    @ObservedObject var task: DownloadTask
    var onCancel: () -> Void
    
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    
                    if !task.tunnelLabel.isEmpty {
                        Text("Tunnel: \(task.tunnelLabel)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Theme.lightGold.opacity(0.8))
                    }
                }
                
                Spacer()
                
                statusBadge
                
                if task.status == .downloading || task.status == .queued {
                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.red.opacity(0.8))
                            .padding(4)
                            .background(Color.red.opacity(0.12))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 6)
                    
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Theme.progressGradient)
                        .frame(width: max(0, min(geo.size.width * CGFloat(task.percent / 100.0), geo.size.width)), height: 6)
                        .shadow(color: Theme.gold.opacity(0.4), radius: 4)
                        .animation(.linear(duration: 0.2), value: task.percent)
                }
            }
            .frame(height: 6)
            
            HStack {
                HStack(spacing: 10) {
                    Text(String(format: "%.1f%%", task.percent))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.lightGold)
                    
                    if task.status == .downloading {
                        Text("⚡ \(task.speed)")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(white: 0.7))
                    }
                    
                    Text(task.totalSize)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(white: 0.5))
                }
                
                Spacer()
                
                if task.status == .downloading {
                    Text("ETA: \(task.eta)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(white: 0.6))
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(task.status == .downloading ? Theme.borderHighlight : Theme.borderSubtle, lineWidth: 1)
        )
    }
    
    @ViewBuilder
    private var statusBadge: some View {
        switch task.status {
        case .queued:
            Text("Queued")
                .font(.system(size: 10.5, weight: .medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.08))
                .foregroundStyle(Color(white: 0.7))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        case .downloading:
            Text("Downloading 16X")
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Theme.gold.opacity(0.2))
                .foregroundStyle(Theme.lightGold)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        case .completed:
            Text("Completed")
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.green.opacity(0.18))
                .foregroundStyle(Color.green)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        case .failed(let msg):
            Text("Failed")
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.red.opacity(0.18))
                .foregroundStyle(Color.red)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .help(msg)
        case .cancelled:
            Text("Cancelled")
                .font(.system(size: 10.5, weight: .medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.06))
                .foregroundStyle(Color(white: 0.5))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
}

// ========================================================
// APP ENTRY POINT
// ========================================================

@main
struct LotusDownloaderApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1050, height: 780)
    }
}
