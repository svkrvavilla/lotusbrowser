import SwiftUI
import AppKit
import Foundation
import Combine
import WebKit
import Network

// ========================================================
// MODELS & DATA STRUCTURES
// ========================================================



typealias ProxyMode = ConnectionMode
typealias AdBlockManager = LotusShields

// ========================================================
// THEMEENGINE LIQUID GLASS THEME TOKENS (macOS 26+ VIBRANT)
// ========================================================

@MainActor
struct Theme {
    static var textPrimary: Color {
        AppearanceManager.shared.primaryLabel
    }
    static var textSecondary: Color {
        AppearanceManager.shared.secondaryLabel
    }
    static var textTertiary: Color {
        AppearanceManager.shared.tertiaryLabel
    }
    static let bgBase = Color(red: 0.05, green: 0.05, blue: 0.07)
    static let bgSurface = Color.black.opacity(0.20)
    static let bgElevated = Color.black.opacity(0.35)
    static var capsuleBg: Color {
        AppearanceManager.shared.capsuleBackground
    }
    static var borderSubtle: Color {
        AppearanceManager.shared.strokeColor
    }
    static var borderHighlight: Color {
        AppearanceManager.shared.effectiveTextIsDark ? Color.black.opacity(0.30) : Color.white.opacity(0.24)
    }
    
    // Apple System Blue Luminous Accent
    static var accent: Color {
        AppearanceManager.shared.accentColor
    }
    static var accentGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 0.00, green: 0.48, blue: 1.00), Color(red: 0.25, green: 0.68, blue: 1.00)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    
    // High-speed liquid progress gradient
    static let progressGradient = LinearGradient(
        colors: [Color(red: 0.00, green: 0.48, blue: 1.00), Color(red: 0.20, green: 0.80, blue: 0.95)],
        startPoint: .leading,
        endPoint: .trailing
    )
    
    // Clean Liquid Glass Specular Stroke (Authentic CineWall Specular)
    static var liquidGlassStroke: LinearGradient {
        let isDarkText = AppearanceManager.shared.effectiveTextIsDark
        return LinearGradient(
            stops: [
                .init(color: isDarkText ? Color.black.opacity(0.35) : Color.white.opacity(0.40), location: 0.0),
                .init(color: isDarkText ? Color.black.opacity(0.12) : Color.white.opacity(0.15), location: 0.5),
                .init(color: isDarkText ? Color.black.opacity(0.05) : Color.white.opacity(0.08), location: 1.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    
    // Legacy Compatibility Shims (Clean Neutral / Blue Replacements)
    static var gold: Color { accent }
    static var lightGold: Color { textPrimary }
    static var rose: Color { Color(red: 0.25, green: 0.68, blue: 1.00) }
    static var goldGradient: LinearGradient { accentGradient }
    static var liquidGoldGradient: LinearGradient { accentGradient }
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

// MARK: - THEMEENGINE LIQUID GLASS ENGINE

final class HoverModel: ObservableObject {
    @Published var isHovered = false
}

public enum LiquidGlassStyle: String, CaseIterable, Identifiable {
    case refraction = "Liquid Glass"
    case pure = "Pure Glass"
    case frosted = "Frosted Glass"
    case metal = "Metal Glass"
    public var id: String { rawValue }
}

public enum AppWindowGlassStyle: String, CaseIterable, Identifiable {
    case normal = "macOS Standard"
    case pure = "Pure Glass"
    case refraction = "Liquid Glass"
    case metal = "Metal Glass"
    case frosted = "Frosted Glass"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .normal: return "macwindow"
        case .pure: return "sparkles"
        case .refraction: return "drop.fill"
        case .metal: return "shield.lefthalf.filled"
        case .frosted: return "cloud.fog.fill"
        }
    }
    
    public var liquidStyle: LiquidGlassStyle? {
        switch self {
        case .normal: return nil
        case .pure: return .pure
        case .refraction: return .refraction
        case .metal: return .metal
        case .frosted: return .frosted
        }
    }
}


public func setGlassVariant(on view: NSView?, variant: Int) {
    guard let view = view else { return }
    let sel = NSSelectorFromString("set_variant:")
    if let m = class_getInstanceMethod(object_getClass(view), sel) {
        typealias F = @convention(c) (AnyObject, Selector, Int) -> Void
        let f = unsafeBitCast(method_getImplementation(m), to: F.self)
        f(view, sel, variant)
    }
    view.setValue(0, forKey: "_subduedState")
}

private var hasSwizzledGlassEffect = false
private var originalSubduedSetter: (@convention(c) (AnyObject, Selector, Int) -> Void)?

public func swizzleGlassEffectIfNeeded() {
    guard !hasSwizzledGlassEffect else { return }
    hasSwizzledGlassEffect = true

    guard let glassClass = NSClassFromString("NSGlassEffectView") else { return }

    let keyStateSel = NSSelectorFromString("_windowChangedKeyState")
    if let method = class_getInstanceMethod(glassClass, keyStateSel) {
        let block: @convention(block) (AnyObject) -> Void = { _ in }
        let imp = imp_implementationWithBlock(block)
        method_setImplementation(method, imp)
    }

    let subduedSel = NSSelectorFromString("set_subduedState:")
    if let method = class_getInstanceMethod(glassClass, subduedSel) {
        let origImp = method_getImplementation(method)
        originalSubduedSetter = unsafeBitCast(origImp, to: (@convention(c) (AnyObject, Selector, Int) -> Void).self)
        
        let block: @convention(block) (AnyObject, Int) -> Void = { obj, _ in
            originalSubduedSetter?(obj, subduedSel, 0)
        }
        let imp = imp_implementationWithBlock(block)
        method_setImplementation(method, imp)
    }
}

@discardableResult
public func installGlassEffect(into host: NSView, cornerRadius: CGFloat, style: Int = 1, blendWithinWindow: Bool = false, targetStyle: LiquidGlassStyle = .refraction) -> NSView {
    swizzleGlassEffectIfNeeded()
    if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
        let glassView = glassClass.init(frame: host.bounds)
        glassView.wantsLayer = true
        glassView.autoresizingMask = [.width, .height]
        glassView.setValue(cornerRadius, forKey: "cornerRadius")
        
        if targetStyle == .refraction || targetStyle == .frosted {
            setGlassVariant(on: glassView, variant: 0)
            if targetStyle == .refraction {
                glassView.setValue(1, forKey: "style")
            }
        } else {
            setGlassVariant(on: glassView, variant: 11)
        }
        glassView.setValue(0, forKey: "_subduedState")
        glassView.appearance = NSAppearance(named: .vibrantDark)
        host.addSubview(glassView, positioned: .below, relativeTo: nil)
        return glassView
    }

    let effect = NSVisualEffectView(frame: host.bounds)
    effect.autoresizingMask = [.width, .height]
    effect.material = blendWithinWindow ? .hudWindow : .underWindowBackground
    effect.blendingMode = blendWithinWindow ? .withinWindow : .behindWindow
    effect.state = .active
    effect.appearance = NSAppearance(named: .vibrantDark)
    host.addSubview(effect, positioned: .below, relativeTo: nil)
    return effect
}

public class LiquidView: NSView {
    private var glassEffectView: NSView?
    private let strokeLayer = CALayer()
    private let tintLayer = CALayer()
    private let refractionLayer = CAGradientLayer()
    private var baseTintAlpha: CGFloat = 0.12

    public var currentStyle: LiquidGlassStyle = .refraction
    public var cornerRadius: CGFloat = 20 {
        didSet {
            layer?.cornerRadius = cornerRadius
            strokeLayer.cornerRadius = cornerRadius
            glassEffectView?.setValue(cornerRadius, forKey: "cornerRadius")
            needsLayout = true
        }
    }

    public init(frame: NSRect, cornerRadius: CGFloat = 20, initialStyle: LiquidGlassStyle = .refraction) {
        self.cornerRadius = cornerRadius
        self.currentStyle = initialStyle
        super.init(frame: frame)
        setupGlass()
    }

    public override init(frame: NSRect) {
        self.cornerRadius = 20
        self.currentStyle = .refraction
        super.init(frame: frame)
        setupGlass()
    }

    public required init?(coder: NSCoder) { fatalError() }

    private func setupGlass() {
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor

        self.glassEffectView = installGlassEffect(into: self, cornerRadius: cornerRadius, style: 1, blendWithinWindow: false, targetStyle: currentStyle)

        tintLayer.backgroundColor = NSColor.black.withAlphaComponent(baseTintAlpha).cgColor
        layer?.addSublayer(tintLayer)

        // Chromatic Refraction Layer (Authentic CineWall Specular)
        refractionLayer.colors = [
            NSColor.clear.cgColor,
            NSColor.white.withAlphaComponent(0.04).cgColor,
            NSColor.clear.cgColor,
            NSColor.cyan.withAlphaComponent(0.02).cgColor,
            NSColor.clear.cgColor
        ]
        refractionLayer.locations = [0.0, 0.4, 0.6, 0.8, 1.0]
        refractionLayer.startPoint = CGPoint(x: 0, y: 0.12)
        refractionLayer.endPoint = CGPoint(x: 1, y: 0.88)
        refractionLayer.opacity = 0.50
        layer?.addSublayer(refractionLayer)

        // Luminous Border Stroke Layer
        strokeLayer.borderWidth = 0.75
        strokeLayer.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        strokeLayer.shadowColor = NSColor.white.withAlphaComponent(0.20).cgColor
        strokeLayer.shadowOpacity = 0.3
        strokeLayer.shadowRadius = 8
        strokeLayer.shadowOffset = .zero
        layer?.addSublayer(strokeLayer)
    }

    public override func layout() {
        super.layout()
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        tintLayer.frame = bounds
        tintLayer.cornerRadius = cornerRadius
        tintLayer.masksToBounds = true
        refractionLayer.frame = bounds.insetBy(dx: -26, dy: -26)
        strokeLayer.frame = bounds.insetBy(dx: 0.5, dy: 0.5)
        strokeLayer.cornerRadius = cornerRadius
        glassEffectView?.frame = bounds
        glassEffectView?.setValue(cornerRadius, forKey: "cornerRadius")
        glassEffectView?.layer?.cornerRadius = cornerRadius
        glassEffectView?.layer?.masksToBounds = true
        configureBackdrop()
    }

    private func configureBackdrop() {
        guard let rootLayer = self.layer else { return }
        patchLayerRecursive(rootLayer)
        glassEffectView?.setValue(0, forKey: "_subduedState")
    }

    private func patchLayerRecursive(_ layer: CALayer) {
        let className = NSStringFromClass(type(of: layer))
        if className.contains("CABackdropLayer") || className.contains("Backdrop") {
            layer.setValue(true, forKey: "windowServerAware")
            layer.setValue(1.0, forKey: "scale")
            layer.setValue(false, forKey: "disablesOccludedBackdropBlurs")
            layer.setValue(true, forKey: "canHostLayersInWindowServer")
            layer.setValue(true, forKey: "allowsGroupBlending")
            layer.setValue(true, forKey: "allowsInPlaceFiltering")
        }
        layer.sublayers?.forEach { patchLayerRecursive($0) }
    }
}

public struct AppWindowLiquidGlassRepresentable: NSViewRepresentable {
    public var style: LiquidGlassStyle = .refraction
    public var cornerRadius: CGFloat = 20

    public init(style: LiquidGlassStyle = .refraction, cornerRadius: CGFloat = 20) {
        self.style = style
        self.cornerRadius = cornerRadius
    }

    public func makeNSView(context: Context) -> LiquidView {
        LiquidView(frame: .zero, cornerRadius: cornerRadius, initialStyle: style)
    }

    public func updateNSView(_ nsView: LiquidView, context: Context) {
        if nsView.cornerRadius != cornerRadius {
            nsView.cornerRadius = cornerRadius
        }
    }
}

public struct VisualEffectBlur: NSViewRepresentable {
    public var material: NSVisualEffectView.Material = .underWindowBackground
    public var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    public var state: NSVisualEffectView.State = .active

    public init(material: NSVisualEffectView.Material = .underWindowBackground, blendingMode: NSVisualEffectView.BlendingMode = .behindWindow, state: NSVisualEffectView.State = .active) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.appearance = NSAppearance(named: .vibrantDark)
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
        nsView.appearance = NSAppearance(named: .vibrantDark)
    }
}

public struct WindowDragArea: NSViewRepresentable {
    public init() {}
    public func makeNSView(context: Context) -> DragView { DragView() }
    public func updateNSView(_ nsView: DragView, context: Context) {}
    
    public class DragView: NSView {
        public override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        public required init?(coder: NSCoder) { fatalError() }
        public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        public override var mouseDownCanMoveWindow: Bool { true }
        public override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.zoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

// MARK: - STUDIO WINDOW & HOSTING (ELIMINATES ALL BLACK RECTANGLE BORDERS)

public class StudioWindow: NSWindow {
    override public var canBecomeKey: Bool { true }
    override public var canBecomeMain: Bool { true }

    override public init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        self.isMovableByWindowBackground = true
        NotificationCenter.default.addObserver(self, selector: #selector(handleWindowBoundsChange), name: NSWindow.didMoveNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(handleWindowBoundsChange), name: NSWindow.didResizeNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(handleWindowBoundsChange), name: NSWindow.didBecomeKeyNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(handleWindowBoundsChange), name: NSWindow.didDeminiaturizeNotification, object: self)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleWindowBoundsChange() {
        cleanupWindowFrame()
        adjustTrafficLights()
        WallpaperLuminanceManager.shared.updateLuminance(for: self)
        DispatchQueue.main.async { [weak self] in
            self?.adjustTrafficLights()
        }
    }

    // Bounds changes, frame changes, and window order are handled via notifications and setFrame
    // without layoutIfNeeded thrashing
    
    override public func setFrame(_ frameRect: NSRect, display displayFlag: Bool) {
        super.setFrame(frameRect, display: displayFlag)
        cleanupWindowFrame()
        adjustTrafficLights()
        WallpaperLuminanceManager.shared.updateLuminance(for: self)
        DispatchQueue.main.async { [weak self] in
            self?.adjustTrafficLights()
        }
    }

    override public func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        cleanupWindowFrame()
        adjustTrafficLights()
        DispatchQueue.main.async { [weak self] in
            self?.adjustTrafficLights()
        }
    }

    public func cleanupWindowFrame() {
        guard let tf = contentView?.superview else { return }
        tf.wantsLayer = true
        tf.layer?.backgroundColor = NSColor.clear.cgColor
        for sublayer in tf.layer?.sublayers ?? [] {
            let name = NSStringFromClass(type(of: sublayer))
            if name.contains("WindowFrame") || name.contains("CUI") {
                sublayer.backgroundColor = NSColor.clear.cgColor
                sublayer.isHidden = true
                sublayer.opacity = 0.0
            }
        }
        invalidateShadow()
    }

    public func adjustTrafficLights() {
        guard !self.styleMask.contains(.fullScreen) else { return }
        guard let close = standardWindowButton(.closeButton),
              let mini = standardWindowButton(.miniaturizeButton),
              let zoom = standardWindowButton(.zoomButton),
              let container = close.superview else { return }
        
        let containerHeight = container.bounds.height
        let btnH: CGFloat = close.bounds.height
        let inset: CGFloat = 16.0
        let targetY = max(0, containerHeight - inset - btnH)
        let leftPadding: CGFloat = inset
        let spacing: CGFloat = 21.0
        
        close.setFrameOrigin(NSPoint(x: leftPadding, y: targetY))
        mini.setFrameOrigin(NSPoint(x: leftPadding + spacing, y: targetY))
        zoom.setFrameOrigin(NSPoint(x: leftPadding + spacing * 2, y: targetY))
    }
}

public class StudioHostingView<Content: View>: NSHostingView<Content> {
    @MainActor @preconcurrency required public init(rootView: Content) {
        super.init(rootView: rootView)
    }
    
    @MainActor @preconcurrency required public init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
    }
    
    override public var mouseDownCanMoveWindow: Bool { true }
    
    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }
    
    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 20
        layer?.masksToBounds = true
    }
}

// MARK: - THEMEENGINE LIQUID GLASS BUTTONS & CONTROLS

public struct LiquidGlassButtonStyle: ButtonStyle {
    public enum Variant {
        case standard
        case primary      // System Blue / Luminous Accent
        case destructive  // System Red
        case subtle       // Translucent
        public static var prominent: Variant { .primary }
    }
    
    public var variant: Variant
    public var cornerRadius: CGFloat
    public var isCircle: Bool
    
    public init(variant: Variant = .standard, cornerRadius: CGFloat = 12, isCircle: Bool = false) {
        self.variant = variant
        self.cornerRadius = cornerRadius
        self.isCircle = isCircle
    }
    
    public func makeBody(configuration: Configuration) -> some View {
        LiquidGlassButtonBody(
            configuration: configuration,
            variant: variant,
            cornerRadius: cornerRadius,
            isCircle: isCircle
        )
    }
    
    private struct LiquidGlassButtonBody: View {
        let configuration: Configuration
        let variant: Variant
        let cornerRadius: CGFloat
        let isCircle: Bool
        
        @StateObject private var hover = HoverModel()
        
        var body: some View {
            let label = configuration.label
                .padding(.horizontal, isCircle ? 0 : 12)
                .padding(.vertical, isCircle ? 0 : 6)
                .foregroundColor(foregroundColor)
            
            Group {
                if isCircle {
                    label
                        .background(circleBackground)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(borderStrokeColor, lineWidth: 0.5))
                } else {
                    label
                        .background(rectBackground)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(borderStrokeColor, lineWidth: 0.5))
                }
            }
            .scaleEffect(configuration.isPressed ? 0.94 : (hover.isHovered ? 1.02 : 1.0))
            .animation(.spring(response: 0.20, dampingFraction: 0.80), value: configuration.isPressed)
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: hover.isHovered)
            .onHover { hover.isHovered = $0 }
        }
        
        @ViewBuilder
        private var circleBackground: some View {
            switch variant {
            case .standard:
                Theme.capsuleBg.opacity(hover.isHovered ? 1.0 : 0.75)
                    .background(.ultraThinMaterial)
            case .primary:
                Theme.accent.opacity(hover.isHovered ? 0.95 : 0.88)
            case .destructive:
                Color(red: 0.95, green: 0.28, blue: 0.28).opacity(hover.isHovered ? 0.95 : 0.88)
            case .subtle:
                Theme.capsuleBg.opacity(hover.isHovered ? 0.8 : 0.4)
            }
        }
        
        @ViewBuilder
        private var rectBackground: some View {
            switch variant {
            case .standard:
                Theme.capsuleBg.opacity(hover.isHovered ? 1.0 : 0.75)
                    .background(.ultraThinMaterial)
            case .primary:
                Theme.accent.opacity(hover.isHovered ? 0.95 : 0.88)
            case .destructive:
                Color(red: 0.95, green: 0.28, blue: 0.28).opacity(hover.isHovered ? 0.95 : 0.88)
            case .subtle:
                Theme.capsuleBg.opacity(hover.isHovered ? 0.8 : 0.4)
            }
        }
        
        private var borderStrokeColor: Color {
            switch variant {
            case .standard:
                return Theme.borderSubtle
            case .primary, .destructive:
                return Color.white.opacity(0.35)
            case .subtle:
                return Theme.borderSubtle.opacity(0.6)
            }
        }
        
        private var foregroundColor: Color {
            switch variant {
            case .primary, .destructive:
                return .white
            case .standard:
                return Theme.textPrimary
            case .subtle:
                return Theme.textSecondary
            }
        }
    }
}

public struct LiquidCircleButton: View {
    public let systemImage: String
    public var size: CGFloat = 28
    public var iconSize: CGFloat = 11.5
    public var variant: LiquidGlassButtonStyle.Variant = .standard
    public var tooltip: String? = nil
    public let action: () -> Void
    
    public init(
        systemImage: String,
        size: CGFloat = 28,
        iconSize: CGFloat = 11.5,
        variant: LiquidGlassButtonStyle.Variant = .standard,
        tooltip: String? = nil,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.size = size
        self.iconSize = iconSize
        self.variant = variant
        self.tooltip = tooltip
        self.action = action
    }
    
    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .frame(width: size, height: size)
        }
        .buttonStyle(LiquidGlassButtonStyle(variant: variant, isCircle: true))
        .help(tooltip ?? "")
    }
}

public struct LiquidPillButton: View {
    public let title: String
    public var systemImage: String? = nil
    public var variant: LiquidGlassButtonStyle.Variant = .standard
    public var action: () -> Void
    
    public init(
        title: String,
        systemImage: String? = nil,
        variant: LiquidGlassButtonStyle.Variant = .standard,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.variant = variant
        self.action = action
    }
    
    public init(
        title: String,
        systemImage: String? = nil,
        isPrimary: Bool,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.variant = isPrimary ? .primary : .standard
        self.action = action
    }
    
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage = systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
            }
        }
        .buttonStyle(LiquidGlassButtonStyle(variant: variant, cornerRadius: 18))
    }
}

public struct LiquidNavigationControl: View {
    public let canGoBack: Bool
    public let canGoForward: Bool
    public let onBack: () -> Void
    public let onForward: () -> Void
    
    @StateObject private var backHover = HoverModel()
    @StateObject private var forwardHover = HoverModel()
    
    public init(
        canGoBack: Bool = false,
        canGoForward: Bool = false,
        onBack: @escaping () -> Void,
        onForward: @escaping () -> Void
    ) {
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.onBack = onBack
        self.onForward = onForward
    }
    
    public var body: some View {
        HStack(spacing: 0) {
            Button(action: { if canGoBack { onBack() } }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(canGoBack ? Theme.textPrimary : Theme.textTertiary)
                    .frame(width: 29, height: 28)
                    .background(backHover.isHovered && canGoBack ? Theme.capsuleBg.opacity(0.8) : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoBack)
            .onHover { backHover.isHovered = $0 }
            .help("Back (⌘[)")
            
            Rectangle()
                .fill(Theme.borderSubtle)
                .frame(width: 0.5, height: 14)
            
            Button(action: { if canGoForward { onForward() } }) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(canGoForward ? Theme.textPrimary : Theme.textTertiary)
                    .frame(width: 29, height: 28)
                    .background(forwardHover.isHovered && canGoForward ? Theme.capsuleBg.opacity(0.8) : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoForward)
            .onHover { forwardHover.isHovered = $0 }
            .help("Forward (⌘])")
        }
        .frame(width: 59, height: 28)
        .background(
            ZStack {
                Capsule()
                    .fill(Theme.capsuleBg)
                    .background(.ultraThinMaterial)
                Capsule()
                    .strokeBorder(Theme.borderSubtle, lineWidth: 0.5)
            }
        )
        .clipShape(Capsule())
    }
}

// MARK: - THEMEENGINE LIQUID CAPSULE CONTAINER
public struct LiquidCapsuleContainerModifier: ViewModifier {
    public init() {}
    public func body(content: Content) -> some View {
        content
            .background(
                Capsule()
                    .fill(Theme.capsuleBg)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(Theme.borderSubtle, lineWidth: 0.5)
                    )
            )
    }
}

// MARK: - THEMEENGINE LIQUID TAB SWITCHER & SEGMENTED PICKER
public typealias LiquidTabSwitcher = LiquidSegmentedPicker

public struct LiquidSegmentedPicker<SelectionValue: Hashable & CustomStringConvertible>: View {
    @Binding public var selection: SelectionValue
    public let items: [SelectionValue]
    public var itemIcons: [SelectionValue: String] = [:]
    public var activeTint: Color? = nil
    public var compact: Bool = false
    
    @Namespace private var pickerNamespace
    
    public init(
        selection: Binding<SelectionValue>,
        items: [SelectionValue],
        itemIcons: [SelectionValue: String] = [:],
        activeTint: Color? = nil,
        compact: Bool = false
    ) {
        self._selection = selection
        self.items = items
        self.itemIcons = itemIcons
        self.activeTint = activeTint
        self.compact = compact
    }
    
    public var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                let isSelected = (selection == item)
                let prevSelected = (index > 0 && selection == items[index - 1])
                
                if index > 0 && !isSelected && !prevSelected {
                    Rectangle()
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 1, height: 12)
                }
                
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                        selection = item
                    }
                } label: {
                    HStack(spacing: compact ? 3 : 6) {
                        if let icon = itemIcons[item] {
                            Image(systemName: icon)
                                .font(.system(size: compact ? 9.5 : 11, weight: .semibold))
                        }
                        Text(item.description)
                            .font(.system(size: compact ? 11 : 12, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundColor(isSelected ? .white : Color(white: 0.75))
                    .padding(.horizontal, compact ? 7 : 13)
                    .padding(.vertical, compact ? 4 : 6)
                    .background(
                        ZStack {
                            if isSelected {
                                Capsule()
                                    .fill(activeTint ?? Color.white.opacity(0.24))
                                    .matchedGeometryEffect(id: "activeTabIndicator", in: pickerNamespace)
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(
                                                activeTint != nil ? Color.white.opacity(0.35) : Color.white.opacity(0.22),
                                                lineWidth: 0.5
                                            )
                                    )
                                    .shadow(color: (activeTint ?? Color.clear).opacity(0.30), radius: 4, y: 1)
                            }
                        }
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .modifier(LiquidCapsuleContainerModifier())
    }
}

// MARK: - THEMEENGINE STACKED LIQUID GLASS BUTTON GROUP
public struct LiquidStackedButtonGroup<Content: View>: View {
    @ViewBuilder public let content: () -> Content
    
    public init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }
    
    public var body: some View {
        HStack(spacing: 0) {
            content()
        }
        .padding(.horizontal, 4)
        .frame(height: 34)
        .modifier(LiquidCapsuleContainerModifier())
        .fixedSize()
    }
}

public struct LiquidStackedButton: View {
    public let systemImage: String
    public var tooltip: String? = nil
    public let action: () -> Void
    
    @StateObject private var hover = HoverModel()
    
    public init(systemImage: String, tooltip: String? = nil, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.tooltip = tooltip
        self.action = action
    }
    
    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .regular))
                .foregroundColor(.white.opacity(hover.isHovered ? 1.0 : 0.85))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.isHovered = $0 }
        .help(tooltip ?? "")
    }
}

public struct LiquidStackedMenu<Content: View>: View {
    public let systemImage: String
    public var tooltip: String? = nil
    @ViewBuilder public let content: () -> Content
    
    @StateObject private var hover = HoverModel()
    
    public init(systemImage: String, tooltip: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.systemImage = systemImage
        self.tooltip = tooltip
        self.content = content
    }
    
    public var body: some View {
        Menu {
            content()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .regular))
                .foregroundColor(.white.opacity(hover.isHovered ? 1.0 : 0.85))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .onHover { hover.isHovered = $0 }
        .help(tooltip ?? "")
    }
}

// MARK: - THEMEENGINE LIQUID SWITCH
public struct LiquidSwitch: View {
    @Binding public var isOn: Bool
    public var activeTint: Color = Color(red: 0.98, green: 0.82, blue: 0.25)
    @StateObject private var hover = HoverModel()
    
    public init(isOn: Binding<Bool>, activeTint: Color = Color(red: 0.98, green: 0.82, blue: 0.25)) {
        self._isOn = isOn
        self.activeTint = activeTint
    }
    
    public var body: some View {
        Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.72)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(
                        isOn
                            ? activeTint
                            : Color.white.opacity(hover.isHovered ? 0.18 : 0.12)
                    )
                    .frame(width: 38, height: 22)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.30))
                            .background(.ultraThinMaterial)
                    )
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                isOn
                                    ? Color.white.opacity(0.30)
                                    : Color.white.opacity(hover.isHovered ? 0.22 : 0.14),
                                lineWidth: 0.5
                            )
                    )
                    .shadow(color: (isOn ? activeTint : Color.clear).opacity(0.35), radius: 4, y: 1)
                
                Circle()
                    .fill(Color.white)
                    .frame(width: 18, height: 18)
                    .padding(2)
                    .shadow(color: Color.black.opacity(0.32), radius: 2, x: 0, y: 1)
                    .scaleEffect(hover.isHovered ? 1.05 : 1.0)
            }
        }
        .buttonStyle(.plain)
        .onHover { hover.isHovered = $0 }
    }
}

public struct LiquidGlassCard<Content: View>: View {
    public var cornerRadius: CGFloat
    public var tintColor: Color
    public var borderOpacity: Double
    @ViewBuilder public let content: () -> Content
    
    public init(
        cornerRadius: CGFloat = 16,
        tintColor: Color = Color.black.opacity(0.20),
        borderOpacity: Double = 0.12,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.tintColor = tintColor
        self.borderOpacity = borderOpacity
        self.content = content
    }
    
    public var body: some View {
        content()
            .background(
                tintColor
                    .background(.ultraThinMaterial)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(borderOpacity), lineWidth: 0.5)
            )
    }
}

public struct LiquidGlassBadge: View {
    public let text: String
    public var icon: String? = nil
    public var tint: Color = Color.blue
    
    public init(text: String, icon: String? = nil, tint: Color = Color.blue) {
        self.text = text
        self.icon = icon
        self.tint = tint
    }
    
    public var body: some View {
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
                        .strokeBorder(tint.opacity(0.35), lineWidth: 0.5)
                )
        )
        .clipShape(Capsule())
    }
}

extension View {
    public func liquidGlassCard(cornerRadius: CGFloat = 16, tintColor: Color = Color.black.opacity(0.20), borderOpacity: Double = 0.12) -> some View {
        LiquidGlassCard(cornerRadius: cornerRadius, tintColor: tintColor, borderOpacity: borderOpacity) {
            self
        }
    }
    public func liquidGlassButton(isPrimary: Bool = true, cornerRadius: CGFloat = 8) -> some View {
        self.buttonStyle(LiquidGlassButtonStyle(variant: isPrimary ? .primary : .standard, cornerRadius: cornerRadius))
    }
    
    public func liquidGlassGold(isPrimary: Bool = true, cornerRadius: CGFloat = 8) -> some View {
        liquidGlassButton(isPrimary: isPrimary, cornerRadius: cornerRadius)
    }
}



// ========================================================
// DOWNLOADER ENGINE & MULTI-SOCKS5 TUNNEL MESH
// ========================================================

public enum DownloaderSubTab: String, CaseIterable, Identifiable, CustomStringConvertible {
    case queue = "Queue"
    case active = "Active"
    case history = "History"
    case tunnels = "Mesh Tunnels"
    
    public var id: String { rawValue }
    public var description: String { rawValue }
}

@MainActor
class DownloaderViewModel: ObservableObject {
    @Published var selectedTab: AppTab = .browser
    @Published var downloaderSubTab: DownloaderSubTab = .queue
    @Published var isSidebarCollapsed: Bool = false
    
    @Published var toastMessage: String? = nil
    @Published var windowGlassStyle: AppWindowGlassStyle = .frosted
    @Published var showMeshInfoSheet: Bool = false
    @Published var showAddUrlModal: Bool = false
    @Published var inputUrl: String = ""
    @Published var urlInputText: String = ""
    @Published var detectedUrlsCount: Int = 0
    @Published var selectedQuality: DownloadQuality = .p1080 {
        didSet {
            DownloadManager.shared.quality = selectedQuality
        }
    }
    
    @Published var ytdlpPreview: YtDlpMetadataPreview? = nil
    @Published var isInspectingYtDlp: Bool = false
    
    var verifiedOnlineCount: Int {
        ConnectionManager.shared.verifiedOnlineCount
    }
    
    var onlineTunnelsCount: Int {
        ConnectionManager.shared.onlineTunnelsCount
    }
    
    private var cancellables = Set<AnyCancellable>()
    
    init() {
        ConnectionManager.shared.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        
        DownloadManager.shared.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        
        Task { @MainActor in
            ConnectionManager.shared.connect()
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
    
    func inspectUrlWithYtDlp(url: String, socks5Port: Int? = nil) {
        let clean = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.hasPrefix("http") else {
            showToast("⚠️ Enter a valid HTTP/HTTPS URL to inspect")
            return
        }
        isInspectingYtDlp = true
        showToast("🔍 Probing media formats via yt-dlp...")
        let port = socks5Port ?? (proxyActive ? primaryPort : nil)
        Task {
            do {
                let preview = try await YtDlpManager.shared.extractMetadata(url: clean, socks5Port: port)
                await MainActor.run {
                    self.isInspectingYtDlp = false
                    self.ytdlpPreview = preview
                }
            } catch {
                await MainActor.run {
                    self.isInspectingYtDlp = false
                    self.showToast("⚠️ Probe failed: \(error.localizedDescription)")
                }
            }
        }
    }
    
    // MARK: - Connection Forwarders
    
    var proxyMode: ConnectionMode {
        get { ConnectionManager.shared.preferredMode }
        set { ConnectionManager.shared.setPreferredMode(newValue) }
    }
    
    var availableConfs: [WireGuardConf] {
        get { ConnectionManager.shared.availableConfs }
        set { ConnectionManager.shared.availableConfs = newValue }
    }
    
    var activeTunnels: [ActiveTunnel] {
        get { ConnectionManager.shared.activeTunnels }
        set { ConnectionManager.shared.activeTunnels = newValue }
    }
    
    var primaryTunnelId: String {
        get { ConnectionManager.shared.primaryTunnelId }
        set { ConnectionManager.shared.primaryTunnelId = newValue }
    }
    
    var primaryTunnel: ActiveTunnel? {
        ConnectionManager.shared.primaryTunnel
    }
    
    var primaryPort: Int {
        ConnectionManager.shared.primaryPort
    }
    
    var proxyActive: Bool {
        ConnectionManager.shared.status.isConnected
    }
    
    var proxyStatusText: String {
        ConnectionManager.shared.status.statusText
    }
    
    var publicIP: String {
        ConnectionManager.shared.primaryIP
    }
    
    var primaryCountry: String {
        ConnectionManager.shared.primaryCountry
    }
    
    var userPrivateKey: String {
        get { KeychainStore.migrateUserDefaultsKeyIfNeeded() ?? "" }
        set { KeychainStore.saveString(newValue.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    
    var hasPlaceholderKeys: Bool {
        userPrivateKey.isEmpty && availableConfs.contains { conf in
            (try? String(contentsOfFile: conf.path, encoding: .utf8))?.contains("PrivateKey = *****") == true
        }
    }
    
    func savePrivateKeyAndReconnect() {
        let trimmed = userPrivateKey.trimmingCharacters(in: .whitespacesAndNewlines)
        KeychainStore.saveString(trimmed)
        showToast("🔑 Saved PrivateKey in macOS Keychain. Reconnecting...")
        ConnectionManager.shared.connectWireGuard()
    }
    
    func reconnectAllTunnels() {
        showToast("🔄 Reconnecting WireGuard Mesh...")
        ConnectionManager.shared.connectWireGuard()
    }
    
    func testProxyConnection() {
        ConnectionManager.shared.verifyActiveTunnels()
    }
    
    func switchProxyMode() {
        ConnectionManager.shared.connect()
    }
    
    func setPrimaryTunnel(tunnel: ActiveTunnel) {
        ConnectionManager.shared.setPrimaryTunnel(tunnel: tunnel)
        let flag = ConnectionManager.resolveCountry(from: tunnel.confName).flag
        showToast("⭐ Primary VPN set to \(flag) \(tunnel.confName) (Port \(tunnel.port))")
    }
    
    func toggleSubMesh(tunnel: ActiveTunnel) {
        if let idx = ConnectionManager.shared.activeTunnels.firstIndex(where: { $0.id == tunnel.id }) {
            ConnectionManager.shared.activeTunnels[idx].isSubMesh.toggle()
            let state = ConnectionManager.shared.activeTunnels[idx].isSubMesh ? "enabled for downloads" : "excluded from downloads"
            showToast("⚡ \(tunnel.confName) \(state)")
        }
    }
    
    func toggleConfSelection(conf: WireGuardConf) {
        ConnectionManager.shared.toggleConfSelection(conf)
    }
    
    // MARK: - Download Forwarders
    
    var tasks: [DownloadTask] {
        get { DownloadManager.shared.tasks }
        set { DownloadManager.shared.tasks = newValue }
    }
    
    var history: [HistoryItem] {
        get { DownloadManager.shared.history }
        set { DownloadManager.shared.history = newValue }
    }
    
    var saveFolder: String {
        get { DownloadManager.shared.saveFolder }
        set { DownloadManager.shared.saveFolder = newValue }
    }
    
    var quality: DownloadQuality {
        get { DownloadManager.shared.quality }
        set { DownloadManager.shared.quality = newValue }
    }
    
    var isMultiTunnelBonding: Bool {
        get { DownloadManager.shared.isMultiTunnelDistribution }
        set { DownloadManager.shared.isMultiTunnelDistribution = newValue }
    }
    
    func addSingleTask(url: String, title: String? = nil, assignedPort: Int? = nil, tunnelLabel: String? = nil) {
        let res = DownloadManager.shared.addSingleTask(url: url, title: title, assignedPort: assignedPort, tunnelLabel: tunnelLabel)
        switch res {
        case .added(let task):
            showToast("⚡ Queued: \(task.title.prefix(30))... (Port \(task.assignedPort))")
        case .alreadyActive(let task):
            showToast("⚠️ Already active: \(task.title.prefix(30))")
        case .invalidURL:
            showToast("⚠️ Invalid media URL")
        }
    }
    
    func addBatchTasks(urls: [String]) {
        let count = DownloadManager.shared.addBatchTasks(urls: urls)
        showToast("⚡ Queued \(count) video(s) distributed across Multi-SOCKS5 Mesh")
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
    
    func startBatchDownload() {
        let urls = extractUrls(from: urlInputText)
        guard !urls.isEmpty else { return }
        addBatchTasks(urls: urls)
        self.urlInputText = ""
        self.detectedUrlsCount = 0
    }
    
    func cancelTask(_ task: DownloadTask) {
        DownloadManager.shared.cancelTask(task)
    }
    
    func removeTask(_ task: DownloadTask) {
        DownloadManager.shared.removeTask(task)
        showToast("🗑 Removed task: \(task.title.prefix(25))")
    }
    
    func clearInactiveTasks() {
        DownloadManager.shared.clearInactiveTasks()
        showToast("🗑 Cleared finished and cancelled tasks")
    }
    
    func retryTask(_ task: DownloadTask) {
        DownloadManager.shared.retryTask(task)
        showToast("↺ Retrying download: \(task.title)")
    }
    
    func clearHistory() {
        DownloadManager.shared.clearHistory()
        showToast("🗑 Cleared download history")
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
            ConnectionManager.shared.connectWireGuard()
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
            ConnectionManager.shared.connectWireGuard()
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
    
    func clearCompletedTasks() {
        tasks.removeAll(where: { $0.status == .completed })
        showToast("🗑 Cleared completed tasks")
    }
    
    func startAllDownloads() {
        DownloadManager.shared.scheduleQueue()
        showToast("⤓ Started all queued downloads")
    }
    
    func resetToDefaults() {
        self.windowGlassStyle = .frosted
        self.proxyMode = .wireguard
        self.isMultiTunnelBonding = true
        showToast("↺ Browser engine reset to defaults")
    }
}


// ========================================================
// SWIFTUI VIEWS
// ========================================================

struct ContentView: View {
    @StateObject private var vm = DownloaderViewModel()
    @ObservedObject private var tabManager = BrowserTabManager.shared
    @ObservedObject private var appearanceMgr = AppearanceManager.shared
    @StateObject private var adBlockManager = AdBlockManager.shared
    @StateObject private var mediaLibrary = MediaLibraryManager.shared
    
    @State private var isSidebarVisible: Bool = true
    @State private var showAppearancePopover: Bool = false
    @State private var showShieldsPopover: Bool = false
    
    // Navigation History for Finder-Style Liquid Back / Forward
    @State private var navigationHistory: [AppTab] = [.browser]
    @State private var historyIndex: Int = 0
    @State private var isNavigatingHistory: Bool = false
    
    @State private var historySection: Int = 0 // 0: Web Browsing, 1: Downloads
    @State private var historySearchQuery: String = ""
    
    @State private var showCommandPalette: Bool = false
    @State private var commandPaletteQuery: String = ""
    
    @FocusState private var isAddressBarFocused: Bool
    
    // MARK: - Browser Essentials State
    @State private var showBookmarksImportSheet: Bool = false
    @State private var bookmarksImportPreview: BookmarkImportPreview? = nil
    @State private var skipBookmarkDuplicates: Bool = true
    
    // MARK: - Bookmarks Folder Navigation State
    @State private var bookmarkFolderPath: String = "Bookmarks Bar"
    @State private var bookmarkSearchQuery: String = ""
    @State private var isBookmarkGridView: Bool = false
    @State private var showCreateFolderModal: Bool = false
    @State private var newFolderName: String = ""
    
    @State private var showHistoryImportSheet: Bool = false
    
    // MARK: - Address Bar & Dialog Helpers
    private func focusAndSelectAddressBar() {
        vm.selectedTab = .browser
        isAddressBarFocused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
    }
    
    private func promptAndImportBookmarks() {
        let panel = NSOpenPanel()
        panel.title = "Import Bookmarks HTML"
        panel.message = "Select a Netscape bookmarks HTML file exported from Chrome, Firefox, Safari, or Edge."
        panel.allowedContentTypes = [.html]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let preview = try BookmarkSyncManager.shared.generatePreview(from: url, existingBookmarks: tabManager.bookmarks)
                self.bookmarksImportPreview = preview
                self.showBookmarksImportSheet = true
            } catch {
                vm.showToast("⚠️ Failed to parse bookmarks: \(error.localizedDescription)")
            }
        }
    }
    
    private func promptAndExportBookmarks() {
        let panel = NSSavePanel()
        panel.title = "Export Bookmarks as HTML"
        panel.nameFieldStringValue = "lotus_bookmarks.html"
        panel.allowedContentTypes = [.html]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try BookmarkSyncManager.shared.exportBookmarksHTML(tabManager.bookmarks, to: url)
                vm.showToast("✅ Exported \(tabManager.bookmarks.count) bookmarks to HTML")
            } catch {
                vm.showToast("⚠️ Export failed: \(error.localizedDescription)")
            }
        }
    }
    
    private func handleToggleFindInPage() {
        vm.selectedTab = .browser
        tabManager.activeTab.isFindInPageVisible.toggle()
        if !tabManager.activeTab.isFindInPageVisible {
            tabManager.closeFindInPage()
        }
    }
    
    private func handleToggleMute() {
        tabManager.activeTab.setMuted(!tabManager.activeTab.isMuted)
        vm.showToast(tabManager.activeTab.isMuted ? "🔇 Tab Muted" : "🔊 Tab Unmuted")
    }
    
    @ViewBuilder
    private var bookmarksImportSheetContent: some View {
        if let prev = bookmarksImportPreview {
            BookmarksImportPreviewModal(
                preview: prev,
                skipDuplicates: $skipBookmarkDuplicates,
                onConfirm: { skipDups in
                    tabManager.importBookmarkItems(prev.items, skipDuplicates: skipDups)
                    let count = skipDups ? prev.uniqueCount : prev.totalParsed
                    vm.showToast("⭐ Imported \(count) bookmarks")
                    showBookmarksImportSheet = false
                    bookmarksImportPreview = nil
                },
                onCancel: {
                    showBookmarksImportSheet = false
                    bookmarksImportPreview = nil
                }
            )
        }
    }
    
    private var mainDetailView: some View {
        Group {
            switch vm.selectedTab {
            case .browser:
                browserStudioView
            case .downloader:
                downloaderStudioView
            case .library:
                mediaLibraryStudioView
            case .bookmarks:
                bookmarksView
            case .history:
                historyStudioView
            case .connections:
                connectionsStudioView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    @ViewBuilder
    private var ytdlpSheetContent: some View {
        if let preview = vm.ytdlpPreview {
            let active = tabManager.activeTab
            let tabPort = active.effectivePort(primaryPort: vm.primaryPort)
            YtDlpPreviewSheet(
                preview: preview,
                defaultPort: tabPort > 0 ? tabPort : nil,
                defaultTunnelName: active.effectiveRouteName(primaryName: vm.primaryCountry),
                onEnqueue: { finalUrl, finalTitle, formatId, isAudio, audioFmt, subs, chosenList in
                    let port = tabPort
                    let label = active.effectiveRouteName(primaryName: vm.primaryCountry)
                    
                    if preview.isPlaylist {
                        guard !chosenList.isEmpty else { return }
                        for item in chosenList {
                            let itemArgs = YtDlpManager.shared.buildDownloadArguments(
                                url: item.url,
                                destinationDir: vm.saveFolder,
                                formatId: formatId,
                                isAudioOnly: isAudio,
                                audioFormat: audioFmt,
                                subtitles: subs,
                                socks5Port: port > 0 ? port : nil
                            )
                            DownloadManager.shared.addSingleTask(
                                url: item.url,
                                title: item.title,
                                assignedPort: port,
                                tunnelLabel: label,
                                customArgs: itemArgs
                            )
                        }
                        vm.showToast("⤓ Enqueued \(chosenList.count) playlist items via \(label)")
                    } else {
                        let customArgs = YtDlpManager.shared.buildDownloadArguments(
                            url: finalUrl,
                            destinationDir: vm.saveFolder,
                            formatId: formatId,
                            isAudioOnly: isAudio,
                            audioFormat: audioFmt,
                            subtitles: subs,
                            socks5Port: port > 0 ? port : nil
                        )
                        DownloadManager.shared.addSingleTask(
                            url: finalUrl,
                            title: finalTitle,
                            assignedPort: port,
                            tunnelLabel: label,
                            customArgs: customArgs
                        )
                        vm.showToast("⤓ Enqueued stream: \(finalTitle) via \(label)")
                    }
                },
                onClose: {
                    vm.ytdlpPreview = nil
                }
            )
            .frame(minWidth: 560, minHeight: 480)
        }
    }
    
    // MARK: - Helium macOS Actions
    private func toggleAlwaysOnTop() {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first else { return }
        if window.level == .floating {
            window.level = .normal
            vm.showToast("🪟 Normal Window Level")
        } else {
            window.level = .floating
            vm.showToast("📌 Always On Top (Helium Mode)")
        }
    }
    
    private func zoomIn() {
        tabManager.activeTab.zoomIn()
        vm.showToast("🔍 Zoom: \(Int(round(tabManager.activeTab.pageZoom * 100)))%")
    }
    
    private func zoomOut() {
        tabManager.activeTab.zoomOut()
        vm.showToast("🔍 Zoom: \(Int(round(tabManager.activeTab.pageZoom * 100)))%")
    }
    
    private func resetZoom() {
        tabManager.activeTab.resetZoom()
        vm.showToast("🔍 Zoom: 100%")
    }
    
    // MARK: - Native macOS Circle Liquid Glass Sidebar Toggle Button
    private var sidebarToggleButton: some View {
        LiquidCircleButton(
            systemImage: "sidebar.leading",
            size: 28,
            iconSize: 12,
            variant: .standard,
            tooltip: isSidebarVisible ? "Hide Sidebar (⌃⌘S)" : "Show Sidebar (⌃⌘S)"
        ) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                isSidebarVisible.toggle()
            }
        }
        .keyboardShortcut("s", modifiers: [.control, .command])
    }
    
    // MARK: - Navigation History Control Logic
    private var canGoBack: Bool {
        historyIndex > 0
    }
    
    private var canGoForward: Bool {
        historyIndex < navigationHistory.count - 1
    }
    
    private func goBack() {
        guard canGoBack else { return }
        isNavigatingHistory = true
        historyIndex -= 1
        vm.selectedTab = navigationHistory[historyIndex]
        DispatchQueue.main.async {
            isNavigatingHistory = false
        }
    }
    
    private func goForward() {
        guard canGoForward else { return }
        isNavigatingHistory = true
        historyIndex += 1
        vm.selectedTab = navigationHistory[historyIndex]
        DispatchQueue.main.async {
            isNavigatingHistory = false
        }
    }
    
    private func recordTabNavigation(_ tab: AppTab) {
        guard !isNavigatingHistory else { return }
        if historyIndex < navigationHistory.count && navigationHistory[historyIndex] == tab {
            return
        }
        if historyIndex + 1 < navigationHistory.count {
            navigationHistory = Array(navigationHistory.prefix(historyIndex + 1))
        }
        navigationHistory.append(tab)
        historyIndex = navigationHistory.count - 1
    }
    
    private var filteredWebHistory: [WebHistoryItem] {
        if historySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tabManager.webHistory
        }
        let q = historySearchQuery.lowercased()
        return tabManager.webHistory.filter {
            $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q)
        }
    }
    
    private func formatHistoryDate(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            let formatter = DateFormatter()
            formatter.dateFormat = "h:mm a"
            return "Today at " + formatter.string(from: date)
        } else if calendar.isDateInYesterday(date) {
            let formatter = DateFormatter()
            formatter.dateFormat = "h:mm a"
            return "Yesterday at " + formatter.string(from: date)
        } else {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter.string(from: date)
        }
    }
    
    var body: some View {
        HStack(spacing: 0) {
            // MARK: - Sidebar (ThemeEngine Architecture)
            if isSidebarVisible {
                VStack(spacing: 0) {
                    // Window Title Bar Drag Area & Sidebar Toggle Button
                    HStack(spacing: 0) {
                        WindowDragArea()
                            .frame(maxWidth: .infinity, maxHeight: 44)
                        
                        sidebarToggleButton
                            .padding(.trailing, 12)
                    }
                    .frame(height: 44)
                    
                    // Sidebar Navigation Items & Open Tabs
                    sidebarNavContent
                    
                    Divider()
                        .opacity(0.18)
                    
                    // Sidebar Branding Footer (Logo + Glossy Gold Wordmark)
                    sidebarBrandFooter
                }
                .frame(width: 230)
                .background(sidebarBackground)
                .transition(.asymmetric(
                    insertion: .move(edge: .leading).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)
                ))
                
                Divider()
                    .opacity(0.25)
                    .transition(.opacity)
            }
            
            // MARK: - Detail Content Area (Clean Single Header Architecture)
            mainDetailView
                .background(contentBackground)
        }
        .frame(minWidth: isSidebarVisible ? 920 : 690, minHeight: 620)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(windowRootBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
        )
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .sheet(isPresented: $tabManager.showDetectedSheet) {
            detectedVideosSheet
        }
        .sheet(isPresented: $vm.showMeshInfoSheet) {
            meshInfoSheet
        }
        .sheet(isPresented: $vm.showAddUrlModal) {
            addUrlModalSheet
        }
        .sheet(item: $vm.ytdlpPreview) { _ in
            ytdlpSheetContent
        }
        .sheet(isPresented: $showBookmarksImportSheet) {
            bookmarksImportSheetContent
        }
        .sheet(isPresented: $showHistoryImportSheet) {
            HistoryImportModal(
                tabManager: tabManager,
                onDismiss: { showHistoryImportSheet = false },
                onToast: { msg in vm.showToast(msg) }
            )
        }
        .lotusEventHandlers(
            onAppear: {
                MediaControlManager.shared.onShowToast = { msg in vm.showToast(msg) }
                BrowserCommandDispatcher.shared.onSwitchAppSection = { appTab in vm.selectedTab = appTab }
            },
            onFocusAddressBar: { focusAndSelectAddressBar() },
            onToggleFind: { handleToggleFindInPage() },
            onFindNext: { tabManager.findInPage(query: tabManager.activeTab.findQuery, backwards: false) },
            onFindPrev: { tabManager.findInPage(query: tabManager.activeTab.findQuery, backwards: true) },
            onTogglePiP: { MediaControlManager.shared.togglePictureInPicture(for: tabManager.activeTab) },
            onToggleMute: { handleToggleMute() },
            onImportBM: { promptAndImportBookmarks() },
            onExportBM: { promptAndExportBookmarks() },
            onImportHist: { showHistoryImportSheet = true }
        )
        .onChange(of: vm.selectedTab) { _, newTab in
            recordTabNavigation(newTab)
        }
        .overlay(alignment: .bottom) {
            if let toast = vm.toastMessage {
                toastView(toast)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, 24)
            }
        }
        .overlay {
            if showCommandPalette {
                commandPaletteOverlay
            }
        }
        .background(heliumKeyboardShortcuts)
    }
    
    // MARK: - Helium macOS Keyboard Shortcuts
    private var heliumKeyboardShortcuts: some View {
        Group {
            // Command Palette (⌘K)
            Button("") {
                showCommandPalette.toggle()
                commandPaletteQuery = ""
            }
            .keyboardShortcut("k", modifiers: .command)
            
            // Focus Address Bar & Select Text (⌘L)
            Button("") {
                focusAndSelectAddressBar()
            }
            .keyboardShortcut("l", modifiers: .command)
            
            // Find in Page (⌘F) - Replaces old address-bar binding
            Button("") {
                vm.selectedTab = .browser
                tabManager.activeTab.isFindInPageVisible.toggle()
                if !tabManager.activeTab.isFindInPageVisible {
                    tabManager.closeFindInPage()
                }
            }
            .keyboardShortcut("f", modifiers: .command)
            
            // Find Next (⌘G)
            Button("") {
                tabManager.findInPage(query: tabManager.activeTab.findQuery, backwards: false)
            }
            .keyboardShortcut("g", modifiers: .command)
            
            // Find Previous (⌘⇧G)
            Button("") {
                tabManager.findInPage(query: tabManager.activeTab.findQuery, backwards: true)
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            
            // Escape: Stop loading or dismiss transient UI
            Button("") {
                if tabManager.activeTab.isFindInPageVisible {
                    tabManager.closeFindInPage()
                } else if showCommandPalette {
                    showCommandPalette = false
                } else if tabManager.activeTab.isLoading {
                    tabManager.activeTab.webView?.stopLoading()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
            
            // Reload (⌘R)
            Button("") {
                tabManager.activeTab.webView?.reload()
            }
            .keyboardShortcut("r", modifiers: .command)
            
            // Force Reload without cache (⌘⇧R)
            Button("") {
                tabManager.activeTab.webView?.reloadFromOrigin()
                vm.showToast("⚡ Force Reloaded")
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            
            // Back (⌘[)
            Button("") {
                if tabManager.activeTab.canGoBack {
                    tabManager.activeTab.webView?.goBack()
                } else {
                    goBack()
                }
            }
            .keyboardShortcut("[", modifiers: .command)
            
            // Forward (⌘])
            Button("") {
                if tabManager.activeTab.canGoForward {
                    tabManager.activeTab.webView?.goForward()
                } else {
                    goForward()
                }
            }
            .keyboardShortcut("]", modifiers: .command)
            
            // New Tab (⌘T) - Focuses address bar and selects text
            Button("") {
                vm.selectedTab = .browser
                tabManager.createNewTab()
                focusAndSelectAddressBar()
            }
            .keyboardShortcut("t", modifiers: .command)
            
            // Close Tab (⌘W)
            Button("") {
                tabManager.closeTab(id: tabManager.activeTabId)
            }
            .keyboardShortcut("w", modifiers: .command)
            
            // Reopen Closed Tab (⌘⇧T)
            Button("") {
                vm.selectedTab = .browser
                tabManager.reopenClosedTab()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            
            // Next Tab (⌃Tab)
            Button("") {
                vm.selectedTab = .browser
                tabManager.nextTab()
            }
            .keyboardShortcut(.tab, modifiers: .control)
            
            // Previous Tab (⌃⇧Tab)
            Button("") {
                vm.selectedTab = .browser
                tabManager.previousTab()
            }
            .keyboardShortcut(.tab, modifiers: [.control, .shift])
            
            // Select Tab 1 through 8 (⌘1 – ⌘8)
            Button("") { vm.selectedTab = .browser; tabManager.selectTab(at: 0) }.keyboardShortcut("1", modifiers: .command)
            Button("") { vm.selectedTab = .browser; tabManager.selectTab(at: 1) }.keyboardShortcut("2", modifiers: .command)
            Button("") { vm.selectedTab = .browser; tabManager.selectTab(at: 2) }.keyboardShortcut("3", modifiers: .command)
            Button("") { vm.selectedTab = .browser; tabManager.selectTab(at: 3) }.keyboardShortcut("4", modifiers: .command)
            Button("") { vm.selectedTab = .browser; tabManager.selectTab(at: 4) }.keyboardShortcut("5", modifiers: .command)
            Button("") { vm.selectedTab = .browser; tabManager.selectTab(at: 5) }.keyboardShortcut("6", modifiers: .command)
            Button("") { vm.selectedTab = .browser; tabManager.selectTab(at: 6) }.keyboardShortcut("7", modifiers: .command)
            Button("") { vm.selectedTab = .browser; tabManager.selectTab(at: 7) }.keyboardShortcut("8", modifiers: .command)
            
            // Select Last Tab (⌘9)
            Button("") {
                vm.selectedTab = .browser
                tabManager.selectTab(at: max(0, tabManager.tabs.count - 1))
            }
            .keyboardShortcut("9", modifiers: .command)
            
            // App Sections moved to ⌥⌘1 – ⌥⌘5
            Button("") { vm.selectedTab = .browser }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("") { vm.selectedTab = .downloader }.keyboardShortcut("2", modifiers: [.command, .option])
            Button("") { vm.selectedTab = .library }.keyboardShortcut("3", modifiers: [.command, .option])
            Button("") { vm.selectedTab = .bookmarks }.keyboardShortcut("4", modifiers: [.command, .option])
            Button("") { vm.selectedTab = .history }.keyboardShortcut("5", modifiers: [.command, .option])
            
            // Bookmark Current Page (⌘D)
            Button("") {
                let cur = tabManager.activeTab
                tabManager.toggleBookmark(title: cur.title, url: cur.currentURL)
                let bookmarked = tabManager.isBookmarked(url: cur.currentURL)
                vm.showToast(bookmarked ? "⭐ Added to Bookmarks" : "Removed from Bookmarks")
            }
            .keyboardShortcut("d", modifiers: .command)
            
            // Helium Float on Top / Always on Top (⌃⌘T)
            Button("") {
                toggleAlwaysOnTop()
            }
            .keyboardShortcut("t", modifiers: [.control, .command])
            
            // Page Zoom: ⌘= (⌘+), ⌘-, ⌘0
            Button("") { tabManager.activeTab.zoomIn(); vm.showToast("🔍 Zoom: \(Int(round(tabManager.activeTab.pageZoom * 100)))%") }.keyboardShortcut("=", modifiers: .command)
            Button("") { tabManager.activeTab.zoomIn(); vm.showToast("🔍 Zoom: \(Int(round(tabManager.activeTab.pageZoom * 100)))%") }.keyboardShortcut("+", modifiers: .command)
            Button("") { tabManager.activeTab.zoomOut(); vm.showToast("🔍 Zoom: \(Int(round(tabManager.activeTab.pageZoom * 100)))%") }.keyboardShortcut("-", modifiers: .command)
            Button("") { tabManager.activeTab.resetZoom(); vm.showToast("🔍 Zoom: 100%") }.keyboardShortcut("0", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
    }
    
    // MARK: - Native Command Palette (⌘K)
    private var commandPaletteOverlay: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture {
                    showCommandPalette = false
                }
            
            VStack(spacing: 0) {
                // Search bar
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15))
                        .foregroundColor(Theme.accent)
                    TextField("Type a command or search tabs, bookmarks...", text: $commandPaletteQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                    if !commandPaletteQuery.isEmpty {
                        Button { commandPaletteQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    Text("ESC")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .foregroundColor(.secondary)
                }
                .padding(14)
                .background(Color(white: 0.12))
                
                Divider().background(Color.white.opacity(0.15))
                
                // Results list
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        let q = commandPaletteQuery.lowercased().trimmingCharacters(in: .whitespaces)
                        
                        // Action items
                        Group {
                            if q.isEmpty || "new tab".contains(q) {
                                commandItem(title: "New Tab", subtitle: "Open a fresh browser tab", icon: "plus.square", shortcut: "⌘T") {
                                    vm.selectedTab = .browser
                                    tabManager.createNewTab()
                                    showCommandPalette = false
                                }
                            }
                            if q.isEmpty || "reopen closed tab".contains(q) {
                                commandItem(title: "Reopen Closed Tab", subtitle: "Restore last closed tab", icon: "arrow.uturn.backward.square", shortcut: "⌘⇧T") {
                                    vm.selectedTab = .browser
                                    tabManager.reopenClosedTab()
                                    showCommandPalette = false
                                }
                            }
                            if q.isEmpty || "downloads".contains(q) {
                                commandItem(title: "Go to Downloads", subtitle: "View active tasks & history", icon: "arrow.down.circle", shortcut: "⌘2") {
                                    vm.selectedTab = .downloader
                                    showCommandPalette = false
                                }
                            }
                            if q.isEmpty || "connections wireguard vpn".contains(q) {
                                commandItem(title: "Connections & VPN Settings", subtitle: "Manage WireGuard mesh & Tor tunnels", icon: "point.3.connected.trianglepath.dotted", shortcut: "") {
                                    vm.selectedTab = .connections
                                    showCommandPalette = false
                                }
                            }
                            if q.isEmpty || "detected media download".contains(q) {
                                commandItem(title: "Show Detected Media", subtitle: "Inspect media links on active tab", icon: "film.stack", shortcut: "") {
                                    tabManager.showDetectedSheet = true
                                    showCommandPalette = false
                                }
                            }
                            if q.isEmpty || "media library".contains(q) {
                                commandItem(title: "Media Library", subtitle: "Browse downloaded local media collection", icon: "film.stack", shortcut: "⌘3") {
                                    vm.selectedTab = .library
                                    showCommandPalette = false
                                }
                            }
                            if q.isEmpty || "bookmarks".contains(q) {
                                commandItem(title: "Open Bookmarks", subtitle: "View saved sites", icon: "star", shortcut: "⌘4") {
                                    vm.selectedTab = .bookmarks
                                    showCommandPalette = false
                                }
                            }
                            if q.isEmpty || "history".contains(q) {
                                commandItem(title: "Open Browsing History", subtitle: "View visited pages", icon: "clock.arrow.circlepath", shortcut: "⌘5") {
                                    vm.selectedTab = .history
                                    showCommandPalette = false
                                }
                            }
                        }
                        
                        // Matching Tabs
                        let matchingTabs = tabManager.tabs.filter {
                            !q.isEmpty && ($0.title.lowercased().contains(q) || $0.currentURL.lowercased().contains(q))
                        }
                        if !matchingTabs.isEmpty {
                            Text("OPEN TABS")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                            
                            ForEach(matchingTabs) { tab in
                                commandItem(title: tab.title, subtitle: tab.currentURL, icon: "safari", shortcut: "Tab") {
                                    tabManager.activeTabId = tab.id
                                    vm.selectedTab = .browser
                                    showCommandPalette = false
                                }
                            }
                        }
                        
                        // Matching Bookmarks
                        let matchingBookmarks = tabManager.bookmarks.filter {
                            !q.isEmpty && ($0.title.lowercased().contains(q) || $0.url.lowercased().contains(q))
                        }
                        if !matchingBookmarks.isEmpty {
                            Text("BOOKMARKS")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                            
                            ForEach(matchingBookmarks) { bm in
                                commandItem(title: bm.title, subtitle: bm.url, icon: "star.fill", shortcut: "") {
                                    tabManager.createNewTab(url: bm.url)
                                    vm.selectedTab = .browser
                                    showCommandPalette = false
                                }
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 320)
            }
            .frame(width: 540)
            .background(Color(red: 0.12, green: 0.12, blue: 0.14).opacity(0.95))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
            .shadow(color: Color.black.opacity(0.65), radius: 24, x: 0, y: 12)
            .padding(.top, 80)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
    
    private func commandItem(title: String, subtitle: String, icon: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundColor(Theme.accent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10))
                            .foregroundColor(Color(white: 0.6))
                            .lineLimit(1)
                    }
                }
                Spacer()
                if !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 10, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Window Liquid Glass Background Helpers (Matches ThemeEngine)
    
    @ViewBuilder
    private var sidebarBackground: some View {
        if appearanceMgr.reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()
        } else if vm.windowGlassStyle == .normal {
            VisualEffectBlur(material: .sidebar, blendingMode: .behindWindow)
                .ignoresSafeArea()
        } else {
            Color.black.opacity(0.10)
                .ignoresSafeArea()
        }
    }
    
    @ViewBuilder
    private var contentBackground: some View {
        if appearanceMgr.reduceTransparency {
            Color(nsColor: .controlBackgroundColor)
                .ignoresSafeArea()
        } else if vm.windowGlassStyle == .normal {
            VisualEffectBlur(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()
        } else {
            Color.black.opacity(0.02)
                .ignoresSafeArea()
        }
    }
    
    @ViewBuilder
    private var windowRootBackground: some View {
        if appearanceMgr.reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()
        } else if let effectiveStyle = vm.windowGlassStyle.liquidStyle {
            AppWindowLiquidGlassRepresentable(
                style: effectiveStyle,
                cornerRadius: 20
            )
            .ignoresSafeArea()
        } else {
            Color.clear
                .ignoresSafeArea()
        }
    }

    
    // ====================================================
    // SIDEBAR BRANDING & CONTROLS (ThemeEngine Layout)
    // ====================================================
    
    private func loadBrandImage(name: String, fallbackPath: String) -> NSImage? {
        if let resourceURL = Bundle.main.url(forResource: name, withExtension: "png"),
           let img = NSImage(contentsOf: resourceURL) {
            return img
        }
        if FileManager.default.fileExists(atPath: fallbackPath),
           let img = NSImage(contentsOfFile: fallbackPath) {
            return img
        }
        return nil
    }
    
    private var sidebarBrandFooter: some View {
        Button {
            vm.selectedTab = .browser
        } label: {
            HStack(alignment: .center, spacing: 10) {
                if let logo = loadBrandImage(
                    name: "LotusLogo",
                    fallbackPath: ""
                ) {
                    Image(nsImage: logo)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 56, height: 56)
                        .shadow(color: Color.black.opacity(0.55), radius: 6, x: 0, y: 2.5)
                }
                
                if let wordmark = loadBrandImage(
                    name: "LotusWordmark",
                    fallbackPath: ""
                ) {
                    Image(nsImage: wordmark)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 52)
                        .shadow(color: Color.black.opacity(0.45), radius: 6, x: 0, y: 2.5)
                } else {
                    Text("Lotus")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    
    private var sidebarNavContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // Primary App Navigation
                VStack(spacing: 3) {
                    sidebarNavButton(title: "Web Browser", icon: "safari.fill", tab: .browser, badge: tabManager.tabs.count)
                    sidebarNavButton(title: "Downloads", icon: "arrow.down.circle.fill", tab: .downloader, badge: vm.tasks.filter { $0.status == .downloading || $0.status == .queued }.count)
                    sidebarNavButton(title: "Media Library", icon: "film.stack", tab: .library, badge: mediaLibrary.items.isEmpty ? nil : mediaLibrary.items.count)
                    sidebarNavButton(title: "Bookmarks", icon: "star.fill", tab: .bookmarks, badge: tabManager.bookmarks.count)
                    sidebarNavButton(title: "History", icon: "clock.arrow.circlepath", tab: .history, badge: tabManager.webHistory.isEmpty ? nil : tabManager.webHistory.count)
                }
                
                Divider()
                    .opacity(0.20)
                
                // Open Tabs (Zen hallmark)
                if !tabManager.tabs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("TABS (\(tabManager.tabs.count))")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(.secondary)
                            Spacer()
                            if !tabManager.closedTabsStack.isEmpty {
                                Button {
                                    tabManager.reopenClosedTab()
                                    vm.selectedTab = .browser
                                } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.system(size: 9, weight: .bold))
                                        .frame(width: 20, height: 20)
                                        .background(Color.white.opacity(0.06))
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                }
                                .buttonStyle(.plain)
                                .help("Reopen Closed Tab (⌘⇧T)")
                            }
                            Button {
                                tabManager.createNewTab()
                                vm.selectedTab = .browser
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .bold))
                                    .frame(width: 20, height: 20)
                                    .background(Color.white.opacity(0.06))
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .help("Open New Tab (⌘T)")
                        }
                        .padding(.horizontal, 8)
                        
                        // Tab Search Filter
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 8.5))
                                .foregroundColor(.secondary)
                            TextField("Search tabs...", text: $tabManager.tabSearchQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: 10))
                            if !tabManager.tabSearchQuery.isEmpty {
                                Button { tabManager.tabSearchQuery = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 8.5))
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .padding(.horizontal, 8)
                        
                        VStack(spacing: 2) {
                            ForEach(tabManager.filteredTabs) { tab in
                                let isActive = (tabManager.activeTabId == tab.id && vm.selectedTab == .browser)
                                let port = tab.effectivePort(primaryPort: vm.primaryPort)
                                let flag = port == 0 ? "🌐" : (vm.activeTunnels.first(where: { $0.port == port }).map { countryFlag(for: $0.confName) } ?? "⭐")
                                
                                HStack(spacing: 6) {
                                    if tab.isPinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 8))
                                            .foregroundColor(Theme.accent)
                                    }
                                    if tab.isPrivate {
                                        Image(systemName: "eye.slash.fill")
                                            .font(.system(size: 8))
                                            .foregroundColor(.purple)
                                    }
                                    Text(flag)
                                        .font(.system(size: 11))
                                    Text(tab.title.isEmpty ? "New Tab" : tab.title)
                                        .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                                        .foregroundColor(isActive ? Theme.textPrimary : Theme.textSecondary)
                                        .lineLimit(1)
                                    Spacer()
                                    if tab.isPlayingAudio || tab.isMuted {
                                        Button {
                                            tab.setMuted(!tab.isMuted)
                                            vm.showToast(tab.isMuted ? "🔇 Tab Muted" : "🔊 Tab Unmuted")
                                        } label: {
                                            Image(systemName: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                                .font(.system(size: 9))
                                                .foregroundColor(tab.isMuted ? .red : Theme.accent)
                                        }
                                        .buttonStyle(.plain)
                                        .help(tab.isMuted ? "Unmute Tab" : "Mute Tab")
                                    }
                                    if !tab.detectedVideos.isEmpty {
                                        Text("\(tab.detectedVideos.count)")
                                            .font(.system(size: 8.5, weight: .black))
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(Theme.accent.opacity(0.25))
                                            .foregroundColor(.white)
                                            .clipShape(Capsule())
                                    }
                                    if tabManager.tabs.count > 1 {
                                        Button {
                                            tabManager.closeTab(id: tab.id)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8, weight: .bold))
                                                .foregroundColor(.secondary)
                                                .padding(3)
                                                .background(Color.white.opacity(0.04))
                                                .clipShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(isActive ? (AppearanceManager.shared.effectiveTextIsDark ? Color.black.opacity(0.12) : Color.white.opacity(0.10)) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    tabManager.activeTabId = tab.id
                                    vm.selectedTab = .browser
                                }
                                .contextMenu {
                                    Button("Open New Tab (⌘T)") {
                                        tabManager.createNewTab()
                                    }
                                    Button("Duplicate Tab") {
                                        tabManager.duplicateTab(tab: tab)
                                    }
                                    Button(tab.isPinned ? "Unpin Tab" : "Pin Tab to Top") {
                                        tabManager.togglePin(tab: tab)
                                    }
                                    Button(tab.isMuted ? "Unmute Tab" : "Mute Tab") {
                                        tab.setMuted(!tab.isMuted)
                                        vm.showToast(tab.isMuted ? "🔇 Tab Muted" : "🔊 Tab Unmuted")
                                    }
                                    Button("Copy Tab URL") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(tab.currentURL, forType: .string)
                                        vm.showToast("📋 Tab URL Copied")
                                    }
                                    Button("Reload Tab (⌘R)") {
                                        tab.webView?.reload()
                                    }
                                    Divider()
                                    Button("Close Tab (⌘W)") {
                                        tabManager.closeTab(id: tab.id)
                                    }
                                    Button("Close Other Tabs") {
                                        tabManager.closeOtherTabs(except: tab.id)
                                    }
                                    if !tabManager.closedTabsStack.isEmpty {
                                        Button("Reopen Closed Tab (⌘⇧T)") {
                                            tabManager.reopenClosedTab()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                
                Divider()
                    .opacity(0.20)
                
                // Combined WireGuard Mesh & Connections Nav Card
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("WIREGUARD MESH")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.secondary)
                        Spacer()
                        if vm.selectedTab == .connections {
                            Text("ACTIVE")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundColor(Theme.accent)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Theme.accent.opacity(0.15))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 8)
                    
                    let isConnectionsSelected = (vm.selectedTab == .connections)
                    let online = vm.onlineTunnelsCount
                    let total = vm.activeTunnels.count
                    let isMeshUp = vm.proxyActive && online > 0
                    
                    Button {
                        vm.selectedTab = .connections
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(isMeshUp ? Color.green : (vm.proxyActive ? Color.orange : Color.red))
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(vm.proxyActive ? (total == 0 ? "No Tunnels" : (online == total ? "\(online) Tunnels Online" : "\(online) of \(total) Online")) : "Mesh Inactive")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(Theme.textPrimary)
                                let mainName = vm.primaryTunnel?.confName ?? "Direct"
                                Text("Main: \(countryFlag(for: mainName)) :\(String(vm.primaryPort))")
                                    .font(.system(size: 9))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            
                            Button {
                                vm.reconnectAllTunnels()
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(Theme.accent)
                                    .padding(4)
                            }
                            .buttonStyle(.plain)
                            .help("Reconnect WireGuard Mesh")
                        }
                        .padding(8)
                        .background(isConnectionsSelected ? (AppearanceManager.shared.effectiveTextIsDark ? Color.black.opacity(0.12) : Color.white.opacity(0.12)) : Color.clear)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(isConnectionsSelected ? Theme.accent.opacity(0.6) : Color.white.opacity(0.12), lineWidth: isConnectionsSelected ? 1.5 : 1)
                        )
                        .liquidGlassCard(cornerRadius: 8)
                    }
                    .buttonStyle(.plain)
                    .help("Open WireGuard Mesh Connections Manager")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }
    
    private func sidebarNavButton(title: String, icon: String, tab: AppTab, badge: Int?) -> some View {
        let isSelected = (vm.selectedTab == tab)
        return Button {
            vm.selectedTab = tab
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 20)
                    .foregroundColor(isSelected ? Theme.textPrimary : Theme.textSecondary)
                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? Theme.textPrimary : Theme.textSecondary)
                Spacer()
                if let badge = badge, badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(isSelected ? Theme.accent : Theme.capsuleBg)
                        .foregroundColor(isSelected ? .white : Theme.textPrimary)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(isSelected ? (AppearanceManager.shared.effectiveTextIsDark ? Color.black.opacity(0.15) : Color.white.opacity(0.12)) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? (AppearanceManager.shared.effectiveTextIsDark ? Color.black.opacity(0.25) : Color.white.opacity(0.20)) : Color.clear, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    
    // ====================================================
    // MEDIA LIBRARY VIEW (LOCAL CATALOG & PLAYBACK)
    // ====================================================
    
    private var mediaLibraryStudioView: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isSidebarVisible {
                HStack(alignment: .center) {
                    Spacer().frame(width: 72) // macOS Traffic Light Safe Area
                    sidebarToggleButton
                        .padding(.trailing, 8)
                    WindowDragArea()
                        .frame(maxWidth: .infinity, maxHeight: 36)
                }
                .padding(.top, 6)
                .padding(.horizontal, 14)
            }
            
            MediaLibraryView(onOpenInTab: { item in
                tabManager.createNewTab(url: item.fileURL.absoluteString)
                vm.selectedTab = .browser
            })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // ====================================================
    // BOOKMARKS & FAVORITES VIEW
    // ====================================================
    
    private var bookmarksView: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header with Window Drag Area & Action Buttons
            HStack(alignment: .center) {
                if !isSidebarVisible {
                    Spacer().frame(width: 72) // macOS Traffic Light Safe Area
                    sidebarToggleButton
                        .padding(.trailing, 8)
                }
                
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Bookmarks & Folders")
                            .font(.title2.bold())
                            .foregroundColor(.white)
                        
                        LiquidGlassBadge(text: "\(tabManager.bookmarks.count) Saved", tint: .yellow)
                        LiquidGlassBadge(text: "\(tabManager.allFolders().count) Folders", tint: .cyan)
                    }
                    Text("Hierarchical folders, website favicons & quick dial favorites")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                WindowDragArea()
                    .frame(maxWidth: .infinity, maxHeight: 40)
                
                // View Mode Switcher
                HStack(spacing: 2) {
                    Button {
                        isBookmarkGridView = false
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 11, weight: !isBookmarkGridView ? .bold : .medium))
                            .foregroundColor(!isBookmarkGridView ? Theme.accent : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(!isBookmarkGridView ? Theme.accent.opacity(0.18) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    
                    Button {
                        isBookmarkGridView = true
                    } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 11, weight: isBookmarkGridView ? .bold : .medium))
                            .foregroundColor(isBookmarkGridView ? Theme.accent : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(isBookmarkGridView ? Theme.accent.opacity(0.18) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
                .padding(2)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                
                // New Folder Button
                LiquidPillButton(title: "New Folder", systemImage: "folder.badge.plus", isPrimary: false) {
                    newFolderName = ""
                    showCreateFolderModal = true
                }
                
                // Add Current Tab
                LiquidPillButton(title: "Add Bookmark", systemImage: "plus", isPrimary: true) {
                    let active = tabManager.activeTab
                    tabManager.addBookmark(title: active.title, url: active.currentURL, isFavorite: true, folder: bookmarkFolderPath)
                    vm.showToast("⭐ Added to \(bookmarkFolderPath)")
                }
                
                // Import & Export HTML
                Menu {
                    Button("Import HTML...") {
                        promptAndImportBookmarks()
                    }
                    Button("Export HTML...") {
                        promptAndExportBookmarks()
                    }
                    Divider()
                    Toggle("Show Bookmarks Bar in Browser", isOn: $tabManager.showBookmarksBar)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                        .padding(6)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
            }
            .padding(.top, 10)
            
            // Search Bar & Breadcrumb Navigation Bar
            HStack(spacing: 12) {
                // Folder Breadcrumb Trail
                HStack(spacing: 4) {
                    Button {
                        bookmarkFolderPath = "Bookmarks Bar"
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.yellow)
                            Text("Bookmarks Bar")
                                .font(.system(size: 11, weight: bookmarkFolderPath == "Bookmarks Bar" ? .bold : .medium))
                                .foregroundColor(bookmarkFolderPath == "Bookmarks Bar" ? Theme.accent : Theme.textPrimary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(bookmarkFolderPath == "Bookmarks Bar" ? Theme.accent.opacity(0.15) : Color.white.opacity(0.04))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    
                    if bookmarkFolderPath != "Bookmarks Bar" {
                        let pathComponents = bookmarkFolderPath.components(separatedBy: " / ")
                        ForEach(Array(pathComponents.enumerated()), id: \.offset) { idx, comp in
                            if comp != "Bookmarks Bar" {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundColor(.secondary)
                                
                                let subPath = pathComponents.prefix(idx + 1).joined(separator: " / ")
                                Button {
                                    bookmarkFolderPath = subPath
                                } label: {
                                    Text(comp)
                                        .font(.system(size: 11, weight: bookmarkFolderPath == subPath ? .bold : .medium))
                                        .foregroundColor(bookmarkFolderPath == subPath ? Theme.accent : Theme.textPrimary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(bookmarkFolderPath == subPath ? Theme.accent.opacity(0.15) : Color.white.opacity(0.04))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                
                Spacer()
                
                // Search Field
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    TextField("Search bookmarks...", text: $bookmarkSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                    if !bookmarkSearchQuery.isEmpty {
                        Button { bookmarkSearchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(width: 200)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            
            Divider().opacity(0.18)
            
            // Subfolders and Bookmarks Scroll Content
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    let searchActive = !bookmarkSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let q = bookmarkSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    
                    // 1. SUBFOLDERS IN CURRENT FOLDER (if not searching)
                    if !searchActive {
                        let immediateSubs = tabManager.immediateSubfolders(of: bookmarkFolderPath)
                        if !immediateSubs.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("FOLDERS (\(immediateSubs.count))")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.secondary)
                                
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 10)], spacing: 10) {
                                    ForEach(immediateSubs, id: \.self) { subPath in
                                        let name = subPath.components(separatedBy: " / ").last ?? subPath
                                        let count = tabManager.bookmarks(in: subPath).count
                                        
                                        Button {
                                            bookmarkFolderPath = subPath
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: "folder.fill")
                                                    .font(.system(size: 16))
                                                    .foregroundColor(.yellow.opacity(0.9))
                                                VStack(alignment: .leading, spacing: 1) {
                                                    Text(name)
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .foregroundColor(Theme.textPrimary)
                                                        .lineLimit(1)
                                                    Text("\(count) items")
                                                        .font(.system(size: 9.5))
                                                        .foregroundColor(.secondary)
                                                }
                                                Spacer()
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 9))
                                                    .foregroundColor(.secondary)
                                            }
                                            .padding(10)
                                            .liquidGlassCard(cornerRadius: 9)
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button("Open Folder") {
                                                bookmarkFolderPath = subPath
                                            }
                                            Divider()
                                            Button("Delete Folder", role: .destructive) {
                                                tabManager.deleteFolder(subPath)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    
                    // 2. BOOKMARKS IN CURRENT FOLDER (or search results)
                    let items: [BookmarkItem] = searchActive
                        ? tabManager.bookmarks.filter { $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q) }
                        : tabManager.bookmarks(in: bookmarkFolderPath)
                    
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(searchActive ? "SEARCH RESULTS (\(items.count))" : "BOOKMARKS (\(items.count))")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        
                        if items.isEmpty {
                            LiquidGlassCard(cornerRadius: 12) {
                                Text(searchActive ? "No bookmarks match '\(bookmarkSearchQuery)'." : "This folder is empty. Click '+ Add Bookmark' to save a site here.")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                    .padding(24)
                            }
                        } else if isBookmarkGridView {
                            // Grid presentation
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 12)], spacing: 12) {
                                ForEach(items) { b in
                                    Button {
                                        tabManager.activeTab.urlInput = b.url
                                        tabManager.navigate(tab: tabManager.activeTab, to: b.url)
                                        vm.selectedTab = .browser
                                    } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            HStack {
                                                FaviconView(faviconString: b.favicon, urlString: b.url, title: b.title, size: 24)
                                                Spacer()
                                                Button {
                                                    tabManager.toggleBookmark(title: b.title, url: b.url)
                                                } label: {
                                                    Image(systemName: b.isFavorite ? "star.fill" : "star")
                                                        .font(.system(size: 11))
                                                        .foregroundColor(b.isFavorite ? .yellow : .secondary)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                            
                                            Text(b.title)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundColor(Theme.textPrimary)
                                                .lineLimit(2)
                                            
                                            let host = URL(string: b.url)?.host?.replacingOccurrences(of: "www.", with: "") ?? b.url
                                            Text(host)
                                                .font(.system(size: 9.5))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        .padding(12)
                                        .liquidGlassCard(cornerRadius: 10)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("Open in Current Tab") {
                                            tabManager.activeTab.urlInput = b.url
                                            tabManager.navigate(tab: tabManager.activeTab, to: b.url)
                                            vm.selectedTab = .browser
                                        }
                                        Button("Open in New Tab") {
                                            tabManager.createNewTab(url: b.url)
                                            vm.selectedTab = .browser
                                        }
                                        Menu("Move to Folder") {
                                            ForEach(tabManager.allFolders(), id: \.self) { targetFolder in
                                                Button(targetFolder) {
                                                    tabManager.moveBookmark(id: b.id, to: targetFolder)
                                                }
                                            }
                                        }
                                        Divider()
                                        Button("Delete Bookmark", role: .destructive) {
                                            tabManager.removeBookmark(id: b.id)
                                        }
                                    }
                                }
                            }
                        } else {
                            // List presentation (matching Screenshot 5)
                            VStack(spacing: 6) {
                                ForEach(items) { b in
                                    HStack(spacing: 12) {
                                        FaviconView(faviconString: b.favicon, urlString: b.url, title: b.title, size: 20)
                                        
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(b.title)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundColor(Theme.textPrimary)
                                                .lineLimit(1)
                                            HStack(spacing: 6) {
                                                let host = URL(string: b.url)?.host?.replacingOccurrences(of: "www.", with: "") ?? ""
                                                Text(host.isEmpty ? b.url : host)
                                                    .font(.system(size: 10, design: .monospaced))
                                                    .foregroundColor(.secondary)
                                                    .lineLimit(1)
                                                if searchActive && !b.folder.isEmpty {
                                                    Text("•")
                                                        .foregroundColor(.secondary)
                                                    Text(b.folder)
                                                        .font(.system(size: 9.5))
                                                        .foregroundColor(Theme.accent)
                                                        .lineLimit(1)
                                                }
                                            }
                                        }
                                        
                                        Spacer()
                                        
                                        HStack(spacing: 8) {
                                            Button {
                                                tabManager.toggleBookmark(title: b.title, url: b.url)
                                            } label: {
                                                Image(systemName: b.isFavorite ? "star.fill" : "star")
                                                    .font(.system(size: 12))
                                                    .foregroundColor(b.isFavorite ? .yellow : .secondary)
                                            }
                                            .buttonStyle(.plain)
                                            
                                            Menu {
                                                Section("Move to Folder") {
                                                    ForEach(tabManager.allFolders(), id: \.self) { targetFolder in
                                                        Button(targetFolder) {
                                                            tabManager.moveBookmark(id: b.id, to: targetFolder)
                                                        }
                                                    }
                                                }
                                                Divider()
                                                Button("Open in New Tab") {
                                                    tabManager.createNewTab(url: b.url)
                                                    vm.selectedTab = .browser
                                                }
                                            } label: {
                                                Image(systemName: "folder")
                                                    .font(.system(size: 11))
                                                    .foregroundColor(.secondary)
                                            }
                                            .menuStyle(.borderlessButton)
                                            .menuIndicator(.hidden)
                                            
                                            Button {
                                                tabManager.activeTab.urlInput = b.url
                                                tabManager.navigate(tab: tabManager.activeTab, to: b.url)
                                                vm.selectedTab = .browser
                                            } label: {
                                                Text("Open")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 3.5)
                                                    .liquidGlassButton(isPrimary: false, cornerRadius: 6)
                                            }
                                            .buttonStyle(.plain)
                                            
                                            Button {
                                                tabManager.removeBookmark(id: b.id)
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.system(size: 11))
                                                    .foregroundColor(.secondary)
                                                    .padding(4)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .liquidGlassCard(cornerRadius: 8)
                                }
                            }
                        }
                    }
                }
                .padding(.trailing, 6)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .sheet(isPresented: $showCreateFolderModal) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Create New Folder")
                    .font(.headline)
                    .foregroundColor(.white)
                
                Text("Creating folder inside: \(bookmarkFolderPath)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                TextField("Folder Name", text: $newFolderName)
                    .textFieldStyle(.roundedBorder)
                
                HStack {
                    Spacer()
                    Button("Cancel") {
                        showCreateFolderModal = false
                    }
                    .buttonStyle(.plain)
                    
                    Button("Create") {
                        let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            tabManager.createFolder(named: trimmed, in: bookmarkFolderPath)
                            showCreateFolderModal = false
                        }
                    }
                    .buttonStyle(LiquidGlassButtonStyle(variant: .primary, cornerRadius: 6))
                }
            }
            .padding(20)
            .frame(width: 340)
        }
    }

    // ====================================================
    // DOWNLOADER VIEW (CLEAN, FOCUSED LIQUID GLASS)
    // ====================================================
    
    private var downloaderStudioView: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header with Window Drag Area & Clean Action Controls
            HStack(alignment: .center) {
                if !isSidebarVisible {
                    Spacer().frame(width: 72) // macOS Traffic Light Safe Area
                    sidebarToggleButton
                        .padding(.trailing, 8)
                }
                
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Downloader Queue & SOCKS5 Mesh")
                            .font(.title2.bold())
                            .foregroundColor(.white)
                        
                        LiquidGlassBadge(text: ConnectionManager.shared.status.isConnected ? "\(vm.verifiedOnlineCount) Verified Online" : "Disconnected", tint: ConnectionManager.shared.status.isConnected ? .green : .orange)
                    }
                    Text("Parallel Fragment Acceleration • Distributed multi-tunnel downloads")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                WindowDragArea()
                    .frame(maxWidth: .infinity, maxHeight: 40)
                
                HStack(spacing: 8) {
                    LiquidCircleButton(systemImage: "folder", size: 32, iconSize: 13, tooltip: "Open Downloads in Finder") {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: vm.saveFolder)
                    }
                    
                    LiquidCircleButton(systemImage: "trash", size: 32, iconSize: 13, variant: .subtle, tooltip: "Clear Completed Tasks") {
                        vm.clearCompletedTasks()
                    }
                    
                    LiquidSwitch(isOn: Binding(
                        get: { ConnectionManager.shared.status.isConnected },
                        set: { shouldConnect in
                            if shouldConnect {
                                ConnectionManager.shared.connect()
                            } else {
                                ConnectionManager.shared.disconnect()
                            }
                        }
                    ))
                }
            }
            .padding(.top, 10)
            
            Divider().opacity(0.18)
            
            downloaderHomeView
                .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }
    
    // MARK: - Downloader View (With Full WireGuard Conf Management & All Controls)
    private var downloaderHomeView: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 18) {
                // 1. Top Banner Card: 16x Mesh Status & Tunnels Pill Strip
                meshStatusBannerCard
                
                // 2. Save Directory & Video Quality Settings
                destinationCard
                
                // 4. Quick URL Input & Queue Card
                queueCard
                
                // 5. Active & Queued Tasks Cards
                if !vm.tasks.isEmpty {
                    activeTasksCard
                }
            }
            .padding(.trailing, 6)
        }
    }
    
    // Top Banner Card: WireGuard Mesh Status + Horizontal Tunnels Selector
    private var meshStatusBannerCard: some View {
        LiquidGlassCard(cornerRadius: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center, spacing: 8) {
                            Text("WireGuard Mesh Multi-Stream")
                                .font(.title3.bold())
                                .foregroundColor(.white)
                            
                            LiquidGlassBadge(text: ConnectionManager.shared.status.isConnected ? "\(vm.verifiedOnlineCount) Verified Online" : "Idle", tint: ConnectionManager.shared.status.isConnected ? .green : .orange)
                        }
                        
                        Text("Distributes downloads across \(vm.activeTunnels.count) parallel SOCKS5 ports (10800 - 10815) • Per-tab isolated sandbox routing")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    
                    Spacer()
                    
                    HStack(spacing: 8) {
                        Button("Start All") {
                            vm.startAllDownloads()
                        }
                        .buttonStyle(LiquidGlassButtonStyle(variant: .prominent, cornerRadius: 8))
                        
                        Button("Add URL") {
                            vm.showAddUrlModal = true
                        }
                        .buttonStyle(LiquidGlassButtonStyle(variant: .subtle, cornerRadius: 8))
                    }
                }
                
                if !vm.activeTunnels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(vm.activeTunnels) { tunnel in
                                let isSelected = (vm.primaryTunnel?.id == tunnel.id)
                                Button {
                                    vm.setPrimaryTunnel(tunnel: tunnel)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(countryFlag(for: tunnel.confName))
                                            .font(.system(size: 13))
                                        Text(tunnel.confName)
                                            .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                            .foregroundColor(isSelected ? .white : Color(white: 0.8))
                                            .lineLimit(1)
                                        Text(":\(String(tunnel.port))")
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundColor(isSelected ? .cyan : .secondary)
                                        Circle()
                                            .fill(tunnel.isOnline ? Color.green : Color.red)
                                            .frame(width: 5, height: 5)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(isSelected ? Color.blue.opacity(0.20) : Color.white.opacity(0.04))
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule().stroke(isSelected ? Color.cyan.opacity(0.6) : Color.white.opacity(0.08), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(14)
        }
    }
    
    private var urlQueueInputCard: some View {
        LiquidGlassCard(cornerRadius: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "link.badge.plus")
                        .foregroundColor(Theme.accent)
                    Text("Add Media URL to 16x Mesh Queue")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    
                    Menu {
                        ForEach(DownloadQuality.allCases) { q in
                            Button(q.rawValue) {
                                vm.selectedQuality = q
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(vm.selectedQuality.rawValue)
                                .font(.system(size: 10.5, weight: .medium))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                }
                
                HStack(spacing: 8) {
                    TextField("Paste media link (YouTube, Vimeo, Twitter/X, direct MP4/M3U8...)", text: $vm.inputUrl)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.20))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 0.5))
                        .foregroundColor(.white)
                    
                    Button("Queue Download") {
                        guard !vm.inputUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        vm.addSingleTask(url: vm.inputUrl)
                        vm.inputUrl = ""
                    }
                    .buttonStyle(LiquidGlassButtonStyle(variant: .prominent, cornerRadius: 8))
                    .disabled(vm.inputUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(14)
        }
    }
    
    private var emptyQueueCard: some View {
        LiquidGlassCard(cornerRadius: 14) {
            VStack(spacing: 12) {
                Image(systemName: "bolt.badge.clock")
                    .font(.system(size: 38))
                    .foregroundColor(.secondary)
                Text("Downloader Queue is Empty")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                Text("Paste a video link above or browse any video website in Web Browser tab to download with 16x WireGuard Mesh acceleration.")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
            .padding(20)
        }
    }
    
    private func statusIconName(for status: TaskStatus) -> String {
        switch status {
        case .downloading: return "arrow.down.circle.fill"
        case .paused: return "pause.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .queued: return "hourglass.circle.fill"
        case .cancelled: return "xmark.circle.fill"
        case .waitingForTunnel: return "lock.shield.fill"
        }
    }
    
    private func statusIconColor(for status: TaskStatus) -> Color {
        switch status {
        case .downloading: return .cyan
        case .paused: return .orange
        case .completed: return .green
        case .failed: return .red
        case .queued: return .yellow
        case .cancelled: return Color(white: 0.5)
        case .waitingForTunnel: return .orange
        }
    }
    
    private var tasksListCards: some View {
        VStack(spacing: 10) {
            ForEach(vm.tasks) { task in
                LiquidGlassCard(cornerRadius: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: statusIconName(for: task.status))
                                .font(.system(size: 18))
                                .foregroundColor(statusIconColor(for: task.status))
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                
                                HStack(spacing: 8) {
                                    if !task.tunnelLabel.isEmpty {
                                        Text(task.tunnelLabel)
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.white.opacity(0.10))
                                            .clipShape(Capsule())
                                            .foregroundColor(.cyan)
                                    }
                                    
                                    Text("\(String(format: "%.1f", task.percent))%")
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .foregroundColor(.white)
                                    
                                    Text("• \(task.speed)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    
                                    Text("• ETA: \(task.eta)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    
                                    Text("• \(task.totalSize)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                            }
                            
                            Spacer()
                            
                            HStack(spacing: 6) {
                                if task.status == .downloading {
                                    LiquidCircleButton(systemImage: "xmark", size: 26, iconSize: 10, variant: .destructive, tooltip: "Cancel Task") {
                                        vm.cancelTask(task)
                                    }
                                } else if task.status == .completed {
                                    LiquidCircleButton(systemImage: "folder", size: 26, iconSize: 10, variant: .subtle, tooltip: "Show in Finder") {
                                        if !task.savedPath.isEmpty {
                                            NSWorkspace.shared.selectFile(task.savedPath, inFileViewerRootedAtPath: vm.saveFolder)
                                        } else {
                                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: vm.saveFolder)
                                        }
                                    }
                                } else if case .failed(_) = task.status {
                                    LiquidCircleButton(systemImage: "arrow.counterclockwise", size: 26, iconSize: 10, variant: .subtle, tooltip: "Retry") {
                                        vm.retryTask(task)
                                    }
                                }
                            }
                        }
                        
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.08))
                                    .frame(height: 4)
                                
                                Capsule()
                                    .fill(task.status == .completed ? LinearGradient(colors: [.green, .mint], startPoint: .leading, endPoint: .trailing) : Theme.progressGradient)
                                    .frame(width: max(4, geo.size.width * CGFloat(task.percent / 100.0)), height: 4)
                            }
                        }
                        .frame(height: 4)
                    }
                    .padding(12)
                }
            }
        }
    }
    
    // MARK: - Downloader SubTabs
    private var downloaderActiveTasksView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let active = vm.tasks.filter { $0.status == .downloading || $0.status == .queued }
                if active.isEmpty {
                    LiquidGlassCard(cornerRadius: 14) {
                        VStack(spacing: 12) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 34))
                                .foregroundColor(.secondary)
                            Text("No Active Downloads Running")
                                .font(.headline)
                                .foregroundColor(.white)
                        }
                        .frame(maxWidth: .infinity, minHeight: 180)
                        .padding()
                    }
                } else {
                    tasksListCards
                }
            }
        }
    }
    
    private var downloaderHistoryTabView: some View {
        ScrollView {
            VStack(spacing: 14) {
                historyCard
            }
        }
    }
    
    private var tunnelsManagementView: some View {
        ScrollView {
            VStack(spacing: 18) {
                multiTunnelCard
                destinationCard
            }
        }
    }
    
    // ====================================================
    // WEB BROWSER STUDIO VIEW (ZEN LIQUID GLASSED)
    // ====================================================
    
    private var browserStudioView: some View {
        let active = tabManager.activeTab
        return VStack(spacing: 0) {
            // Omnibar Top Bar (Integrated Window Titlebar)
            HStack(spacing: 8) {
                if !isSidebarVisible {
                    Spacer().frame(width: 72) // macOS Traffic Light Safe Area
                    sidebarToggleButton
                        .padding(.trailing, 2)
                }
                
                LiquidNavigationControl(
                    canGoBack: active.canGoBack,
                    canGoForward: active.canGoForward,
                    onBack: { active.webView?.goBack() },
                    onForward: { active.webView?.goForward() }
                )
                
                LiquidCircleButton(systemImage: "arrow.clockwise", size: 30, iconSize: 12, tooltip: "Reload Page (⌘R)") {
                    active.webView?.reload()
                }
                
                LiquidCircleButton(systemImage: "house.fill", size: 30, iconSize: 12, tooltip: "Lotus Home") {
                    vm.selectedTab = .browser
                    tabManager.navigate(tab: active, to: "lotus://home")
                }
                
                // Address Input Capsule
                HStack(spacing: 6) {
                    Menu {
                        ForEach(SearchEngine.allCases) { engine in
                            Button {
                                tabManager.defaultSearchEngine = engine
                            } label: {
                                HStack {
                                    Text(engine.rawValue)
                                    if tabManager.defaultSearchEngine == engine {
                                        Spacer()
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: active.committedURL.lowercased().starts(with: "https") ? "lock.fill" : "globe")
                                .font(.system(size: 10))
                                .foregroundColor(active.committedURL.lowercased().starts(with: "https") ? .green : .secondary)
                            Text(tabManager.defaultSearchEngine.rawValue)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(Theme.textPrimary)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2.5)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .menuStyle(.borderlessButton)
                    .help("Default Search Engine: \(tabManager.defaultSearchEngine.rawValue) (Click to change)")
                    
                    TextField("Search \(tabManager.defaultSearchEngine.rawValue) or enter address...", text: Binding(
                        get: { active.urlInput },
                        set: { active.urlInput = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.textPrimary)
                    .focused($isAddressBarFocused)
                    .onSubmit {
                        LotusLog("Omnibar onSubmit: activeTab=\(active.id) input='\(active.urlInput)' committed='\(active.committedURL)'")
                        tabManager.navigate(tab: active, to: active.urlInput)
                    }
                    
                    if !active.urlInput.isEmpty {
                        Button {
                            active.urlInput = ""
                            isAddressBarFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear address bar")
                    }
                    
                    Button {
                        LotusLog("GoButton clicked: activeTab=\(active.id) input='\(active.urlInput)' committed='\(active.committedURL)'")
                        tabManager.navigate(tab: active, to: active.urlInput)
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .help("Navigate / Search (Return)")
                    
                    // Bookmark Star Button
                    let isBookmarked = tabManager.isBookmarked(url: active.currentURL)
                    Button {
                        tabManager.toggleBookmark(title: active.title, url: active.currentURL)
                    } label: {
                        Image(systemName: isBookmarked ? "star.fill" : "star")
                            .font(.system(size: 12))
                            .foregroundColor(isBookmarked ? .yellow : Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help(isBookmarked ? "Bookmarked (Click to remove)" : "Bookmark this page")
                    
                    // Picture-in-Picture Button
                    Button {
                        MediaControlManager.shared.togglePictureInPicture(for: active)
                    } label: {
                        Image(systemName: "pip.enter")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Picture-in-Picture for video (⌥⌘P)")
                    
                    // Real Tab Audio / Mute Indicator
                    if active.isPlayingAudio || active.isMuted {
                        Button {
                            active.setMuted(!active.isMuted)
                            vm.showToast(active.isMuted ? "🔇 Tab Muted" : "🔊 Tab Unmuted")
                        } label: {
                            Image(systemName: active.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 11))
                                .foregroundColor(active.isMuted ? .red : Theme.accent)
                        }
                        .buttonStyle(.plain)
                        .help(active.isMuted ? "Unmute Tab" : "Mute Tab (⌥⌘M)")
                    }
                    
                    // Lotus Shields Popover Button
                    let shieldsActive = adBlockManager.isShieldsActive(for: active.committedURL)
                    let shieldsColor: Color = {
                        switch adBlockManager.status {
                        case .loading: return .orange
                        case .ready: return shieldsActive ? .green : .orange
                        case .disabled: return .gray
                        case .failed: return .red
                        }
                    }()
                    let shieldsIcon: String = {
                        switch adBlockManager.status {
                        case .loading: return "hourglass"
                        case .ready: return shieldsActive ? "shield.checkerboard" : "shield.slash.fill"
                        case .disabled: return "shield.slash"
                        case .failed: return "exclamationmark.shield.fill"
                        }
                    }()
                    let shieldsLabel: String = {
                        switch adBlockManager.status {
                        case .loading: return "Compiling..."
                        case .ready: return shieldsActive ? "Lotus Shields" : "Shields Paused"
                        case .disabled: return "Shields Off"
                        case .failed: return "Shields Error"
                        }
                    }()
                    
                    Button {
                        showShieldsPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: shieldsIcon)
                                .font(.system(size: 9))
                            Text(shieldsLabel)
                                .font(.system(size: 9, weight: .bold))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(shieldsColor.opacity(0.18))
                        .foregroundColor(shieldsColor)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Lotus Shields: Tracking & Ads Protection (Click to adjust)")
                    .popover(isPresented: $showShieldsPopover, arrowEdge: .bottom) {
                        LotusShieldsPopoverView(tab: active)
                    }
                    
                    // Lotus Appearance Popover Button (Icon Only)
                    Button {
                        showAppearancePopover.toggle()
                    } label: {
                        Image(systemName: "paintpalette.fill")
                            .font(.system(size: 10))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Theme.capsuleBg)
                            .foregroundColor(Theme.textPrimary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Adjust Native Chrome & Glass Pages")
                    .popover(isPresented: $showAppearancePopover, arrowEdge: .bottom) {
                        LotusAppearancePopoverView(tab: active)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(AppearanceManager.shared.effectiveTextIsDark ? Color.white.opacity(0.50) : Color.black.opacity(0.25))
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(AppearanceManager.shared.effectiveTextIsDark ? Color.black.opacity(0.18) : Color.white.opacity(0.12), lineWidth: 0.5))
                
                // Per-Tab Isolated Tunnel Menu Capsule
                let (curPort, curRouteName, routeReason) = SiteRulesManager.shared.resolveRoute(
                    tabOverridePort: active.assignedPort,
                    tabOverrideName: active.assignedName,
                    url: active.currentURL,
                    defaultPort: vm.primaryPort,
                    defaultName: vm.primaryCountry
                )
                let currentHost = URL(string: active.currentURL)?.host ?? ""
                Menu {
                    Section("Routing Precedence: \(routeReason.description)") {
                        if !currentHost.isEmpty {
                            if let _ = SiteRulesManager.shared.ruleFor(host: currentHost) {
                                Button("Remove Site Rule for \(currentHost)") {
                                    SiteRulesManager.shared.removeRule(host: currentHost)
                                    vm.showToast("Cleared site rule for \(currentHost)")
                                }
                            } else if curPort > 0 {
                                Button("Always route \(currentHost) via \(curRouteName)") {
                                    SiteRulesManager.shared.setRule(host: currentHost, port: curPort, name: curRouteName)
                                    vm.showToast("📌 Saved route rule for \(currentHost)")
                                }
                            }
                        }
                    }
                    
                    Divider()
                    
                    Section("Tab Connection Override") {
                        Button("Default (Follow Site Rule & Main VPN)") {
                            tabManager.setTabTunnel(tab: active, port: nil, name: "Auto")
                        }
                        Button("Direct ISP (No Tunnel)") {
                            tabManager.setTabTunnel(tab: active, port: 0, name: "Direct ISP")
                        }
                        Divider()
                        ForEach(vm.activeTunnels) { tun in
                            let country = ConnectionManager.resolveCountry(from: tun.confName)
                            Button("\(country.flag) \(tun.confName) (:\(tun.port))") {
                                tabManager.setTabTunnel(tab: active, port: tun.port, name: "\(country.flag) \(country.country) (:\(tun.port))")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        let country = curPort == 0 ? (flag: "🌐", country: "Direct ISP") : (vm.activeTunnels.first(where: { $0.port == curPort }).map { ConnectionManager.resolveCountry(from: $0.confName) } ?? (flag: "⭐", country: "Mesh VPN"))
                        let isOnline = curPort == 0 ? true : (vm.activeTunnels.first(where: { $0.port == curPort })?.isOnline == true)
                        
                        Circle()
                            .fill(isOnline ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(country.flag)
                            .font(.system(size: 11))
                        Text(curPort == 0 ? "Direct" : "\(country.country) (:\(curPort))")
                            .font(.system(size: 10.5, weight: .bold))
                            .lineLimit(1)
                        if case .siteRule = routeReason {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8))
                                .foregroundColor(.cyan)
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .modifier(LiquidCapsuleContainerModifier())
                    .accessibilityLabel("Tab Connection: \(curPort == 0 ? "Direct ISP" : "Tunnel Port \(curPort)")")
                    .foregroundColor(Theme.textPrimary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("Change WireGuard Tunnel for this specific Tab or save per-site rule")

                
                let detectedCount = !active.discoveredMediaItems.isEmpty ? active.discoveredMediaItems.count : active.detectedVideos.count
                LiquidPillButton(title: "Detected (\(detectedCount))", systemImage: "film.stack", isPrimary: detectedCount > 0) {
                    tabManager.showDetectedSheet = true
                }
                
                WindowDragArea()
                    .frame(width: 30, height: 32)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 6)
            
            // Optional Bookmarks Bar
            if tabManager.showBookmarksBar {
                HorizontalBookmarksBarView(tabManager: tabManager, activeTab: active, vm: vm)
            }
            
            // Progress Bar
            if active.isLoading && active.progress < 1.0 {
                GeometryReader { geo in
                    Rectangle()
                        .fill(Theme.progressGradient)
                        .frame(width: geo.size.width * CGFloat(active.progress), height: 2)
                }
                .frame(height: 2)
            }
            
            // Web View (Full Bleed Viewport) / Lotus Home with Find In Page Overlay
            ZStack(alignment: .topTrailing) {
                TabbedWebContainerView(
                    tabManager: tabManager,
                    shields: adBlockManager,
                    proxyPort: vm.primaryPort,
                    useProxy: vm.proxyMode != .direct
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(active.isHomePage ? 0.0 : 1.0)
                
                if active.isHomePage {
                    LotusHomeView(tab: active, tabManager: tabManager, vm: vm)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                
                if active.isFindInPageVisible {
                    FindInPageView(tab: active)
                        .padding(.top, 10)
                        .padding(.trailing, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
    }
    
    // ====================================================
    // HISTORY STUDIO VIEW (WEB BROWSING & DOWNLOAD HISTORY)
    // ====================================================
    
    private var historyStudioView: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header with Window Drag Area & Action Controls
            HStack(alignment: .center) {
                if !isSidebarVisible {
                    Spacer().frame(width: 72) // macOS Traffic Light Safe Area
                    sidebarToggleButton
                        .padding(.trailing, 8)
                }
                
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("History")
                            .font(.title2.bold())
                            .foregroundColor(.white)
                        
                        LiquidGlassBadge(
                            text: historySection == 0 ? "\(filteredWebHistory.count) Visited" : "\(vm.history.count) Completed",
                            tint: historySection == 0 ? .blue : .purple
                        )
                    }
                    Text(historySection == 0 ? "Visited websites, pages & search queries" : "Completed video downloads & tracker records")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                WindowDragArea()
                    .frame(maxWidth: .infinity, maxHeight: 40)
                
                // Segment Switcher: Web Browsing vs Downloads
                HStack(spacing: 4) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            historySection = 0
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "safari.fill")
                                .font(.system(size: 11))
                            Text("Web Browsing (\(tabManager.webHistory.count))")
                                .font(.system(size: 11, weight: historySection == 0 ? .bold : .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(historySection == 0 ? Color.white.opacity(0.12) : Color.clear)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            historySection = 1
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 11))
                            Text("Downloads (\(vm.history.count))")
                                .font(.system(size: 11, weight: historySection == 1 ? .bold : .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(historySection == 1 ? Color.white.opacity(0.12) : Color.clear)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(3)
                .background(Color.white.opacity(0.05))
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
                
                // Clear / Import History Button
                if historySection == 0 {
                    LiquidPillButton(title: "Import History...", systemImage: "square.and.arrow.down", isPrimary: false) {
                        showHistoryImportSheet = true
                    }
                    if !tabManager.webHistory.isEmpty {
                        LiquidPillButton(title: "Clear Browsing", systemImage: "trash", isPrimary: false) {
                            tabManager.clearBrowsingHistory()
                        }
                    }
                } else {
                    if !vm.history.isEmpty {
                        LiquidPillButton(title: "Clear Downloads", systemImage: "trash", isPrimary: false) {
                            vm.clearHistory()
                        }
                    }
                }
            }
            .padding(.top, 10)
            
            Divider().opacity(0.18)
            
            if historySection == 0 {
                // Search bar for web browsing history
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    TextField("Search browsing history...", text: $historySearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundColor(.white)
                    if !historySearchQuery.isEmpty {
                        Button {
                            historySearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Color.black.opacity(0.25))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
                
                // Web Browsing History List
                ScrollView(.vertical, showsIndicators: true) {
                    if filteredWebHistory.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 38))
                                .foregroundColor(Color.white.opacity(0.2))
                                .padding(.top, 40)
                            Text(historySearchQuery.isEmpty ? "No Web Browsing History" : "No history matching '\(historySearchQuery)'")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                            Text(historySearchQuery.isEmpty ? "Web pages you visit in Lotus Browser tabs will be recorded here." : "Try searching for a different keyword or URL.")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(filteredWebHistory) { item in
                                HStack(spacing: 12) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 14))
                                        .foregroundColor(.cyan)
                                        .frame(width: 22)
                                    
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        
                                        HStack(spacing: 8) {
                                            Text(item.url)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                            
                                            Text("•")
                                                .foregroundColor(.secondary.opacity(0.4))
                                            
                                            Text(formatHistoryDate(item.visitedAt))
                                                .font(.system(size: 10))
                                                .foregroundColor(Color.white.opacity(0.45))
                                        }
                                    }
                                    
                                    Spacer()
                                    
                                    HStack(spacing: 6) {
                                        let isBookmarked = tabManager.isBookmarked(url: item.url)
                                        Button {
                                            tabManager.toggleBookmark(title: item.title, url: item.url)
                                        } label: {
                                            Image(systemName: isBookmarked ? "star.fill" : "star")
                                                .font(.system(size: 11))
                                                .foregroundColor(isBookmarked ? .yellow : Color.white.opacity(0.4))
                                                .padding(6)
                                        }
                                        .buttonStyle(.plain)
                                        .help(isBookmarked ? "Bookmarked" : "Add to Bookmarks")
                                        
                                        Button {
                                            tabManager.activeTab.urlInput = item.url
                                            tabManager.navigate(tab: tabManager.activeTab, to: item.url)
                                            vm.selectedTab = .browser
                                        } label: {
                                            Text("Open")
                                                .font(.system(size: 11, weight: .semibold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 4)
                                                .liquidGlassButton(isPrimary: false, cornerRadius: 6)
                                        }
                                        .buttonStyle(.plain)
                                        
                                        Button {
                                            tabManager.removeWebHistory(id: item.id)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 11))
                                                .foregroundColor(.secondary)
                                                .padding(6)
                                        }
                                        .buttonStyle(.plain)
                                        .help("Remove from history")
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .liquidGlassCard(cornerRadius: 10)
                            }
                        }
                        .padding(.trailing, 6)
                    }
                }
            } else {
                // Download History List
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 16) {
                        historyCard
                    }
                    .padding(.trailing, 6)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }
    
    // ====================================================
    // CONNECTIONS STUDIO VIEW (SECURITY & ADVANCED MESH)
    // ====================================================
    
    private var connectionsStudioView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Connection Security & Mesh Routing")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                        Text("Configure isolated per-tab SOCKS5 tunnels, WireGuard keys, and leak protection.")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    
                    // Live Status Pill
                    HStack(spacing: 8) {
                        Circle()
                            .fill(vm.proxyActive ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text(vm.proxyStatusText)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
                }
                
                // 1. Connection Mode Selector & Connect/Disconnect Switch
                LiquidGlassCard(cornerRadius: 14) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Label("Primary Connection Mode", systemImage: "network.badge.shield.half.filled")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                            Spacer()
                            
                            Button(action: {
                                if ConnectionManager.shared.status.isConnected {
                                    ConnectionManager.shared.disconnect()
                                    vm.showToast("🛑 Disconnected all tunnels")
                                } else {
                                    ConnectionManager.shared.connect()
                                    vm.showToast("🚀 Initiating connection...")
                                }
                            }) {
                                HStack(spacing: 6) {
                                    Image(systemName: ConnectionManager.shared.status.isConnected ? "stop.fill" : "play.fill")
                                    Text(ConnectionManager.shared.status.isConnected ? "Disconnect" : "Connect")
                                }
                                .font(.system(size: 12, weight: .bold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .liquidGlassButton(isPrimary: !ConnectionManager.shared.status.isConnected, cornerRadius: 8)
                            }
                            .buttonStyle(.plain)
                        }
                        
                        HStack(spacing: 10) {
                            ForEach(ConnectionMode.allCases) { mode in
                                Button(action: {
                                    ConnectionManager.shared.setPreferredMode(mode)
                                }) {
                                    HStack(spacing: 8) {
                                        Image(systemName: mode.iconName)
                                        Text(mode.rawValue)
                                    }
                                    .font(.system(size: 12, weight: vm.proxyMode == mode ? .bold : .medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(vm.proxyMode == mode ? Theme.accent.opacity(0.28) : Color.white.opacity(0.05))
                                    .foregroundColor(vm.proxyMode == mode ? .white : Color(white: 0.75))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(vm.proxyMode == mode ? Theme.accent : Color.white.opacity(0.10), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(16)
                }
                
                // 2. Require Protected Connection Policy (Block Direct Fallback)
                LiquidGlassCard(cornerRadius: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Image(systemName: "lock.shield.fill")
                                        .foregroundColor(ConnectionManager.shared.requireProtectedConnection ? .green : .orange)
                                    Text("Require Protected Connection Policy")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                }
                                Text("When enabled, browsing and downloads refuse to fall back to your unencrypted ISP IP if your chosen tunnel is offline.")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(Color(white: 0.7))
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { ConnectionManager.shared.requireProtectedConnection },
                                set: { ConnectionManager.shared.requireProtectedConnection = $0 }
                            ))
                            .labelsHidden()
                            .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                        }
                    }
                    .padding(16)
                }
                
                // 3. Keychain WireGuard PrivateKey
                LiquidGlassCard(cornerRadius: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("macOS Keychain WireGuard PrivateKey", systemImage: "key.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.yellow)
                            Spacer()
                            Text("Stored in macOS Keychain")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                        
                        Text("Stored securely in macOS Keychain with zero secret logging. Used for WireGuard configuration files that contain template placeholders.")
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(white: 0.7))
                        
                        HStack(spacing: 8) {
                            SecureField("WireGuard Base64 PrivateKey...", text: Binding(
                                get: { vm.userPrivateKey },
                                set: { vm.userPrivateKey = $0 }
                            ))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.35))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.15), lineWidth: 1))
                            .foregroundColor(.white)
                            
                            Button(action: {
                                vm.savePrivateKeyAndReconnect()
                            }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.circle.fill")
                                    Text("Save to Keychain")
                                }
                                .font(.system(size: 11.5, weight: .bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .liquidGlassButton(isPrimary: true, cornerRadius: 8)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
                
                // 4. WireGuard Tunnels & SOCKS5 Ports
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("ACTIVE MESH TUNNELS (\(vm.activeTunnels.count))")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.secondary)
                        Spacer()
                        
                        Button(action: { vm.chooseConfFile() }) {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                Text("Add .conf")
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .liquidGlassButton(isPrimary: false, cornerRadius: 6)
                        }
                        .buttonStyle(.plain)
                        
                        Button(action: { vm.chooseConfFolder() }) {
                            HStack(spacing: 4) {
                                Image(systemName: "folder.badge.plus")
                                Text("Import Folder")
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .liquidGlassButton(isPrimary: false, cornerRadius: 6)
                        }
                        .buttonStyle(.plain)
                        
                        Button(action: { vm.reconnectAllTunnels() }) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                Text("Reconnect All")
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .liquidGlassButton(isPrimary: true, cornerRadius: 6)
                        }
                        .buttonStyle(.plain)
                    }
                    
                    if vm.availableConfs.isEmpty {
                        LiquidGlassCard(cornerRadius: 12) {
                            Text("No WireGuard configuration files found. Click 'Add .conf' or 'Import Folder' above to add your VPN endpoints.")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .padding(20)
                        }
                    } else {
                        VStack(spacing: 8) {
                            ForEach(vm.availableConfs) { conf in
                                let matchedTunnel = vm.activeTunnels.first(where: { $0.id == conf.id })
                                let isPrimary = vm.primaryTunnelId == conf.id || (vm.primaryTunnelId.isEmpty && vm.activeTunnels.first?.id == conf.id)
                                let country = ConnectionManager.resolveCountry(from: conf.name)
                                
                                HStack(spacing: 12) {
                                    Text(country.flag)
                                        .font(.system(size: 18))
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(conf.name)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(.white)
                                            if isPrimary {
                                                Text("PRIMARY")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1.5)
                                                    .background(Color.blue.opacity(0.3))
                                                    .foregroundColor(.blue)
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        
                                        if let tun = matchedTunnel {
                                            Text("SOCKS5 Port \(tun.port) • \(country.country) • \(tun.publicIP)")
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundColor(tun.isOnline ? .green : .secondary)
                                        } else {
                                            Text(conf.path)
                                                .font(.system(size: 10))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    
                                    Spacer()
                                    
                                    if let tun = matchedTunnel {
                                        Button(action: { vm.setPrimaryTunnel(tunnel: tun) }) {
                                            Text(isPrimary ? "Selected" : "Set Primary")
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .liquidGlassButton(isPrimary: isPrimary, cornerRadius: 6)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    
                                    Toggle("", isOn: Binding(
                                        get: { conf.isSelected },
                                        set: { _ in vm.toggleConfSelection(conf: conf) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                                }
                                .padding(12)
                            }
                        }
                    }
                }
                
                // 4. Per-Site Connection Routing Rules (Phase 5)
                LiquidGlassCard(cornerRadius: 14) {
                    SiteRulesManagementView()
                        .padding(16)
                }
                
                // 5. Binary & Subprocess Diagnostics
                LiquidGlassCard(cornerRadius: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("SYSTEM DEPENDENCIES & SUBPROCESS STATUS")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.secondary)
                        
                        let status = DependencyManager.shared.checkStatus()
                        
                        VStack(spacing: 6) {
                            dependencyRow(title: "wireproxy (Userspace WireGuard SOCKS5)", url: status.wireproxyURL)
                            dependencyRow(title: "yt-dlp (Parallel Stream Extraction)", url: status.ytdlpURL)
                            dependencyRow(title: "ffmpeg (Audio/Video Multiplexing)", url: status.ffmpegURL)
                        }
                        
                        if !status.missingList.isEmpty {
                            Text(status.installGuidance)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.orange)
                                .padding(8)
                                .background(Color.orange.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(16)
                }
            }
            .padding(24)
        }
    }
    
    private func dependencyRow(title: String, url: URL?) -> some View {
        HStack {
            Circle()
                .fill(url != nil ? Color.green : Color.red)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white)
            Spacer()
            Text(url?.path ?? "Not Found")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(.secondary)
        }
    }
    
    // ====================================================
    // SHEET: DETECTED VIDEOS INSPECTOR (BATCH DOWNLOAD)
    // ====================================================
    
    private var detectedVideosSheet: some View {
        let active = tabManager.activeTab
        let tabPort = active.effectivePort(primaryPort: vm.primaryPort)
        
        let hasDiscovered = !active.discoveredMediaItems.isEmpty
        let itemCount = hasDiscovered ? active.discoveredMediaItems.count : active.detectedVideos.count
        
        return VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Detected Media on Tab: \(active.title)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(itemCount) media items discovered • Parallel fragment downloads via \(active.assignedName)")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(white: 0.6))
                }
                
                Spacer()
                
                // Active route pill
                HStack(spacing: 5) {
                    Image(systemName: "network")
                        .font(.system(size: 10))
                    Text(active.assignedName)
                        .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.08))
                .clipShape(Capsule())
                .foregroundColor(.secondary)
                
                if itemCount > 0 {
                    Button(action: {
                        if hasDiscovered {
                            for item in active.discoveredMediaItems {
                                let variant = item.activeVariant ?? item.variants[0]
                                let port = item.targetTunnelPort ?? tabPort
                                let label = item.targetTunnelName ?? active.assignedName
                                vm.addSingleTask(url: variant.url, title: item.title, assignedPort: port, tunnelLabel: label)
                            }
                            vm.showToast("⤓ Added \(active.discoveredMediaItems.count) media downloads")
                        } else {
                            for vid in active.detectedVideos {
                                vm.addSingleTask(url: vid.url, title: vid.title, assignedPort: tabPort, tunnelLabel: active.assignedName)
                            }
                            vm.showToast("⤓ Added \(active.detectedVideos.count) downloads")
                        }
                        tabManager.showDetectedSheet = false
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.fill")
                            Text("Download All (\(itemCount))")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .liquidGlassButton(isPrimary: true, cornerRadius: 8)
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
            
            // Format & Destination Controls (Primary Workflow)
            HStack(spacing: 12) {
                Picker("Quality", selection: $vm.quality) {
                    ForEach(DownloadQuality.allCases) { q in
                        Text(q.rawValue).tag(q)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 240)
                
                Spacer()
                
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Text((vm.saveFolder as NSString).lastPathComponent)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white)
                    Button("Change...") {
                        vm.chooseSaveFolder()
                    }
                    .font(.system(size: 10.5))
                    .buttonStyle(.link)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 20)
            
            if hasDiscovered {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(active.discoveredMediaItems) { item in
                            DiscoveredMediaCardView(
                                item: item,
                                defaultPort: tabPort,
                                defaultTunnelName: active.assignedName,
                                availableTunnels: vm.activeTunnels,
                                onDownload: { url, title, port, tunnelName in
                                    vm.addSingleTask(url: url, title: title, assignedPort: port ?? tabPort, tunnelLabel: tunnelName)
                                    vm.showToast("⤓ Downloading \(title)")
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 20)
                }
            } else if !active.detectedVideos.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(active.detectedVideos) { vid in
                            let host = URL(string: vid.url)?.host ?? "Direct Link"
                            HStack(spacing: 12) {
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 22))
                                    .foregroundStyle(Color.white)
                                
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
                                            .background(Color.white.opacity(0.12))
                                            .foregroundStyle(Color.white)
                                            .clipShape(Capsule())
                                        
                                        Text(host)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(Color(white: 0.6))
                                            .lineLimit(1)
                                    }
                                }
                                
                                Spacer()
                                
                                Button(action: {
                                    vm.addSingleTask(url: vid.url, title: vid.title, assignedPort: tabPort, tunnelLabel: active.assignedName)
                                }) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "bolt.fill")
                                        Text("Download")
                                    }
                                    .font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .liquidGlassButton(isPrimary: true, cornerRadius: 6)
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
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "film")
                        .font(.system(size: 38))
                        .foregroundStyle(Color(white: 0.3))
                    Text("No embedded media streams found yet on this page.")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Many streaming platforms load media resources dynamically only after pressing play. Start playback on the video player in the web page, then click Rescan Page below.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(white: 0.6))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Button("Rescan Page") {
                        tabManager.scanForVideos(tab: active)
                    }
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .liquidGlassButton(isPrimary: true, cornerRadius: 8)
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    // SHEET: 16X MESH TUNNEL INSPECTOR
    // ====================================================
    
    private var meshInfoSheet: some View {
        VStack(spacing: 16) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.yellow)
                    Text("16x WireGuard Mesh Topology")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                    LiquidGlassBadge(text: "\(vm.activeTunnels.count) Active", tint: .green)
                }
                
                Spacer()
                
                LiquidCircleButton(systemImage: "xmark", size: 26, iconSize: 10, variant: .subtle, tooltip: "Close") {
                    vm.showMeshInfoSheet = false
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            
            Divider().background(Color.white.opacity(0.12))
            
            ScrollView {
                VStack(spacing: 12) {
                    LiquidGlassCard(cornerRadius: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Mesh Multi-Streaming Architecture")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                            Text("Lotus Browser distributes incoming video streams across 16 parallel SOCKS5 ports (10800 - 10815) connected via WireGuard. Downloads bypass ISP throttles without touching macOS default gateway or corporate VPNs.")
                                .font(.system(size: 11.5))
                                .foregroundColor(Color(white: 0.7))
                        }
                        .padding(14)
                    }
                    
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                        ForEach(vm.activeTunnels) { tunnel in
                            LiquidGlassCard(cornerRadius: 10) {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(tunnel.isOnline ? Color.green : Color.red)
                                        .frame(width: 7, height: 7)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tunnel.confName)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Text("Port \(String(tunnel.port)) • \(tunnel.publicIP)")
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(10)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .frame(width: 580, height: 420)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.92)
            }
        )
    }
    
    // ====================================================
    // SHEET: ADD URL DOWNLOAD MODAL
    // ====================================================
    
    private var addUrlModalSheet: some View {
        VStack(spacing: 16) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.blue)
                    Text("Add Media URL to Multi-Stream Queue")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                }
                
                Spacer()
                
                LiquidCircleButton(systemImage: "xmark", size: 26, iconSize: 10, variant: .subtle, tooltip: "Close") {
                    vm.showAddUrlModal = false
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            
            Divider().background(Color.white.opacity(0.12))
            
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("STREAM OR VIDEO URL")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color(white: 0.6))
                    
                    TextField("Paste YouTube, Vimeo, HLS, or direct MP4/MKV link...", text: $vm.inputUrl)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(10)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 1))
                }
                
                VStack(alignment: .leading, spacing: 6) {
                    Text("RESOLUTION & CODEC")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color(white: 0.6))
                    
                    Picker("", selection: $vm.selectedQuality) {
                        ForEach(DownloadQuality.allCases) { q in
                            Text(q.rawValue).tag(q)
                        }
                    }
                    .labelsHidden()
                }
                
                Spacer()
                
                HStack {
                    Button("Cancel") {
                        vm.showAddUrlModal = false
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .liquidGlassButton(isPrimary: false, cornerRadius: 8)
                    .buttonStyle(.plain)
                    
                    Spacer()
                    
                    Button(action: {
                        let trimmed = vm.inputUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            vm.addSingleTask(url: trimmed, title: "")
                            vm.inputUrl = ""
                            vm.showAddUrlModal = false
                        }
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill")
                            Text("Download 16X")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .liquidGlassButton(isPrimary: true, cornerRadius: 8)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.inputUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .frame(width: 520, height: 280)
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
                .foregroundStyle(Color.white)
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
                    .fill(Theme.accent.opacity(0.15))
                    .frame(width: 42, height: 42)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.borderHighlight, lineWidth: 1))
                
                Image(systemName: "shield.checkerboard")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.white)
            }
            
            VStack(alignment: .leading, spacing: 3) {
                Text("Multi-Tunnel SOCKS5 Mesh & Lotus Shields")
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
                        .foregroundStyle(Color.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(Color.white.opacity(0.10))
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
    
    private var privateKeyInputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.yellow)
                Text("ProtonVPN WireGuard PrivateKey Required")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.yellow)
                Spacer()
            }
            
            Text("Your .conf files contain 'PrivateKey = *****'. WireGuard needs your base64 PrivateKey from your ProtonVPN account (or generate a test key to test wireproxy):")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.8))
            
            HStack(spacing: 8) {
                SecureField("Paste 32-byte PrivateKey (e.g. 44 chars base64)...", text: $vm.userPrivateKey)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.yellow.opacity(0.4), lineWidth: 0.8))
                    .foregroundStyle(.white)
                
                Button(action: { vm.savePrivateKeyAndReconnect() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("Save & Reconnect")
                    }
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .liquidGlassButton(isPrimary: true, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                
                Button(action: {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/wg")
                    proc.arguments = ["genkey"]
                    let pipe = Pipe()
                    proc.standardOutput = pipe
                    try? proc.run()
                    proc.waitUntilExit()
                    let key = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !key.isEmpty {
                        vm.userPrivateKey = key
                        vm.savePrivateKeyAndReconnect()
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "wand.and.stars")
                        Text("Generate Test Key")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .liquidGlassButton(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("Generates a local WireGuard key to test wireproxy startup")
            }
        }
        .padding(12)
        .background(Color.yellow.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.yellow.opacity(0.3), lineWidth: 1))
    }
    
    private var multiTunnelCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Multi-Tunnel SOCKS5 Mesh (.conf Bonding)", systemImage: "network.badge.shield.half.filled")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.accent)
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
                    .liquidGlassButton(isPrimary: false, cornerRadius: 6)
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
                    .liquidGlassButton(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("Import all .conf files from a folder at once")
                
                Button(action: { vm.reconnectAllTunnels() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text("Reconnect Mesh")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .liquidGlassButton(isPrimary: true, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("Restart wireproxy and reconnect all WireGuard tunnels")
                
                Button(action: { vm.testProxyConnection() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("Verify Mesh")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .liquidGlassButton(isPrimary: false, cornerRadius: 6)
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
                        .background(vm.proxyMode == mode ? Theme.accent.opacity(0.24) : Color.white.opacity(0.04))
                        .foregroundStyle(vm.proxyMode == mode ? Color.white : Color(white: 0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(vm.proxyMode == mode ? Color.white.opacity(0.3) : Color.white.opacity(0.06), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            
            if vm.proxyMode == .wireguard {
                if vm.hasPlaceholderKeys {
                    privateKeyInputCard
                }
                
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Connected WireGuard Tunnels (Choose Main & Sub-Mesh)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                        
                        Spacer()
                        
                        Text("⭐ Main = Web Browser | ⚡ Sub-Mesh = Parallel Downloads")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.white.opacity(0.75))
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
                                        .foregroundStyle(conf.isSelected ? Color.white : Color.gray)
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
                                            Text("Port \(String(active.port))")
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(Color.white.opacity(0.12))
                                                .foregroundStyle(Color.white)
                                                .clipShape(Capsule())
                                            
                                            let confNeedsKey = vm.userPrivateKey.isEmpty && ((try? String(contentsOfFile: conf.path, encoding: .utf8))?.contains("PrivateKey = *****") == true)
                                            let statusText: String = active.isOnline ? "IP: \(active.publicIP)" : (confNeedsKey ? "Key Required (***)" : (active.publicIP.isEmpty ? "Connecting..." : "IP: \(active.publicIP)"))
                                            let statusColor: Color = active.isOnline ? Color.green : (confNeedsKey ? Color.yellow : Color.orange)
                                            
                                            Text(statusText)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(statusColor)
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
                                        .liquidGlassButton(isPrimary: true, cornerRadius: 6)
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
                                            .liquidGlassButton(isPrimary: false, cornerRadius: 6)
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
                                        .background(active.isSubMesh ? Theme.accent.opacity(0.22) : Color.white.opacity(0.04))
                                        .foregroundStyle(active.isSubMesh ? Color.white : Color.gray)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(active.isSubMesh ? Color.white.opacity(0.3) : Color.white.opacity(0.1), lineWidth: 0.8)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .help("Include in parallel download mesh")
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(isMain ? Theme.accent.opacity(0.12) : Color.white.opacity(0.03))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(isMain ? Color.white.opacity(0.25) : Color.white.opacity(0.06), lineWidth: isMain ? 1 : 0.6)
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
                .foregroundStyle(Theme.accent)
                .textCase(.uppercase)
            
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save Directory")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                    
                    Text(vm.saveFolder)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                
                Spacer()
                
                Button(action: { vm.chooseSaveFolder() }) {
                    Text("Choose Folder...")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .liquidGlassButton(isPrimary: false, cornerRadius: 6)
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
                    .liquidGlassButton(isPrimary: false, cornerRadius: 6)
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
        .liquidGlassCard(cornerRadius: 14)
    }
    
    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Batch Video URL Queue", systemImage: "link")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.accent)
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
                    .liquidGlassButton(isPrimary: false, cornerRadius: 6)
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
                        .background(Color.white.opacity(0.12))
                        .foregroundStyle(Color.white)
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
                        .liquidGlassButton(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                
                Button(action: {
                    let lines = vm.urlInputText.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    let target = lines.first ?? tabManager.activeTab.currentURL
                    let activePort = tabManager.activeTab.effectivePort(primaryPort: vm.primaryPort)
                    vm.inspectUrlWithYtDlp(url: target, socks5Port: activePort > 0 ? activePort : nil)
                }) {
                    HStack(spacing: 5) {
                        if vm.isInspectingYtDlp {
                            ProgressView().scaleEffect(0.6)
                        } else {
                            Image(systemName: "sparkle.magnifyingglass")
                        }
                        Text(vm.isInspectingYtDlp ? "Probing..." : "Inspect Stream")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .liquidGlassButton(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .disabled(vm.isInspectingYtDlp || (vm.detectedUrlsCount == 0 && tabManager.activeTab.currentURL.isEmpty))
                
                if vm.isInspectingYtDlp {
                    Button(action: {
                        YtDlpManager.shared.cancelExtraction()
                        vm.isInspectingYtDlp = false
                        vm.showToast("Extraction probe cancelled")
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark.circle.fill")
                            Text("Cancel Probe")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .foregroundColor(.red)
                        .background(Color.red.opacity(0.15))
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
                
                Button(action: { vm.startBatchDownload() }) {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                        Text("Start Batch Download")
                    }
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7.5)
                    .liquidGlassButton(isPrimary: true, cornerRadius: 8)
                }
                .buttonStyle(.plain)
                .disabled(vm.detectedUrlsCount == 0)
                .opacity(vm.detectedUrlsCount == 0 ? 0.5 : 1.0)
            }
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 14)
    }
    
    private var activeTasksCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Active Download Tasks", systemImage: "arrow.down.to.line.compact")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .textCase(.uppercase)
                
                Spacer()
                
                if vm.tasks.contains(where: { $0.isInactive }) {
                    Button(action: { vm.clearInactiveTasks() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "trash")
                                .font(.system(size: 9))
                            Text("Clear Finished")
                        }
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.08))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .help("Remove all completed, cancelled, and failed tasks")
                }
                
                Text("\(vm.tasks.filter { $0.status == .downloading || $0.status == .queued }.count)")
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.accent.opacity(0.25))
                    .foregroundStyle(Color.white)
                    .clipShape(Capsule())
            }
            
            if vm.tasks.isEmpty {
                HStack {
                    Spacer()
                    Text("No active download tasks")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.4))
                        .padding(.vertical, 10)
                    Spacer()
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(vm.tasks) { task in
                        TaskRowView(
                            task: task,
                            onCancel: { vm.cancelTask(task) },
                            onRemove: { vm.removeTask(task) }
                        )
                    }
                }
            }
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 14)
    }
    
    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Completed Downloads & Tracker", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .textCase(.uppercase)
                
                Spacer()
                
                Button(action: { vm.openTrackerFile() }) {
                    Text("View tracker.txt")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .liquidGlassButton(isPrimary: false, cornerRadius: 6)
                }
                .buttonStyle(.plain)
                
                Button(action: { vm.clearHistory() }) {
                    Text("Clear History")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .liquidGlassButton(isPrimary: false, cornerRadius: 6)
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
        .liquidGlassCard(cornerRadius: 14)
    }
}

// Single Active Task View
struct TaskRowView: View {
    @ObservedObject var task: DownloadTask
    var onCancel: () -> Void
    var onRemove: (() -> Void)? = nil
    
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
                            .foregroundStyle(Color.white.opacity(0.8))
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
                    .help("Cancel Download")
                } else {
                    Button(action: { onRemove?() }) {
                        Image(systemName: "trash")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.red.opacity(0.8))
                            .padding(4)
                            .background(Color.red.opacity(0.12))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove Task")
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
                        .shadow(color: Theme.accent.opacity(0.4), radius: 4)
                        .animation(.linear(duration: 0.2), value: task.percent)
                }
            }
            .frame(height: 6)
            
            HStack {
                HStack(spacing: 10) {
                    Text(String(format: "%.1f%%", task.percent))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white)
                    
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
                .background(Color.blue.opacity(0.20))
                .foregroundStyle(Color.blue)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        case .completed:
            Text("Completed")
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.green.opacity(0.20))
                .foregroundStyle(Color.green)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        case .failed(let msg):
            Text("Failed")
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.red.opacity(0.20))
                .foregroundStyle(Color.red)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .help(msg)
        case .paused:
            Text("Paused")
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.20))
                .foregroundStyle(Color.orange)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        case .cancelled:
            Text("Cancelled")
                .font(.system(size: 10.5, weight: .medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.06))
                .foregroundStyle(Color(white: 0.5))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        case .waitingForTunnel(let msg):
            Text("Waiting")
                .font(.system(size: 10.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.20))
                .foregroundStyle(Color.orange)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .help(msg)
        }
    }
}

// ========================================================
// FIND IN PAGE OVERLAY VIEW
// ========================================================

struct FindInPageView: View {
    @ObservedObject var tab: BrowserTabItem
    @FocusState private var isSearchFocused: Bool
    
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.secondary)
            
            TextField("Find in page...", text: $tab.findQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(.white)
                .focused($isSearchFocused)
                .frame(width: 150)
                .onChange(of: tab.findQuery) { _, newQuery in
                    tab.findInPage(query: newQuery, backwards: false)
                }
                .onSubmit {
                    tab.findInPage(query: tab.findQuery, backwards: false)
                }
            
            // Match status feedback
            if !tab.findQuery.isEmpty {
                if let matchFound = tab.findMatchFound {
                    if matchFound {
                        Text("Match")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.green)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.15))
                            .clipShape(Capsule())
                    } else {
                        Text("No matches")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
            }
            
            // Previous match (Cmd+Shift+G)
            Button {
                tab.findInPage(query: tab.findQuery, backwards: true)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Previous Match (⇧⌘G)")
            
            // Next match (Cmd+G / Return)
            Button {
                tab.findInPage(query: tab.findQuery, backwards: false)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Next Match (⌘G)")
            
            // Close button (Escape)
            Button {
                tab.closeFindInPage()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close (Escape)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(white: 0.15).opacity(0.95))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.35), radius: 8, x: 0, y: 4)
        .onAppear {
            isSearchFocused = true
            if !tab.findQuery.isEmpty {
                tab.findInPage(query: tab.findQuery, backwards: false)
            }
        }
    }
}

// ========================================================
// FAVICON MANAGER & FAVICON VIEW
// ========================================================

public final class FaviconManager: @unchecked Sendable {
    public static let shared = FaviconManager()
    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "com.lotus.favicon", qos: .utility)
    
    public init() {
        cache.countLimit = 1500
    }
    
    public func image(for faviconString: String?, urlString: String) -> NSImage? {
        if let fav = faviconString, !fav.isEmpty {
            if fav.hasPrefix("data:image/") {
                let cacheKey = ("b64_" + String(fav.hashValue)) as NSString
                if let cached = cache.object(forKey: cacheKey) {
                    return cached
                }
                if let commaIdx = fav.firstIndex(of: ",") {
                    let base64 = String(fav[fav.index(after: commaIdx)...])
                    if let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
                       let img = NSImage(data: data) {
                        cache.setObject(img, forKey: cacheKey)
                        return img
                    }
                }
            } else if fav.hasPrefix("http://") || fav.hasPrefix("https://") {
                let cacheKey = fav as NSString
                if let cached = cache.object(forKey: cacheKey) {
                    return cached
                }
                fetchRemote(fav, key: cacheKey)
                return nil
            }
        }
        
        guard let url = URL(string: urlString), let host = url.host, !host.isEmpty else {
            return nil
        }
        
        let hostKey = host as NSString
        if let cached = cache.object(forKey: hostKey) {
            return cached
        }
        
        fetchGoogleFavicon(for: host)
        return nil
    }
    
    private func fetchRemote(_ urlStr: String, key: NSString) {
        guard let url = URL(string: urlStr) else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 4)
            request.setValue("Mozilla/5.0 Lotus/1.0", forHTTPHeaderField: "User-Agent")
            let task = URLSession.shared.dataTask(with: request) { data, _, _ in
                guard let data = data, let img = NSImage(data: data) else { return }
                self.cache.setObject(img, forKey: key)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: NSNotification.Name("LotusFaviconLoaded"), object: key as String)
                }
            }
            task.resume()
        }
    }
    
    private func fetchGoogleFavicon(for host: String) {
        guard let fetchURL = URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=64") else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            let request = URLRequest(url: fetchURL, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 4)
            let task = URLSession.shared.dataTask(with: request) { data, _, _ in
                guard let data = data, let img = NSImage(data: data) else { return }
                self.cache.setObject(img, forKey: host as NSString)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: NSNotification.Name("LotusFaviconLoaded"), object: host)
                }
            }
            task.resume()
        }
    }
}

public struct FaviconView: View {
    public let faviconString: String?
    public let urlString: String
    public let title: String
    public var size: CGFloat = 16
    
    @State private var loadedImage: NSImage? = nil
    
    public init(faviconString: String?, urlString: String, title: String, size: CGFloat = 16) {
        self.faviconString = faviconString
        self.urlString = urlString
        self.title = title
        self.size = size
    }
    
    public var body: some View {
        Group {
            if let img = loadedImage {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: max(2, size * 0.22)))
            } else {
                fallbackView
            }
        }
        .onAppear {
            resolveImage()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("LotusFaviconLoaded"))) { notif in
            guard loadedImage == nil else { return }
            if let host = notif.object as? String {
                if let u = URL(string: urlString), u.host == host {
                    resolveImage()
                } else if faviconString == host {
                    resolveImage()
                }
            }
        }
    }
    
    private func resolveImage() {
        guard loadedImage == nil else { return }
        if let img = FaviconManager.shared.image(for: faviconString, urlString: urlString) {
            self.loadedImage = img
        }
    }
    
    private var fallbackView: some View {
        let domain = URL(string: urlString)?.host?.replacingOccurrences(of: "www.", with: "") ?? title
        let letter = domain.first.map { String($0).uppercased() } ?? "★"
        let hash = abs(domain.hashValue)
        let colors: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .mint, .cyan]
        let color = colors[hash % colors.count]
        
        return ZStack {
            RoundedRectangle(cornerRadius: max(2, size * 0.22))
                .fill(color.opacity(0.22))
                .overlay(RoundedRectangle(cornerRadius: max(2, size * 0.22)).stroke(color.opacity(0.45), lineWidth: 0.5))
            Text(letter)
                .font(.system(size: max(8, size * 0.55), weight: .bold, design: .rounded))
                .foregroundColor(color)
        }
        .frame(width: size, height: size)
    }
}

// ========================================================
// HORIZONTAL BOOKMARKS BAR VIEW
// ========================================================

struct HorizontalBookmarksBarView: View {
    @ObservedObject var tabManager: BrowserTabManager
    @ObservedObject var activeTab: BrowserTabItem
    @ObservedObject var vm: DownloaderViewModel
    
    var body: some View {
        let folders = tabManager.immediateSubfolders(of: "Bookmarks Bar")
        let rootBookmarks = tabManager.bookmarks(in: "Bookmarks Bar")
        
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                // Folders in Bookmarks Bar
                ForEach(folders, id: \.self) { folderPath in
                    let folderName = folderPath.components(separatedBy: " / ").last ?? folderPath
                    let subItems = tabManager.bookmarks(in: folderPath)
                    
                    Menu {
                        ForEach(subItems) { item in
                            Button {
                                activeTab.urlInput = item.url
                                tabManager.navigate(tab: activeTab, to: item.url)
                            } label: {
                                Text(item.title)
                            }
                        }
                        if subItems.isEmpty {
                            Text("Empty folder").foregroundColor(.secondary)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.yellow.opacity(0.90))
                            Text(folderName)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8))
                                .foregroundColor(Theme.textSecondary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                }
                
                // Direct bookmarks in Bookmarks Bar
                ForEach(rootBookmarks) { bm in
                    Button {
                        activeTab.urlInput = bm.url
                        tabManager.navigate(tab: activeTab, to: bm.url)
                    } label: {
                        HStack(spacing: 5) {
                            FaviconView(faviconString: bm.favicon, urlString: bm.url, title: bm.title, size: 14)
                            Text(bm.title)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Open in Current Tab") {
                            activeTab.urlInput = bm.url
                            tabManager.navigate(tab: activeTab, to: bm.url)
                        }
                        Button("Open in New Tab") {
                            tabManager.createNewTab(url: bm.url)
                        }
                        Divider()
                        Button("Delete Bookmark", role: .destructive) {
                            tabManager.removeBookmark(id: bm.id)
                        }
                    }
                }
                
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
        }
        .frame(height: 26)
        .background(AppearanceManager.shared.effectiveTextIsDark ? Color.black.opacity(0.04) : Color.white.opacity(0.04))
    }
}

// ========================================================
// LOTUS CUSTOM HOME PAGE VIEW
// ========================================================

struct LotusHomeView: View {
    @ObservedObject var tab: BrowserTabItem
    @ObservedObject var tabManager: BrowserTabManager
    @ObservedObject var vm: DownloaderViewModel
    
    @State private var searchQuery: String = ""
    @FocusState private var isSearchFocused: Bool
    @State private var selectedFolder: String = "Bookmarks Bar"
    @State private var showAddBookmarkModal: Bool = false
    @State private var newBookmarkTitle: String = ""
    @State private var newBookmarkURL: String = ""
    
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 26) {
                Spacer().frame(height: 24)
                
                // Hero Header: Logo + Lotus Branding
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(
                                colors: [Color.pink.opacity(0.35), Color.purple.opacity(0.35), Color.cyan.opacity(0.35)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                            .frame(width: 76, height: 76)
                            .blur(radius: 8)
                        
                        Image(systemName: "circle.hexagongrid.fill")
                            .font(.system(size: 42, weight: .light))
                            .foregroundStyle(LinearGradient(
                                colors: [Color.pink, Color.purple, Color.cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                    }
                    
                    Text("Lotus")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundColor(Theme.textPrimary)
                    
                    HStack(spacing: 8) {
                        Circle()
                            .fill(vm.onlineTunnelsCount > 0 ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text("\(vm.onlineTunnelsCount) Mesh Tunnels Online")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.textSecondary)
                        Text("•")
                            .foregroundColor(Theme.textSecondary)
                        Image(systemName: "shield.checkerboard")
                            .font(.system(size: 10))
                            .foregroundColor(.green)
                        Text("Lotus Shields Active")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Capsule())
                }
                
                // Prominent Glass Search Bar
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15))
                        .foregroundColor(Theme.accent)
                    
                    TextField("Search the web or type a URL...", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .focused($isSearchFocused)
                        .onSubmit {
                            submitSearch()
                        }
                    
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    
                    // Search Engine Switcher Menu
                    Menu {
                        ForEach(SearchEngine.allCases) { eng in
                            Button {
                                tabManager.defaultSearchEngine = eng
                            } label: {
                                HStack {
                                    Text(eng.rawValue)
                                    if tabManager.defaultSearchEngine == eng {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(tabManager.defaultSearchEngine.rawValue)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Theme.textSecondary)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8))
                                .foregroundColor(Theme.textSecondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    
                    Button {
                        submitSearch()
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 18))
                            .foregroundColor(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: 620, minHeight: 46)
                .background(AppearanceManager.shared.effectiveTextIsDark ? Color.white.opacity(0.70) : Color.black.opacity(0.35))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(AppearanceManager.shared.effectiveTextIsDark ? Color.black.opacity(0.18) : Color.white.opacity(0.15), lineWidth: 1))
                
                // Modular Bookmarks (Favorites / Quick Dial Grid)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.yellow)
                            Text("QUICK DIAL & BOOKMARKS")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Theme.textSecondary)
                        }
                        
                        Spacer()
                        
                        // Folder Selector Dropdown
                        let allFolders = tabManager.allFolders()
                        Menu {
                            ForEach(allFolders, id: \.self) { f in
                                Button(f) {
                                    selectedFolder = f
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "folder")
                                    .font(.system(size: 10))
                                Text(selectedFolder)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8))
                            }
                            .foregroundColor(Theme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        
                        Button {
                            newBookmarkTitle = ""
                            newBookmarkURL = ""
                            showAddBookmarkModal = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .bold))
                                Text("Add Bookmark")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Theme.accent.opacity(0.20))
                            .foregroundColor(Theme.accent)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    
                    let folderBookmarks = tabManager.bookmarks(in: selectedFolder)
                    let displayedBookmarks = folderBookmarks.isEmpty ? Array(tabManager.bookmarks.prefix(16)) : Array(folderBookmarks.prefix(16))
                    
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 140), spacing: 14)], spacing: 14) {
                        ForEach(displayedBookmarks) { bm in
                            Button {
                                tab.urlInput = bm.url
                                tabManager.navigate(tab: tab, to: bm.url)
                            } label: {
                                VStack(spacing: 8) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(Color.white.opacity(0.06))
                                            .frame(width: 48, height: 48)
                                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.12), lineWidth: 1))
                                        
                                        FaviconView(faviconString: bm.favicon, urlString: bm.url, title: bm.title, size: 28)
                                    }
                                    
                                    Text(bm.title)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(Theme.textPrimary)
                                        .lineLimit(1)
                                        .frame(maxWidth: 110)
                                    
                                    let host = URL(string: bm.url)?.host?.replacingOccurrences(of: "www.", with: "") ?? ""
                                    Text(host)
                                        .font(.system(size: 9))
                                        .foregroundColor(Theme.textSecondary)
                                        .lineLimit(1)
                                }
                                .padding(.vertical, 10)
                                .padding(.horizontal, 8)
                                .frame(maxWidth: .infinity)
                                .background(Color.white.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open in Current Tab") {
                                    tab.urlInput = bm.url
                                    tabManager.navigate(tab: tab, to: bm.url)
                                }
                                Button("Open in New Tab") {
                                    tabManager.createNewTab(url: bm.url)
                                }
                                Divider()
                                Button("Delete", role: .destructive) {
                                    tabManager.removeBookmark(id: bm.id)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: 780)
                
                // Recent Tabs & Recent History Section
                HStack(alignment: .top, spacing: 20) {
                    // Recently Closed Tabs
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "arrow.uturn.backward.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.cyan)
                            Text("RECENTLY CLOSED TABS")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(Theme.textSecondary)
                            Spacer()
                        }
                        
                        if tabManager.closedTabsStack.isEmpty {
                            Text("No closed tabs in this session")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .padding(.vertical, 12)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(Array(tabManager.closedTabsStack.suffix(5).reversed()), id: \.url) { item in
                                    HStack(spacing: 8) {
                                        FaviconView(faviconString: nil, urlString: item.url, title: item.title, size: 14)
                                        Text(item.title.isEmpty ? item.url : item.title)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundColor(Theme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Button("Reopen") {
                                            tabManager.createNewTab(url: item.url)
                                        }
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2.5)
                                        .background(Theme.accent.opacity(0.18))
                                        .foregroundColor(Theme.accent)
                                        .clipShape(Capsule())
                                        .buttonStyle(.plain)
                                    }
                                    .padding(7)
                                    .background(Color.white.opacity(0.04))
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .background(Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 0.5))
                    
                    // Recent Browsing History
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "clock.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.purple)
                            Text("RECENT VISITS")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(Theme.textSecondary)
                            Spacer()
                            Button("View All") {
                                vm.selectedTab = .history
                            }
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Theme.accent)
                            .buttonStyle(.plain)
                        }
                        
                        if tabManager.webHistory.isEmpty {
                            Text("No browsing history yet")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .padding(.vertical, 12)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(Array(tabManager.webHistory.prefix(5))) { item in
                                    Button {
                                        tab.urlInput = item.url
                                        tabManager.navigate(tab: tab, to: item.url)
                                    } label: {
                                        HStack(spacing: 8) {
                                            FaviconView(faviconString: nil, urlString: item.url, title: item.title, size: 14)
                                            Text(item.title.isEmpty ? item.url : item.title)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundColor(Theme.textPrimary)
                                                .lineLimit(1)
                                            Spacer()
                                            let host = URL(string: item.url)?.host?.replacingOccurrences(of: "www.", with: "") ?? ""
                                            Text(host)
                                                .font(.system(size: 9.5))
                                                .foregroundColor(Theme.textSecondary)
                                                .lineLimit(1)
                                        }
                                        .padding(7)
                                        .background(Color.white.opacity(0.04))
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .background(Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 0.5))
                }
                .frame(maxWidth: 780)
                
                Spacer().frame(height: 36)
            }
            .padding(.horizontal, 24)
        }
        .sheet(isPresented: $showAddBookmarkModal) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Add Bookmark to Quick Dial")
                    .font(.headline)
                    .foregroundColor(.white)
                
                TextField("Title (e.g. YouTube)", text: $newBookmarkTitle)
                    .textFieldStyle(.roundedBorder)
                
                TextField("URL (e.g. https://youtube.com)", text: $newBookmarkURL)
                    .textFieldStyle(.roundedBorder)
                
                HStack {
                    Spacer()
                    Button("Cancel") {
                        showAddBookmarkModal = false
                    }
                    .buttonStyle(.plain)
                    
                    Button("Add") {
                        if !newBookmarkURL.isEmpty {
                            var u = newBookmarkURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !u.hasPrefix("http://") && !u.hasPrefix("https://") {
                                u = "https://" + u
                            }
                            tabManager.addBookmark(title: newBookmarkTitle.isEmpty ? u : newBookmarkTitle, url: u, isFavorite: true, folder: selectedFolder)
                            showAddBookmarkModal = false
                        }
                    }
                    .buttonStyle(LiquidGlassButtonStyle(variant: .primary, cornerRadius: 6))
                }
            }
            .padding(20)
            .frame(width: 380)
        }
    }
    
    private func submitSearch() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        tabManager.navigate(tab: tab, to: q)
    }
}

// ========================================================
// BOOKMARKS IMPORT PREVIEW MODAL
// ========================================================

struct BookmarksImportPreviewModal: View {
    let preview: BookmarkImportPreview
    @Binding var skipDuplicates: Bool
    let onConfirm: (Bool) -> Void
    let onCancel: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "bookmark.circle.fill")
                    .font(.system(size: 24))
                    .foregroundColor(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import Bookmarks HTML")
                        .font(.title3.bold())
                        .foregroundColor(.white)
                    Text("Preview bookmarks detected from exported Netscape HTML")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button { onCancel() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            
            Divider().opacity(0.2)
            
            // Statistics Badges
            HStack(spacing: 12) {
                statBox(title: "Total Bookmarks", value: "\(preview.totalParsed)", icon: "bookmark")
                statBox(title: "Unique URLs", value: "\(preview.uniqueCount)", icon: "sparkles")
                statBox(title: "Folders", value: "\(preview.folderCount)", icon: "folder")
                statBox(title: "Existing Duplicates", value: "\(preview.duplicateCount)", icon: "doc.on.doc")
            }
            
            // Duplicate option
            Toggle(isOn: $skipDuplicates) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Skip bookmarks already in Lotus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                    Text("Avoid creating duplicate entries with identical destination URLs")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .padding(.vertical, 4)
            
            // Preview list
            Text("PREVIEW (FIRST \(min(20, preview.items.count)) OF \(preview.totalParsed) ITEMS)")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(.secondary)
            
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(preview.items.prefix(20)) { item in
                        HStack(spacing: 10) {
                            FaviconView(faviconString: item.favicon, urlString: item.url, title: item.title, size: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    if !item.folderPath.isEmpty {
                                        Text(item.folderPath)
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundColor(.yellow.opacity(0.8))
                                            .lineLimit(1)
                                        Text("•")
                                            .font(.system(size: 9))
                                            .foregroundColor(.secondary)
                                    }
                                    Text(item.url)
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if item.isDuplicate {
                                Text("Duplicate")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.2))
                                    .foregroundColor(.orange)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(8)
                        .background(Color.white.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            .frame(maxHeight: 220)
            
            Divider().opacity(0.2)
            
            // Action Buttons
            HStack {
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    onConfirm(skipDuplicates)
                } label: {
                    Text("Import \(skipDuplicates ? preview.uniqueCount : preview.totalParsed) Bookmarks")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Theme.accent)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 480)
        .background(Color(white: 0.12))
    }
    
    private func statBox(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundColor(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                Text(title)
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// ========================================================
// HISTORY IMPORT MODAL
// ========================================================

struct HistoryImportModal: View {
    @ObservedObject var tabManager: BrowserTabManager
    let onDismiss: () -> Void
    let onToast: (String) -> Void
    
    @State private var detectedProfiles: [DetectedBrowserProfile] = []
    @State private var preview: HistoryImportPreview? = nil
    @State private var isLoading: Bool = false
    @State private var errorMessage: String? = nil
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 24))
                    .foregroundColor(.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import Browsing History")
                        .font(.title3.bold())
                        .foregroundColor(.white)
                    Text("Explicit, consent-driven history snapshot with WAL consistency")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button { onDismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            
            Divider().opacity(0.2)
            
            if preview == nil {
                // Profile Selection Screen
                VStack(alignment: .leading, spacing: 12) {
                    Text("DETECTED BROWSER PROFILES")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.secondary)
                    
                    VStack(spacing: 6) {
                        ForEach(detectedProfiles) { prof in
                            HStack(spacing: 12) {
                                Image(systemName: prof.browserIcon)
                                    .font(.system(size: 16))
                                    .foregroundColor(prof.isFound ? Theme.accent : .secondary)
                                    .frame(width: 24)
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(prof.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(prof.isFound ? .white : .secondary)
                                    Text(prof.historyURL.path)
                                        .font(.system(size: 9))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                
                                Spacer()
                                
                                if prof.isFound {
                                    Button("Inspect") {
                                        inspectURL(prof.historyURL, name: prof.name)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11, weight: .semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Theme.accent.opacity(0.2))
                                    .foregroundColor(Theme.accent)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                } else {
                                    Text("Not found")
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    
                    Divider().opacity(0.2)
                    
                    HStack {
                        Text("Or select a custom history database or JSON export:")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button {
                            chooseCustomFile()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "folder")
                                Text("Choose File...")
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.1))
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                    
                    if let err = errorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                            Text(err)
                                .font(.system(size: 11))
                                .foregroundColor(.orange)
                        }
                        .padding(8)
                        .background(Color.orange.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    
                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Inspecting database safely via isolated sandbox...")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            } else if let prev = preview {
                // Preview Screen
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        statBox(title: "Total Visits", value: "\(prev.totalRecords)", icon: "clock")
                        statBox(title: "Unique URLs", value: "\(prev.uniqueUrls)", icon: "link")
                        statBox(title: "Source Format", value: prev.sourceType == .chrome ? "Chromium" : (prev.sourceType == .firefox ? "Firefox" : "Safari"), icon: "app")
                    }
                    
                    if let earliest = prev.earliestDate, let latest = prev.latestDate {
                        Text("Date Range: \(formatDateRange(earliest: earliest, latest: latest))")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                    }
                    
                    Text("SAMPLE ENTRIES (FIRST \(prev.sampleEntries.count) OF \(prev.totalRecords))")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.secondary)
                    
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(prev.sampleEntries) { entry in
                                HStack(spacing: 10) {
                                    Image(systemName: "safari")
                                        .font(.system(size: 12))
                                        .foregroundColor(.cyan)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.title)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Text(entry.url)
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(entry.visitedAt, style: .date)
                                        .font(.system(size: 9))
                                        .foregroundColor(.secondary)
                                }
                                .padding(8)
                                .background(Color.white.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                    
                    Divider().opacity(0.2)
                    
                    HStack {
                        Button("Back to Profiles") {
                            self.preview = nil
                            self.errorMessage = nil
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.secondary)
                        
                        Spacer()
                        
                        Button {
                            tabManager.importHistoryEntries(prev.parsedEntries)
                            onToast("✅ Imported \(prev.totalRecords) history records from \(prev.sourceType.rawValue)")
                            onDismiss()
                        } label: {
                            Text("Import \(prev.totalRecords) Records")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Theme.accent)
                                .foregroundColor(.black)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 560, height: 480)
        .background(Color(white: 0.12))
        .onAppear {
            detectedProfiles = HistoryImportManager.shared.detectInstalledBrowserProfiles()
        }
    }
    
    private func chooseCustomFile() {
        let panel = NSOpenPanel()
        panel.title = "Select History Database or JSON"
        panel.message = "Choose an SQLite database (History, places.sqlite, History.db) or a JSON history export."
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            inspectURL(url, name: url.lastPathComponent)
        }
    }
    
    private func inspectURL(_ url: URL, name: String) {
        isLoading = true
        errorMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let prev = try HistoryImportManager.shared.inspectHistoryFile(at: url)
                DispatchQueue.main.async {
                    self.isLoading = false
                    self.preview = prev
                }
            } catch {
                DispatchQueue.main.async {
                    self.isLoading = false
                    self.errorMessage = "Unable to read history: \(error.localizedDescription)"
                }
            }
        }
    }
    
    private func statBox(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundColor(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                Text(title)
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
    
    private func formatDateRange(earliest: Date, latest: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        return "\(f.string(from: earliest)) – \(f.string(from: latest))"
    }
}

// ========================================================
// LOTUS EVENT HANDLERS EXTENSION
// ========================================================

extension View {
    func lotusEventHandlers(
        onAppear: @escaping () -> Void,
        onFocusAddressBar: @escaping () -> Void,
        onToggleFind: @escaping () -> Void,
        onFindNext: @escaping () -> Void,
        onFindPrev: @escaping () -> Void,
        onTogglePiP: @escaping () -> Void,
        onToggleMute: @escaping () -> Void,
        onImportBM: @escaping () -> Void,
        onExportBM: @escaping () -> Void,
        onImportHist: @escaping () -> Void
    ) -> some View {
        self
            .onAppear(perform: onAppear)
            .onReceive(NotificationCenter.default.publisher(for: .lotusFocusAddressBar)) { _ in onFocusAddressBar() }
            .onReceive(NotificationCenter.default.publisher(for: .lotusToggleFindInPage)) { _ in onToggleFind() }
            .onReceive(NotificationCenter.default.publisher(for: .lotusFindNext)) { _ in onFindNext() }
            .onReceive(NotificationCenter.default.publisher(for: .lotusFindPrevious)) { _ in onFindPrev() }
            .onReceive(NotificationCenter.default.publisher(for: .lotusTogglePictureInPicture)) { _ in onTogglePiP() }
            .onReceive(NotificationCenter.default.publisher(for: .lotusToggleMute)) { _ in onToggleMute() }
            .onReceive(NotificationCenter.default.publisher(for: .lotusImportBookmarks)) { _ in onImportBM() }
            .onReceive(NotificationCenter.default.publisher(for: .lotusExportBookmarks)) { _ in onExportBM() }
            .onReceive(NotificationCenter.default.publisher(for: .lotusImportHistory)) { _ in onImportHist() }
    }
}

// ========================================================
// THEMEENGINE APP ENTRY POINT & NATIVE STUDIO WINDOW
// ========================================================

class AppDelegate: NSObject, NSApplicationDelegate {
    public static let buildIdentifier = "1.2.1-RESTORED-GLASS"
    static var shared: AppDelegate?
    var mainWindow: StudioWindow?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        LotusLog("*** Starting Lotus Browser - Build: \(AppDelegate.buildIdentifier), Bundle: \(Bundle.main.bundlePath) ***")
        
        // 1. Setup Native macOS Main Menus
        BrowserCommandDispatcher.shared.setupMainMenu()
        
        // 2. Restore Prior Non-Private Session (with stable tunnels)
        SessionRestoreManager.shared.restoreSession(
            tabManager: BrowserTabManager.shared,
            connectionManager: ConnectionManager.shared
        )
        
        let window = StudioWindow(
            contentRect: NSRect(x: 100, y: 100, width: 1200, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Lotus Browser (v\(AppDelegate.buildIdentifier))"
        window.appearance = NSAppearance(named: .vibrantDark)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 900, height: 600)
        window.center()
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        
        let hosting = StudioHostingView(rootView: ContentView())
        window.contentView = hosting
        self.mainWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        WallpaperLuminanceManager.shared.startObserving(window: window)
        
        if let snapDir = ProcessInfo.processInfo.environment["LOTUS_SNAPSHOT_DIR"] {
            let dirURL = URL(fileURLWithPath: snapDir)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            LotusLog("LOTUS_SNAPSHOT_DIR detected: \(snapDir). Initiating visual snapshot captures.")
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                let origProtected = ConnectionManager.shared.requireProtectedConnection
                ConnectionManager.shared.requireProtectedConnection = false
                
                let tab = BrowserTabManager.shared.activeTab
                tab.assignedPort = 0
                tab.assignedName = "Direct ISP"
                BrowserTabManager.shared.navigate(tab: tab, to: "https://www.google.com")
                
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                    AppearanceManager.shared.textContrast = .auto
                    if let wv = tab.webView {
                        AppearanceManager.shared.applyGlassStyling(to: wv, for: tab.committedURL)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        let restoredSaved = AppearanceManager.captureWindowSnapshot(window: window, to: dirURL.appendingPathComponent("lotus_restored_chrome.png"))
                        LotusLog("Restored Chrome snapshot: \(restoredSaved)")
                        
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            AppearanceManager.shared.textContrast = .darkText
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                let darkTextSaved = AppearanceManager.captureWindowSnapshot(window: window, to: dirURL.appendingPathComponent("lotus_restored_dark_text.png"))
                                LotusLog("Dark Text snapshot: \(darkTextSaved)")
                                
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                    let popoverHost = NSHostingView(rootView: LotusAppearancePopoverView(tab: tab).padding(10))
                                    popoverHost.frame = NSRect(x: 0, y: 0, width: 360, height: 420)
                                    popoverHost.layoutSubtreeIfNeeded()
                                    if let rep = popoverHost.bitmapImageRepForCachingDisplay(in: popoverHost.bounds) {
                                        popoverHost.cacheDisplay(in: popoverHost.bounds, to: rep)
                                        if let data = rep.representation(using: .png, properties: [:]) {
                                            try? data.write(to: dirURL.appendingPathComponent("lotus_restored_popover.png"))
                                            LotusLog("Appearance popover snapshot saved.")
                                        }
                                    }
                                    
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                        AppearanceManager.shared.textContrast = .auto
                                        BrowserTabManager.shared.navigate(tab: tab, to: "lotus://home")
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                            let homeSaved = AppearanceManager.captureWindowSnapshot(window: window, to: dirURL.appendingPathComponent("lotus_home_page.png"))
                                            LotusLog("Lotus Home Page snapshot: \(homeSaved)")
                                            
                                            BrowserCommandDispatcher.shared.onSwitchAppSection?(.bookmarks)
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                                let bmSaved = AppearanceManager.captureWindowSnapshot(window: window, to: dirURL.appendingPathComponent("lotus_bookmarks_manager.png"))
                                                LotusLog("Bookmarks Manager snapshot: \(bmSaved)")
                                                
                                                BrowserCommandDispatcher.shared.onSwitchAppSection?(.library)
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                                                    let mediaSaved = AppearanceManager.captureWindowSnapshot(window: window, to: dirURL.appendingPathComponent("lotus_media_library.png"))
                                                    LotusLog("Media Library snapshot: \(mediaSaved)")
                                                    
                                                    // Test Home button navigation from another section
                                                    BrowserCommandDispatcher.shared.navigateHome()
                                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                                                        let homeNavSaved = AppearanceManager.captureWindowSnapshot(window: window, to: dirURL.appendingPathComponent("lotus_home_navigated.png"))
                                                        LotusLog("Home Navigated snapshot: \(homeNavSaved)")
                                                        
                                                        AppearanceManager.shared.textContrast = .auto
                                                        UserDefaults.standard.set(ChromeTextContrast.auto.rawValue, forKey: "LotusChromeTextContrast")
                                                        ConnectionManager.shared.requireProtectedConnection = origProtected
                                                        LotusLog("Visual test snapshots completed. Reverted to Auto")
                                                        
                                                        if ProcessInfo.processInfo.environment["LOTUS_SNAPSHOT_EXIT"] == "1" {
                                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                                                exit(0)
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        SessionRestoreManager.shared.saveCurrentSession(tabManager: BrowserTabManager.shared)
    }
    
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        return true
    }
}

@main
struct LotusBrowserApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
