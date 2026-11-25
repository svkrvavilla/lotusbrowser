import Foundation
import Combine
import Darwin

// MARK: - POSITIONAL ZERO-MERGE CHUNK ACCELERATION ENGINE (OPTION C)
// Eliminates secondary file assembly overhead by preallocating the target
// file with ftruncate and writing parallel chunk streams directly into their
// target offsets via Darwin pwrite. Supports reliable pause, verified resume,
// atomic publication, and multi-tunnel SOCKS5 distribution.

public struct PositionalChunk: Codable, Sendable, Hashable {
    public let index: Int
    public let startByte: Int64
    public let endByte: Int64
    public var writtenBytes: Int64
    public var isCompleted: Bool
    
    public init(index: Int, startByte: Int64, endByte: Int64, writtenBytes: Int64 = 0, isCompleted: Bool = false) {
        self.index = index
        self.startByte = startByte
        self.endByte = endByte
        self.writtenBytes = writtenBytes
        self.isCompleted = isCompleted
    }
    
    public var totalBytes: Int64 { endByte - startByte + 1 }
    public var remainingBytes: Int64 { max(0, totalBytes - writtenBytes) }
    public var currentOffset: Int64 { startByte + writtenBytes }
}

public struct PositionalCheckpoint: Codable, Sendable {
    public static let currentSchemaVersion = 1
    
    public let schemaVersion: Int
    public let taskId: String
    public let url: String
    public let totalLength: Int64
    public let etag: String?
    public let lastModified: String?
    public let tempFilePath: String
    public let finalDestinationPath: String
    public var chunks: [PositionalChunk]
    public let createdAt: Date
    public var updatedAt: Date
    
    public init(
        schemaVersion: Int = PositionalCheckpoint.currentSchemaVersion,
        taskId: String,
        url: String,
        totalLength: Int64,
        etag: String?,
        lastModified: String?,
        tempFilePath: String,
        finalDestinationPath: String,
        chunks: [PositionalChunk],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.taskId = taskId
        self.url = url
        self.totalLength = totalLength
        self.etag = etag
        self.lastModified = lastModified
        self.tempFilePath = tempFilePath
        self.finalDestinationPath = finalDestinationPath
        self.chunks = chunks
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
    
    public var totalWrittenBytes: Int64 {
        chunks.reduce(0) { $0 + $1.writtenBytes }
    }
    
    public var isAllCompleted: Bool {
        !chunks.isEmpty && chunks.allSatisfy { $0.isCompleted }
    }
    
    /// Strict checkpoint validation conforming to RFC 9110 / RFC 7232
    /// Never resume on length equality alone without a matching strong resource validator.
    public static func validate(
        checkpoint: PositionalCheckpoint,
        probe: ProbeResult,
        expectedStagingURL: URL,
        saveDirURL: URL
    ) -> (isValid: Bool, reason: String?) {
        guard checkpoint.schemaVersion == currentSchemaVersion else {
            return (false, "Incompatible checkpoint schema version (\(checkpoint.schemaVersion), expected \(currentSchemaVersion))")
        }
        
        guard checkpoint.totalLength > 0 && checkpoint.totalLength == probe.contentLength else {
            return (false, "Resource length mismatch: checkpoint=\(checkpoint.totalLength), server=\(probe.contentLength)")
        }
        
        // Normalize URLs for comparison
        let normalizedCheckpointURL = checkpoint.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedProbeURL = probe.effectiveURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedCheckpointURL == normalizedProbeURL else {
            return (false, "Effective URL changed: checkpoint=\(checkpoint.url), server=\(probe.effectiveURL)")
        }
        
        // Strong resource validator verification
        // A strong ETag does not start with W/. If weak or absent, fallback to Last-Modified.
        // If neither is present, identity cannot be established across distinct connections.
        let hasStrongEtag = (probe.etag != nil && !probe.etag!.hasPrefix("W/"))
        if hasStrongEtag {
            guard let savedEtag = checkpoint.etag, savedEtag == probe.etag else {
                return (false, "Server ETag validator changed or missing in checkpoint (server=\(probe.etag ?? "none"), saved=\(checkpoint.etag ?? "none"))")
            }
        } else if let serverLM = probe.lastModified, !serverLM.isEmpty {
            guard let savedLM = checkpoint.lastModified, savedLM == serverLM else {
                return (false, "Server Last-Modified validator changed or missing in checkpoint (server=\(serverLM), saved=\(checkpoint.lastModified ?? "none"))")
            }
        } else {
            return (false, "Server provides no strong validator (ETag or Last-Modified); safe resume impossible")
        }
        
        // Staging file path safety (prevent path traversal / external path injection)
        let standardizedStagingPath = URL(fileURLWithPath: checkpoint.tempFilePath).standardizedFileURL.path
        let expectedPath = expectedStagingURL.standardizedFileURL.path
        guard standardizedStagingPath == expectedPath else {
            return (false, "Checkpoint staging path tampering detected (\(checkpoint.tempFilePath) != \(expectedPath))")
        }
        
        // Verify path stays within save directory
        guard standardizedStagingPath.hasPrefix(saveDirURL.standardizedFileURL.path) else {
            return (false, "Checkpoint staging path outside designated destination directory")
        }
        
        // Verify preallocated staging file on disk
        let fm = FileManager.default
        guard fm.fileExists(atPath: expectedPath) else {
            return (false, "Staging file does not exist on disk at \(expectedPath)")
        }
        
        let actualSize = (try? fm.attributesOfItem(atPath: expectedPath)[.size] as? Int64) ?? -1
        guard actualSize == checkpoint.totalLength else {
            return (false, "Staging file size on disk (\(actualSize)) does not match expected total length (\(checkpoint.totalLength))")
        }
        
        // Verify chunk partition integrity
        guard !checkpoint.chunks.isEmpty else {
            return (false, "Checkpoint contains empty chunk list")
        }
        
        let sorted = checkpoint.chunks.sorted(by: { $0.startByte < $1.startByte })
        guard sorted.first?.startByte == 0 else {
            return (false, "First chunk does not start at byte 0")
        }
        guard sorted.last?.endByte == checkpoint.totalLength - 1 else {
            return (false, "Final chunk does not end at byte \(checkpoint.totalLength - 1)")
        }
        
        var totalWritten: Int64 = 0
        for i in 0..<sorted.count {
            let ch = sorted[i]
            guard ch.startByte <= ch.endByte else {
                return (false, "Corrupt chunk [\(ch.startByte)-\(ch.endByte)] (start > end)")
            }
            guard ch.writtenBytes >= 0 && ch.writtenBytes <= ch.totalBytes else {
                return (false, "Chunk \(ch.index) written bytes out of bounds (\(ch.writtenBytes) / \(ch.totalBytes))")
            }
            if ch.isCompleted && ch.writtenBytes != ch.totalBytes {
                return (false, "Chunk \(ch.index) marked completed but written bytes (\(ch.writtenBytes)) != total bytes (\(ch.totalBytes))")
            }
            totalWritten += ch.writtenBytes
            
            if i + 1 < sorted.count {
                let next = sorted[i + 1]
                guard next.startByte == ch.endByte + 1 else {
                    return (false, "Gap or overlap between chunks: [\(ch.startByte)-\(ch.endByte)] and [\(next.startByte)-\(next.endByte)]")
                }
            }
        }
        
        guard totalWritten <= checkpoint.totalLength else {
            return (false, "Total written bytes (\(totalWritten)) exceeds total length (\(checkpoint.totalLength))")
        }
        
        return (true, nil)
    }
}

public final class PositionalChunkDownloader: @unchecked Sendable {
    public static let shared = PositionalChunkDownloader()
    
    private let lock = NSLock()
    private var activeSessions: [String: PositionalDownloadSession] = [:]
    
    private init() {}
    
    public func startDownload(
        task: DownloadTask,
        probe: ProbeResult,
        tunnels: [ActiveTunnel],
        saveFolder: String,
        requireProtected: Bool = false,
        attemptId: UUID = UUID(),
        onFinished: @escaping @Sendable (Bool, String?) -> Void
    ) {
        let session = PositionalDownloadSession(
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
    
    public func pause(taskId: String) {
        lock.lock()
        let session = activeSessions[taskId]
        lock.unlock()
        session?.pause()
    }
    
    public func cancel(taskId: String) {
        lock.lock()
        let session = activeSessions.removeValue(forKey: taskId)
        lock.unlock()
        session?.cancel()
    }
    
    public func hasActiveSession(taskId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeSessions[taskId] != nil
    }
}

// MARK: - POSITIONAL DOWNLOAD SESSION IMPLEMENTATION

public final class PositionalDownloadSession: @unchecked Sendable {
    public let task: DownloadTask
    public let probe: ProbeResult
    public let tunnels: [ActiveTunnel]
    public let saveFolder: String
    public let requireProtected: Bool
    public let attemptId: UUID
    public let onFinished: @Sendable (Bool, String?) -> Void
    
    private let lock = NSLock()
    private var isCancelled = false
    private var isPaused = false
    private var hasCompletedCallback = false
    private var activeProcesses: [Int: Process] = [:]
    private var fileDescriptor: Int32 = -1
    
    private var chunks: [PositionalChunk] = []
    private var tempFileURL: URL
    private var checkpointURL: URL
    private var finalDestinationURL: URL
    private let scratchDir: URL
    
    private var timer: Timer?
    private var lastBytesSample: Int64 = 0
    private var lastSampleTime = Date()
    
    public init(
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
        
        let saveDirURL = URL(fileURLWithPath: saveFolder).standardizedFileURL
        try? FileManager.default.createDirectory(at: saveDirURL, withIntermediateDirectories: true)
        
        // Resolve final destination URL safely
        self.finalDestinationURL = MultiTunnelChunkDownloader.resolveSafeDestination(
            saveFolder: saveFolder,
            filename: probe.suggestedFilename
        )
        
        // Safe staging file on the target volume to guarantee atomic rename
        let safePrefix = MultiTunnelChunkDownloader.sanitizeFilename(task.id)
        let tempName = ".tmp_poswrite_\(safePrefix)"
        self.tempFileURL = saveDirURL.appendingPathComponent(tempName)
        self.checkpointURL = saveDirURL.appendingPathComponent("\(tempName).checkpoint")
        
        let tempBase = FileManager.default.temporaryDirectory
        self.scratchDir = tempBase.appendingPathComponent("lotus_scratch_\(safePrefix)_\(attemptId.uuidString.prefix(6))", isDirectory: true)
    }
    
    public func start() {
        lock.lock()
        if isCancelled || task.status == .cancelled {
            lock.unlock()
            finishOnce(success: false, error: "Task cancelled before starting")
            return
        }
        lock.unlock()
        
        if requireProtected && tunnels.isEmpty {
            finishOnce(success: false, error: "Protected connection policy active: no verified tunnel available")
            return
        }
        
        try? FileManager.default.createDirectory(at: scratchDir, withIntermediateDirectories: true)
        
        let totalBytes = probe.contentLength
        guard totalBytes > 0 else {
            finishOnce(success: false, error: "Invalid content length for positional writes")
            return
        }
        
        // 1. Check for valid existing checkpoint for resume
        var isResume = false
        if let existing = loadCheckpoint() {
            let (isValid, reason) = PositionalCheckpoint.validate(
                checkpoint: existing,
                probe: probe,
                expectedStagingURL: tempFileURL,
                saveDirURL: URL(fileURLWithPath: saveFolder)
            )
            if isValid {
                self.chunks = existing.chunks
                isResume = true
            } else {
                NSLog("[LotusPositional] Resuming task %@ rejected: %@. Restarting safely from byte 0.", task.id, reason ?? "unknown")
                // Safely clean up stale staging and checkpoint files
                try? FileManager.default.removeItem(at: checkpointURL)
                try? FileManager.default.removeItem(at: tempFileURL)
            }
        }
        
        // 2. Fresh download partition if not resumed
        if !isResume {
            let tunnelCount = max(1, tunnels.count)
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
            
            var generated: [PositionalChunk] = []
            var offset: Int64 = 0
            var idx = 0
            while offset < totalBytes {
                let end = min(totalBytes - 1, offset + chunkTargetSize - 1)
                generated.append(PositionalChunk(index: idx, startByte: offset, endByte: end))
                offset = end + 1
                idx += 1
            }
            self.chunks = generated
        }
        
        // 3. Open temporary file with O_RDWR | O_CREAT
        let fd = Darwin.open(tempFileURL.path, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH)
        guard fd >= 0 else {
            let errCode = errno
            let errStr = (errCode == ENOSPC) ? "Disk full (ENOSPC)" : String(cString: strerror(errCode))
            finishOnce(success: false, error: "Failed to open staging file descriptor for positional write: \(errStr)")
            return
        }
        self.fileDescriptor = fd
        
        // 4. Preallocate file size upfront (POSIX ftruncate) if fresh download
        if !isResume {
            let truncRes = Darwin.ftruncate(fd, off_t(totalBytes))
            if truncRes != 0 {
                let errCode = errno
                let errStr = (errCode == ENOSPC) ? "Disk full (ENOSPC)" : String(cString: strerror(errCode))
                Darwin.close(fd)
                self.fileDescriptor = -1
                finishOnce(success: false, error: "Failed to preallocate file size \(totalBytes): \(errStr)")
                return
            }
            // Durability: Save initial checkpoint immediately upon preallocation
            _ = saveCheckpoint()
        }
        
        let flags = tunnels.map { ConnectionManager.resolveCountry(from: $0.confName).flag }.joined(separator: " ")
        let bondedLabel = tunnels.isEmpty ? "Direct Download" : "Bonded: \(tunnels.count) Tunnels (\(flags))"
        
        Task { @MainActor in
            guard self.task.status != .cancelled else { return }
            self.task.tunnelLabel = bondedLabel
            self.task.totalSize = self.formatBytes(totalBytes)
            self.task.filename = self.finalDestinationURL.lastPathComponent
            self.task.savedPath = self.finalDestinationURL.path
            self.task.status = .downloading
        }
        
        DispatchQueue.main.async { [weak self] in
            self?.timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.updateProgressMetrics(totalBytes: totalBytes)
            }
        }
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            self.executeWorkers(totalBytes: totalBytes)
        }
    }
    
    private func executeWorkers(totalBytes: Int64) {
        let maxConcurrent = min(8, max(2, tunnels.count * 2))
        let queueLock = NSLock()
        var remainingIndices = chunks.filter { !$0.isCompleted }.map { $0.index }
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
                    if self.isCancelled || self.isPaused || remainingIndices.isEmpty || fatalError != nil {
                        queueLock.unlock()
                        break
                    }
                    let chunkIdx = remainingIndices.removeFirst()
                    let currentRetries = retriesByChunk[chunkIdx, default: 0]
                    queueLock.unlock()
                    
                    let tunnelPort: Int
                    if !self.tunnels.isEmpty {
                        let tunnel = self.tunnels[(chunkIdx + currentRetries) % self.tunnels.count]
                        tunnelPort = tunnel.port
                    } else {
                        tunnelPort = 0
                    }
                    
                    let success = self.downloadSingleChunkPositional(chunkIndex: chunkIdx, port: tunnelPort)
                    if success {
                        self.lock.lock()
                        if let pos = self.chunks.firstIndex(where: { $0.index == chunkIdx }) {
                            self.chunks[pos].isCompleted = true
                        }
                        self.lock.unlock()
                        self.saveCheckpoint()
                    } else {
                        queueLock.lock()
                        if !self.isCancelled && !self.isPaused {
                            let nextRetries = currentRetries + 1
                            retriesByChunk[chunkIdx] = nextRetries
                            if nextRetries <= 3 {
                                remainingIndices.append(chunkIdx)
                            } else {
                                fatalError = "Chunk \(chunkIdx) failed after 3 attempts"
                            }
                        }
                        queueLock.unlock()
                        usleep(150_000 * useconds_t(currentRetries + 1))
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
        let paused = self.isPaused
        let allCompleted = self.chunks.allSatisfy { $0.isCompleted }
        lock.unlock()
        
        if cancelled {
            cleanupAll()
            finishOnce(success: false, error: "Download cancelled")
            return
        }
        
        if paused {
            closeFileDescriptor()
            saveCheckpoint()
            finishOnce(success: false, error: "Download paused")
            return
        }
        
        if let err = fatalError {
            cleanupAll()
            finishOnce(success: false, error: err)
            return
        }
        
        if allCompleted {
            publishFinalFile(totalBytes: totalBytes)
        } else {
            finishOnce(success: false, error: "Download incomplete")
        }
    }
    
    // MARK: - POSITIONAL STREAMING WRITER VIA Darwin pwrite
    
    private func downloadSingleChunkPositional(chunkIndex: Int, port: Int) -> Bool {
        lock.lock()
        guard let chunk = chunks.first(where: { $0.index == chunkIndex }) else {
            lock.unlock()
            return false
        }
        let fd = self.fileDescriptor
        lock.unlock()
        
        guard fd >= 0 else { return false }
        
        // Request remaining range from currentOffset to endByte
        let requestStart = chunk.currentOffset
        guard requestStart <= chunk.endByte else { return true }
        
        let chunkHeaderURL = scratchDir.appendingPathComponent("chunk_\(chunk.index).hdr")
        try? FileManager.default.removeItem(at: chunkHeaderURL)
        
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        
        var args = [
            "-sL",
            "-m", "90",
            "-D", chunkHeaderURL.path,
            "-r", "\(requestStart)-\(chunk.endByte)"
        ]
        if port > 0 {
            args += ["--socks5-hostname", "127.0.0.1:\(port)"]
        }
        args.append(probe.effectiveURL)
        proc.arguments = args
        
        let stdoutPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = nil
        
        lock.lock()
        if isCancelled || isPaused {
            lock.unlock()
            return false
        }
        activeProcesses[chunk.index] = proc
        lock.unlock()
        
        let readHandle = stdoutPipe.fileHandleForReading
        
        do {
            try proc.run()
            
            var writeOffset = requestStart
            var totalChunkBytesRead: Int64 = 0
            let expectedBytesToRead = chunk.endByte - requestStart + 1
            
            while true {
                lock.lock()
                let stopNow = self.isCancelled || self.isPaused
                lock.unlock()
                
                if stopNow {
                    proc.terminate()
                    break
                }
                
                let chunkData = readHandle.readData(ofLength: 65536)
                if chunkData.isEmpty { break } // EOF
                
                // Bounded write loop to handle partial pwrite, EINTR, and ENOSPC
                var bytesWrittenForBuffer = 0
                let bufferLength = chunkData.count
                var writeFailed = false
                var writeErrorMsg: String? = nil
                
                while bytesWrittenForBuffer < bufferLength {
                    lock.lock()
                    let stopNow = self.isCancelled || self.isPaused
                    lock.unlock()
                    if stopNow {
                        proc.terminate()
                        writeFailed = true
                        break
                    }
                    
                    let remainingInBuf = bufferLength - bytesWrittenForBuffer
                    let targetOffset = writeOffset + Int64(bytesWrittenForBuffer)
                    
                    // Safety check: Never write beyond assigned chunk boundary
                    guard targetOffset + Int64(remainingInBuf) <= chunk.endByte + 1 else {
                        writeErrorMsg = "Write attempt exceeds assigned chunk range [\(chunk.startByte)-\(chunk.endByte)]"
                        writeFailed = true
                        proc.terminate()
                        break
                    }
                    
                    let currentWrite = chunkData.withUnsafeBytes { rawBuffer -> Int in
                        guard let base = rawBuffer.baseAddress else { return -1 }
                        let ptr = base.advanced(by: bytesWrittenForBuffer)
                        return Darwin.pwrite(fd, ptr, remainingInBuf, off_t(targetOffset))
                    }
                    
                    if currentWrite > 0 {
                        bytesWrittenForBuffer += currentWrite
                    } else if currentWrite == -1 && errno == EINTR {
                        // System call interrupted by signal; retry bounded write
                        continue
                    } else {
                        let errCode = errno
                        let errStr = (errCode == ENOSPC) ? "Disk full (ENOSPC)" : String(cString: strerror(errCode))
                        writeErrorMsg = "Positional write failed at offset \(targetOffset): \(errStr)"
                        writeFailed = true
                        proc.terminate()
                        break
                    }
                }
                
                if writeFailed {
                    if let msg = writeErrorMsg {
                        NSLog("[LotusPositional] %@", msg)
                    }
                    break
                }
                
                writeOffset += Int64(bytesWrittenForBuffer)
                totalChunkBytesRead += Int64(bytesWrittenForBuffer)
                
                // Incrementally advance progress and writtenBytes safely
                self.lock.lock()
                if let pos = self.chunks.firstIndex(where: { $0.index == chunkIndex }) {
                    self.chunks[pos].writtenBytes += Int64(bytesWrittenForBuffer)
                }
                self.lock.unlock()
            }
            
            proc.waitUntilExit()
            
            lock.lock()
            activeProcesses.removeValue(forKey: chunk.index)
            lock.unlock()
            
            if proc.terminationStatus == 0 && totalChunkBytesRead == expectedBytesToRead {
                // Verify HTTP Response Headers
                let headerData = (try? Data(contentsOf: chunkHeaderURL)) ?? Data()
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                let blocks = headerStr.components(separatedBy: "\r\n\r\n").flatMap { $0.components(separatedBy: "\n\n") }
                let finalBlock = blocks.last(where: { $0.contains("HTTP/") }) ?? headerStr
                
                let statusLine = finalBlock.components(separatedBy: "\n").first(where: { $0.hasPrefix("HTTP/") }) ?? ""
                let is206 = statusLine.contains(" 206 ") || statusLine.hasSuffix(" 206")
                guard is206 else {
                    try? FileManager.default.removeItem(at: chunkHeaderURL)
                    return false
                }
                
                // Verify Content-Range header
                var verifiedRange = false
                for rawLine in finalBlock.components(separatedBy: "\n") {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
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
                                    if s == requestStart && e == chunk.endByte {
                                        verifiedRange = true
                                    }
                                }
                            }
                        }
                    }
                }
                guard verifiedRange else {
                    try? FileManager.default.removeItem(at: chunkHeaderURL)
                    return false
                }
                
                // Verify ETag consistency
                if let expectedEtag = probe.etag {
                    for rawLine in finalBlock.components(separatedBy: "\n") {
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        let lower = line.lowercased()
                        if lower.hasPrefix("etag:") {
                            let etagParts = line.components(separatedBy: ":")
                            if etagParts.count >= 2 {
                                let chunkEtag = etagParts.dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespacesAndNewlines)
                                if chunkEtag != expectedEtag {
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
        
        try? FileManager.default.removeItem(at: chunkHeaderURL)
        return false
    }
    
    // MARK: - ATOMIC PUBLICATION (NO MERGE REQUIRED)
    
    private func publishFinalFile(totalBytes: Int64) {
        lock.lock()
        if isCancelled || isPaused {
            lock.unlock()
            cleanupAll()
            finishOnce(success: false, error: "Download stopped before publication")
            return
        }
        let fd = self.fileDescriptor
        lock.unlock()
        
        if fd >= 0 {
            Darwin.fsync(fd)
            Darwin.close(fd)
            self.fileDescriptor = -1
        }
        
        // Verify size
        let finalSize = (try? FileManager.default.attributesOfItem(atPath: tempFileURL.path)[.size] as? Int64) ?? 0
        guard finalSize == totalBytes else {
            cleanupAll()
            finishOnce(success: false, error: "Positional file size mismatch: got \(finalSize), expected \(totalBytes)")
            return
        }
        
        // Non-destructive destination guarantee
        var targetURL = finalDestinationURL
        let fm = FileManager.default
        let saveDirURL = targetURL.deletingLastPathComponent()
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
        
        do {
            try fm.moveItem(at: tempFileURL, to: targetURL)
            try? fm.removeItem(at: checkpointURL)
            try? fm.removeItem(at: scratchDir)
            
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
            cleanupAll()
            finishOnce(success: false, error: "Failed to publish staging file: \(error.localizedDescription)")
        }
    }
    
    // MARK: - PAUSE & CANCEL CONTROL
    
    public func pause() {
        lock.lock()
        isPaused = true
        let procs = Array(activeProcesses.values)
        activeProcesses.removeAll()
        let fd = self.fileDescriptor
        lock.unlock()
        
        for proc in procs {
            proc.terminate()
        }
        for proc in procs {
            proc.waitUntilExit()
        }
        
        if fd >= 0 {
            Darwin.fsync(fd)
            Darwin.close(fd)
            self.fileDescriptor = -1
        }
        
        saveCheckpoint()
        
        if Thread.isMainThread {
            self.task.status = .paused
            self.task.speed = "0 KB/s"
            self.task.eta = "Paused"
        } else {
            DispatchQueue.main.async {
                self.task.status = .paused
                self.task.speed = "0 KB/s"
                self.task.eta = "Paused"
            }
        }
        
        finishOnce(success: false, error: "Download paused")
    }
    
    public func cancel() {
        lock.lock()
        isCancelled = true
        let procs = Array(activeProcesses.values)
        activeProcesses.removeAll()
        let fd = self.fileDescriptor
        lock.unlock()
        
        for proc in procs {
            proc.terminate()
        }
        for proc in procs {
            proc.waitUntilExit()
        }
        
        if fd >= 0 {
            Darwin.close(fd)
            self.fileDescriptor = -1
        }
        
        cleanupAll()
        
        if Thread.isMainThread {
            self.task.status = .cancelled
            self.task.speed = "0 KB/s"
            self.task.eta = "Cancelled"
        } else {
            DispatchQueue.main.async {
                self.task.status = .cancelled
                self.task.speed = "0 KB/s"
                self.task.eta = "Cancelled"
            }
        }
        
        finishOnce(success: false, error: "Download cancelled")
    }
    
    // MARK: - CHECKPOINT PERSISTENCE
    
    @discardableResult
    public func saveCheckpoint() -> Bool {
        lock.lock()
        let fd = self.fileDescriptor
        if fd >= 0 {
            // Durability guarantee: flush data blocks to persistent media before recording metadata
            Darwin.fsync(fd)
        }
        let cp = PositionalCheckpoint(
            schemaVersion: PositionalCheckpoint.currentSchemaVersion,
            taskId: task.id,
            url: probe.effectiveURL,
            totalLength: probe.contentLength,
            etag: probe.etag,
            lastModified: probe.lastModified,
            tempFilePath: tempFileURL.path,
            finalDestinationPath: finalDestinationURL.path,
            chunks: chunks,
            updatedAt: Date()
        )
        lock.unlock()
        
        guard let data = try? JSONEncoder().encode(cp) else {
            NSLog("[LotusPositional] Failed to encode checkpoint for task %@", task.id)
            return false
        }
        let parentDir = checkpointURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        do {
            try data.write(to: checkpointURL, options: .atomic)
            return true
        } catch {
            NSLog("[LotusPositional] Checkpoint persistence failure for task %@: %@", task.id, error.localizedDescription)
            return false
        }
    }
    
    public func loadCheckpoint() -> PositionalCheckpoint? {
        guard let data = try? Data(contentsOf: checkpointURL) else { return nil }
        return try? JSONDecoder().decode(PositionalCheckpoint.self, from: data)
    }
    
    private func closeFileDescriptor() {
        lock.lock()
        let fd = self.fileDescriptor
        self.fileDescriptor = -1
        lock.unlock()
        if fd >= 0 {
            Darwin.fsync(fd)
            Darwin.close(fd)
        }
    }
    
    private func cleanupAll() {
        closeFileDescriptor()
        try? FileManager.default.removeItem(at: tempFileURL)
        try? FileManager.default.removeItem(at: checkpointURL)
        try? FileManager.default.removeItem(at: scratchDir)
    }
    
    private func updateProgressMetrics(totalBytes: Int64) {
        lock.lock()
        let written = chunks.reduce(0) { $0 + $1.writtenBytes }
        lock.unlock()
        
        let now = Date()
        let elapsed = now.timeIntervalSince(lastSampleTime)
        var speedStr = task.speed
        var etaStr = task.eta
        
        if elapsed >= 0.5 {
            let bytesDiff = max(0, written - lastBytesSample)
            let speedBytesPerSec = Double(bytesDiff) / elapsed
            speedStr = formatSpeed(speedBytesPerSec)
            
            let remaining = max(0, totalBytes - written)
            if speedBytesPerSec > 1024 {
                let secsRemaining = Int(Double(remaining) / speedBytesPerSec)
                let mins = secsRemaining / 60
                let secs = secsRemaining % 60
                etaStr = String(format: "%02d:%02d", mins, secs)
            }
            
            lastBytesSample = written
            lastSampleTime = now
        }
        
        let pct = min(99.0, (Double(written) / Double(totalBytes)) * 100.0)
        
        Task { @MainActor in
            guard self.task.status != .cancelled && self.task.status != .paused else { return }
            self.task.percent = pct
            self.task.speed = speedStr
            self.task.eta = etaStr
        }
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
