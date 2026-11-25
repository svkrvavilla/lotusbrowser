import SwiftUI
import AppKit
import AVKit
import WebKit

// MARK: - PHASE 2, 3, 4, 5 MODULAR MEDIA & SITE RULES VIEWS
// Native SwiftUI components connecting media discovery, yt-dlp preview,
// local library catalog, and per-site tunnel preferences.

// ========================================================
// 1. DISCOVERED MEDIA CARD VIEW (PHASE 2: CAT-CATCH STYLE)
// ========================================================

public struct DiscoveredMediaCardView: View {
    public let item: DiscoveredMediaItem
    public let defaultPort: Int?
    public let defaultTunnelName: String
    public let availableTunnels: [ActiveTunnel]
    public let onDownload: (String, String, Int?, String) -> Void
    
    @State private var selectedVariantId: String
    @State private var selectedPort: Int?
    @State private var selectedTunnelName: String
    @State private var showRouteMenu: Bool = false
    
    public init(
        item: DiscoveredMediaItem,
        defaultPort: Int?,
        defaultTunnelName: String,
        availableTunnels: [ActiveTunnel],
        onDownload: @escaping (String, String, Int?, String) -> Void
    ) {
        self.item = item
        self.defaultPort = defaultPort
        self.defaultTunnelName = defaultTunnelName
        self.availableTunnels = availableTunnels
        self.onDownload = onDownload
        _selectedVariantId = State(initialValue: item.selectedVariantId)
        _selectedPort = State(initialValue: defaultPort)
        _selectedTunnelName = State(initialValue: defaultTunnelName)
    }
    
    private var activeVariant: MediaVariant {
        item.variants.first(where: { $0.id == selectedVariantId }) ?? item.variants[0]
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                // Media Kind Icon Badge
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(item.kind.badgeColor.opacity(0.18))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(item.kind.badgeColor.opacity(0.4), lineWidth: 0.5))
                        .frame(width: 44, height: 44)
                    
                    Image(systemName: item.kind.iconName)
                        .font(.system(size: 20))
                        .foregroundColor(item.kind.badgeColor)
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    
                    HStack(spacing: 6) {
                        Text(item.kind.rawValue)
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(item.kind.badgeColor.opacity(0.25))
                            .foregroundColor(item.kind.badgeColor)
                            .clipShape(Capsule())
                        
                        if let dur = item.formattedDuration {
                            Text("⏱ \(dur)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        
                        Text("• \(item.sourceHost)")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                
                Spacer()
                
                // Download Action Button
                Button {
                    onDownload(activeVariant.url, item.title, selectedPort, selectedTunnelName)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Download")
                    }
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
            
            // Quality Variants & Route Selection Bar
            HStack(spacing: 10) {
                if item.variants.count > 1 {
                    HStack(spacing: 4) {
                        Text("Format:")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.secondary)
                        
                        Picker("", selection: $selectedVariantId) {
                            ForEach(item.variants) { v in
                                Text(v.label).tag(v.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: 180)
                    }
                }
                
                Spacer()
                
                // Connection Route Selector Pill (Inherited by default)
                Menu {
                    Button("Follow Tab Connection (\(defaultTunnelName))") {
                        selectedPort = defaultPort
                        selectedTunnelName = defaultTunnelName
                    }
                    Divider()
                    Button("Direct Connection (No VPN)") {
                        selectedPort = 0
                        selectedTunnelName = "Direct ISP"
                    }
                    ForEach(availableTunnels) { tun in
                        let country = ConnectionManager.resolveCountry(from: tun.confName)
                        Button("\(country.flag) \(country.country) (:\(tun.port))") {
                            selectedPort = tun.port
                            selectedTunnelName = "\(country.country) (:\(tun.port))"
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "network")
                            .font(.system(size: 9))
                        Text(selectedTunnelName)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                    .foregroundColor(.white.opacity(0.85))
                }
                .menuStyle(.borderlessButton)
            }
            .padding(.top, 2)
        }
        .padding(12)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.10), lineWidth: 0.5))
    }
}

// ========================================================
// 2. YT-DLP PREVIEW & INSPECTOR SHEET (PHASE 3)
// ========================================================

public struct YtDlpPreviewSheet: View {
    public let preview: YtDlpMetadataPreview
    public let defaultPort: Int?
    public let defaultTunnelName: String
    public let onEnqueue: (String, String, String?, Bool, String?, [String], [YtDlpPlaylistItem]) -> Void
    public let onClose: () -> Void
    
    @State private var selectedFormatId: String
    @State private var isAudioOnly: Bool = false
    @State private var selectedAudioFormat: String = "mp3"
    @State private var selectedSubtitles: Set<String> = []
    @State private var playlistItems: [YtDlpPlaylistItem]
    
    public init(
        preview: YtDlpMetadataPreview,
        defaultPort: Int?,
        defaultTunnelName: String,
        onEnqueue: @escaping (String, String, String?, Bool, String?, [String], [YtDlpPlaylistItem]) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.preview = preview
        self.defaultPort = defaultPort
        self.defaultTunnelName = defaultTunnelName
        self.onEnqueue = onEnqueue
        self.onClose = onClose
        _selectedFormatId = State(initialValue: preview.availableFormats.first?.id ?? "")
        _playlistItems = State(initialValue: preview.playlistItems)
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.cyan)
                    Text("Media Inspector & Stream Selector")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                }
                
                Spacer()
                
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(18)
            .background(Color.black.opacity(0.3))
            
            Divider().opacity(0.2)
            
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    // Preview Card
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color.white.opacity(0.08))
                                .frame(width: 120, height: 75)
                            
                            Image(systemName: preview.isPlaylist ? "list.bullet.rectangle.portrait" : "play.rectangle.fill")
                                .font(.system(size: 32))
                                .foregroundColor(.cyan)
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preview.title)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(2)
                            
                            if let ch = preview.channel {
                                Text("Channel: \(ch)")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            
                            if let dur = preview.formattedDuration {
                                Text("Duration: \(dur)")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundColor(.cyan)
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    
                    // Format Options
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AVAILABLE FORMATS & QUALITY")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.secondary)
                        
                        Picker("Select Quality:", selection: $selectedFormatId) {
                            ForEach(preview.availableFormats) { f in
                                Text(f.userFacingLabel).tag(f.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    
                    // Audio Extraction Toggle
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $isAudioOnly) {
                            HStack(spacing: 6) {
                                Image(systemName: "headphones")
                                Text("Extract Audio Only")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                        }
                        .toggleStyle(CheckboxToggleStyle())
                        
                        if isAudioOnly {
                            Picker("Audio Format:", selection: $selectedAudioFormat) {
                                Text("MP3 (Universal)").tag("mp3")
                                Text("M4A (AAC Native)").tag("m4a")
                                Text("FLAC (Lossless)").tag("flac")
                            }
                            .pickerStyle(.segmented)
                            .padding(.top, 4)
                        }
                    }
                    
                    // Subtitles (if available)
                    if !preview.availableSubtitles.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("SUBTITLES (OPTIONAL)")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.secondary)
                            
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(preview.availableSubtitles) { sub in
                                        let isSel = selectedSubtitles.contains(sub.languageCode)
                                        Button {
                                            if isSel {
                                                selectedSubtitles.remove(sub.languageCode)
                                            } else {
                                                selectedSubtitles.insert(sub.languageCode)
                                            }
                                        } label: {
                                            Text(sub.displayLabel)
                                                .font(.system(size: 10.5, weight: isSel ? .bold : .regular))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(isSel ? Color.cyan.opacity(0.3) : Color.white.opacity(0.06))
                                                .foregroundColor(isSel ? .cyan : .white)
                                                .clipShape(Capsule())
                                                .overlay(Capsule().stroke(isSel ? Color.cyan : Color.white.opacity(0.12), lineWidth: 0.5))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    
                    // Playlist Items (if playlist)
                    if preview.isPlaylist && !playlistItems.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("PLAYLIST ITEMS (\(playlistItems.filter { $0.isSelected }.count)/\(playlistItems.count))")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button("Select All") {
                                    for i in 0..<playlistItems.count { playlistItems[i].isSelected = true }
                                }
                                .font(.system(size: 10.5))
                                Button("Deselect All") {
                                    for i in 0..<playlistItems.count { playlistItems[i].isSelected = false }
                                }
                                .font(.system(size: 10.5))
                            }
                            
                            VStack(spacing: 4) {
                                ForEach($playlistItems) { $item in
                                    HStack(spacing: 8) {
                                        Toggle("", isOn: $item.isSelected)
                                            .labelsHidden()
                                            .toggleStyle(CheckboxToggleStyle())
                                        Text("#\(item.index)")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundColor(.secondary)
                                        Text(item.title)
                                            .font(.system(size: 11.5))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.vertical, 3)
                                }
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.03))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .padding(20)
            }
            
            Divider().opacity(0.2)
            
            // Footer Action
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "network")
                        .font(.system(size: 10))
                    Text("Route: \(defaultTunnelName)")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Button("Cancel", action: onClose)
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12)
                    .foregroundColor(.secondary)
                
                let selectedItems = playlistItems.filter { $0.isSelected }
                let hasZeroSelected = preview.isPlaylist && selectedItems.isEmpty
                
                Button {
                    guard !hasZeroSelected else { return }
                    onEnqueue(
                        preview.url,
                        preview.title,
                        selectedFormatId,
                        isAudioOnly,
                        isAudioOnly ? selectedAudioFormat : nil,
                        Array(selectedSubtitles),
                        selectedItems
                    )
                    onClose()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                        Text(preview.isPlaylist ? "Download Selected Items (\(selectedItems.count))" : "Start Download")
                    }
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(hasZeroSelected ? Color.gray.opacity(0.3) : Color.blue)
                    .foregroundColor(hasZeroSelected ? Color.secondary : Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(hasZeroSelected)
            }
            .padding(16)
            .background(Color.black.opacity(0.2))
        }
        .frame(width: 620, height: 540)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.95)
            }
        )
    }
}

// ========================================================
// 3. MEDIA LIBRARY VIEW (PHASE 4: NATIVE LOCAL CATALOG)
// ========================================================

// ========================================================
// 3. MEDIA LIBRARY & NATIVE THEATER PLAYER (PHASE 4)
// ========================================================

public struct LotusNativeVideoPlayerRepresentable: NSViewRepresentable {
    public let fileURL: URL
    
    public init(fileURL: URL) {
        self.fileURL = fileURL
    }
    
    public func makeNSView(context: Context) -> WKWebView {
        let conf = WKWebViewConfiguration()
        conf.mediaTypesRequiringUserActionForPlayback = []
        conf.allowsAirPlayForMediaPlayback = true
        conf.preferences.setValue(true, forKey: "fullScreenEnabled")
        
        let ucc = WKUserContentController()
        let js = """
        const v = document.querySelector('video');
        if (v) {
            v.style.width = '100%';
            v.style.height = '100%';
            v.style.objectFit = 'contain';
            v.autoplay = true;
            v.play().catch(() => {});
        }
        document.body.style.backgroundColor = '#000000';
        document.body.style.margin = '0';
        document.body.style.overflow = 'hidden';
        """
        let script = WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        ucc.addUserScript(script)
        conf.userContentController = ucc
        
        let webView = WKWebView(frame: .zero, configuration: conf)
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = NSColor.black
        
        webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        return webView
    }
    
    public func updateNSView(_ nsView: WKWebView, context: Context) {}
}

public struct LotusNativeTheaterPlayerView: View {
    public let item: MediaLibraryItem
    public let allItems: [MediaLibraryItem]
    public let onSelect: (MediaLibraryItem) -> Void
    public let onClose: () -> Void
    public let onOpenInTab: (MediaLibraryItem) -> Void
    
    private var currentIndex: Int {
        allItems.firstIndex(where: { $0.id == item.id }) ?? 0
    }
    
    private var hasPrevious: Bool { currentIndex > 0 }
    private var hasNext: Bool { currentIndex < allItems.count - 1 }
    
    public init(
        item: MediaLibraryItem,
        allItems: [MediaLibraryItem],
        onSelect: @escaping (MediaLibraryItem) -> Void,
        onClose: @escaping () -> Void,
        onOpenInTab: @escaping (MediaLibraryItem) -> Void
    ) {
        self.item = item
        self.allItems = allItems
        self.onSelect = onSelect
        self.onClose = onClose
        self.onOpenInTab = onOpenInTab
    }
    
    public var body: some View {
        ZStack {
            // Dark Frosted Backdrop
            Color.black.opacity(0.88)
                .edgesIgnoringSafeArea(.all)
                .onTapGesture {
                    onClose()
                }
            
            VStack(spacing: 0) {
                // Top Control Bar
                HStack(alignment: .center, spacing: 14) {
                    // Close Button
                    Button {
                        onClose()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                            Text("Close")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        
                        HStack(spacing: 6) {
                            Text(item.fileType.uppercased())
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.blue.opacity(0.40))
                                .foregroundColor(.cyan)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            
                            Text(item.formattedSize)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.white.opacity(0.65))
                            
                            if let dur = item.formattedDuration {
                                Text("•")
                                    .foregroundColor(.white.opacity(0.4))
                                Text(dur)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.65))
                            }
                            
                            Text("• (\(currentIndex + 1) of \(allItems.count))")
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.5))
                        }
                    }
                    
                    Spacer()
                    
                    // Playlist Navigation
                    HStack(spacing: 8) {
                        Button {
                            if hasPrevious {
                                onSelect(allItems[currentIndex - 1])
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(hasPrevious ? .white : .secondary)
                                .padding(8)
                                .background(Color.white.opacity(hasPrevious ? 0.14 : 0.04))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasPrevious)
                        .help("Previous Video")
                        
                        Button {
                            if hasNext {
                                onSelect(allItems[currentIndex + 1])
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(hasNext ? .white : .secondary)
                                .padding(8)
                                .background(Color.white.opacity(hasNext ? 0.14 : 0.04))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasNext)
                        .help("Next Video")
                    }
                    
                    // Open in Browser Tab
                    Button {
                        onOpenInTab(item)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.right.square")
                            Text("Open in Tab")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Open video in a full browser tab")
                    
                    // Reveal in Finder
                    Button {
                        MediaLibraryManager.shared.revealInFinder(item)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                            .foregroundColor(.white)
                            .padding(8)
                            .background(Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Reveal file in Finder")
                    
                    // More / Fallback Players Menu
                    Menu {
                        if MediaLibraryManager.shared.isIINAInstalled {
                            Button("Open in IINA") {
                                MediaLibraryManager.shared.openInIINA(item)
                            }
                        }
                        if MediaLibraryManager.shared.isVLCInstalled {
                            Button("Open in VLC") {
                                MediaLibraryManager.shared.openInVLC(item)
                            }
                        }
                        Button("Open in QuickTime Player") {
                            let qtURL = URL(fileURLWithPath: "/System/Applications/QuickTime Player.app")
                            let conf = NSWorkspace.OpenConfiguration()
                            NSWorkspace.shared.open([item.fileURL], withApplicationAt: qtURL, configuration: conf)
                        }
                        Divider()
                        Button("Copy File Path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(item.localFilePath, forType: .string)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12))
                            .foregroundColor(.white)
                            .padding(8)
                            .background(Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .background(Color.black.opacity(0.75))
                
                // Embedded Video Viewport
                LotusNativeVideoPlayerRepresentable(fileURL: item.fileURL)
                    .id(item.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.18), lineWidth: 1))
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
            }
        }
    }
}

public struct MediaLibraryView: View {
    @ObservedObject var library = MediaLibraryManager.shared
    public var onOpenInTab: ((MediaLibraryItem) -> Void)? = nil
    
    @State private var itemToTrash: MediaLibraryItem? = nil
    @State private var showTrashConfirm: Bool = false
    @State private var activePlayingItem: MediaLibraryItem? = nil
    
    private let columns = [
        GridItem(.adaptive(minimum: 240, maximum: 300), spacing: 16)
    ]
    
    public init(onOpenInTab: ((MediaLibraryItem) -> Void)? = nil) {
        self.onOpenInTab = onOpenInTab
    }
    
    public var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // Header Bar
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("Media Library")
                                .font(.title2.bold())
                                .foregroundColor(.white)
                                .lineLimit(1)
                            
                            Text("\(library.items.count)")
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.12))
                                .clipShape(Capsule())
                                .foregroundColor(.cyan)
                                .lineLimit(1)
                            
                            HStack(spacing: 4) {
                                Image(systemName: "film.fill")
                                    .font(.system(size: 10))
                                Text("Native Theater Player")
                                    .font(.system(size: 10, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .fixedSize()
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.blue.opacity(0.25))
                            .foregroundColor(.cyan)
                            .clipShape(Capsule())
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        
                        Text("Local media collection • Instant hardware-accelerated theater playback & PiP")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                    
                    Spacer()
                    
                    // Search Field
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        TextField("Search library...", text: $library.searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .frame(width: 160)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    
                    // Category Selector
                    Picker("", selection: $library.selectedCategory) {
                        Text("All").tag("All")
                        Text("Videos").tag("Videos")
                        Text("Audio").tag("Audio")
                        Text("Favorites").tag("Favorites")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    
                    // Sort Menu
                    Menu {
                        ForEach(MediaSortOption.allCases) { opt in
                            Button(opt.rawValue) {
                                library.sortOption = opt
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 10))
                            Text(library.sortOption.rawValue)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .foregroundColor(.white)
                    }
                    .menuStyle(.borderlessButton)
                    
                    if !library.items.isEmpty {
                        Button {
                            library.clearAllItems()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "trash")
                                    .font(.system(size: 10))
                                Text("Clear Catalog")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.14))
                            .foregroundColor(.red.opacity(0.9))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .help("Clear catalog items (files on disk are preserved)")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 12)
                
                Divider().opacity(0.18)
                
                // Grid or Empty State
                if library.filteredItems.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary.opacity(0.5))
                        Text("No media files found")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                        Text("Completed downloads will automatically appear here with generated video thumbnails and duration metadata.")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical) {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(library.filteredItems) { item in
                                MediaLibraryCard(
                                    item: item,
                                    onPlay: { activePlayingItem = item },
                                    onPlayInTab: {
                                        if let cb = onOpenInTab {
                                            cb(item)
                                        } else {
                                            BrowserTabManager.shared.createNewTab(url: item.fileURL.absoluteString)
                                        }
                                    },
                                    onReveal: { library.revealInFinder(item) },
                                    onToggleFavorite: { library.toggleFavorite(id: item.id) },
                                    onRemove: { library.removeFromLibrary(id: item.id) },
                                    onTrash: {
                                        itemToTrash = item
                                        showTrashConfirm = true
                                    }
                                )
                            }
                        }
                        .padding(24)
                    }
                }
            }
            
            // In-App Theater Video Player Overlay
            if let activeItem = activePlayingItem {
                LotusNativeTheaterPlayerView(
                    item: activeItem,
                    allItems: library.filteredItems,
                    onSelect: { activePlayingItem = $0 },
                    onClose: { activePlayingItem = nil },
                    onOpenInTab: { item in
                        activePlayingItem = nil
                        if let cb = onOpenInTab {
                            cb(item)
                        } else {
                            BrowserTabManager.shared.createNewTab(url: item.fileURL.absoluteString)
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(100)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: activePlayingItem?.id)
        .confirmationDialog(
            "Move file to Trash?",
            isPresented: $showTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) {
                if let it = itemToTrash {
                    library.moveFileToTrash(it)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will move '\(itemToTrash?.title ?? "")' to macOS Trash. You can still restore it from Trash if needed.")
        }
    }
}

public struct MediaLibraryCard: View {
    public let item: MediaLibraryItem
    public let onPlay: () -> Void
    public let onPlayInTab: () -> Void
    public let onReveal: () -> Void
    public let onToggleFavorite: () -> Void
    public let onRemove: () -> Void
    public let onTrash: () -> Void
    
    @State private var isHovered: Bool = false
    
    public init(
        item: MediaLibraryItem,
        onPlay: @escaping () -> Void,
        onPlayInTab: @escaping () -> Void,
        onReveal: @escaping () -> Void,
        onToggleFavorite: @escaping () -> Void,
        onRemove: @escaping () -> Void,
        onTrash: @escaping () -> Void
    ) {
        self.item = item
        self.onPlay = onPlay
        self.onPlayInTab = onPlayInTab
        self.onReveal = onReveal
        self.onToggleFavorite = onToggleFavorite
        self.onRemove = onRemove
        self.onTrash = onTrash
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Thumbnail Container with In-App Play Trigger
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    Color.black.opacity(0.4)
                    
                    if let tp = item.thumbnailPath, let nsImg = NSImage(contentsOfFile: tp) {
                        Image(nsImage: nsImg)
                            .resizable()
                            .scaledToFill()
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: item.fileType == "mp3" || item.fileType == "m4a" ? "waveform" : "film")
                                .font(.system(size: 32))
                                .foregroundColor(.white.opacity(0.3))
                            Text(item.fileType.uppercased())
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white.opacity(0.4))
                        }
                    }
                    
                    // Hover Play Overlay
                    if isHovered && item.existsOnDisk {
                        ZStack {
                            Color.black.opacity(0.35)
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 38))
                                .foregroundColor(.white)
                                .shadow(color: .cyan.opacity(0.8), radius: 8)
                        }
                    }
                }
                .frame(height: 140)
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture {
                    if item.existsOnDisk {
                        onPlay()
                    }
                }
                
                // Badges
                HStack(spacing: 4) {
                    if let dur = item.formattedDuration {
                        Text(dur)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.75))
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    
                    Text(item.formattedSize)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.75))
                        .foregroundColor(.white.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .padding(8)
                
                // Missing File Banner
                if !item.existsOnDisk {
                    VStack {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text("File Moved or Missing")
                        }
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.yellow.opacity(0.85))
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.opacity(0.6))
                }
            }
            
            // Details & Actions
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    
                    Spacer()
                    
                    Button(action: onToggleFavorite) {
                        Image(systemName: item.isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 12))
                            .foregroundColor(item.isFavorite ? .red : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                
                Text(DateFormatter.localizedString(from: item.downloadDate, dateStyle: .medium, timeStyle: .none))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                
                Divider().opacity(0.12).padding(.vertical, 2)
                
                // Action Buttons
                HStack(spacing: 8) {
                    // Primary Action: Play in Built-In Lotus Theater Player
                    Button(action: onPlay) {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9.5))
                            Text("Play")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4.5)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(!item.existsOnDisk)
                    .help("Play in built-in Lotus Theater Player")
                    
                    Spacer()
                    
                    Button(action: onReveal) {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Reveal in Finder")
                    
                    Menu {
                        Button("Play in Theater Player", action: onPlay)
                        Button("Open in Browser Tab", action: onPlayInTab)
                        Divider()
                        Button("Reveal in Finder", action: onReveal)
                        Divider()
                        if MediaLibraryManager.shared.isIINAInstalled {
                            Button("Open in IINA") {
                                MediaLibraryManager.shared.openInIINA(item)
                            }
                        }
                        if MediaLibraryManager.shared.isVLCInstalled {
                            Button("Open in VLC") {
                                MediaLibraryManager.shared.openInVLC(item)
                            }
                        }
                        Button("Open in QuickTime Player") {
                            let qtURL = URL(fileURLWithPath: "/System/Applications/QuickTime Player.app")
                            let conf = NSWorkspace.OpenConfiguration()
                            NSWorkspace.shared.open([item.fileURL], withApplicationAt: qtURL, configuration: conf)
                        }
                        if let src = item.sourcePageURL, !src.isEmpty {
                            Button("Copy Source Link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(src, forType: .string)
                            }
                        }
                        Button("Copy File Path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(item.localFilePath, forType: .string)
                        }
                        Divider()
                        Button("Remove from Library", action: onRemove)
                        Button("Move to Trash", role: .destructive, action: onTrash)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                }
            }
            .padding(10)
        }
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(isHovered ? 0.25 : 0.08), lineWidth: 0.75))
        .onHover { isHovered = $0 }
    }
}

// ========================================================
// 4. PER-SITE CONNECTION RULES VIEW (PHASE 5)
// ========================================================

public struct SiteRulesManagementView: View {
    @ObservedObject var siteRules = SiteRulesManager.shared
    @State private var newHost: String = ""
    @State private var newPortString: String = ""
    @State private var newTunnelName: String = "🇳🇱 WireGuard"
    
    public init() {}
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("PER-SITE CONNECTION RULES")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.secondary)
                    Text("Traffic to these domains automatically routes through their assigned tunnel.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            
            // Add Rule Row
            HStack(spacing: 8) {
                TextField("Domain (e.g. youtube.com, duckduckgo.com)", text: $newHost)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .foregroundColor(.white)
                    .font(.system(size: 11))
                
                TextField("Port (e.g. 19181)", text: $newPortString)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .foregroundColor(.white)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 90)
                
                Button("Add Site Rule") {
                    let port = Int(newPortString.trimmingCharacters(in: .whitespaces))
                    siteRules.setRule(host: newHost, port: port, name: "Tunnel :\(port ?? 0)")
                    newHost = ""
                    newPortString = ""
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.blue)
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .disabled(newHost.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            
            if siteRules.rules.isEmpty {
                Text("No per-site rules created yet. You can pin rules here or from the address bar badge while browsing.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 6) {
                    ForEach(siteRules.rules) { rule in
                        HStack(spacing: 10) {
                            Text(rule.hostPattern)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                            
                            Text("→ \(rule.assignedName)")
                                .font(.system(size: 11))
                                .foregroundColor(.cyan)
                            
                            Spacer()
                            
                            Toggle("", isOn: Binding(
                                get: { rule.isEnabled },
                                set: { _ in siteRules.toggleRule(id: rule.id) }
                            ))
                            .labelsHidden()
                            .toggleStyle(SwitchToggleStyle(tint: .cyan))
                            
                            Button {
                                siteRules.deleteRule(id: rule.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .background(Color.white.opacity(0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.10), lineWidth: 0.5))
    }
}
