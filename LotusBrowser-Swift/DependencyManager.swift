import Foundation

// MARK: - DEPENDENCY MANAGER (CROSS-PLATFORM BINARY DISCOVERY)

public final class DependencyManager {
    public static let shared = DependencyManager()
    
    public struct Status {
        public let wireproxyURL: URL?
        public let ytdlpURL: URL?
        public let ffmpegURL: URL?
        
        public var isWireproxyAvailable: Bool { wireproxyURL != nil }
        public var isYtdlpAvailable: Bool { ytdlpURL != nil }
        public var isFfmpegAvailable: Bool { ffmpegURL != nil }
        
        public var missingList: [String] {
            var missing: [String] = []
            if !isWireproxyAvailable { missing.append("wireproxy") }
            if !isYtdlpAvailable { missing.append("yt-dlp") }
            if !isFfmpegAvailable { missing.append("ffmpeg") }
            return missing
        }
        
        public var installGuidance: String {
            guard !missingList.isEmpty else { return "" }
            return "Install missing tools via Homebrew:\nbrew install \(missingList.joined(separator: " "))"
        }
    }
    
    private let candidateDirectories: [String] = [
        "/opt/homebrew/bin",   // Apple Silicon Homebrew
        "/usr/local/bin",      // Intel Homebrew / local manual builds
        "/opt/local/bin",      // MacPorts
        "/usr/bin",
        "/bin"
    ]
    
    public func locateBinary(named name: String) -> URL? {
        let fileManager = FileManager.default
        
        // 1. Check known candidate directories
        for dir in candidateDirectories {
            let path = (dir as NSString).appendingPathComponent(name)
            if fileManager.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        
        // 2. Check system PATH environment variable
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            let pathDirs = pathEnv.components(separatedBy: ":")
            for dir in pathDirs where !dir.isEmpty {
                let path = (dir as NSString).appendingPathComponent(name)
                if fileManager.isExecutableFile(atPath: path) {
                    return URL(fileURLWithPath: path)
                }
            }
        }
        
        return nil
    }
    
    public func checkStatus() -> Status {
        Status(
            wireproxyURL: locateBinary(named: "wireproxy"),
            ytdlpURL: locateBinary(named: "yt-dlp"),
            ffmpegURL: locateBinary(named: "ffmpeg")
        )
    }
}
