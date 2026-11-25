import Foundation
import Combine
import SwiftUI

// MARK: - DOWNLOAD ENGINE (QUEUE SCHEDULER, LINE BUFFERING & CONCURRENCY)

public enum DownloadQuality: String, CaseIterable, Identifiable, Codable {
    case p1080 = "1080p 60fps HD (Recommended)"
    case p720 = "720p HD (Faster)"
    case best = "Best Available (4K / Source)"
    case audioOnly = "MP3 Audio Only (Music / Audio)"
    
    public var id: String { rawValue }
    
    public var formatArg: [String] {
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

public enum TaskStatus: Equatable {
    case queued
    case downloading
    case paused
    case completed
    case failed(String)
    case cancelled
    case waitingForTunnel(String)
    
    public var displayText: String {
        switch self {
        case .queued: return "Queued"
        case .downloading: return "Downloading"
        case .paused: return "Paused"
        case .completed: return "Completed"
        case .failed(let err): return "Failed: \(err)"
        case .cancelled: return "Cancelled"
        case .waitingForTunnel(let reason): return "Waiting: \(reason)"
        }
    }
    
    public var isTerminal: Bool {
        switch self {
        case .completed, .cancelled, .failed:
            return true
        default:
            return false
        }
    }
}

public final class DownloadTask: Identifiable, ObservableObject, @unchecked Sendable {
    public let id: String
    public let url: String
    @Published public var title: String
    @Published public var status: TaskStatus = .queued
    @Published public var percent: Double = 0.0
    @Published public var speed: String = "0 KB/s"
    @Published public var eta: String = "--:--"
    @Published public var totalSize: String = "Calculating..."
    @Published public var filename: String = ""
    @Published public var savedPath: String = ""
    @Published public var assignedPort: Int = 0
    @Published public var tunnelLabel: String = ""
    
    public var isInactive: Bool {
        status.isTerminal
    }
    
    public var process: Process?
    public var lineBuffer: String = ""
    public var onCancel: (@Sendable () -> Void)?
    public var customArgs: [String]? = nil
    
    public init(id: String = UUID().uuidString, url: String, title: String? = nil, assignedPort: Int = 0, tunnelLabel: String = "Direct ISP", customArgs: [String]? = nil) {
        self.id = id
        self.url = url
        self.title = (title != nil && !title!.isEmpty) ? title! : url
        self.assignedPort = assignedPort
        self.tunnelLabel = tunnelLabel
        self.customArgs = customArgs
    }
}

public struct HistoryItem: Identifiable, Codable, Hashable {
    public let id: String
    public let url: String
    public let title: String
    public let filename: String
    public let savedPath: String
    public let size: String
    public let completedAt: String
    
    public init(id: String, url: String, title: String, filename: String, savedPath: String, size: String, completedAt: String) {
        self.id = id
        self.url = url
        self.title = title
        self.filename = filename
        self.savedPath = savedPath
        self.size = size
        self.completedAt = completedAt
    }
}

public struct PersistedDownloadTask: Codable {
    public let id: String
    public let url: String
    public let title: String
    public let assignedPort: Int
    public let tunnelLabel: String
    public let customArgs: [String]?
    
    public init(id: String, url: String, title: String, assignedPort: Int, tunnelLabel: String, customArgs: [String]? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.assignedPort = assignedPort
        self.tunnelLabel = tunnelLabel
        self.customArgs = customArgs
    }
}

public enum DownloadEngineType: String, CaseIterable, Identifiable {
    case positional = "Zero-Merge Positional (pwrite)"
    case chunkAssembly = "Legacy Chunk Assembly"
    
    public var id: String { rawValue }
}

@MainActor
public final class DownloadManager: ObservableObject {
    public static let shared = DownloadManager()
    
    @Published public var tasks: [DownloadTask] = []
    @Published public var history: [HistoryItem] = []
    
    /// User-configurable concurrency limit (1 to 8 concurrent downloads)
    @Published public var maxConcurrentDownloads: Int {
        didSet {
            UserDefaults.standard.set(maxConcurrentDownloads, forKey: "MaxConcurrentDownloads")
            scheduleQueue()
        }
    }
    
    @Published public var saveFolder: String {
        didSet {
            UserDefaults.standard.set(saveFolder, forKey: "SaveFolder")
        }
    }
    
    @Published public var quality: DownloadQuality {
        didSet {
            UserDefaults.standard.set(quality.rawValue, forKey: "Quality")
        }
    }
    
    /// Distribute parallel tasks across active SOCKS5 tunnels
    @Published public var isMultiTunnelDistribution: Bool {
        didSet {
            UserDefaults.standard.set(isMultiTunnelDistribution, forKey: "MultiTunnelDistribution")
        }
    }
    
    /// Selected chunk download engine (Positional zero-merge pwrite vs Legacy chunk assembly)
    @Published public var engineType: DownloadEngineType = .positional
    
    private var tunnelRoundRobinIndex: Int = 0
    private let historyFile: URL
    private let queueFile: URL
    
    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("LotusDownloader")
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.historyFile = appSupport.appendingPathComponent("history.json")
        self.queueFile = appSupport.appendingPathComponent("tasks_queue.json")
        
        self.maxConcurrentDownloads = UserDefaults.standard.object(forKey: "MaxConcurrentDownloads") as? Int ?? 3
        self.isMultiTunnelDistribution = UserDefaults.standard.object(forKey: "MultiTunnelDistribution") as? Bool ?? true
        
        if let savedQuality = UserDefaults.standard.string(forKey: "Quality"),
           let q = DownloadQuality(rawValue: savedQuality) {
            self.quality = q
        } else {
            self.quality = .p1080
        }
        
        if let savedFolder = UserDefaults.standard.string(forKey: "SaveFolder"),
           FileManager.default.fileExists(atPath: savedFolder) {
            self.saveFolder = savedFolder
        } else {
            self.saveFolder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? "/tmp"
        }
        
        loadHistory()
        loadQueue()
    }
    
    // MARK: - Queue Scheduler (Immediately Fills Open Slots)
    
    public func scheduleQueue() {
        let activeCount = tasks.filter { $0.status == .downloading }.count
        var availableSlots = max(1, maxConcurrentDownloads) - activeCount
        
        guard availableSlots > 0 else { return }
        
        let queuedTasks = tasks.filter { $0.status == .queued }
        for task in queuedTasks {
            guard availableSlots > 0 else { break }
            
            // Check Protected Connection Policy
            if ConnectionManager.shared.requireProtectedConnection && ConnectionManager.shared.preferredMode != .direct {
                if !isTunnelAvailable(for: task) {
                    task.status = .waitingForTunnel("Awaiting verified tunnel connection")
                    continue
                }
            }
            
            task.status = .downloading
            executeDownload(task: task)
            availableSlots -= 1
        }
    }
    
    private func isTunnelAvailable(for task: DownloadTask) -> Bool {
        if task.assignedPort > 0 {
            // Check if active tunnel exists and is online
            if ConnectionManager.shared.preferredMode == .tor && task.assignedPort == 9050 {
                return ConnectionManager.shared.status.isConnected
            }
            return ConnectionManager.shared.activeTunnels.contains { $0.port == task.assignedPort && $0.isOnline }
        } else {
            // Port 0 is Direct ISP
            return !ConnectionManager.shared.requireProtectedConnection || ConnectionManager.shared.preferredMode == .direct
        }
    }
    
    // MARK: - Task Addition & Duplicate Handling
    
    public enum AddTaskResult {
        case added(DownloadTask)
        case alreadyActive(DownloadTask)
        case invalidURL
    }
    
    @discardableResult
    public func addSingleTask(url: String, title: String? = nil, assignedPort: Int? = nil, tunnelLabel: String? = nil, force: Bool = false, customArgs: [String]? = nil) -> AddTaskResult {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") else {
            return .invalidURL
        }
        
        if !force, let existing = tasks.first(where: { ($0.status == .downloading || $0.status == .queued) && $0.url == trimmed }) {
            return .alreadyActive(existing)
        }
        
        let task = DownloadTask(url: trimmed, title: title, customArgs: customArgs)
        if let port = assignedPort {
            task.assignedPort = port
            task.tunnelLabel = tunnelLabel ?? (port == 0 ? "Direct ISP" : (port == 9050 ? "Tor (:9050)" : "Tunnel (:\(port))"))
        } else {
            assignTunnel(to: task)
        }
        tasks.append(task)
        saveQueue()
        scheduleQueue()
        return .added(task)
    }
    
    public func addBatchTasks(urls: [String]) -> Int {
        var addedCount = 0
        for url in urls {
            let res = addSingleTask(url: url)
            if case .added = res {
                addedCount += 1
            }
        }
        saveQueue()
        scheduleQueue()
        return addedCount
    }
    
    @discardableResult
    public func enqueue(url: String, preferredPort: Int? = nil, tunnelLabel: String? = nil) -> String {
        let res = addSingleTask(url: url, assignedPort: preferredPort, tunnelLabel: tunnelLabel)
        switch res {
        case .added(let task):
            return task.id
        case .alreadyActive(let task):
            return task.id
        case .invalidURL:
            let task = DownloadTask(url: url)
            task.status = .failed("Invalid URL")
            tasks.append(task)
            saveQueue()
            return task.id
        }
    }
    
    public func cancel(id: String) {
        if let task = tasks.first(where: { $0.id == id }) {
            cancelTask(task)
        }
    }
    
    public func assignTunnel(to task: DownloadTask) {
        let conn = ConnectionManager.shared
        if conn.preferredMode == .wireguard && !conn.activeTunnels.isEmpty {
            let meshTunnels = conn.activeTunnels.filter { $0.isOnline && $0.isSubMesh }
            let pool = !meshTunnels.isEmpty ? meshTunnels : (conn.activeTunnels.filter { $0.isOnline }.isEmpty ? conn.activeTunnels : conn.activeTunnels.filter { $0.isOnline })
            
            let selected = pool[tunnelRoundRobinIndex % pool.count]
            task.assignedPort = selected.port
            let flag = ConnectionManager.resolveCountry(from: selected.confName).flag
            task.tunnelLabel = "\(flag) \(selected.confName) (:\(selected.port))"
            tunnelRoundRobinIndex += 1
        } else if conn.preferredMode == .tor {
            task.assignedPort = 9050
            task.tunnelLabel = "Tor (:9050)"
        } else {
            task.assignedPort = 0
            task.tunnelLabel = "Direct ISP"
        }
    }
    
    // MARK: - Subprocess & Multi-Tunnel Acceleration Execution
    
    private func executeDownload(task: DownloadTask) {
        // Pre-probe cancellation check
        guard task.status != .cancelled else { return }
        
        let conn = ConnectionManager.shared
        let requireProtected = conn.requireProtectedConnection && conn.preferredMode != .direct
        
        // Strict routing check before initiating any network activity
        if requireProtected && !isTunnelAvailable(for: task) {
            task.status = .waitingForTunnel("Awaiting verified tunnel connection")
            saveQueue()
            return
        }
        
        saveQueue()
        
        if isMultiTunnelDistribution {
            // Determine eligible tunnels according to routing policy
            let eligibleTunnels: [ActiveTunnel]
            if task.assignedPort > 0 {
                // Specific tunnel assigned: route strictly through this tunnel
                if let assigned = conn.activeTunnels.first(where: { $0.port == task.assignedPort && $0.isOnline }) {
                    eligibleTunnels = [assigned]
                } else if conn.preferredMode == .tor && task.assignedPort == 9050 && conn.status.isConnected {
                    eligibleTunnels = [ActiveTunnel(id: "tor", name: "Tor", port: 9050)]
                } else {
                    if requireProtected {
                        task.status = .waitingForTunnel("Selected tunnel is offline")
                        saveQueue()
                        return
                    }
                    eligibleTunnels = []
                }
            } else {
                // Task is in general pool: filter only online & submesh tunnels
                let onlineSubmesh = conn.activeTunnels.filter { $0.isOnline && $0.isSubMesh }
                let onlineAll = conn.activeTunnels.filter { $0.isOnline }
                eligibleTunnels = !onlineSubmesh.isEmpty ? onlineSubmesh : onlineAll
                
                if eligibleTunnels.isEmpty && requireProtected {
                    task.status = .waitingForTunnel("No protected tunnels available in pool")
                    saveQueue()
                    return
                }
            }
            
            let probePort = eligibleTunnels.first?.port ?? (task.assignedPort > 0 ? task.assignedPort : 0)
            
            Task { [weak self] in
                guard let self = self else { return }
                guard task.status != .cancelled else { return }
                
                let probe = await MultiTunnelChunkDownloader.probeURL(task.url, proxyPort: probePort)
                
                // Post-probe cancellation check
                guard task.status != .cancelled else { return }
                
                // Revalidate routing policy after async probe
                if requireProtected && eligibleTunnels.isEmpty && task.assignedPort == 0 {
                    task.status = .waitingForTunnel("Protected connection policy active: no verified tunnel available")
                    self.saveQueue()
                    return
                }
                
                if probe.supportsRanges && probe.contentLength > 100_000 {
                    if self.engineType == .positional {
                        PositionalChunkDownloader.shared.startDownload(
                            task: task,
                            probe: probe,
                            tunnels: eligibleTunnels,
                            saveFolder: self.saveFolder,
                            requireProtected: requireProtected
                        ) { [weak self] success, errorMsg in
                            Task { @MainActor [weak self] in
                                guard let self = self else { return }
                                if success {
                                    self.recordHistory(task: task)
                                    self.saveQueue()
                                    self.scheduleQueue()
                                } else if task.status == .paused {
                                    self.saveQueue()
                                    self.scheduleQueue()
                                } else if let _ = errorMsg {
                                    if task.status != .cancelled && task.status != .paused {
                                        self.executeYtDlpDownload(task: task)
                                    }
                                }
                            }
                        }
                    } else {
                        MultiTunnelChunkDownloader.shared.startDownload(
                            task: task,
                            probe: probe,
                            tunnels: eligibleTunnels,
                            saveFolder: self.saveFolder,
                            requireProtected: requireProtected
                        ) { [weak self] success, errorMsg in
                            Task { @MainActor [weak self] in
                                guard let self = self else { return }
                                if success {
                                    self.recordHistory(task: task)
                                    self.saveQueue()
                                    self.scheduleQueue()
                                } else if let _ = errorMsg {
                                    if task.status != .cancelled {
                                        self.executeYtDlpDownload(task: task)
                                    }
                                }
                            }
                        }
                    }
                    return
                } else {
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        if task.status != .cancelled {
                            self.executeYtDlpDownload(task: task)
                        }
                    }
                }
            }
        } else {
            executeYtDlpDownload(task: task)
        }
    }
    
    private func executeYtDlpDownload(task: DownloadTask) {
        guard task.status != .cancelled else { return }
        
        let conn = ConnectionManager.shared
        let requireProtected = conn.requireProtectedConnection && conn.preferredMode != .direct
        
        // Never fall back to direct ISP when requireProtectedConnection is active
        if requireProtected && !isTunnelAvailable(for: task) {
            task.status = .waitingForTunnel("Awaiting verified tunnel connection")
            saveQueue()
            scheduleQueue()
            return
        }
        
        guard let ytdlpURL = DependencyManager.shared.locateBinary(named: "yt-dlp") else {
            task.status = .failed("yt-dlp binary missing. Install with: brew install yt-dlp")
            saveQueue()
            scheduleQueue()
            return
        }
        
        var args = [
            "--newline",
            "--no-mtime",
            "--continue",             // Enable resume where supported
            "--socket-timeout", "15",
            "--retries", "10",
            "-N", "16",               // 16 parallel fragment streams
            "--buffer-size", "16M",
            "--http-chunk-size", "10M"
        ]
        
        // Print final output path after merge/conversion
        args.append(contentsOf: ["--print", "after_move:filepath"])
        
        if task.assignedPort > 0 {
            args.append(contentsOf: ["--proxy", "socks5://127.0.0.1:\(task.assignedPort)"])
        } else if requireProtected {
            task.status = .waitingForTunnel("Direct connection prohibited by protected mode policy")
            saveQueue()
            scheduleQueue()
            return
        }
        
        if let custom = task.customArgs, !custom.isEmpty {
            args.append(contentsOf: custom)
        } else {
            args.append(contentsOf: quality.formatArg)
            args.append(contentsOf: ["-P", saveFolder])
            args.append(contentsOf: ["-o", "%(title)s [%(id)s].%(ext)s"])
            args.append(task.url)
        }
        
        let proc = Process()
        proc.executableURL = ytdlpURL
        proc.arguments = args
        task.process = proc
        
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        
        task.lineBuffer = ""
        
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak task] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self = self, let task = task, let text = String(data: data, encoding: .utf8) else { return }
            
            task.lineBuffer += text
            
            // Buffer partial lines cleanly across chunk boundaries
            while let newlineRange = task.lineBuffer.rangeOfCharacter(from: CharacterSet(charactersIn: "\r\n")) {
                let line = String(task.lineBuffer[..<newlineRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                task.lineBuffer.removeSubrange(..<newlineRange.upperBound)
                
                if !line.isEmpty {
                    DispatchQueue.main.async {
                        self.parseOutputLine(line: line, task: task)
                    }
                }
            }
        }
        
        proc.terminationHandler = { [weak self, weak task] p in
            pipe.fileHandleForReading.readabilityHandler = nil
            guard let self = self, let task = task else { return }
            
            DispatchQueue.main.async {
                // If task was cancelled, never mark completed or failed
                guard task.status != .cancelled else { return }
                
                // Process any remaining tail in the buffer
                if !task.lineBuffer.isEmpty {
                    self.parseOutputLine(line: task.lineBuffer.trimmingCharacters(in: .whitespacesAndNewlines), task: task)
                    task.lineBuffer = ""
                }
                
                if p.terminationStatus == 0 {
                    task.percent = 100.0
                    task.status = .completed
                    self.recordHistory(task: task)
                } else {
                    task.status = .failed("Process exited with code \(p.terminationStatus)")
                }
                
                self.saveQueue()
                self.scheduleQueue()
            }
        }
        
        do {
            try proc.run()
        } catch {
            DispatchQueue.main.async {
                task.status = .failed(error.localizedDescription)
                self.saveQueue()
                self.scheduleQueue()
            }
        }
    }
    
    public func recordHistory(task: DownloadTask) {
        let resolvedFilename = !task.filename.isEmpty ? task.filename : (URL(string: task.url)?.lastPathComponent ?? "downloaded_file.mp4")
        let historyItem = HistoryItem(
            id: task.id,
            url: task.url,
            title: task.title,
            filename: resolvedFilename,
            savedPath: task.savedPath,
            size: task.totalSize,
            completedAt: DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
        )
        self.history.insert(historyItem, at: 0)
        self.saveHistory()
        
        // Automatically index into native local media library
        MediaLibraryManager.shared.registerDownload(
            title: task.title.isEmpty ? resolvedFilename : task.title,
            filePath: task.savedPath,
            sourceURL: task.url
        )
    }
    
    private func parseOutputLine(line: String, task: DownloadTask) {
        // 1. Capture final output path from --print after_move:filepath
        if (line.hasPrefix("/") || line.contains("/")) && FileManager.default.fileExists(atPath: line) {
            task.savedPath = line
            task.filename = (line as NSString).lastPathComponent
            if task.title == task.url {
                task.title = task.filename
            }
            return
        }
        
        // 2. Progress percentage, speed, ETA, and size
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
        
        // 3. Destination file path
        if line.contains("[download] Destination:") {
            let path = line.replacingOccurrences(of: "[download] Destination:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            task.savedPath = path
            task.filename = (path as NSString).lastPathComponent
            if task.title == task.url {
                task.title = task.filename
            }
        }
        
        // 4. Merger file path
        if line.contains("[Merger] Merging formats into") {
            let raw = line.replacingOccurrences(of: "[Merger] Merging formats into", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\"", with: "")
            if !raw.isEmpty {
                task.savedPath = raw
                task.filename = (raw as NSString).lastPathComponent
            }
        }
        
        // 5. Already downloaded
        if line.contains("has already been downloaded") {
            task.percent = 100.0
            task.status = .completed
        }
        
        // 6. Extracted title
        if line.contains("[info]") && line.contains("Downloading 1 format(s):") {
            if let colonIdx = line.firstIndex(of: ":") {
                let sub = String(line[..<colonIdx]).replacingOccurrences(of: "[info]", with: "").trimmingCharacters(in: .whitespaces)
                if !sub.isEmpty {
                    task.title = sub
                }
            }
        }
    }
    
    // MARK: - Task Control (Cancel, Pause, Resume & Retry)
    
    public func pauseTask(_ task: DownloadTask) {
        if task.status == .downloading {
            task.status = .paused
            task.process?.terminate()
            task.process = nil
            PositionalChunkDownloader.shared.pause(taskId: task.id)
            saveQueue()
            scheduleQueue()
        }
    }
    
    public func resumeTask(_ task: DownloadTask) {
        if task.status == .paused || task.status == .cancelled || task.status.displayText.contains("Failed") {
            task.status = .queued
            saveQueue()
            scheduleQueue()
        }
    }
    
    public func cancelTask(_ task: DownloadTask) {
        task.status = .cancelled
        task.process?.terminate()
        task.process = nil
        task.onCancel?()
        task.onCancel = nil
        PositionalChunkDownloader.shared.cancel(taskId: task.id)
        MultiTunnelChunkDownloader.shared.cancel(taskId: task.id)
        saveQueue()
        scheduleQueue()
    }
    
    public func retryTask(_ task: DownloadTask) {
        task.status = .queued
        task.percent = 0.0
        task.speed = "0 KB/s"
        task.eta = "--:--"
        assignTunnel(to: task)
        saveQueue()
        scheduleQueue()
    }
    
    public func removeTask(_ task: DownloadTask) {
        cancelTask(task)
        tasks.removeAll(where: { $0.id == task.id })
        saveQueue()
    }
    
    public func clearInactiveTasks() {
        tasks.removeAll(where: { $0.isInactive })
        saveQueue()
    }
    
    public func clearHistory() {
        history.removeAll()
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
    
    // MARK: - Persistent Download Queue (Restores Interrupted Downloads)
    
    public func saveQueue() {
        let pending = tasks.filter {
            $0.status == .queued || $0.status == .downloading || isWaitingStatus($0.status)
        }
        let list = pending.map {
            PersistedDownloadTask(id: $0.id, url: $0.url, title: $0.title, assignedPort: $0.assignedPort, tunnelLabel: $0.tunnelLabel, customArgs: $0.customArgs)
        }
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: queueFile, options: .atomic)
        }
    }
    
    private func isWaitingStatus(_ status: TaskStatus) -> Bool {
        if case .waitingForTunnel = status { return true }
        return false
    }
    
    private func loadQueue() {
        guard let data = try? Data(contentsOf: queueFile),
              let list = try? JSONDecoder().decode([PersistedDownloadTask].self, from: data) else { return }
        for item in list {
            if !tasks.contains(where: { $0.id == item.id }) {
                let task = DownloadTask(id: item.id, url: item.url, title: item.title, assignedPort: item.assignedPort, tunnelLabel: item.tunnelLabel, customArgs: item.customArgs)
                task.status = .queued
                tasks.append(task)
            }
        }
    }
}
