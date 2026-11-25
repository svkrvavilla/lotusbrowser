import Foundation
import Combine

// MARK: - HARDENED MULTI-TUNNEL CHUNK ACCELERATION ENGINE
// Implements verified range probe, untrusted filename sanitization,
// non-destructive unique file naming, atomic temporary assembly,
// ETag representation consistency, bounded retries with backoff,
// strict routing policy enforcement, and race-free cancellation.

public struct FileChunk: Sendable, Hashable {
    public let index: Int
    public let startByte: Int64
    public let endByte: Int64
    public var size: Int64 { endByte - startByte + 1 }
}

public struct ProbeResult: Sendable {
    public let supportsRanges: Bool
    public let contentLength: Int64
    public let effectiveURL: String
    public let suggestedFilename: String
    public let etag: String?
    public let lastModified: String?
}

public final class MultiTunnelChunkDownloader: @unchecked Sendable {
    public static let shared = MultiTunnelChunkDownloader()
    
    private let lock = NSLock()
    private var activeSessions: [String: MultiDownloadSession] = [:] // Task ID -> Session
    
    private init() {}
    
    // MARK: - Filename Sanitization & Safe Destination Resolution
    
    public static func sanitizeFilename(_ rawName: String, fallback: String = "downloaded_file") -> String {
        var clean = rawName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Remove control characters
        clean = clean.components(separatedBy: .controlCharacters).joined()
        
        // Reject and neutralize directory traversal components
        while clean.contains("..") {
            clean = clean.replacingOccurrences(of: "..", with: "_")
        }
        
        // Strip leading dots to prevent creating hidden Unix files unintentionally
        while clean.hasPrefix(".") {
            clean.removeFirst()
        }
        
        clean = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { clean = fallback }
        
        // Truncate overly long names while preserving extension
        if clean.utf8.count > 240 {
            let ns = clean as NSString
            let ext = ns.pathExtension
            let base = ns.deletingPathExtension
            let trimmedBase = String(base.prefix(180))
            clean = ext.isEmpty ? trimmedBase : "\(trimmedBase).\(ext)"
        }
        return clean
    }
    
    public static func resolveSafeDestination(saveFolder: String, filename: String) -> URL {
        let saveDirURL = URL(fileURLWithPath: saveFolder).standardizedFileURL
        try? FileManager.default.createDirectory(at: saveDirURL, withIntermediateDirectories: true)
        
        let cleanName = sanitizeFilename(filename)
        var targetURL = saveDirURL.appendingPathComponent(cleanName).standardizedFileURL
        
        // Verify path stays strictly within saveFolder
        if !targetURL.path.hasPrefix(saveDirURL.path) {
            targetURL = saveDirURL.appendingPathComponent("safe_\(UUID().uuidString.prefix(8)).dat")
        }
        
        // Never silently overwrite: pick unique numbered name if destination exists
        let fm = FileManager.default
        if fm.fileExists(atPath: targetURL.path) {
            let baseName = targetURL.deletingPathExtension().lastPathComponent
            let ext = targetURL.pathExtension
            var counter = 1
            while fm.fileExists(atPath: targetURL.path) && counter < 1000 {
                let newName = ext.isEmpty ? "\(baseName) (\(counter))" : "\(baseName) (\(counter)).\(ext)"
                targetURL = saveDirURL.appendingPathComponent(newName).standardizedFileURL
                counter += 1
            }
        }
        return targetURL
    }
    
    // MARK: - 1. Verified Range Probe (GET Range: bytes=0-0)
    
    public static func probeURL(_ urlString: String, proxyPort: Int = 0) async -> ProbeResult {
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let tempDir = FileManager.default.temporaryDirectory
                let headersFile = tempDir.appendingPathComponent("probe_hdr_\(UUID().uuidString).txt")
                
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                
                // Perform a small range probe: requests bytes=0-0, follows redirects (-L),
                // writes headers (-D), discards body (-o /dev/null), outputs effective URL & HTTP code
                var args = [
                    "-sL",
                    "-m", "8",
                    "-r", "0-0",
                    "-D", headersFile.path,
                    "-o", "/dev/null",
                    "-w", "%{url_effective}\n%{http_code}\n"
                ]
                if proxyPort > 0 {
                    args += ["--socks5-hostname", "127.0.0.1:\(proxyPort)"]
                }
                args.append(urlString)
                proc.arguments = args
                
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = nil
                
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    
                    let stdoutData = pipe.fileHandleForReading.readDataToEndOfFile()
                    let stdoutStr = String(data: stdoutData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let stdoutLines = stdoutStr.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                    
                    let effectiveURL = stdoutLines.first ?? urlString
                    let httpCode = stdoutLines.count >= 2 ? (Int(stdoutLines[1]) ?? 0) : 0
                    
                    let headerData = (try? Data(contentsOf: headersFile)) ?? Data()
                    try? FileManager.default.removeItem(at: headersFile)
                    let headerString = String(data: headerData, encoding: .utf8) ?? ""
                    
                    // Parse only the FINAL response headers block (separated by \r\n\r\n or \n\n on redirect hops)
                    let blocks = headerString.components(separatedBy: "\r\n\r\n").flatMap { $0.components(separatedBy: "\n\n") }
                    let finalHeaderBlock = blocks.last(where: { $0.contains("HTTP/") }) ?? headerString
                    
                    var contentLength: Int64 = 0
                    var supportsRanges = false
                    var filename = ""
                    var etag: String? = nil
                    var lastModified: String? = nil
                    
                    // Byte-range support requires HTTP 206 Partial Content
                    if httpCode == 206 {
                        supportsRanges = true
                    }
                    
                    for rawLine in finalHeaderBlock.components(separatedBy: "\n") {
                        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        let lower = trimmed.lowercased()
                        
                        // Content-Range: bytes 0-0/123456
                        if lower.hasPrefix("content-range:") {
                            if let slash = trimmed.firstIndex(of: "/") {
                                let totalStr = String(trimmed[trimmed.index(after: slash)...]).trimmingCharacters(in: .whitespaces)
                                if let total = Int64(totalStr), total > 0 {
                                    contentLength = total
                                    supportsRanges = true
                                }
                            }
                        }
                        
                        if lower.hasPrefix("content-length:") && contentLength == 0 {
                            let parts = lower.components(separatedBy: ":")
                            if parts.count >= 2, let len = Int64(parts[1].trimmingCharacters(in: .whitespaces)) {
                                if httpCode == 200 {
                                    contentLength = len
                                }
                            }
                        }
                        
                        if lower.hasPrefix("etag:") {
                            let parts = trimmed.components(separatedBy: ":")
                            if parts.count >= 2 {
                                etag = parts.dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
                            }
                        }
                        
                        if lower.hasPrefix("last-modified:") {
                            let parts = trimmed.components(separatedBy: ":")
                            if parts.count >= 2 {
                                lastModified = parts.dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
                            }
                        }
                        
                        if lower.contains("content-disposition:") && lower.contains("filename=") {
                            if let start = trimmed.range(of: "filename=") {
                                var raw = String(trimmed[start.upperBound...])
                                raw = raw.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespaces)
                                if let semicolon = raw.firstIndex(of: ";") {
                                    raw = String(raw[..<semicolon])
                                }
                                if !raw.isEmpty {
                                    filename = sanitizeFilename(raw)
                                }
                            }
                        }
                    }
                    
                    if filename.isEmpty {
                        if let parsed = URL(string: effectiveURL) {
                            let last = parsed.lastPathComponent
                            if !last.isEmpty && last != "/" && last.contains(".") {
                                filename = sanitizeFilename(last)
                            }
                        }
                    }
                    if filename.isEmpty {
                        filename = "downloaded_file"
                    }
                    
                    continuation.resume(returning: ProbeResult(
                        supportsRanges: supportsRanges && contentLength > 0,
                        contentLength: contentLength,
                        effectiveURL: effectiveURL,
                        suggestedFilename: filename,
                        etag: etag,
                        lastModified: lastModified
                    ))
                } catch {
                    try? FileManager.default.removeItem(at: headersFile)
                    continuation.resume(returning: ProbeResult(
                        supportsRanges: false,
                        contentLength: 0,
                        effectiveURL: urlString,
                        suggestedFilename: "downloaded_file",
                        etag: nil,
                        lastModified: nil
                    ))
                }
            }
        }
    }
    
    // MARK: - 2. Parallel Multi-Tunnel Download Session
    
    public func startDownload(
        task: DownloadTask,
        probe: ProbeResult,
        tunnels: [ActiveTunnel],
        saveFolder: String,
        requireProtected: Bool = false,
        attemptId: UUID = UUID(),
        onFinished: @escaping @Sendable (Bool, String?) -> Void
    ) {
        let session = MultiDownloadSession(
            task: task,
            probe: probe,
            tunnels: tunnels,
            saveFolder: saveFolder,
            requireProtected: requireProtected,
            attemptId: attemptId,
            onFinished: { [weak self] success, error in
                self?.lock.lock()
                self?.activeSessions.removeValue(forKey: task.id)
                self?.lock.unlock()
                onFinished(success, error)
            }
        )
        
        lock.lock()
        activeSessions[task.id] = session
        lock.unlock()
        
        task.onCancel = { [weak session] in
            session?.cancel()
        }
        
        session.start()
    }
    
    public func cancel(taskId: String) {
        lock.lock()
        let session = activeSessions.removeValue(forKey: taskId)
        lock.unlock()
        session?.cancel()
    }
}

// MARK: - SESSION IMPLEMENTATION

final class MultiDownloadSession: @unchecked Sendable {
    let task: DownloadTask
    let probe: ProbeResult
    let tunnels: [ActiveTunnel]
    let saveFolder: String
    let requireProtected: Bool
    let attemptId: UUID
    let onFinished: @Sendable (Bool, String?) -> Void
    
    private let scratchDir: URL
    private let lock = NSLock()
    private var isCancelled = false
    private var hasCompletedCallback = false
    private var activeProcesses: [Int: Process] = [:] // Chunk index -> Process
    private var completedChunks = Set<Int>()
    private var timer: Timer?
    private var lastBytesSample: Int64 = 0
    private var lastSampleTime = Date()
    
    init(
        task: DownloadTask,
        probe: ProbeResult,
        tunnels: [ActiveTunnel],
        saveFolder: String,
        requireProtected: Bool = false,
        attemptId: UUID = UUID(),
        onFinished: @escaping @Sendable (Bool, String?) -> Void
    ) {
        self.task = task
        self.probe = probe
        self.tunnels = tunnels
        self.saveFolder = saveFolder
        self.requireProtected = requireProtected
        self.attemptId = attemptId
        self.onFinished = onFinished
        
        let tempBase = FileManager.default.temporaryDirectory
        self.scratchDir = tempBase.appendingPathComponent("lotus_chunks_\(task.id)_\(attemptId.uuidString.prefix(8))", isDirectory: true)
    }
    
    func start() {
        lock.lock()
        if isCancelled || task.status == .cancelled {
            lock.unlock()
            finishOnce(success: false, error: "Task cancelled before starting")
            return
        }
        lock.unlock()
        
        // Enforce routing policy: If protected mode is required, direct (empty tunnels) is strictly rejected
        if requireProtected && tunnels.isEmpty {
            finishOnce(success: false, error: "Protected connection policy active: no verified tunnel available")
            return
        }
        
        try? FileManager.default.createDirectory(at: scratchDir, withIntermediateDirectories: true)
        
        // Resolve safe output destination path
        let finalDestURL = MultiTunnelChunkDownloader.resolveSafeDestination(
            saveFolder: saveFolder,
            filename: probe.suggestedFilename
        )
        
        let totalBytes = probe.contentLength
        let tunnelCount = max(1, tunnels.count)
        
        // Divide into chunks so all tunnels participate with multiple chunks:
        let desiredChunks = max(4, tunnelCount * 2)
        let computedSize = totalBytes / Int64(desiredChunks)
        let chunkTargetSize: Int64
        if totalBytes < 512 * 1024 {
            chunkTargetSize = max(512, computedSize)
        } else if totalBytes < 16 * 1024 * 1024 {
            chunkTargetSize = max(64 * 1024, min(2 * 1024 * 1024, computedSize))
        } else {
            chunkTargetSize = max(2 * 1024 * 1024, min(16 * 1024 * 1024, totalBytes / Int64(tunnelCount * 4)))
        }
        
        var chunks: [FileChunk] = []
        var offset: Int64 = 0
        var idx = 0
        while offset < totalBytes {
            let end = min(totalBytes - 1, offset + chunkTargetSize - 1)
            chunks.append(FileChunk(index: idx, startByte: offset, endByte: end))
            offset = end + 1
            idx += 1
        }
        
        let flags = tunnels.map { ConnectionManager.resolveCountry(from: $0.confName).flag }.joined(separator: " ")
        let bondedLabel = tunnels.isEmpty ? "Direct Download" : "Bonded: \(tunnels.count) Tunnels (\(flags))"
        
        Task { @MainActor in
            guard self.task.status != .cancelled else { return }
            self.task.tunnelLabel = bondedLabel
            self.task.totalSize = self.formatBytes(totalBytes)
            self.task.filename = finalDestURL.lastPathComponent
            self.task.savedPath = finalDestURL.path
            self.task.status = .downloading
        }
        
        DispatchQueue.main.async { [weak self] in
            self?.timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.updateProgressMetrics(totalBytes: totalBytes)
            }
        }
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            self.executeChunkPool(chunks: chunks, finalURL: finalDestURL)
        }
    }
    
    private func executeChunkPool(chunks: [FileChunk], finalURL: URL) {
        let maxConcurrent = min(8, max(2, tunnels.count * 2))
        let queueLock = NSLock()
        var remaining = chunks
        var retriesByChunk: [Int: Int] = [:]
        var fatalError: String? = nil
        let group = DispatchGroup()
        
        for _ in 0..<maxConcurrent {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else {
                    group.leave()
                    return
                }
                
                while true {
                    queueLock.lock()
                    if self.isCancelled || remaining.isEmpty || fatalError != nil {
                        queueLock.unlock()
                        break
                    }
                    let chunk = remaining.removeFirst()
                    let currentRetries = retriesByChunk[chunk.index, default: 0]
                    queueLock.unlock()
                    
                    // Assign tunnel in round-robin based on chunk index, rotating on retries
                    let tunnelPort: Int
                    if !self.tunnels.isEmpty {
                        let tunnel = self.tunnels[(chunk.index + currentRetries) % self.tunnels.count]
                        tunnelPort = tunnel.port
                    } else {
                        tunnelPort = 0
                    }
                    
                    let success = self.downloadSingleChunk(chunk: chunk, port: tunnelPort)
                    if success {
                        self.lock.lock()
                        self.completedChunks.insert(chunk.index)
                        self.lock.unlock()
                    } else {
                        queueLock.lock()
                        if !self.isCancelled {
                            let nextRetries = currentRetries + 1
                            retriesByChunk[chunk.index] = nextRetries
                            if nextRetries <= 3 {
                                remaining.append(chunk) // Requeue bounded retry
                            } else {
                                fatalError = "Chunk \(chunk.index) failed after 3 attempts"
                            }
                        }
                        queueLock.unlock()
                        usleep(150_000 * useconds_t(currentRetries + 1)) // Exponential backoff
                    }
                }
                group.leave()
            }
        }
        
        group.wait()
        
        DispatchQueue.main.async { [weak self] in
            self?.timer?.invalidate()
            self?.timer = nil
        }
        
        lock.lock()
        let cancelled = self.isCancelled
        let allCompleted = self.completedChunks.count == chunks.count
        lock.unlock()
        
        if cancelled {
            cleanup()
            finishOnce(success: false, error: "Download cancelled")
            return
        }
        
        if let err = fatalError {
            cleanup()
            finishOnce(success: false, error: err)
            return
        }
        
        if allCompleted {
            assembleAndPublishFinalFile(chunks: chunks, finalDestinationURL: finalURL)
        } else {
            cleanup()
            finishOnce(success: false, error: "Download incomplete")
        }
    }
    
    private func downloadSingleChunk(chunk: FileChunk, port: Int) -> Bool {
        let chunkURL = scratchDir.appendingPathComponent("part_\(chunk.index).part")
        let chunkHeaderURL = scratchDir.appendingPathComponent("part_\(chunk.index).hdr")
        
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        
        var args = [
            "-sL",
            "-m", "90",
            "-D", chunkHeaderURL.path,
            "-r", "\(chunk.startByte)-\(chunk.endByte)",
            "-o", chunkURL.path
        ]
        if port > 0 {
            args += ["--socks5-hostname", "127.0.0.1:\(port)"]
        }
        args.append(probe.effectiveURL)
        proc.arguments = args
        
        lock.lock()
        if isCancelled {
            lock.unlock()
            return false
        }
        activeProcesses[chunk.index] = proc
        lock.unlock()
        
        do {
            try proc.run()
            proc.waitUntilExit()
            
            lock.lock()
            activeProcesses.removeValue(forKey: chunk.index)
            lock.unlock()
            
            if proc.terminationStatus == 0 {
                // 1. Verify file size on disk matches expected chunk range
                let downloadedSize = (try? FileManager.default.attributesOfItem(atPath: chunkURL.path)[.size] as? Int64) ?? 0
                guard downloadedSize == chunk.size else {
                    try? FileManager.default.removeItem(at: chunkURL)
                    try? FileManager.default.removeItem(at: chunkHeaderURL)
                    return false
                }
                
                // 2. Verify HTTP response status from chunk headers
                let headerData = (try? Data(contentsOf: chunkHeaderURL)) ?? Data()
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                let blocks = headerStr.components(separatedBy: "\r\n\r\n").flatMap { $0.components(separatedBy: "\n\n") }
                let finalBlock = blocks.last(where: { $0.contains("HTTP/") }) ?? headerStr
                
                // For chunked range requests, server MUST return HTTP 206 Partial Content.
                // An HTTP 200 response indicates range requests were ignored and whole file was sent.
                let statusLine = finalBlock.components(separatedBy: "\n").first(where: { $0.hasPrefix("HTTP/") }) ?? ""
                let is206 = statusLine.contains(" 206 ") || statusLine.hasSuffix(" 206")
                guard is206 else {
                    try? FileManager.default.removeItem(at: chunkURL)
                    try? FileManager.default.removeItem(at: chunkHeaderURL)
                    return false
                }
                
                // 3. Verify Content-Range header matches chunk start & end
                var verifiedRange = false
                for line in finalBlock.components(separatedBy: "\n") {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.lowercased().hasPrefix("content-range:") {
                        let val = trimmed.dropFirst("content-range:".count).trimmingCharacters(in: .whitespaces)
                        if val.lowercased().hasPrefix("bytes ") {
                            let rangeStr = val.dropFirst("bytes ".count).trimmingCharacters(in: .whitespaces)
                            let slashParts = rangeStr.components(separatedBy: "/")
                            if let byteRange = slashParts.first {
                                let dashParts = byteRange.components(separatedBy: "-")
                                if dashParts.count == 2,
                                   let s = Int64(dashParts[0].trimmingCharacters(in: .whitespaces)),
                                   let e = Int64(dashParts[1].trimmingCharacters(in: .whitespaces)) {
                                    if s == chunk.startByte && e == chunk.endByte {
                                        verifiedRange = true
                                    }
                                }
                            }
                        }
                    }
                }
                guard verifiedRange else {
                    try? FileManager.default.removeItem(at: chunkURL)
                    try? FileManager.default.removeItem(at: chunkHeaderURL)
                    return false
                }
                
                // 4. Verify ETag consistency across chunks if available
                if let expectedEtag = probe.etag {
                    for rawLine in finalBlock.components(separatedBy: "\n") {
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        let lower = line.lowercased()
                        if lower.hasPrefix("etag:") {
                            let etagParts = line.components(separatedBy: ":")
                            if etagParts.count >= 2 {
                                let chunkEtag = etagParts.dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespacesAndNewlines)
                                if chunkEtag != expectedEtag {
                                    // Resource changed mid-download on the server!
                                    try? FileManager.default.removeItem(at: chunkURL)
                                    try? FileManager.default.removeItem(at: chunkHeaderURL)
                                    return false
                                }
                            }
                        }
                    }
                }
                
                try? FileManager.default.removeItem(at: chunkHeaderURL)
                return true
            }
        } catch {
            lock.lock()
            activeProcesses.removeValue(forKey: chunk.index)
            lock.unlock()
        }
        
        try? FileManager.default.removeItem(at: chunkURL)
        try? FileManager.default.removeItem(at: chunkHeaderURL)
        return false
    }
    
    private func updateProgressMetrics(totalBytes: Int64) {
        guard totalBytes > 0 else { return }
        
        var currentDownloaded: Int64 = 0
        if let contents = try? FileManager.default.contentsOfDirectory(at: scratchDir, includingPropertiesForKeys: [.fileSizeKey]) {
            for file in contents where file.pathExtension == "part" {
                if let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    currentDownloaded += Int64(size)
                }
            }
        }
        
        let now = Date()
        let elapsed = now.timeIntervalSince(lastSampleTime)
        var speedStr = task.speed
        var etaStr = task.eta
        
        if elapsed >= 0.5 {
            let bytesDiff = max(0, currentDownloaded - lastBytesSample)
            let speedBytesPerSec = Double(bytesDiff) / elapsed
            speedStr = formatSpeed(speedBytesPerSec)
            
            let remaining = max(0, totalBytes - currentDownloaded)
            if speedBytesPerSec > 1024 {
                let secsRemaining = Int(Double(remaining) / speedBytesPerSec)
                let mins = secsRemaining / 60
                let secs = secsRemaining % 60
                etaStr = String(format: "%02d:%02d", mins, secs)
            }
            
            lastBytesSample = currentDownloaded
            lastSampleTime = now
        }
        
        let pct = min(99.0, (Double(currentDownloaded) / Double(totalBytes)) * 100.0)
        
        Task { @MainActor in
            guard self.task.status != .cancelled else { return }
            self.task.percent = pct
            self.task.speed = speedStr
            self.task.eta = etaStr
        }
    }
    
    // Assemble into an atomic temporary file on the destination volume, then publish atomically
    private func assembleAndPublishFinalFile(chunks: [FileChunk], finalDestinationURL: URL) {
        lock.lock()
        if isCancelled || task.status == .cancelled {
            lock.unlock()
            cleanup()
            finishOnce(success: false, error: "Download cancelled")
            return
        }
        lock.unlock()
        
        let saveDirURL = finalDestinationURL.deletingLastPathComponent()
        let tempAssemblyURL = saveDirURL.appendingPathComponent(".tmp_assembly_\(task.id)_\(UUID().uuidString)")
        
        FileManager.default.createFile(atPath: tempAssemblyURL.path, contents: nil)
        
        guard let writer = try? FileHandle(forWritingTo: tempAssemblyURL) else {
            cleanup()
            finishOnce(success: false, error: "Failed to open temporary file for assembly: \(tempAssemblyURL.path)")
            return
        }
        
        let sortedChunks = chunks.sorted(by: { $0.index < $1.index })
        for chunk in sortedChunks {
            lock.lock()
            if isCancelled || task.status == .cancelled {
                lock.unlock()
                try? writer.close()
                try? FileManager.default.removeItem(at: tempAssemblyURL)
                cleanup()
                finishOnce(success: false, error: "Download cancelled during assembly")
                return
            }
            lock.unlock()
            
            let partURL = scratchDir.appendingPathComponent("part_\(chunk.index).part")
            guard let reader = try? FileHandle(forReadingFrom: partURL) else {
                try? writer.close()
                try? FileManager.default.removeItem(at: tempAssemblyURL)
                cleanup()
                finishOnce(success: false, error: "Missing chunk part_\(chunk.index).part during assembly")
                return
            }
            
            while true {
                let data = reader.readData(ofLength: 1024 * 1024)
                if data.isEmpty { break }
                writer.write(data)
            }
            try? reader.close()
        }
        
        try? writer.close()
        
        // Final pre-publication cancellation check
        lock.lock()
        if isCancelled || task.status == .cancelled {
            lock.unlock()
            try? FileManager.default.removeItem(at: tempAssemblyURL)
            cleanup()
            finishOnce(success: false, error: "Download cancelled before publication")
            return
        }
        lock.unlock()
        
        // Verify size
        let assembledSize = (try? FileManager.default.attributesOfItem(atPath: tempAssemblyURL.path)[.size] as? Int64) ?? 0
        guard assembledSize == probe.contentLength else {
            try? FileManager.default.removeItem(at: tempAssemblyURL)
            cleanup()
            finishOnce(success: false, error: "Assembled file size mismatch: got \(assembledSize), expected \(probe.contentLength)")
            return
        }
        
        // Non-destructive destination guarantee: pick unique name if destination exists now
        var targetURL = finalDestinationURL
        let fm = FileManager.default
        if fm.fileExists(atPath: targetURL.path) {
            let baseName = targetURL.deletingPathExtension().lastPathComponent
            let ext = targetURL.pathExtension
            var counter = 1
            while fm.fileExists(atPath: targetURL.path) && counter < 1000 {
                let newName = ext.isEmpty ? "\(baseName) (\(counter))" : "\(baseName) (\(counter)).\(ext)"
                targetURL = targetURL.deletingLastPathComponent().appendingPathComponent(newName).standardizedFileURL
                counter += 1
            }
        }
        
        // Atomic publication
        do {
            try fm.moveItem(at: tempAssemblyURL, to: targetURL)
            cleanup()
            
            Task { @MainActor in
                guard self.task.status != .cancelled else { return }
                self.task.savedPath = targetURL.path
                self.task.filename = targetURL.lastPathComponent
                self.task.percent = 100.0
                self.task.status = .completed
                self.task.speed = "0 KB/s"
                self.task.eta = "Done"
            }
            finishOnce(success: true, error: nil)
        } catch {
            try? fm.removeItem(at: tempAssemblyURL)
            cleanup()
            finishOnce(success: false, error: "Atomic publish failure: \(error.localizedDescription)")
        }
    }
    
    func cancel() {
        lock.lock()
        isCancelled = true
        let procs = Array(activeProcesses.values)
        activeProcesses.removeAll()
        lock.unlock()
        
        for proc in procs {
            proc.terminate()
        }
        // Wait for workers to stop before removing files
        for proc in procs {
            proc.waitUntilExit()
        }
        
        cleanup()
        self.task.status = .cancelled
        finishOnce(success: false, error: "Download cancelled")
    }
    
    private func finishOnce(success: Bool, error: String?) {
        lock.lock()
        guard !hasCompletedCallback else {
            lock.unlock()
            return
        }
        hasCompletedCallback = true
        lock.unlock()
        onFinished(success, error)
    }
    
    private func cleanup() {
        try? FileManager.default.removeItem(at: scratchDir)
    }
    
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useAll]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
    
    private func formatSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1024 * 1024 {
            return String(format: "%.1f MB/s", bytesPerSec / (1024 * 1024))
        } else {
            return String(format: "%.0f KB/s", bytesPerSec / 1024)
        }
    }
}
