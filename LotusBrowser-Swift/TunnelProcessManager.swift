import Foundation
import AppKit

// MARK: - TUNNEL PROCESS MANAGER (SUBPROCESS LIFECYCLE & SECURITY)
// Manages wireproxy subprocesses with unique launch identity tokens
// to prevent config deletion races and stale termination callbacks.

private final class ErrorLogBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let maxBytes = 16384 // Keep last 16KB of logs
    
    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        buffer.append(data)
        if buffer.count > maxBytes {
            buffer = buffer.suffix(maxBytes)
        }
    }
    
    var string: String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: buffer, encoding: .utf8) ?? ""
    }
}

public final class TunnelProcessManager: @unchecked Sendable {
    public static let shared = TunnelProcessManager()
    
    private struct TrackedTunnelInstance {
        let launchId: UUID
        let port: Int
        let process: Process
        let configURL: URL
    }
    
    private let lock = NSLock()
    private var activeInstances: [Int: TrackedTunnelInstance] = [:] // Port -> Tracked Instance
    private var pendingConfigs: [UUID: (port: Int, url: URL)] = [:] // LaunchId -> Config
    
    private let tunnelsDirectory: URL
    
    private init() {
        let baseTemp = FileManager.default.temporaryDirectory
        let sessionDirName = "lotus_tunnels_\(ProcessInfo.processInfo.processIdentifier)"
        self.tunnelsDirectory = baseTemp.appendingPathComponent(sessionDirName, isDirectory: true)
        
        createSecureDirectoryIfNeeded()
        
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.terminateAllTunnels()
        }
    }
    
    deinit {
        terminateAllTunnels()
    }
    
    /// Create app-owned directory with restrictive POSIX 0700 permissions
    private func createSecureDirectoryIfNeeded() {
        let fm = FileManager.default
        let path = tunnelsDirectory.path
        if !fm.fileExists(atPath: path) {
            try? fm.createDirectory(at: tunnelsDirectory, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        }
    }
    
    /// Write WireGuard wireproxy configuration file with POSIX 0600 permissions and unique launch identity
    public func writeSecureConfig(content: String, port: Int, launchId: UUID = UUID()) throws -> URL {
        createSecureDirectoryIfNeeded()
        let fileURL = tunnelsDirectory.appendingPathComponent("wireproxy_\(port)_\(launchId.uuidString.prefix(8)).conf")
        
        // Write atomically
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        
        // Restrictive file permissions 0600 (rw-------)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        
        lock.lock()
        pendingConfigs[launchId] = (port: port, url: fileURL)
        lock.unlock()
        
        return fileURL
    }
    
    public func createScopedConfigFile(port: Int, configContent: String) -> URL? {
        return try? writeSecureConfig(content: configContent, port: port)
    }
    
    public func removeScopedConfigFile(port: Int) {
        lock.lock()
        // Remove from pending or active
        let pending = pendingConfigs.first(where: { $0.value.port == port })
        if let p = pending {
            pendingConfigs.removeValue(forKey: p.key)
            try? FileManager.default.removeItem(at: p.value.url)
        }
        if let active = activeInstances.removeValue(forKey: port) {
            try? FileManager.default.removeItem(at: active.configURL)
        }
        lock.unlock()
    }
    
    /// Spawn wireproxy subprocess with a launch identity. Terminating any old instance happens BEFORE registering the new one.
    public func spawnTunnel(
        executableURL: URL,
        configURL: URL,
        port: Int,
        launchId: UUID = UUID(),
        onUnexpectedExit: (@Sendable (Int) -> Void)? = nil
    ) throws {
        // 1. Terminate any existing process on this port FIRST without deleting the new launchId config
        terminateTunnel(onPort: port, preservingLaunchId: launchId)
        
        let proc = Process()
        proc.executableURL = executableURL
        proc.arguments = ["-c", configURL.path]
        
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = nil
        
        let errHandle = errPipe.fileHandleForReading
        let logBuffer = ErrorLogBuffer()
        errHandle.readabilityHandler = { fh in
            let chunk = fh.availableData
            guard !chunk.isEmpty else { return }
            logBuffer.append(chunk)
        }
        
        proc.terminationHandler = { [weak self] p in
            errHandle.readabilityHandler = nil
            let remaining = errHandle.readDataToEndOfFile()
            logBuffer.append(remaining)
            
            guard let self = self else { return }
            self.lock.lock()
            // Verify this termination belongs to the CURRENT launch ID
            guard let current = self.activeInstances[port], current.launchId == launchId else {
                // Superseded by a newer launch attempt; do not invalidate the new process/config!
                self.lock.unlock()
                return
            }
            self.activeInstances.removeValue(forKey: port)
            self.lock.unlock()
            
            // Clean up config file for this specific launch
            try? FileManager.default.removeItem(at: current.configURL)
            
            if p.terminationReason == .exit && p.terminationStatus != 0 {
                let errMsg = logBuffer.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !errMsg.isEmpty {
                    NSLog("[LotusTunnel] wireproxy on port %d exited with status %d: %@", port, p.terminationStatus, errMsg)
                }
                onUnexpectedExit?(Int(p.terminationStatus))
            }
        }
        
        try proc.run()
        
        lock.lock()
        pendingConfigs.removeValue(forKey: launchId)
        activeInstances[port] = TrackedTunnelInstance(
            launchId: launchId,
            port: port,
            process: proc,
            configURL: configURL
        )
        lock.unlock()
    }
    
    /// Terminate a specific tunnel process on a specific port and remove its config file.
    /// If `preservingLaunchId` is supplied, that launch's pending config will NOT be deleted.
    public func terminateTunnel(onPort port: Int, preservingLaunchId: UUID? = nil) {
        lock.lock()
        let instance = activeInstances.removeValue(forKey: port)
        // Also clean up any lingering pending config for this port, EXCEPT the newly registered launchId
        let matchingPending = pendingConfigs.filter { $0.value.port == port && (preservingLaunchId == nil || $0.key != preservingLaunchId!) }
        for (k, v) in matchingPending {
            pendingConfigs.removeValue(forKey: k)
            try? FileManager.default.removeItem(at: v.url)
        }
        lock.unlock()
        
        guard let current = instance else { return }
        
        if current.process.isRunning {
            current.process.terminationHandler = nil
            current.process.terminate()
            
            let deadline = DispatchTime.now() + .milliseconds(250)
            while current.process.isRunning && DispatchTime.now() < deadline {
                usleep(25_000)
            }
            if current.process.isRunning {
                kill(current.process.processIdentifier, SIGKILL)
            }
        }
        
        try? FileManager.default.removeItem(at: current.configURL)
    }
    
    /// Terminate all tracked subprocesses cleanly and remove all generated configuration files
    public func terminateAllTunnels() {
        lock.lock()
        let instances = Array(activeInstances.values)
        let pending = Array(pendingConfigs.values)
        activeInstances.removeAll()
        pendingConfigs.removeAll()
        lock.unlock()
        
        for instance in instances where instance.process.isRunning {
            instance.process.terminationHandler = nil
            instance.process.terminate()
            
            let deadline = DispatchTime.now() + .milliseconds(200)
            while instance.process.isRunning && DispatchTime.now() < deadline {
                usleep(20_000)
            }
            if instance.process.isRunning {
                kill(instance.process.processIdentifier, SIGKILL)
            }
            try? FileManager.default.removeItem(at: instance.configURL)
        }
        
        for p in pending {
            try? FileManager.default.removeItem(at: p.url)
        }
        
        try? FileManager.default.removeItem(at: tunnelsDirectory)
    }
    
    /// Check if a tunnel process is currently running for a given port
    public func isTunnelProcessRunning(port: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let instance = activeInstances[port] else { return false }
        return instance.process.isRunning
    }
    
    /// Number of actively running tracked tunnel processes
    public var runningTunnelCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return activeInstances.values.filter { $0.process.isRunning }.count
    }
}
