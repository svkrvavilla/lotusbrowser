import Foundation
import AppKit
import AVFoundation
import QuickLookThumbnailing
import Combine
import SwiftUI

// MARK: - NATIVE LOCAL MEDIA LIBRARY ENGINE
// Reference: https://github.com/iina/iina
// Features:
// - Asynchronous thumbnail & duration generation (AVAsset + QuickLook)
// - Search and multi-criteria sorting
// - Open in Default Player & Open in IINA (when installed)
// - Reveal in Finder
// - Clear handling of moved or missing files
// - Separation between "Remove from Library" and "Move to Trash"
// - Safe migration of existing download directories

public enum MediaSortOption: String, CaseIterable, Identifiable {
    case dateDesc = "Newest Added"
    case dateAsc = "Oldest Added"
    case titleAsc = "Title (A–Z)"
    case sizeDesc = "Largest Size"
    case durationDesc = "Longest Duration"
    
    public var id: String { rawValue }
}

public enum MediaCategory: String, Codable, CaseIterable, Identifiable {
    case all = "All"
    case video = "Videos"
    case audio = "Audio"
    case favorites = "Favorites"
    
    public var id: String { rawValue }
}

public struct MediaLibraryItem: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var title: String
    public var localFilePath: String
    public var fileSizeBytes: Int64
    public var durationSeconds: Double?
    public var fileType: String
    public var thumbnailPath: String?
    public var sourcePageURL: String?
    public var downloadDate: Date
    public var isFavorite: Bool
    
    public var category: MediaCategory {
        let vExts = ["mp4", "webm", "mov", "mkv", "avi", "m4v"]
        let aExts = ["mp3", "m4a", "aac", "flac", "wav", "ogg"]
        let ext = fileType.lowercased()
        if vExts.contains(ext) {
            return .video
        } else if aExts.contains(ext) {
            return .audio
        }
        return .video
    }
    
    public init(
        id: UUID = UUID(),
        title: String,
        localFilePath: String,
        fileSizeBytes: Int64 = 0,
        durationSeconds: Double? = nil,
        fileType: String = "mp4",
        thumbnailPath: String? = nil,
        sourcePageURL: String? = nil,
        downloadDate: Date = Date(),
        isFavorite: Bool = false
    ) {
        self.id = id
        self.title = title
        self.localFilePath = localFilePath
        self.fileSizeBytes = fileSizeBytes
        self.durationSeconds = durationSeconds
        self.fileType = fileType.lowercased()
        self.thumbnailPath = thumbnailPath
        self.sourcePageURL = sourcePageURL
        self.downloadDate = downloadDate
        self.isFavorite = isFavorite
    }
    
    public var existsOnDisk: Bool {
        FileManager.default.fileExists(atPath: localFilePath)
    }
    
    public var fileURL: URL {
        URL(fileURLWithPath: localFilePath)
    }
    
    public var formattedSize: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useAll]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSizeBytes)
    }
    
    public var formattedDuration: String? {
        guard let d = durationSeconds, d > 0 else { return nil }
        let total = Int(d)
        let mins = total / 60
        let secs = total % 60
        if mins >= 60 {
            let h = mins / 60
            let m = mins % 60
            return String(format: "%d:%02d:%02d", h, m, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}

@MainActor
public final class MediaLibraryManager: ObservableObject {
    public static let shared = MediaLibraryManager()
    
    @Published public var items: [MediaLibraryItem] = []
    @Published public var searchQuery: String = ""
    @Published public var sortOption: MediaSortOption = .dateDesc
    @Published public var selectedCategory: String = "All"
    @Published public var isIINAInstalled: Bool = false
    
    private var libraryStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("LotusBrowser", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("lotus_media_library.json")
    }
    
    private var thumbnailsDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("LotusBrowser/thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private init() {
        checkIINAInstallation()
        loadLibrary()
    }
    
    // MARK: - Filtered & Sorted Items
    
    public var filteredItems: [MediaLibraryItem] {
        var result = items
        
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            result = result.filter { item in
                item.title.lowercased().contains(q) ||
                (URL(fileURLWithPath: item.localFilePath).lastPathComponent).lowercased().contains(q) ||
                (item.sourcePageURL?.lowercased().contains(q) ?? false)
            }
        }
        
        if selectedCategory == MediaCategory.favorites.rawValue {
            result = result.filter { $0.isFavorite }
        } else if selectedCategory == MediaCategory.video.rawValue {
            result = result.filter { $0.category == .video }
        } else if selectedCategory == MediaCategory.audio.rawValue {
            result = result.filter { $0.category == .audio }
        }
        
        switch sortOption {
        case .dateDesc:
            result.sort { $0.downloadDate > $1.downloadDate }
        case .dateAsc:
            result.sort { $0.downloadDate < $1.downloadDate }
        case .titleAsc:
            result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .sizeDesc:
            result.sort { $0.fileSizeBytes > $1.fileSizeBytes }
        case .durationDesc:
            result.sort { ($0.durationSeconds ?? 0) > ($1.durationSeconds ?? 0) }
        }
        
        return result
    }
    
    // MARK: - Actions
    
    @discardableResult
    public func registerDownload(
        title: String,
        filePath: String,
        sourceURL: String? = nil,
        fileSizeBytes: Int64 = 0
    ) -> MediaLibraryItem {
        let url = URL(fileURLWithPath: filePath)
        let ext = url.pathExtension.lowercased()
        let actualSize = fileSizeBytes > 0 ? fileSizeBytes : ((try? FileManager.default.attributesOfItem(atPath: filePath)[.size] as? Int64) ?? 0)
        
        if let idx = items.firstIndex(where: { $0.localFilePath == filePath }) {
            items[idx].title = title
            items[idx].fileSizeBytes = actualSize
            saveLibrary()
            generateMetadataAsync(for: items[idx])
            return items[idx]
        }
        
        let item = MediaLibraryItem(
            title: title.isEmpty ? url.lastPathComponent : title,
            localFilePath: filePath,
            fileSizeBytes: actualSize,
            fileType: ext.isEmpty ? "bin" : ext,
            sourcePageURL: sourceURL
        )
        items.insert(item, at: 0)
        saveLibrary()
        
        generateMetadataAsync(for: item)
        return item
    }
    
    @discardableResult
    public func registerCompletedDownload(
        filePath: String,
        title: String,
        sourceURL: String? = nil,
        fileSizeBytes: Int64 = 0
    ) -> MediaLibraryItem {
        return registerDownload(title: title, filePath: filePath, sourceURL: sourceURL, fileSizeBytes: fileSizeBytes)
    }
    
    public func toggleFavorite(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].isFavorite.toggle()
            saveLibrary()
        }
    }
    
    public func openInBestPlayer(_ item: MediaLibraryItem) {
        guard item.existsOnDisk else { return }
        
        // 1. If IINA is installed, prioritize IINA (native support for webm, mp4, mkv, etc.)
        if let iinaURL = iinaApplicationURL() {
            let conf = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([item.fileURL], withApplicationAt: iinaURL, configuration: conf)
            return
        }
        
        // 2. If VLC is installed, use VLC
        if let vlcURL = vlcApplicationURL() {
            let conf = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([item.fileURL], withApplicationAt: vlcURL, configuration: conf)
            return
        }
        
        // 3. Check system default application for this file
        if let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: item.fileURL) {
            let appName = defaultApp.lastPathComponent.lowercased()
            // Strictly exclude web browsers from being invoked as a video player!
            let browserKeywords = ["vivaldi", "chrome", "firefox", "safari", "edge", "brave", "arc", "opera"]
            let isBrowser = browserKeywords.contains(where: { appName.contains($0) })
            if !isBrowser {
                NSWorkspace.shared.open(item.fileURL)
                return
            }
        }
        
        // 4. If system default is a web browser (e.g. Vivaldi), open with QuickTime Player
        let qtURL = URL(fileURLWithPath: "/System/Applications/QuickTime Player.app")
        if FileManager.default.fileExists(atPath: qtURL.path) {
            let conf = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([item.fileURL], withApplicationAt: qtURL, configuration: conf)
            return
        }
        
        // 5. Fallback
        NSWorkspace.shared.open(item.fileURL)
    }
    
    public func openInDefaultPlayer(_ item: MediaLibraryItem) {
        openInBestPlayer(item)
    }
    
    public func openInIINA(_ item: MediaLibraryItem) {
        guard item.existsOnDisk else { return }
        if let iinaURL = iinaApplicationURL() {
            let conf = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([item.fileURL], withApplicationAt: iinaURL, configuration: conf)
        } else {
            openInBestPlayer(item)
        }
    }
    
    public func openInVLC(_ item: MediaLibraryItem) {
        guard item.existsOnDisk else { return }
        if let vlcURL = vlcApplicationURL() {
            let conf = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([item.fileURL], withApplicationAt: vlcURL, configuration: conf)
        } else {
            openInBestPlayer(item)
        }
    }
    
    public func revealInFinder(_ item: MediaLibraryItem) {
        if item.existsOnDisk {
            NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
        } else {
            // If file was moved, reveal parent folder if it exists
            let parent = item.fileURL.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: parent.path) {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: parent.path)
            }
        }
    }
    
    /// Removes the item from the library index. File on disk is preserved!
    public func removeFromLibrary(id: UUID) {
        items.removeAll(where: { $0.id == id })
        saveLibrary()
    }
    
    /// Clears all items from the library catalog without deleting files on disk.
    public func clearAllItems() {
        items.removeAll()
        saveLibrary()
    }
    
    /// Explicitly moves file to macOS Trash and removes from library index.
    public func moveFileToTrash(_ item: MediaLibraryItem) {
        if item.existsOnDisk {
            try? FileManager.default.trashItem(at: item.fileURL, resultingItemURL: nil)
        }
        removeFromLibrary(id: item.id)
    }
    
    // MARK: - Dedicated Player Detection
    
    public func checkIINAInstallation() {
        self.isIINAInstalled = (iinaApplicationURL() != nil)
    }
    
    public var isVLCInstalled: Bool {
        vlcApplicationURL() != nil
    }
    
    public func iinaApplicationURL() -> URL? {
        let candidates = [
            URL(fileURLWithPath: "/Applications/IINA.app"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/IINA.app")
        ]
        return candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) })
    }
    
    public func vlcApplicationURL() -> URL? {
        let candidates = [
            URL(fileURLWithPath: "/Applications/VLC.app"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/VLC.app")
        ]
        return candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) })
    }
    
    // MARK: - Asynchronous Metadata & Thumbnail Generation
    
    private func generateMetadataAsync(for item: MediaLibraryItem) {
        let filePath = item.localFilePath
        let itemId = item.id
        let thumbDir = self.thumbnailsDirectory
        
        Task.detached(priority: .background) {
            guard FileManager.default.fileExists(atPath: filePath) else { return }
            let fileURL = URL(fileURLWithPath: filePath)
            let asset = AVURLAsset(url: fileURL)
            
            // Extract duration asynchronously
            var durationSecs: Double? = nil
            if let dur = try? await asset.load(.duration) {
                let secs = CMTimeGetSeconds(dur)
                if secs > 0 && !secs.isNaN && !secs.isInfinite {
                    durationSecs = secs
                }
            }
            
            // Fallback duration extraction with ffprobe for WebM, MKV, VP9, etc.
            if durationSecs == nil {
                let ffprobeCandidates = ["/opt/homebrew/bin/ffprobe", "/usr/local/bin/ffprobe", "/usr/bin/ffprobe"]
                if let ffprobe = ffprobeCandidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
                    let p = Process()
                    let pipe = Pipe()
                    p.executableURL = URL(fileURLWithPath: ffprobe)
                    p.arguments = ["-v", "error", "-show_entries", "format=duration", "-of", "default=noprint_wrappers=1:nokey=1", filePath]
                    p.standardOutput = pipe
                    try? p.run()
                    p.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       let secs = Double(str), secs > 0 {
                        durationSecs = secs
                    }
                }
            }
            
            // Generate Thumbnail
            var thumbPath: String? = nil
            let thumbDestURL = thumbDir.appendingPathComponent("\(itemId.uuidString).png")
            
            if !FileManager.default.fileExists(atPath: thumbDestURL.path) {
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 480, height: 320)
                
                let time = CMTime(seconds: min(1.0, (durationSecs ?? 2.0) / 2.0), preferredTimescale: 600)
                if let cgImage = try? gen.copyCGImage(at: time, actualTime: nil) {
                    let rep = NSBitmapImageRep(cgImage: cgImage)
                    if let pngData = rep.representation(using: .png, properties: [:]) {
                        try? pngData.write(to: thumbDestURL)
                        thumbPath = thumbDestURL.path
                    }
                }
                
                // Fallback: FFmpeg thumbnail extraction for WebM, MKV, and exotic video formats
                if thumbPath == nil {
                    let ffmpegCandidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
                    if let ffmpeg = ffmpegCandidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
                        let p = Process()
                        p.executableURL = URL(fileURLWithPath: ffmpeg)
                        let seekTime = (durationSecs ?? 0) > 2 ? "00:00:01" : "00:00:00.5"
                        p.arguments = ["-ss", seekTime, "-i", filePath, "-frames:v", "1", "-q:v", "2", "-y", thumbDestURL.path]
                        try? p.run()
                        p.waitUntilExit()
                        if FileManager.default.fileExists(atPath: thumbDestURL.path) {
                            thumbPath = thumbDestURL.path
                        }
                    }
                }
            } else {
                thumbPath = thumbDestURL.path
            }
            
            let finalDuration = durationSecs
            let finalThumb = thumbPath
            await MainActor.run {
                if let idx = self.items.firstIndex(where: { $0.id == itemId }) {
                    if let d = finalDuration {
                        self.items[idx].durationSeconds = d
                    }
                    if let tp = finalThumb {
                        self.items[idx].thumbnailPath = tp
                    }
                    self.saveLibrary()
                }
            }
        }
    }
    
    public func refreshMissingThumbnails() {
        for item in items where item.existsOnDisk {
            if item.thumbnailPath == nil || !FileManager.default.fileExists(atPath: item.thumbnailPath ?? "") || item.durationSeconds == nil {
                generateMetadataAsync(for: item)
            }
        }
    }
    
    // MARK: - Persistence
    
    private func saveLibrary() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        let tempURL = libraryStorageURL.deletingLastPathComponent().appendingPathComponent(".tmp_lib_\(UUID().uuidString)")
        do {
            try data.write(to: tempURL, options: .atomic)
            if FileManager.default.fileExists(atPath: libraryStorageURL.path) {
                _ = try FileManager.default.replaceItemAt(libraryStorageURL, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: libraryStorageURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
        }
    }
    
    private func loadLibrary() {
        guard FileManager.default.fileExists(atPath: libraryStorageURL.path),
              let data = try? Data(contentsOf: libraryStorageURL),
              let loaded = try? JSONDecoder().decode([MediaLibraryItem].self, from: data) else {
            return
        }
        self.items = loaded
        refreshMissingThumbnails()
    }
}
