import AppKit
import SwiftUI
import Combine
import WebKit

// MARK: - Enums

public enum ChromeTheme: String, CaseIterable, Identifiable, Codable {
    case system = "Follow System"
    case lightGlass = "Light Glass"
    case darkGlass = "Dark Glass"
    
    public var id: String { rawValue }
    
    public var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .lightGlass: return "sun.max.fill"
        case .darkGlass: return "moon.stars.fill"
        }
    }
}

public enum ChromeTextContrast: String, CaseIterable, Identifiable, Codable {
    case auto = "Auto"
    case lightText = "Light Text"
    case darkText = "Dark Text"
    
    public var id: String { rawValue }
    
    public var icon: String {
        switch self {
        case .auto: return "circle.lefthalf.filled"
        case .lightText: return "sun.max.fill"
        case .darkText: return "moon.fill"
        }
    }
}

public enum GlassMaterialStrength: String, CaseIterable, Identifiable, Codable {
    case subtle = "Subtle"
    case balanced = "Balanced"
    case vibrant = "Vibrant"
    
    public var id: String { rawValue }
    
    public var tintAlpha: CGFloat {
        switch self {
        case .subtle: return 0.22
        case .balanced: return 0.10
        case .vibrant: return 0.02
        }
    }
    
    public var blurMaterial: NSVisualEffectView.Material {
        switch self {
        case .subtle: return .hudWindow
        case .balanced: return .underWindowBackground
        case .vibrant: return .fullScreenUI
        }
    }
}

public enum SitePageAppearanceMode: String, CaseIterable, Identifiable, Codable {
    case original = "Original Website"
    case followLotus = "Follow Lotus"
    case lightGlass = "Light Glass"
    case darkGlass = "Dark Glass"
    
    public var id: String { rawValue }
    
    public var icon: String {
        switch self {
        case .original: return "safari"
        case .followLotus: return "sparkles"
        case .lightGlass: return "sun.max"
        case .darkGlass: return "moon.fill"
        }
    }
}

public enum ResolvedGlassMode {
    case light
    case dark
}

// MARK: - Wallpaper Luminance Engine

@MainActor
public final class WallpaperLuminanceManager: ObservableObject {
    public static let shared = WallpaperLuminanceManager()
    
    @Published public private(set) var sampledLuminance: Double = 0.20
    @Published public private(set) var isBackdropLight: Bool = false
    
    private var cachedWallpaperURL: URL?
    private var cachedCGImage: CGImage?
    private var cachedScreenNumber: CGDirectDisplayID?
    
    private var cancellables = Set<AnyCancellable>()
    private var currentWindow: NSWindow?
    private var updateWorkItem: DispatchWorkItem?
    
    private init() {
        setupObservers()
    }
    
    private func setupObservers() {
        // Observe space changes
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.invalidateCache()
                self?.recalculateCurrentLuminance()
            }
            .store(in: &cancellables)
            
        // Observe screen configuration changes
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.invalidateCache()
                self?.recalculateCurrentLuminance()
            }
            .store(in: &cancellables)
    }
    
    public func startObserving(window: NSWindow) {
        self.currentWindow = window
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowMovedOrResized),
            name: NSWindow.didMoveNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowMovedOrResized),
            name: NSWindow.didResizeNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowMovedOrResized),
            name: NSWindow.didChangeScreenNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowMovedOrResized),
            name: NSWindow.didBecomeKeyNotification,
            object: window
        )
        
        // Initial sample
        recalculateCurrentLuminance()
    }
    
    @objc private func handleWindowMovedOrResized() {
        updateWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.recalculateCurrentLuminance()
        }
        self.updateWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)
    }
    
    public func invalidateCache() {
        cachedWallpaperURL = nil
        cachedCGImage = nil
        cachedScreenNumber = nil
    }
    
    public func updateLuminance(for window: NSWindow?) {
        if let window = window {
            self.currentWindow = window
        }
        handleWindowMovedOrResized()
    }
    
    private var isSampling: Bool = false
    
    public func recalculateCurrentLuminance() {
        guard let window = currentWindow ?? NSApp?.keyWindow ?? NSApp?.windows.first,
              let screen = window.screen ?? NSScreen.main else {
            return
        }
        
        let screenNumber = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let winFrame = window.frame
        let screenFrame = screen.frame
        let sidebarSampleRect = CGRect(
            x: winFrame.origin.x,
            y: winFrame.origin.y,
            width: min(winFrame.width, 280),
            height: winFrame.height
        )
        
        if let cgImg = cachedCGImage, cachedScreenNumber == screenNumber {
            let lum = WallpaperLuminanceManager.sampleLuminance(image: cgImg, screenFrame: screenFrame, sampleRect: sidebarSampleRect)
            applySampledLuminance(lum)
            return
        }
        
        guard !isSampling else { return }
        isSampling = true
        let wallpaperURL = self.resolveWallpaperURL(for: screen)
        
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var loadedCG: CGImage? = nil
            if let wallpaperURL = wallpaperURL,
               let img = NSImage(contentsOf: wallpaperURL),
               let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                loadedCG = cg
            }
            
            let lum: Double
            if let cg = loadedCG {
                lum = WallpaperLuminanceManager.sampleLuminance(image: cg, screenFrame: screenFrame, sampleRect: sidebarSampleRect)
            } else {
                lum = 0.20
            }
            
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isSampling = false
                if let cg = loadedCG, let wallpaperURL = wallpaperURL {
                    self.cachedWallpaperURL = wallpaperURL
                    self.cachedCGImage = cg
                    self.cachedScreenNumber = screenNumber
                }
                self.applySampledLuminance(lum)
            }
        }
    }
    
    private func applySampledLuminance(_ lum: Double) {
        self.sampledLuminance = lum
        
        // macOS Menu-Bar Photometric Contrast Adaptation:
        // Against native dark frosted glass, crisp white typography provides superior legibility on dark and mid-tone backdrops.
        // It switches to dark typography when the sampled backdrop is distinctly bright/white (luminance > 0.65).
        // Hysteresis prevents flickering: switch to dark text when > 0.65, return to light text when < 0.55.
        let newIsLight: Bool
        if isBackdropLight {
            newIsLight = (lum >= 0.55)
        } else {
            newIsLight = (lum > 0.65)
        }
        
        if newIsLight != isBackdropLight {
            withAnimation(.easeInOut(duration: 0.22)) {
                self.isBackdropLight = newIsLight
            }
        }
    }
    
    public func resolveWallpaperURL(for screen: NSScreen) -> URL? {
        // 1. Check if direct desktopImageURL points to a user-configured custom image (not system default)
        if let direct = NSWorkspace.shared.desktopImageURL(for: screen),
           !direct.path.contains("DefaultDesktop.heic"),
           FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        
        // 2. Query com.apple.wallpaper store plists for user choices
        let storePlists: [URL] = [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist"),
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.pre-themeengine.plist")
        ]
        
        for storePlist in storePlists {
            if let plistData = try? Data(contentsOf: storePlist),
               let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] {
                let sections = [plist["AllSpacesAndDisplays"] as? [String: Any], plist["SystemDefault"] as? [String: Any]]
                for section in sections.compactMap({ $0 }) {
                    if let linked = section["Linked"] as? [String: Any],
                       let content = linked["Content"] as? [String: Any],
                       let choices = content["Choices"] as? [[String: Any]] {
                        for choice in choices {
                            if let configData = choice["Configuration"] as? Data,
                               let config = try? PropertyListSerialization.propertyList(from: configData, options: [], format: nil) as? [String: Any],
                               let urlDict = config["url"] as? [String: Any],
                               let rel = urlDict["relative"] as? String,
                               let u = URL(string: rel),
                               FileManager.default.fileExists(atPath: u.path) {
                                return u
                            }
                        }
                    }
                }
            }
        }
        
        // 3. Check direct desktopImageURL filename in user wallpaper directories
        if let direct = NSWorkspace.shared.desktopImageURL(for: screen) {
            let filename = direct.lastPathComponent
            let candidateDirs: [URL] = [
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Wallpaper"),
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents"),
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads"),
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures"),
                URL(fileURLWithPath: "/Library/Desktop Pictures"),
                URL(fileURLWithPath: "/System/Library/Desktop Pictures"),
                URL(fileURLWithPath: "/System/Library/CoreServices")
            ]
            for dir in candidateDirs {
                let candidate = dir.appendingPathComponent(filename)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
        }
        
        // 4. Default Desktop HEIC fallback
        let systemDefault = URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")
        if FileManager.default.fileExists(atPath: systemDefault.path) {
            return systemDefault
        }
        
        return nil
    }
    
    public func sampleLuminance(image: CGImage, screenFrame: CGRect, sampleRect: CGRect) -> Double {
        return WallpaperLuminanceManager.sampleLuminance(image: image, screenFrame: screenFrame, sampleRect: sampleRect)
    }
    
    nonisolated public static func sampleLuminance(image: CGImage, screenFrame: CGRect, sampleRect: CGRect) -> Double {
        guard screenFrame.width > 0, screenFrame.height > 0 else { return 0.20 }
        
        let scaleX = CGFloat(image.width) / screenFrame.width
        let scaleY = CGFloat(image.height) / screenFrame.height
        
        let cropX = max(0, sampleRect.origin.x * scaleX)
        let cropY = max(0, (screenFrame.height - sampleRect.maxY) * scaleY)
        let cropW = min(CGFloat(image.width) - cropX, sampleRect.width * scaleX)
        let cropH = min(CGFloat(image.height) - cropY, sampleRect.height * scaleY)
        
        guard cropW > 0, cropH > 0,
              let cropped = image.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) else {
            return 0.20
        }
        
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0.20 }
        
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let r = Double(pixel[0]) / 255.0
        let g = Double(pixel[1]) / 255.0
        let b = Double(pixel[2]) / 255.0
        
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

// MARK: - AppearanceManager

@MainActor
public final class AppearanceManager: ObservableObject {
    public static let shared = AppearanceManager()
    
    private let chromeThemeKey = "LotusChromeTheme"
    private let chromeTextContrastKey = "LotusChromeTextContrast"
    private let glassStrengthKey = "LotusGlassStrength"
    private let siteModesKey = "LotusSiteAppearanceModes"
    
    @Published public var chromeTheme: ChromeTheme {
        didSet {
            UserDefaults.standard.set(chromeTheme.rawValue, forKey: chromeThemeKey)
        }
    }
    
    @Published public var textContrast: ChromeTextContrast {
        didSet {
            UserDefaults.standard.set(textContrast.rawValue, forKey: chromeTextContrastKey)
            objectWillChange.send()
        }
    }
    
    @Published public var glassStrength: GlassMaterialStrength {
        didSet {
            UserDefaults.standard.set(glassStrength.rawValue, forKey: glassStrengthKey)
        }
    }
    
    @Published public var siteModes: [String: SitePageAppearanceMode] {
        didSet {
            if let data = try? JSONEncoder().encode(siteModes) {
                UserDefaults.standard.set(data, forKey: siteModesKey)
            }
        }
    }
    
    @Published public var reduceTransparency: Bool
    @Published public var increaseContrast: Bool
    @Published public var systemIsDark: Bool
    
    private var cancellables = Set<AnyCancellable>()
    
    private init() {
        let savedTheme = UserDefaults.standard.string(forKey: chromeThemeKey)
            .flatMap { ChromeTheme(rawValue: $0) } ?? .darkGlass
        self.chromeTheme = savedTheme
        
        let savedContrast = UserDefaults.standard.string(forKey: chromeTextContrastKey)
            .flatMap { ChromeTextContrast(rawValue: $0) } ?? .auto
        self.textContrast = savedContrast
        
        let savedStrength = UserDefaults.standard.string(forKey: glassStrengthKey)
            .flatMap { GlassMaterialStrength(rawValue: $0) } ?? .balanced
        self.glassStrength = savedStrength
        
        if let data = UserDefaults.standard.data(forKey: siteModesKey),
           let decoded = try? JSONDecoder().decode([String: SitePageAppearanceMode].self, from: data) {
            self.siteModes = decoded
        } else {
            self.siteModes = [:]
        }
        
        self.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        self.increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        self.systemIsDark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        
        setupAccessibilityObservers()
        
        WallpaperLuminanceManager.shared.$isBackdropLight
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }
    
    // MARK: - Accessibility Observers
    
    private func setupAccessibilityObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateSystemAppearance()
            }
            .store(in: &cancellables)
            
        wsCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                self?.increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }
    
    public func updateSystemAppearance() {
        let isDark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if self.systemIsDark != isDark {
            self.systemIsDark = isDark
            self.objectWillChange.send()
        }
    }
    
    // MARK: - Effective Appearance & Text Contrast
    
    public var effectiveTextIsDark: Bool {
        switch textContrast {
        case .auto:
            // Dynamically adapts based on sampled wallpaper luminance behind the window
            return WallpaperLuminanceManager.shared.isBackdropLight
        case .lightText:
            return false
        case .darkText:
            return true
        }
    }
    
    public var effectiveIsDark: Bool {
        return !effectiveTextIsDark
    }
    
    public var windowAppearance: NSAppearance? {
        // Window chrome preserves the intentional Lotus dark frosted glass
        return NSAppearance(named: .vibrantDark) ?? NSAppearance(named: .darkAqua)
    }
    
    public func applySystemAppearance() {
        // Window chrome stays dark frosted glass; webpage appearance is decoupled
        if let window = NSApp?.keyWindow ?? NSApp?.windows.first {
            window.appearance = windowAppearance
        }
    }
    
    // MARK: - Semantic Contrast-Aware Colors & Tokens
    
    public var primaryLabel: Color {
        effectiveTextIsDark ? Color(white: 0.10) : Color.white
    }
    
    public var secondaryLabel: Color {
        effectiveTextIsDark ? Color(white: 0.38) : Color(white: 0.85)
    }
    
    public var tertiaryLabel: Color {
        effectiveTextIsDark ? Color(white: 0.55) : Color.white.opacity(0.55)
    }
    
    public var disabledLabel: Color {
        effectiveTextIsDark ? Color(white: 0.70) : Color.white.opacity(0.30)
    }
    
    public var accentColor: Color {
        Color(red: 0.00, green: 0.48, blue: 1.00)
    }
    
    public var chromeBackground: Color {
        if reduceTransparency {
            return Color(nsColor: .windowBackgroundColor)
        }
        return Color.black.opacity(0.10)
    }
    
    public var capsuleBackground: Color {
        if reduceTransparency {
            return Color(nsColor: .controlBackgroundColor)
        }
        return effectiveTextIsDark ? Color.black.opacity(0.10) : Color.white.opacity(0.10)
    }
    
    public var strokeColor: Color {
        if increaseContrast {
            return effectiveTextIsDark ? Color.black.opacity(0.35) : Color.white.opacity(0.35)
        }
        return effectiveTextIsDark ? Color.black.opacity(0.18) : Color.white.opacity(0.18)
    }
    
    // MARK: - Per-Site Mode Management
    
    public func hostKey(for urlString: String) -> String {
        guard let url = URL(string: urlString), let host = url.host?.lowercased() else {
            return "default"
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    
    public func pageAppearanceMode(for urlString: String) -> SitePageAppearanceMode {
        let key = hostKey(for: urlString)
        if let saved = siteModes[key] {
            return saved
        }
        // Proof-of-concept defaults: start page, blank, and Google search default to followLotus
        if urlString == "about:blank" || urlString.isEmpty || key.contains("google.") || key.contains("duckduckgo.") {
            return .followLotus
        }
        // General web is opt-in (original by default)
        return .original
    }
    
    public func setPageAppearanceMode(_ mode: SitePageAppearanceMode, for urlString: String) {
        let key = hostKey(for: urlString)
        siteModes[key] = mode
    }
    
    public func resetPageAppearance(for urlString: String) {
        let key = hostKey(for: urlString)
        siteModes.removeValue(forKey: key)
    }
    
    public func isGlassActive(for urlString: String) -> Bool {
        let mode = pageAppearanceMode(for: urlString)
        return mode != .original
    }
    
    public func resolvedColorMode(for urlString: String) -> ResolvedGlassMode {
        let mode = pageAppearanceMode(for: urlString)
        switch mode {
        case .original:
            return effectiveIsDark ? .dark : .light
        case .followLotus:
            return effectiveIsDark ? .dark : .light
        case .lightGlass:
            return .light
        case .darkGlass:
            return .dark
        }
    }
    
    // MARK: - Scoped Glass Pages CSS Engine
    
    public func generateGlassCSS(for urlString: String, mode: ResolvedGlassMode) -> String {
        let key = hostKey(for: urlString)
        let isDark = (mode == .dark)
        
        let textColor = isDark ? "#e3e8ee" : "#1f2328"
        let headingColor = isDark ? "#ffffff" : "#0f172a"
        let linkColor = isDark ? "#79b8ff" : "#0969da"
        let cardBg = isDark ? "rgba(255, 255, 255, 0.05)" : "rgba(255, 255, 255, 0.60)"
        let cardBorder = isDark ? "rgba(255, 255, 255, 0.10)" : "rgba(0, 0, 0, 0.08)"
        let inputBg = isDark ? "rgba(255, 255, 255, 0.08)" : "rgba(255, 255, 255, 0.75)"
        let inputBorder = isDark ? "rgba(255, 255, 255, 0.20)" : "rgba(0, 0, 0, 0.15)"
        
        if key.contains("google.") {
            // Specialized Google Search Adapter
            return """
            /* Lotus Glass Pages — Google Search Adapter */
            html, body,
            #searchform, .sfbg, .minidiv, #rcnt, #appbar, #fbar, #botstuff, .main, #cnt,
            .kp-blk, .Ww4FFb, .g-blk, .ULSxyf {
                background: transparent !important;
                background-color: transparent !important;
                background-image: none !important;
            }
            
            /* Omnibar search field on Google */
            .RNNXgb, .gLFyf, .iblpc {
                background: \(inputBg) !important;
                border: 1px solid \(inputBorder) !important;
                box-shadow: 0 4px 16px rgba(0,0,0,\(isDark ? "0.3" : "0.08")) !important;
                color: \(textColor) !important;
            }
            
            /* Result cards */
            .g, .MjjYud, .tF2Cxc, .hlcw0c {
                background: \(cardBg) !important;
                border-radius: 12px !important;
                padding: 12px 16px !important;
                margin-bottom: 12px !important;
                border: 1px solid \(cardBorder) !important;
                backdrop-filter: blur(16px);
                -webkit-backdrop-filter: blur(16px);
            }
            
            /* Text & links */
            h3, .LC20lb, a:link {
                color: \(linkColor) !important;
            }
            .VwiC3b, .yXK7lf, span, em {
                color: \(textColor) !important;
            }
            
            /* Opaque elements protection */
            img, video, canvas, svg, .logo, #logo, [role="img"] {
                opacity: 1 !important;
                filter: none !important;
                background-color: transparent !important;
            }
            
            ::selection {
                background: rgba(0, 122, 255, 0.35) !important;
            }
            :focus-visible {
                outline: 2px solid #007aff !important;
                outline-offset: 2px !important;
            }
            """
        } else if key.contains("duckduckgo.") {
            // Specialized DuckDuckGo Adapter
            return """
            /* Lotus Glass Pages — DuckDuckGo Adapter */
            html, body,
            .site-wrapper, .header-wrap, .results--main, .serp__results, .legacy-homepage, .cw,
            .header--aside, .zcm__link {
                background: transparent !important;
                background-color: transparent !important;
                background-image: none !important;
            }
            
            .result, .w-gl__result {
                background: \(cardBg) !important;
                border-radius: 10px !important;
                padding: 10px 14px !important;
                margin-bottom: 10px !important;
                border: 1px solid \(cardBorder) !important;
            }
            
            .result__title a {
                color: \(linkColor) !important;
            }
            .result__snippet {
                color: \(textColor) !important;
            }
            
            img, video, canvas, svg, .header__logo {
                opacity: 1 !important;
                filter: none !important;
            }
            """
        } else {
            // Scoped, Safe Generic Opt-In Adapter
            return """
            /* Lotus Glass Pages — Scoped Transparent Backdrop */
            html, body, #root, #__next, #app, main, [role="main"], article {
                background-color: transparent !important;
                background-image: none !important;
            }
            
            body, p, li, dt, dd {
                color: \(textColor) !important;
            }
            h1, h2, h3, h4, h5, h6 {
                color: \(headingColor) !important;
            }
            a:link, a:visited {
                color: \(linkColor) !important;
            }
            
            /* Keep media, images, charts, and interactive controls completely opaque */
            img, video, picture, canvas, svg, iframe, [data-player], .player, button, input, select, textarea {
                opacity: 1 !important;
                background-color: revert;
            }
            
            ::selection {
                background: rgba(0, 122, 255, 0.35) !important;
            }
            :focus-visible {
                outline: 2px solid #007aff !important;
                outline-offset: 2px !important;
            }
            """
        }
    }
    
    // MARK: - Reversible Injection & Removal
    
    private struct AppliedStylingKey: Equatable {
        let host: String
        let mode: ResolvedGlassMode
        let reduceTransparency: Bool
        let active: Bool
    }
    private var appliedStylingCache: [ObjectIdentifier: AppliedStylingKey] = [:]
    
    public func applyGlassStyling(to webView: WKWebView, for urlString: String) {
        let active = isGlassActive(for: urlString) && LotusShields.shared.glassStylingEnabled
        let mode = resolvedColorMode(for: urlString)
        let host = URL(string: urlString)?.host?.lowercased().replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? ""
        let key = AppliedStylingKey(
            host: host,
            mode: mode,
            reduceTransparency: reduceTransparency,
            active: active
        )
        
        let webViewId = ObjectIdentifier(webView)
        if appliedStylingCache[webViewId] == key {
            return
        }
        
        if !active {
            removeGlassStyling(from: webView)
            appliedStylingCache[webViewId] = key
            return
        }
        
        appliedStylingCache[webViewId] = key
        
        let css = generateGlassCSS(for: urlString, mode: mode)
        let escapedCSS = css
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")
            
        // 1. Enable transparent backing in WKWebView (Supported public AppKit API)
        webView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }
        
        // 2. Inject or update scoped stylesheet with debounced dynamic observer
        let js = """
        (function() {
            var styleId = 'lotus-glass-style';
            var existing = document.getElementById(styleId);
            if (!existing) {
                existing = document.createElement('style');
                existing.id = styleId;
                existing.type = 'text/css';
                (document.head || document.documentElement).appendChild(existing);
            }
            existing.textContent = `\(escapedCSS)`;
            
            // Debounced mutation observer to maintain styling on dynamic page expansions
            if (!window.__lotusGlassObserver) {
                var timer = null;
                window.__lotusGlassObserver = new MutationObserver(function() {
                    if (timer) clearTimeout(timer);
                    timer = setTimeout(function() {
                        var s = document.getElementById(styleId);
                        if (!s) {
                            var n = document.createElement('style');
                            n.id = styleId;
                            n.type = 'text/css';
                            n.textContent = `\(escapedCSS)`;
                            (document.head || document.documentElement).appendChild(n);
                        }
                    }, 250);
                });
                window.__lotusGlassObserver.observe(document.body || document.documentElement, { childList: true, subtree: false });
            }
        })();
        """
        
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
    
    public func removeGlassStyling(from webView: WKWebView) {
        let webViewId = ObjectIdentifier(webView)
        if let existing = appliedStylingCache[webViewId], !existing.active {
            return
        }
        appliedStylingCache[webViewId] = AppliedStylingKey(host: "", mode: .dark, reduceTransparency: reduceTransparency, active: false)
        
        // 1. Restore standard opaque background on WKWebView
        webView.setValue(true, forKey: "drawsBackground")
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = nil
        }
        
        // 2. Remove injected style tag and disconnect observer
        let js = """
        (function() {
            if (window.__lotusGlassObserver) {
                window.__lotusGlassObserver.disconnect();
                window.__lotusGlassObserver = null;
            }
            var existing = document.getElementById('lotus-glass-style');
            if (existing) {
                existing.remove();
            }
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
    
    // MARK: - Snapshot & Visual Verification API
    
    public static func captureWindowSnapshot(window: NSWindow?, to fileURL: URL) -> Bool {
        guard let window = window, let view = window.contentView else { return false }
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return false }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return false }
        view.cacheDisplay(in: bounds, to: rep)
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try pngData.write(to: fileURL)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Appearance Popover UI

public struct LotusAppearancePopoverView: View {
    @ObservedObject var appearanceMgr = AppearanceManager.shared
    @ObservedObject var tab: BrowserTabItem
    
    public init(tab: BrowserTabItem) {
        self.tab = tab
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "paintpalette.fill")
                    .font(.system(size: 14))
                    .foregroundColor(appearanceMgr.accentColor)
                Text("Appearance & Glass Settings")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(appearanceMgr.primaryLabel)
                Spacer()
            }
            
            Divider()
            
            // Section 1: Chrome Text Contrast
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("CHROME TEXT CONTRAST")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(appearanceMgr.tertiaryLabel)
                    Spacer()
                    let contrastStatus: String = {
                        if appearanceMgr.textContrast == .auto {
                            let isLight = WallpaperLuminanceManager.shared.isBackdropLight
                            let lumPercent = Int(WallpaperLuminanceManager.shared.sampledLuminance * 100)
                            return isLight ? "Auto (Light Wallpaper \(lumPercent)% → Dark Text)" : "Auto (Dark Wallpaper \(lumPercent)% → Light Text)"
                        } else {
                            return appearanceMgr.textContrast.rawValue
                        }
                    }()
                    Text(contrastStatus)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(appearanceMgr.secondaryLabel)
                }
                
                HStack(spacing: 6) {
                    ForEach(ChromeTextContrast.allCases) { contrast in
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                appearanceMgr.textContrast = contrast
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: contrast.icon)
                                    .font(.system(size: 11))
                                Text(contrast.rawValue)
                                    .font(.system(size: 10.5, weight: appearanceMgr.textContrast == contrast ? .semibold : .regular))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity)
                            .background(appearanceMgr.textContrast == contrast ? appearanceMgr.accentColor.opacity(0.18) : appearanceMgr.capsuleBackground)
                            .foregroundColor(appearanceMgr.textContrast == contrast ? appearanceMgr.accentColor : appearanceMgr.primaryLabel)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(appearanceMgr.textContrast == contrast ? appearanceMgr.accentColor.opacity(0.4) : appearanceMgr.strokeColor, lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            
            // Section 2: Glass Material Strength
            VStack(alignment: .leading, spacing: 6) {
                Text("GLASS BACKGROUND STRENGTH")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(appearanceMgr.tertiaryLabel)
                
                HStack(spacing: 6) {
                    ForEach(GlassMaterialStrength.allCases) { strength in
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                appearanceMgr.glassStrength = strength
                            }
                        } label: {
                            Text(strength.rawValue)
                                .font(.system(size: 11, weight: appearanceMgr.glassStrength == strength ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .frame(maxWidth: .infinity)
                                .background(appearanceMgr.glassStrength == strength ? appearanceMgr.accentColor.opacity(0.18) : appearanceMgr.capsuleBackground)
                                .foregroundColor(appearanceMgr.glassStrength == strength ? appearanceMgr.accentColor : appearanceMgr.primaryLabel)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(appearanceMgr.glassStrength == strength ? appearanceMgr.accentColor.opacity(0.4) : appearanceMgr.strokeColor, lineWidth: 0.5)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            
            // Accessibility Notice if active
            if appearanceMgr.reduceTransparency {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.blue)
                    Text("Reduce Transparency is enabled in macOS Settings. Translucent blur is replaced with solid opaque material.")
                        .font(.system(size: 10.5))
                        .foregroundColor(appearanceMgr.secondaryLabel)
                }
                .padding(8)
                .background(appearanceMgr.capsuleBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            
            Divider()
            
            // Section 3: Glass Pages (Per-Site Mode)
            let host = appearanceMgr.hostKey(for: tab.committedURL)
            let currentMode = appearanceMgr.pageAppearanceMode(for: tab.committedURL)
            
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("PAGE APPEARANCE (FOR \(host.uppercased()))")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(appearanceMgr.tertiaryLabel)
                    Spacer()
                    if appearanceMgr.siteModes[host] != nil {
                        Button("Reset") {
                            withAnimation {
                                appearanceMgr.resetPageAppearance(for: tab.committedURL)
                                if let wv = tab.webView {
                                    appearanceMgr.applyGlassStyling(to: wv, for: tab.committedURL)
                                }
                            }
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.red)
                        .buttonStyle(.plain)
                    }
                }
                
                VStack(spacing: 4) {
                    ForEach(SitePageAppearanceMode.allCases) { mode in
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                appearanceMgr.setPageAppearanceMode(mode, for: tab.committedURL)
                                if let wv = tab.webView {
                                    appearanceMgr.applyGlassStyling(to: wv, for: tab.committedURL)
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: mode.icon)
                                    .font(.system(size: 11))
                                    .frame(width: 16)
                                    .foregroundColor(currentMode == mode ? appearanceMgr.accentColor : appearanceMgr.secondaryLabel)
                                
                                Text(mode.rawValue)
                                    .font(.system(size: 11.5, weight: currentMode == mode ? .semibold : .regular))
                                    .foregroundColor(appearanceMgr.primaryLabel)
                                
                                Spacer()
                                
                                if currentMode == mode {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(appearanceMgr.accentColor)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(currentMode == mode ? appearanceMgr.accentColor.opacity(0.12) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(appearanceMgr.capsuleBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                
                // Compatibility badge
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 9))
                        .foregroundColor(.green)
                    let adapterName = host.contains("google.") ? "Optimized Google Search Adapter" : (host.contains("duckduckgo.") ? "Optimized DuckDuckGo Adapter" : "Scoped Glass Pages Engine")
                    Text("Compatible: \(adapterName)")
                        .font(.system(size: 9.5))
                        .foregroundColor(appearanceMgr.secondaryLabel)
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(width: 330)
    }
}

